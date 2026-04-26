//
//  GlassesSDKWrapper.m
//  SmartGlasses
//
//  Реализация центрального координатора TARS.
//  Обрабатывает весь пайплайн: жест → STT → сервер → TTS → очки.
//

#import "GlassesSDKWrapper.h"
#import "GatewayService.h"
#import "TTSService.h"
#import "TARSHotwordDetector.h"
#import <QCSDK/QCSDKManager.h>
#import <QCSDK/QCSDKCmdCreator.h>
#import <QCSDK/OdmBleConstants.h>
#import <Speech/Speech.h>
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>

static NSString *const kTranslateLangKey = @"TARSTranslateTo";
static NSString *const kTranslateFromLangKey = @"TARSTranslateFrom";
static NSString *const kVisionModeKey = @"TARSVisionMode";

@interface GlassesSDKWrapper ()

@property (nonatomic, strong) NSMutableData *imageBuffer;
@property (nonatomic, copy) NSString *pendingVisionMode;
@property (nonatomic, copy, nullable) NSString *pendingVisionQuestion;
@property (nonatomic, assign) BOOL isWaitingForVisionQuestion;

@property (nonatomic, assign) BOOL isBusy;
@property (nonatomic, assign, readwrite) TARSRequestMode currentMode;

@property (nonatomic, copy, nullable) dispatch_block_t pendingVoiceActivation;
@property (nonatomic, strong) dispatch_queue_t photoSaveQueue;
@property (nonatomic, copy) NSString *photosDir;

@end

@implementation GlassesSDKWrapper

#pragma mark - Синглтон

+ (instancetype)shared {
    static GlassesSDKWrapper *_instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        _instance = [[GlassesSDKWrapper alloc] init];
    });
    return _instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _imageBuffer = [NSMutableData data];
        _currentMode = TARSRequestModeChat;
        _isBusy = NO;

        NSString *savedLang = [[NSUserDefaults standardUserDefaults] stringForKey:kTranslateLangKey];
        _translateToLang = savedLang.length > 0 ? savedLang : @"ru";

        NSString *savedFromLang = [[NSUserDefaults standardUserDefaults] stringForKey:kTranslateFromLangKey];
        _translateFromLang = savedFromLang.length > 0 ? savedFromLang : @"auto";

        _visionMode = (GlassesVisionMode)[[NSUserDefaults standardUserDefaults] integerForKey:kVisionModeKey];

        _photoSaveQueue = dispatch_queue_create("tars.photo.save", DISPATCH_QUEUE_SERIAL);

        NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        _photosDir = [docs stringByAppendingPathComponent:@"TARSPhotos"];
        [[NSFileManager defaultManager] createDirectoryAtPath:_photosDir
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];

        [QCSDKManager shareInstance].delegate = self;
        [TTSService shared].delegate = self;
        [TARSHotwordDetector shared].delegate = self;

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(_appDidBecomeActive)
                                                     name:UIApplicationDidBecomeActiveNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - Foreground recovery

- (void)_appDidBecomeActive {
    if ([QCSDKManager shareInstance].delegate != self) return;
    if (self.isBusy) return;
    [[TARSHotwordDetector shared] restartListeningAfterSpeech];
}

#pragma mark - Сеттер visionMode

- (void)setVisionMode:(GlassesVisionMode)visionMode {
    _visionMode = visionMode;
    [[NSUserDefaults standardUserDefaults] setInteger:visionMode forKey:kVisionModeKey];
}

#pragma mark - Публичные методы

- (void)setupSDK {
    [QCSDKManager shareInstance].delegate = self;

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onBLERetrieveFinish:)
                                                 name:OdmNotifyRetrieveFinish
                                               object:nil];

    [[TARSHotwordDetector shared] requestPermissionsWithCompletion:^(BOOL granted) {
        if (granted) {
            [[TARSHotwordDetector shared] startListening];
            NSLog(@"[GlassesSDKWrapper] Hotword детектор запущен");
        } else {
            NSLog(@"[GlassesSDKWrapper] Нет разрешения на микрофон/речь — hotword недоступен");
        }
    }];

    NSLog(@"[GlassesSDKWrapper] SDK активирован, ожидаем готовности BLE-характеристик");
    if ([self.delegate respondsToSelector:@selector(glassesSDKWrapperDidActivate)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate glassesSDKWrapperDidActivate];
        });
    }

    if ([QCSDKCmdCreator isPeripheralFreeNow]) {
        [[NSNotificationCenter defaultCenter] removeObserver:self name:OdmNotifyRetrieveFinish object:nil];
        NSLog(@"[GlassesSDKWrapper] Периферия уже свободна — инициализируем без ожидания");
        [self initializeGlassesSequentially];
    }
}

- (void)onBLERetrieveFinish:(NSNotification *)notification {
    [[NSNotificationCenter defaultCenter] removeObserver:self name:OdmNotifyRetrieveFinish object:nil];
    NSLog(@"[GlassesSDKWrapper] BLE-характеристики готовы — инициализируем очки");
    dispatch_async(dispatch_get_main_queue(), ^{
        [self initializeGlassesSequentially];
    });
}

- (void)initializeGlassesSequentially {
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onRawD2PData:)
                                                 name:OdmNotifyD2P
                                               object:nil];

    [QCSDKCmdCreator setupDeviceDateTime:^(BOOL s, NSError *e) {
        NSLog(@"[GlassesSDKWrapper] Время: %@", s ? @"синхронизировано" : @"ошибка");

        [QCSDKCmdCreator getDeviceMacAddressSuccess:^(NSString *macAddress) {
            if (!macAddress) return;

            [[GatewayService shared] authenticateDeviceId:macAddress
                                               completion:^(NSString *token, NSError *err) {
                if (token) {
                    NSLog(@"[GlassesSDKWrapper] Авторизация успешна");
                } else {
                    NSLog(@"[GlassesSDKWrapper] Ошибка авторизации: %@", err.localizedDescription);
                }
            }];
        } fail:^{
            NSLog(@"[GlassesSDKWrapper] Не удалось получить MAC-адрес");
        }];
    }];
}

- (void)onRawD2PData:(NSNotification *)notification {
    NSData *data = notification.userInfo[OdmNotifyD2PDataKey];
    NSLog(@"[GlassesSDKWrapper] D2P raw: %@", data);
}

- (void)teardownSDK {
    [self _cancelPendingVoiceActivation];
    [QCSDKManager shareInstance].delegate = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self name:OdmNotifyRetrieveFinish object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:OdmNotifyD2P object:nil];

    [[TARSHotwordDetector shared] teardownAudioSession];
    [[TTSService shared] stopSpeaking];
    [[QCSDKManager shareInstance] stopAIChat];

    [self.imageBuffer setLength:0];
    self.isBusy = NO;

    NSLog(@"[GlassesSDKWrapper] SDK деактивирован");
    if ([self.delegate respondsToSelector:@selector(glassesSDKWrapperDidDeactivate)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate glassesSDKWrapperDidDeactivate];
        });
    }
}

- (void)activateVoiceInput {
    [self _cancelPendingVoiceActivation];

    if (self.isBusy) {
        NSLog(@"[GlassesSDKWrapper] Занят — игнорируем активацию");
        return;
    }

    if ([QCSDKManager shareInstance].delegate != self) {
        NSLog(@"[GlassesSDKWrapper] SDK неактивен — отмена активации");
        return;
    }

    NSLog(@"[GlassesSDKWrapper] Активация голосового ввода (iPhone mic, режим: %ld)", (long)self.currentMode);

    self.isBusy = YES;
    [QCSDKCmdCreator setAISpeekModel:QGAISpeakModeThinkingStart
                            finished:^(BOOL __unused s, NSError * __unused e) {}];

    if ([self.delegate respondsToSelector:@selector(glassesSDKWrapperDidStartProcessing)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate glassesSDKWrapperDidStartProcessing];
        });
    }

    [self _beepReadyAndStartQuery];
}

- (void)_beepReadyAndStartQuery {
    [[TTSService shared] playReadyBeep];
    [[TARSHotwordDetector shared] startListeningForQuery];
}

- (void)stopCurrentResponse {
    [self cancelCurrentOperation];
}

- (BOOL)triggerAction:(TARSRequestMode)mode {
    if ([QCSDKManager shareInstance].delegate != self) {
        NSLog(@"[GlassesSDKWrapper] triggerAction: SDK неактивен");
        return NO;
    }

    if (self.isBusy) {
        [self cancelCurrentOperation];
    }

    [self setMode:mode];

    if (mode == TARSRequestModeVision) {
        self.pendingVisionMode = (self.visionMode == GlassesVisionModeGeneral) ? @"general" : @"blind";
        self.pendingVisionQuestion = nil;
        [self.imageBuffer setLength:0];

        if (self.visionMode == GlassesVisionModeGeneral) {
            self.isWaitingForVisionQuestion = YES;
            self.isBusy = YES;
            [self _beepReadyAndStartQuery];
        } else {
            self.isWaitingForVisionQuestion = NO;
            self.pendingVisionQuestion = @"";

            [QCSDKCmdCreator setAISpeekModel:QGAISpeakModeThinkingStart
                                    finished:^(BOOL __unused s, NSError * __unused _e){}];
            self.isBusy = YES;

            if ([self.delegate respondsToSelector:@selector(glassesSDKWrapperDidStartProcessing)]) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self.delegate glassesSDKWrapperDidStartProcessing];
                });
            }

            [QCSDKCmdCreator takeAIImageWithSharpnessLevel:QGAIImageSharpnessLevel3
                                                   success:^{
                NSLog(@"[GlassesSDKWrapper] Кнопка Камера: фото запущено");
            } fail:^(NSInteger code) {
                NSLog(@"[GlassesSDKWrapper] Кнопка Камера: ошибка фото %ld", (long)code);
                [self cancelCurrentOperation];
            }];
        }
    } else {
        if (mode == TARSRequestModeTranslate) {
            [QCSDKCmdCreator setDeviceMode:QCOperatorDeviceModeTranslateStart
                                   success:^{}
                                      fail:^(NSInteger __unused c){}];
        }

        [self activateVoiceInput];
    }

    return YES;
}

- (void)cancelCurrentOperation {
    [self _cancelPendingVoiceActivation];

    NSLog(@"[GlassesSDKWrapper] Прерывание текущей операции");

    if (self.currentMode == TARSRequestModeTranslate) {
        [QCSDKCmdCreator setDeviceMode:QCOperatorDeviceModeTranslateStop
                               success:^{}
                                  fail:^(NSInteger __unused c){}];
    }

    [[GatewayService shared] cancelCurrentRequest];
    [[TTSService shared] stopSpeaking];
    [[QCSDKManager shareInstance] stopAIChat];

    [QCSDKCmdCreator setAISpeekModel:QGAISpeakModeStop
                            finished:^(BOOL __unused s, NSError * __unused e) {}];

    self.isBusy = NO;

    if ([self.delegate respondsToSelector:@selector(glassesSDKWrapperDidFinishProcessing)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate glassesSDKWrapperDidFinishProcessing];
        });
    }
}

#pragma mark - Обработка жестов

- (void)didReceiveDeviceTouchEvent:(QCDeviceTouchAction)event {
    NSLog(@"[GlassesSDKWrapper] Жест: %ld (isBusy: %@)", (long)event, self.isBusy ? @"да" : @"нет");

    if (self.isBusy) {
        switch (event) {
            case QCDeviceTouchActionSingleTap:
            case QCDeviceTouchActionDoubleTap:
            case QCDeviceTouchActionTripleTap:
            case QCDeviceTouchActionLongPress:
            case QCDeviceTouchActionBackward:
                NSLog(@"[GlassesSDKWrapper] Жест во время операции → прерывание");
                [self cancelCurrentOperation];
                return;
            default:
                return;
        }
    }

    switch (event) {
        case QCDeviceTouchActionSingleTap:
            [self setMode:TARSRequestModeChat];
            [self activateVoiceInput];
            break;

        case QCDeviceTouchActionDoubleTap:
            [self setMode:TARSRequestModeVision];
            self.pendingVisionMode = (self.visionMode == GlassesVisionModeGeneral) ? @"general" : @"blind";
            self.pendingVisionQuestion = nil;
            [self.imageBuffer setLength:0];

            if (self.visionMode == GlassesVisionModeGeneral) {
                self.isWaitingForVisionQuestion = YES;
                self.isBusy = YES;
                [self _beepReadyAndStartQuery];
            } else {
                self.isWaitingForVisionQuestion = NO;
                self.pendingVisionQuestion = @"";

                [QCSDKCmdCreator takeAIImageWithSharpnessLevel:QGAIImageSharpnessLevel3
                                                       success:^{
                    NSLog(@"[GlassesSDKWrapper] Фото инициировано");
                } fail:^(NSInteger code) {
                    NSLog(@"[GlassesSDKWrapper] Ошибка фото: %ld", (long)code);
                }];
            }
            break;

        case QCDeviceTouchActionTripleTap:
            [self setMode:TARSRequestModeTranslate];
            [QCSDKCmdCreator setDeviceMode:QCOperatorDeviceModeTranslateStart
                                   success:^{
                NSLog(@"[GlassesSDKWrapper] Режим перевода запущен");
            } fail:^(NSInteger code) {
                NSLog(@"[GlassesSDKWrapper] Ошибка перевода: %ld", (long)code);
            }];
            break;

        case QCDeviceTouchActionLongPress:
            [self setMode:TARSRequestModeWebSearch];
            [self activateVoiceInput];
            break;

        case QCDeviceTouchActionForward:
            NSLog(@"[GlassesSDKWrapper] Forward — нет реализации повтора");
            break;

        case QCDeviceTouchActionBackward:
            [self stopCurrentResponse];
            break;

        case QCDeviceTouchActionWear:
            [[GatewayService shared] getStatusWithCompletion:^(BOOL ok, NSString *version) {
                NSLog(@"[GlassesSDKWrapper] Статус сервера: %@, версия: %@",
                      ok ? @"ok" : @"недоступен",
                      version ?: @"—");
            }];
            [[TARSHotwordDetector shared] startListening];
            break;

        case QCDeviceTouchActionRemove:
            [[TARSHotwordDetector shared] stopListening];
            [[TTSService shared] stopSpeaking];
            break;

        default:
            break;
    }
}

#pragma mark - STT: текст от очков

- (void)didReceiveAIChatTextMessage:(NSString *)message {
    NSLog(@"[GlassesSDKWrapper] STT текст: %@", message);
    if (message.length == 0) return;
    if (self.isBusy) {
        NSLog(@"[GlassesSDKWrapper] Уже занят — игнорируем дублирующий STT-текст");
        return;
    }

    [QCSDKCmdCreator setAISpeekModel:QGAISpeakModeThinkingStart
                            finished:^(BOOL __unused s, NSError * __unused _e){}];
    self.isBusy = YES;
    [[TARSHotwordDetector shared] startListeningForCancelWord];

    if ([self.delegate respondsToSelector:@selector(glassesSDKWrapperDidStartProcessing)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate glassesSDKWrapperDidStartProcessing];
        });
    }

    switch (self.currentMode) {
        case TARSRequestModeTranslate: {
            [[GatewayService shared] translateText:message
                                          fromLang:self.translateFromLang
                                            toLang:self.translateToLang
                                        completion:^(NSString *translation, NSError *error) {
                [self handleServerResponse:translation error:error];
            }];
            break;
        }

        case TARSRequestModeWebSearch: {
            [[GatewayService shared] sendChatText:message
                                             mode:@"web_search"
                                       completion:^(NSString *answer, NSError *error) {
                [self handleServerResponse:answer error:error];
            }];
            break;
        }

        default: {
            [[GatewayService shared] sendChatText:message
                                             mode:@"chat"
                                       completion:^(NSString *answer, NSError *error) {
                [self handleServerResponse:answer error:error];
            }];
            break;
        }
    }
}

#pragma mark - Vision

- (void)willReceiveAIChatImageData {
    [self.imageBuffer setLength:0];
    NSLog(@"[GlassesSDKWrapper] Начало приёма изображения");
}

- (void)didReceiveAIChatImageDataChunkAtIndex:(NSInteger)index
                                   totalCount:(NSInteger)totalCount
                                         data:(NSData *)data {
    [self.imageBuffer appendData:data];

    if (index == totalCount - 1) {
        NSLog(@"[GlassesSDKWrapper] Изображение собрано (%lu байт)", (unsigned long)self.imageBuffer.length);

        if (self.isWaitingForVisionQuestion) {
            NSLog(@"[GlassesSDKWrapper] Ждём голосового вопроса...");
            return;
        }

        [self _sendPendingVisionRequest];
    }
}

- (void)_savePhotoToDisk:(NSData *)jpeg {
    static NSDateFormatter *fmt;
    static dispatch_once_t fmtOnce;
    dispatch_once(&fmtOnce, ^{
        fmt = [[NSDateFormatter alloc] init];
        fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        fmt.dateFormat = @"yyyyMMdd_HHmmss";
    });

    NSString *filename = [[fmt stringFromDate:[NSDate date]] stringByAppendingString:@".jpg"];
    NSString *path = [self.photosDir stringByAppendingPathComponent:filename];

    dispatch_async(self.photoSaveQueue, ^{
        BOOL ok = [jpeg writeToFile:path atomically:YES];
        NSLog(@"[GlassesSDKWrapper] Фото %@: %@", ok ? @"сохранено" : @"НЕ сохранено", path);

        if (ok) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if ([self.delegate respondsToSelector:@selector(glassesSDKWrapperDidSavePhoto)]) {
                    [self.delegate glassesSDKWrapperDidSavePhoto];
                }
            });
        }
    });
}

- (void)_sendPendingVisionRequest {
    NSData *jpeg = [self.imageBuffer copy];
    [self.imageBuffer setLength:0];

    if (jpeg.length > 0) {
        [self _savePhotoToDisk:jpeg];
    }

    NSString *visionMode = self.pendingVisionMode ?: @"blind";
    NSString *question = self.pendingVisionQuestion.length > 0 ? self.pendingVisionQuestion : nil;
    self.pendingVisionQuestion = nil;

    if (!self.isBusy) self.isBusy = YES;
    [[TARSHotwordDetector shared] stopListening];
    [QCSDKCmdCreator setAISpeekModel:QGAISpeakModeThinkingStart
                            finished:^(BOOL __unused s, NSError * __unused _e){}];
    [[TTSService shared] playSubmittedBeep];

    if ([self.delegate respondsToSelector:@selector(glassesSDKWrapperDidStartProcessing)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate glassesSDKWrapperDidStartProcessing];
        });
    }

    NSLog(@"[GlassesSDKWrapper] /vision mode=%@ question=%@", visionMode, question ?: @"нет");

    [[GatewayService shared] sendVisionImage:jpeg
                                        mode:visionMode
                                    question:question
                                  completion:^(NSString *description, NSError *error) {
        [self handleServerResponse:description error:error];
    }];
}

- (void)didReceiveAIChatImageData:(NSData *)imageData {
    if (imageData.length > 0) {
        NSLog(@"[GlassesSDKWrapper] Изображение (цельное, %lu байт)", (unsigned long)imageData.length);
        [self.imageBuffer setLength:0];
        [self.imageBuffer appendData:imageData];
        [self _sendPendingVisionRequest];
    }
}

#pragma mark - Голос с очков

- (void)willReceiveAIChatVoiceData {
    NSLog(@"[GlassesSDKWrapper] willReceiveAIChatVoiceData — игнорируем (iPhone mic активен)");
}

- (void)didReceiveAIChatVoiceOpusData:(NSData *)opusData {}
- (void)didReceiveAIChatVoiceData:(NSData *)pcmData {}
- (void)didFinishReceivingAIChatVoiceData {}

#pragma mark - Прочие события

- (void)didUpdateBatteryLevel:(NSInteger)battery charging:(BOOL)charging {
    if ([self.delegate respondsToSelector:@selector(glassesSDKWrapperDidUpdateBatteryLevel:isCharging:)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate glassesSDKWrapperDidUpdateBatteryLevel:battery isCharging:charging];
        });
    }
}

- (void)didReceiveLowBatteryWarningWithLevel:(NSInteger)batteryLevel {
    if ([self.delegate respondsToSelector:@selector(glassesSDKWrapperDidReceiveLowBatteryWarning:)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate glassesSDKWrapperDidReceiveLowBatteryWarning:batteryLevel];
        });
    }
}

- (void)didStopAIChatReplyVoicePlayback {
    if (self.isBusy) {
        NSLog(@"[GlassesSDKWrapper] didStopAIChatReplyVoicePlayback: идёт TTS — игнорируем");
        return;
    }

    [[TTSService shared] stopSpeaking];
}

- (void)didReceiveDeviceUnbindEvent {
    NSError *error = [NSError errorWithDomain:@"GlassesSDKWrapper"
                                         code:1001
                                     userInfo:@{NSLocalizedDescriptionKey: @"Очки отвязаны от устройства"}];
    if ([self.delegate respondsToSelector:@selector(glassesSDKWrapperDidFailWithError:)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate glassesSDKWrapperDidFailWithError:error];
        });
    }
}

- (void)didReceiveDeviceMemoryWarning {
    NSLog(@"[GlassesSDKWrapper] Нехватка памяти на очках");
}

- (void)didReceiveDeviceTemperatureWarning:(NSInteger)temperature {
    NSLog(@"[GlassesSDKWrapper] Температура очков: %ld°", (long)temperature);
}

#pragma mark - Hotword delegate

- (void)hotwordDetected {
    NSLog(@"[GlassesSDKWrapper] Hotword 'ТАРС' обнаружен");

    [self _cancelPendingVoiceActivation];

    if (self.isBusy) {
        NSLog(@"[GlassesSDKWrapper] Hotword во время busy-состояния — игнорируем");
        return;
    }

    [self setMode:TARSRequestModeChat];
    [[TARSHotwordDetector shared] stopListening];

    __weak typeof(self) weakSelf = self;
    dispatch_block_t block = dispatch_block_create(0, ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.pendingVoiceActivation = nil;
        if (self.isBusy) return;
        [self activateVoiceInput];
    });

    self.pendingVoiceActivation = block;

    // 0.2с — достаточно чтобы хвост слова "ТАРС" затих, но не пропустить
    // команду если пользователь говорит "ТАРС, сделай фото..." одной фразой.
    // Было 0.9с — за это время пользователь успевал произнести всю команду,
    // и query-задача стартовала уже в тишину.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(),
                   block);
}

- (void)cancelWordDetected {
    NSLog(@"[GlassesSDKWrapper] Голосовая отмена: пользователь сказал 'хватит'");
    [self cancelCurrentOperation];
}

- (void)queryTranscribed:(NSString *)text {
    NSLog(@"[GlassesSDKWrapper] iPhone STT: '%@'", text);

    if (!self.isBusy) {
        NSLog(@"[GlassesSDKWrapper] queryTranscribed после отмены — игнорируем");
        return;
    }

    if (self.isWaitingForVisionQuestion) {
        self.isWaitingForVisionQuestion = NO;
        NSString *q = [[text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] copy];
        self.pendingVisionQuestion = q.length > 0 ? q : @"";
        NSLog(@"[GlassesSDKWrapper] Vision-вопрос получен: '%@'", self.pendingVisionQuestion);
        [[TARSHotwordDetector shared] stopListening];
        if (self.imageBuffer.length > 0) {
            [self _sendPendingVisionRequest];
        }
        return;
    }

    NSString *trimmed = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        NSLog(@"[GlassesSDKWrapper] Пустой STT — отмена");
        [self cancelCurrentOperation];
        return;
    }

    if ([self _isPhotoVoiceCommand:trimmed]) {
        NSString *photoQuestion = [self _extractPhotoCommandQuestion:trimmed];
        NSLog(@"[GlassesSDKWrapper] Голосовая фото-команда: '%@' (вопрос: %@)",
              trimmed, photoQuestion ?: @"нет");
        [self _triggerPhotoViaVoiceCommandWithQuestion:photoQuestion];
        return;
    }

    [[TARSHotwordDetector shared] stopListening];
    [[TTSService shared] playSubmittedBeep];

    switch (self.currentMode) {
        case TARSRequestModeTranslate: {
            [[GatewayService shared] translateText:trimmed
                                          fromLang:self.translateFromLang
                                            toLang:self.translateToLang
                                        completion:^(NSString *translation, NSError *error) {
                [self handleServerResponse:translation error:error];
            }];
            break;
        }

        case TARSRequestModeWebSearch: {
            [[GatewayService shared] sendChatText:trimmed
                                             mode:@"web_search"
                                       completion:^(NSString *answer, NSError *error) {
                [self handleServerResponse:answer error:error];
            }];
            break;
        }

        default: {
            [[GatewayService shared] sendChatText:trimmed
                                             mode:@"chat"
                                       completion:^(NSString *answer, NSError *error) {
                [self handleServerResponse:answer error:error];
            }];
            break;
        }
    }
}

#pragma mark - TTS delegate

- (void)ttsServiceDidFinishSpeaking {
    if (!self.isBusy) return;
    self.isBusy = NO;
    [[TARSHotwordDetector shared] restartListeningAfterSpeech];

    if ([self.delegate respondsToSelector:@selector(glassesSDKWrapperDidFinishProcessing)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate glassesSDKWrapperDidFinishProcessing];
        });
    }
}

- (void)ttsServiceDidStopSpeaking {
    if (!self.isBusy) return;
    self.isBusy = NO;
    [[TARSHotwordDetector shared] restartListeningAfterSpeech];

    if ([self.delegate respondsToSelector:@selector(glassesSDKWrapperDidFinishProcessing)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate glassesSDKWrapperDidFinishProcessing];
        });
    }
}

#pragma mark - Server response

- (void)handleServerResponse:(nullable NSString *)text error:(nullable NSError *)error {
    if (error && error.code == NSURLErrorCancelled) {
        NSLog(@"[GlassesSDKWrapper] Запрос отменён — игнорируем callback");
        return;
    }

    if (error || !text) {
        NSLog(@"[GlassesSDKWrapper] Ошибка от сервера: %@", error.localizedDescription);

        [QCSDKCmdCreator setAISpeekModel:QGAISpeakModeNoNet
                                finished:^(BOOL __unused s, NSError * __unused _e){}];

        NSString *errorPhrase;
        if (error.code == NSURLErrorTimedOut) {
            errorPhrase = @"Сервер не отвечает, попробуйте ещё раз.";
        } else if (error.code == NSURLErrorNotConnectedToInternet ||
                   error.code == NSURLErrorNetworkConnectionLost) {
            errorPhrase = @"Нет соединения с интернетом.";
        } else {
            errorPhrase = @"Произошла ошибка, попробуйте ещё раз.";
        }

        [[TTSService shared] speakText:errorPhrase];
        return;
    }

    NSLog(@"[GlassesSDKWrapper] Ответ: %@", [text substringToIndex:MIN(80, text.length)]);

    if (self.currentMode == TARSRequestModeTranslate) {
        [QCSDKCmdCreator setDeviceMode:QCOperatorDeviceModeTranslateStop
                               success:^{}
                                  fail:^(NSInteger __unused c){}];
    }

    [[TARSHotwordDetector shared] stopListening];
    [[TTSService shared] speakText:text];
}

#pragma mark - Voice photo helpers

+ (NSArray *)_photoKeywords {
    static NSArray *keywords;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        keywords = @[
            @"сделай фото", @"сделай снимок",
            @"сделать фото", @"сделать снимок",
            @"сфотографируй", @"сфоткай",
            @"сними",
        ];
    });
    return keywords;
}

- (BOOL)_isPhotoVoiceCommand:(NSString *)text {
    NSString *lower = [text lowercaseString];
    for (NSString *kw in [GlassesSDKWrapper _photoKeywords]) {
        if ([lower containsString:kw]) return YES;
    }
    return NO;
}

- (NSString * _Nullable)_extractPhotoCommandQuestion:(NSString *)text {
    NSString *lower = [text lowercaseString];
    NSRange found = (NSRange){NSNotFound, 0};

    for (NSString *kw in [GlassesSDKWrapper _photoKeywords]) {
        NSRange r = [lower rangeOfString:kw];
        if (r.location != NSNotFound) {
            found = r;
            break;
        }
    }

    if (found.location == NSNotFound) return nil;

    NSUInteger after = found.location + found.length;
    if (after >= lower.length) return nil;

    NSCharacterSet *trim = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSString *rest = [[lower substringFromIndex:after] stringByTrimmingCharactersInSet:trim];

    static NSArray *fillers;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fillers = @[
            @"и потом", @"а потом", @"и затем", @"а затем",
            @"потом", @"затем", @"и", @"а",
            @"скажи мне", @"расскажи мне", @"ответь мне",
            @"скажи", @"расскажи", @"опиши", @"ответь", @"определи",
        ];
    });

    BOOL changed = YES;
    while (changed) {
        changed = NO;
        for (NSString *f in fillers) {
            NSString *prefix = [f stringByAppendingString:@" "];
            if ([rest hasPrefix:prefix]) {
                rest = [[rest substringFromIndex:prefix.length] stringByTrimmingCharactersInSet:trim];
                changed = YES;
                break;
            }
        }
    }

    if (rest.length < 4) return nil;
    return rest;
}

- (void)_triggerPhotoViaVoiceCommandWithQuestion:(NSString * _Nullable)question {
    [[TARSHotwordDetector shared] stopListening];

    if (question.length > 0) {
        self.pendingVisionMode = @"general";
        self.pendingVisionQuestion = question;
    } else {
        self.pendingVisionMode = (self.visionMode == GlassesVisionModeGeneral) ? @"general" : @"blind";
        self.pendingVisionQuestion = @"";
    }

    self.isWaitingForVisionQuestion = NO;
    [self.imageBuffer setLength:0];

    [QCSDKCmdCreator setAISpeekModel:QGAISpeakModeThinkingStart
                            finished:^(BOOL __unused s, NSError * __unused _e){}];

    if ([self.delegate respondsToSelector:@selector(glassesSDKWrapperDidStartProcessing)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate glassesSDKWrapperDidStartProcessing];
        });
    }

    NSLog(@"[GlassesSDKWrapper] Голосовое фото: mode=%@ question=%@",
          self.pendingVisionMode, question ?: @"(нет)");

    [QCSDKCmdCreator takeAIImageWithSharpnessLevel:QGAIImageSharpnessLevel3
                                           success:^{
        NSLog(@"[GlassesSDKWrapper] Голосовое фото: камера запущена");
    } fail:^(NSInteger code) {
        NSLog(@"[GlassesSDKWrapper] Голосовое фото: ошибка камеры %ld", (long)code);
        [self cancelCurrentOperation];
    }];
}

- (void)_triggerPhotoViaVoiceCommand {
    [self _triggerPhotoViaVoiceCommandWithQuestion:nil];
}

- (void)_cancelPendingVoiceActivation {
    if (self.pendingVoiceActivation) {
        dispatch_block_cancel(self.pendingVoiceActivation);
        self.pendingVoiceActivation = nil;
    }
}

- (void)setMode:(TARSRequestMode)mode {
    if (_currentMode == mode) return;
    _currentMode = mode;
    NSLog(@"[GlassesSDKWrapper] Режим: %ld", (long)mode);

    if ([self.delegate respondsToSelector:@selector(glassesSDKWrapperDidChangeMode:)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate glassesSDKWrapperDidChangeMode:mode];
        });
    }
}

@end

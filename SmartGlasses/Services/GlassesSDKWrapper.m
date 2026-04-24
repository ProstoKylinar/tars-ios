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
#import <QCSDK/QCDFU_Utils.h>
#import <QCSDK/OdmBleConstants.h>
#import <Speech/Speech.h>
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>

/// Ключ языка перевода в NSUserDefaults
static NSString *const kTranslateLangKey = @"TARSTranslateTo";
/// Ключ режима vision в NSUserDefaults
static NSString *const kVisionModeKey = @"TARSVisionMode";

@interface GlassesSDKWrapper () <QCSDKManagerDelegate, TARSHotwordDetectorDelegate, TTSServiceDelegate>

/// Буфер для сборки JPEG-чанков с камеры
@property (nonatomic, strong) NSMutableData *imageBuffer;
/// Режим vision для текущей съёмки
@property (nonatomic, copy) NSString *pendingVisionMode;

/// YES — сейчас идёт запрос к серверу или воспроизведение ответа
@property (nonatomic, assign) BOOL isBusy;

/// Текущий режим (readwrite внутри)
@property (nonatomic, assign, readwrite) TARSRequestMode currentMode;

/// Отложенный блок активации голоса (700мс после хотворда) — можно отменить при teardown
@property (nonatomic, copy, nullable) dispatch_block_t pendingVoiceActivation;

@end

@implementation GlassesSDKWrapper

#pragma mark - Синглтон

+ (instancetype)shared {
    static GlassesSDKWrapper *_instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ _instance = [[GlassesSDKWrapper alloc] init]; });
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

        _visionMode = (GlassesVisionMode)[[NSUserDefaults standardUserDefaults] integerForKey:kVisionModeKey];

        // Делегат ставим сразу — не теряем события при любом порядке инициализации
        [QCSDKManager shareInstance].delegate = self;
        [TTSService shared].delegate = self;
        [TARSHotwordDetector shared].delegate = self;
    }
    return self;
}

#pragma mark - Сеттер visionMode

- (void)setVisionMode:(GlassesVisionMode)visionMode {
    _visionMode = visionMode;
    [[NSUserDefaults standardUserDefaults] setInteger:visionMode forKey:kVisionModeKey];
}

#pragma mark - Публичные методы

- (void)setupSDK {
    // addPeripheral:finished: внутри SDK сбрасывает делегата — переустанавливаем здесь,
    // уже после того как периферия зарегистрирована и SDK готов принимать команды.
    [QCSDKManager shareInstance].delegate = self;

    // Подписываемся на уведомление о готовности BLE-характеристик.
    // Все команды SDK должны выполняться ПОСЛЕ этого события, иначе провалятся.
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onBLERetrieveFinish:)
                                                 name:OdmNotifyRetrieveFinish
                                               object:nil];

    // Запрашиваем разрешения и запускаем hotword-детектор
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

    // Если характеристики уже готовы (уведомление успело прийти раньше) — инициализируем сразу
    if ([QCSDKCmdCreator isPeripheralFreeNow]) {
        [[NSNotificationCenter defaultCenter] removeObserver:self name:OdmNotifyRetrieveFinish object:nil];
        NSLog(@"[GlassesSDKWrapper] Периферия уже свободна — инициализируем без ожидания");
        [self initializeGlassesSequentially];
    }
}

/// Вызывается когда QCSDK завершил обнаружение BLE-характеристик — теперь можно слать команды
- (void)onBLERetrieveFinish:(NSNotification *)notification {
    [[NSNotificationCenter defaultCenter] removeObserver:self name:OdmNotifyRetrieveFinish object:nil];
    NSLog(@"[GlassesSDKWrapper] BLE-характеристики готовы — инициализируем очки");
    dispatch_async(dispatch_get_main_queue(), ^{
        [self initializeGlassesSequentially];
    });
}

/// Последовательно инициализирует очки: время → MAC → авторизация
- (void)initializeGlassesSequentially {
    // Подписываемся на сырые D2P-данные от очков для диагностики жестов
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onRawD2PData:)
                                                 name:OdmNotifyD2P
                                               object:nil];

    // Шаг 1: синхронизируем время
    [QCSDKCmdCreator setupDeviceDateTime:^(BOOL s, NSError *e) {
        NSLog(@"[GlassesSDKWrapper] Время: %@", s ? @"синхронизировано" : @"ошибка");

        // Шаг 2: получаем MAC → авторизация на сервере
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

/// Диагностика: логируем все сырые BLE-данные от очков (D2P)
- (void)onRawD2PData:(NSNotification *)notification {
    NSData *data = notification.userInfo[OdmNotifyD2PDataKey];
    NSLog(@"[GlassesSDKWrapper] D2P raw: %@", data);
}

- (void)teardownSDK {
    [self _cancelPendingVoiceActivation];
    [QCSDKManager shareInstance].delegate = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self name:OdmNotifyRetrieveFinish object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:OdmNotifyD2P object:nil];
    [[TARSHotwordDetector shared] stopListening];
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

    [[TARSHotwordDetector shared] startListeningForQuery];
}

- (void)stopCurrentResponse {
    [self cancelCurrentOperation];
}

/// Отменяет текущую операцию — работает и во время HTTP-запроса, и во время TTS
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

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (!self.isBusy) {
            [[TARSHotwordDetector shared] startListening];
        }
    });

    if ([self.delegate respondsToSelector:@selector(glassesSDKWrapperDidFinishProcessing)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate glassesSDKWrapperDidFinishProcessing];
        });
    }
}

#pragma mark - Обработка жестов (QCSDKManagerDelegate)

- (void)didReceiveDeviceTouchEvent:(QCDeviceTouchAction)event {
    NSLog(@"[GlassesSDKWrapper] Жест: %ld (isBusy: %@)", (long)event, self.isBusy ? @"да" : @"нет");

    // Если идёт запрос или воспроизведение — любой активирующий жест прерывает его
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
                return; // остальные жесты (Forward, Wear, Remove) игнорируем пока занят
        }
    }

    switch (event) {
        case QCDeviceTouchActionSingleTap:
            // Голосовой AI-чат
            [self setMode:TARSRequestModeChat];
            [self activateVoiceInput];
            break;

        case QCDeviceTouchActionDoubleTap:
            // Сфотографировать + vision (режим берётся из настроек)
            [self setMode:TARSRequestModeVision];
            self.pendingVisionMode = (self.visionMode == GlassesVisionModeGeneral) ? @"general" : @"blind";
            [self.imageBuffer setLength:0];
            [QCSDKCmdCreator takeAIImageWithSharpnessLevel:QGAIImageSharpnessLevel3
                                                   success:^{ NSLog(@"[GlassesSDKWrapper] Фото инициировано"); }
                                                      fail:^(NSInteger code) {
                NSLog(@"[GlassesSDKWrapper] Ошибка фото: %ld", (long)code);
            }];
            break;

        case QCDeviceTouchActionTripleTap:
            // Режим перевода
            [self setMode:TARSRequestModeTranslate];
            [QCSDKCmdCreator setDeviceMode:QCOperatorDeviceModeTranslateStart
                                   success:^{ NSLog(@"[GlassesSDKWrapper] Режим перевода запущен"); }
                                      fail:^(NSInteger code) { NSLog(@"[GlassesSDKWrapper] Ошибка перевода: %ld", (long)code); }];
            break;

        case QCDeviceTouchActionLongPress:
            // Голосовой поиск
            [self setMode:TARSRequestModeWebSearch];
            [self activateVoiceInput];
            break;

        case QCDeviceTouchActionForward:
            // Повторить последний ответ или пропустить
            NSLog(@"[GlassesSDKWrapper] Forward — нет реализации повтора");
            break;

        case QCDeviceTouchActionBackward:
            // Стоп
            [self stopCurrentResponse];
            break;

        case QCDeviceTouchActionWear:
            // Очки надеты — проверить сервер, запустить hotword
            [[GatewayService shared] getStatusWithCompletion:^(BOOL ok, NSString *version) {
                NSLog(@"[GlassesSDKWrapper] Статус сервера: %@, версия: %@", ok ? @"ok" : @"недоступен", version ?: @"—");
            }];
            [[TARSHotwordDetector shared] startListening];
            break;

        case QCDeviceTouchActionRemove:
            // Очки сняты — пауза
            [[TARSHotwordDetector shared] stopListening];
            [[TTSService shared] stopSpeaking];
            break;

        default:
            break;
    }
}

#pragma mark - STT: получен текст от очков

- (void)didReceiveAIChatTextMessage:(NSString *)message {
    NSLog(@"[GlassesSDKWrapper] STT текст: %@", message);
    if (message.length == 0) return;
    // Защита от повторного входа: SDK может вызвать этот метод напрямую, пока isBusy = YES
    if (self.isBusy) {
        NSLog(@"[GlassesSDKWrapper] Уже занят — игнорируем дублирующий STT-текст");
        return;
    }

    // Сигнал очкам: думаем
    [QCSDKCmdCreator setAISpeekModel:QGAISpeakModeThinkingStart finished:^(BOOL __unused s, NSError * __unused _e){}];
    self.isBusy = YES;
    // Переключаем hotword-детектор в cancel-режим: слушаем "хватит" вместо "ТАРС"
    [[TARSHotwordDetector shared] startListeningForCancelWord];

    if ([self.delegate respondsToSelector:@selector(glassesSDKWrapperDidStartProcessing)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate glassesSDKWrapperDidStartProcessing];
        });
    }

    switch (self.currentMode) {
        case TARSRequestModeTranslate: {
            [[GatewayService shared] translateText:message
                                          fromLang:@"auto"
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
        default: { // TARSRequestModeChat
            [[GatewayService shared] sendChatText:message
                                             mode:@"chat"
                                       completion:^(NSString *answer, NSError *error) {
                [self handleServerResponse:answer error:error];
            }];
            break;
        }
    }
}

#pragma mark - Vision: сборка JPEG из чанков

- (void)willReceiveAIChatImageData {
    [self.imageBuffer setLength:0];
    NSLog(@"[GlassesSDKWrapper] Начало приёма изображения");
}

- (void)didReceiveAIChatImageDataChunkAtIndex:(NSInteger)index
                                   totalCount:(NSInteger)totalCount
                                         data:(NSData *)data {
    [self.imageBuffer appendData:data];

    // Последний чанк — отправляем на сервер
    if (index == totalCount - 1) {
        NSLog(@"[GlassesSDKWrapper] Изображение собрано (%lu байт), отправляем", (unsigned long)self.imageBuffer.length);
        NSData *jpeg = [self.imageBuffer copy];
        [self.imageBuffer setLength:0];

        self.isBusy = YES;
        [[TARSHotwordDetector shared] startListeningForCancelWord];
        [QCSDKCmdCreator setAISpeekModel:QGAISpeakModeThinkingStart finished:^(BOOL __unused s, NSError * __unused _e){}];

        if ([self.delegate respondsToSelector:@selector(glassesSDKWrapperDidStartProcessing)]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self.delegate glassesSDKWrapperDidStartProcessing];
            });
        }

        NSString *visionMode = self.pendingVisionMode ?: @"blind";
        [[GatewayService shared] sendVisionImage:jpeg
                                            mode:visionMode
                                      completion:^(NSString *description, NSError *error) {
            [self handleServerResponse:description error:error];
        }];
    }
}

- (void)didReceiveAIChatImageData:(NSData *)imageData {
    // Fallback: если пришёл сразу весь файл (не чанками)
    if (imageData.length > 0) {
        NSLog(@"[GlassesSDKWrapper] Изображение (цельное, %lu байт)", (unsigned long)imageData.length);
        self.isBusy = YES;
        [[TARSHotwordDetector shared] startListeningForCancelWord];
        [QCSDKCmdCreator setAISpeekModel:QGAISpeakModeThinkingStart finished:^(BOOL __unused s, NSError * __unused _e){}];

        [[GatewayService shared] sendVisionImage:imageData
                                            mode:self.pendingVisionMode ?: @"blind"
                                      completion:^(NSString *description, NSError *error) {
            [self handleServerResponse:description error:error];
        }];
    }
}

#pragma mark - Голос с очков → STT

/// Очки начали передавать аудио с микрофона — игнорируем, STT идёт через iPhone mic
- (void)willReceiveAIChatVoiceData {
    NSLog(@"[GlassesSDKWrapper] willReceiveAIChatVoiceData — игнорируем (iPhone mic активен)");
    // Не устанавливаем isBusy и не запускаем таймеры — iPhone mic уже работает
}

- (void)didReceiveAIChatVoiceOpusData:(NSData *)opusData { /* iPhone mic используется — игнорируем */ }
- (void)didReceiveAIChatVoiceData:(NSData *)pcmData { /* игнорируем */ }
- (void)didFinishReceivingAIChatVoiceData { /* игнорируем */ }


#pragma mark - Прочие delegate события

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
    // Пользователь прервал воспроизведение на очках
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

#pragma mark - TARSHotwordDetectorDelegate

- (void)hotwordDetected {
    NSLog(@"[GlassesSDKWrapper] Hotword 'ТАРС' обнаружен");
    AudioServicesPlaySystemSound(1057);

    [self _cancelPendingVoiceActivation];

    if (self.isBusy) {
        NSLog(@"[GlassesSDKWrapper] Hotword во время busy-состояния — игнорируем");
        return;
    }

    [self setMode:TARSRequestModeChat];
    AudioServicesPlaySystemSound(1057);

    __weak typeof(self) weakSelf = self;
    dispatch_block_t block = dispatch_block_create(0, ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;

        self.pendingVoiceActivation = nil;

        if (self.isBusy) {
            NSLog(@"[GlassesSDKWrapper] Отложенная активация отменена: уже busy");
            return;
        }

        [self activateVoiceInput];
    });

    self.pendingVoiceActivation = block;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)),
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

    NSString *trimmed = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        NSLog(@"[GlassesSDKWrapper] Пустой STT — отмена");
        [self cancelCurrentOperation];
        return;
    }
    
    [[TARSHotwordDetector shared] startListeningForCancelWord];

    switch (self.currentMode) {
        case TARSRequestModeTranslate: {
            [[GatewayService shared] translateText:trimmed
                                          fromLang:@"auto"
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

#pragma mark - TTSServiceDelegate

- (void)ttsServiceDidFinishSpeaking {
    if (!self.isBusy) return; // уже сброшено через cancelCurrentOperation
    self.isBusy = NO;
    // Возобновляем hotword после окончания ответа
    [[TARSHotwordDetector shared] startListening];

    if ([self.delegate respondsToSelector:@selector(glassesSDKWrapperDidFinishProcessing)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate glassesSDKWrapperDidFinishProcessing];
        });
    }
}

- (void)ttsServiceDidStopSpeaking {
    if (!self.isBusy) return; // уже сброшено через cancelCurrentOperation
    self.isBusy = NO;
    [[TARSHotwordDetector shared] startListening];

    if ([self.delegate respondsToSelector:@selector(glassesSDKWrapperDidFinishProcessing)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate glassesSDKWrapperDidFinishProcessing];
        });
    }
}

#pragma mark - Приватные методы

/// Обрабатывает ответ сервера — запускает TTS или сообщает об ошибке
- (void)handleServerResponse:(nullable NSString *)text error:(nullable NSError *)error {
    // Запрос был отменён пользователем — состояние уже сброшено в cancelCurrentOperation
    if (error && error.code == NSURLErrorCancelled) {
        NSLog(@"[GlassesSDKWrapper] Запрос отменён — игнорируем callback");
        return;
    }

    if (error || !text) {
        NSLog(@"[GlassesSDKWrapper] Ошибка от сервера: %@", error.localizedDescription);
        // Сигнал очкам: нет сети / ошибка
        [QCSDKCmdCreator setAISpeekModel:QGAISpeakModeNoNet finished:^(BOOL __unused s, NSError * __unused _e){}];
        self.isBusy = NO;
        [[TARSHotwordDetector shared] startListening];

        if ([self.delegate respondsToSelector:@selector(glassesSDKWrapperDidFinishProcessing)]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self.delegate glassesSDKWrapperDidFinishProcessing];
            });
        }
        return;
    }

    NSLog(@"[GlassesSDKWrapper] Ответ: %@", [text substringToIndex:MIN(80, text.length)]);

    // Для режима перевода завершаем режим на очках до начала TTS
    if (self.currentMode == TARSRequestModeTranslate) {
        [QCSDKCmdCreator setDeviceMode:QCOperatorDeviceModeTranslateStop
                               success:^{}
                                  fail:^(NSInteger __unused c){}];
    }

    // TTSService берёт управление; он вызовет ttsServiceDidFinishSpeaking когда закончит.
    // glassesSDKWrapperDidFinishProcessing намеренно НЕ вызываем здесь — только после TTS.
    [[TTSService shared] speakText:text];
}


- (void)_cancelPendingVoiceActivation {
    if (self.pendingVoiceActivation) {
        dispatch_block_cancel(self.pendingVoiceActivation);
        self.pendingVoiceActivation = nil;
    }
}

/// Устанавливает режим и уведомляет делегата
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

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
#import <UIKit/UIKit.h>

/// Ключи языков перевода в NSUserDefaults
static NSString *const kTranslateLangKey     = @"TARSTranslateTo";
static NSString *const kTranslateFromLangKey = @"TARSTranslateFrom";
/// Ключ режима vision в NSUserDefaults
static NSString *const kVisionModeKey = @"TARSVisionMode";

@interface GlassesSDKWrapper () <QCSDKManagerDelegate, TARSHotwordDetectorDelegate, TTSServiceDelegate>

/// Буфер для сборки JPEG-чанков с камеры
@property (nonatomic, strong) NSMutableData *imageBuffer;
/// Режим vision для текущей съёмки
@property (nonatomic, copy) NSString *pendingVisionMode;
/// Голосовой вопрос к фото. nil=запись идёт/не запускалась, @""=нет вопроса, строка=вопрос
@property (nonatomic, copy, nullable) NSString *pendingVisionQuestion;
/// YES пока ждём голосовой вопрос перед отправкой фото на /vision
@property (nonatomic, assign) BOOL isWaitingForVisionQuestion;

/// YES — сейчас идёт запрос к серверу или воспроизведение ответа
@property (nonatomic, assign) BOOL isBusy;

/// Текущий режим (readwrite внутри)
@property (nonatomic, assign, readwrite) TARSRequestMode currentMode;

/// Отложенный блок активации голоса (700мс после хотворда) — можно отменить при teardown
@property (nonatomic, copy, nullable) dispatch_block_t pendingVoiceActivation;

/// Последовательная очередь для записи фото на диск (чтобы не блокировать BLE-поток)
@property (nonatomic, strong) dispatch_queue_t photoSaveQueue;

/// Кэшированный путь к папке Documents/TARSPhotos (неизменен в течение сессии)
@property (nonatomic, copy) NSString *photosDir;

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

        NSString *savedFromLang = [[NSUserDefaults standardUserDefaults] stringForKey:kTranslateFromLangKey];
        _translateFromLang = savedFromLang.length > 0 ? savedFromLang : @"auto";

        _visionMode = (GlassesVisionMode)[[NSUserDefaults standardUserDefaults] integerForKey:kVisionModeKey];

        // Очередь для записи фото: последовательная, чтобы записи не конкурировали
        _photoSaveQueue = dispatch_queue_create("tars.photo.save", DISPATCH_QUEUE_SERIAL);

        // Создаём папку TARSPhotos один раз при запуске; кэшируем путь
        NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        _photosDir = [docs stringByAppendingPathComponent:@"TARSPhotos"];
        [[NSFileManager defaultManager] createDirectoryAtPath:_photosDir
                                    withIntermediateDirectories:YES
                                                     attributes:nil
                                                         error:nil];

        // Делегат ставим сразу — не теряем события при любом порядке инициализации
        [QCSDKManager shareInstance].delegate = self;
        [TTSService shared].delegate = self;
        [TARSHotwordDetector shared].delegate = self;

        // Foreground recovery: если по какой-то причине hotword остановился
        // (interruption от звонка, пинг от Siri и т.п.) — при возврате app в Active
        // безопасно перезапускаем. В background hotword НЕ останавливаем —
        // AVAudioSession остаётся активной из-за фикса в TARSHotwordDetector.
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
    // Идемпотентно: если уже слушает, ничего не сломается
    [[TARSHotwordDetector shared] startListening];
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
    // Полная деактивация: останавливает hotword И освобождает AVAudioSession.
    // Только здесь, не в обычном stopListening — иначе background-recording ломается.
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

/// Бип "можно говорить" + старт записи запроса. Вызывается из всех точек где
/// открывается голосовой ввод (hotword, SingleTap, LongPress, чипы, Vision general).
/// Бип ОБЯЗАТЕЛЕН — без него юзер не знает когда mic реально начал писать
/// (между нажатием/хотвордом и стартом recognizer есть ~100-300мс задержка).
- (void)_beepReadyAndStartQuery {
    [[TTSService shared] playReadyBeep];
    [[TARSHotwordDetector shared] startListeningForQuery];
}

- (void)stopCurrentResponse {
    [self cancelCurrentOperation];
}

- (BOOL)triggerAction:(TARSRequestMode)mode {
    // Очки должны быть подключены и SDK активен
    if ([QCSDKManager shareInstance].delegate != self) {
        NSLog(@"[GlassesSDKWrapper] triggerAction: SDK неактивен");
        return NO;
    }
    if (self.isBusy) {
        // Если занято — прерываем и перезапускаем с новым режимом
        [self cancelCurrentOperation];
    }

    [self setMode:mode];

    if (mode == TARSRequestModeVision) {
        // Камера: запускаем фото так же как DoubleTap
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
        }

        [QCSDKCmdCreator setAISpeekModel:QGAISpeakModeThinkingStart
                                finished:^(BOOL __unused s, NSError * __unused _e){}];
        self.isBusy = YES;

        if ([self.delegate respondsToSelector:@selector(glassesSDKWrapperDidStartProcessing)]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self.delegate glassesSDKWrapperDidStartProcessing];
            });
        }

        [QCSDKCmdCreator takeAIImageWithSharpnessLevel:QGAIImageSharpnessLevel3
                                               success:^{ NSLog(@"[GlassesSDKWrapper] Кнопка Камера: фото запущено"); }
                                                  fail:^(NSInteger code) {
            NSLog(@"[GlassesSDKWrapper] Кнопка Камера: ошибка фото %ld", (long)code);
            [self cancelCurrentOperation];
        }];
    } else {
        // Chat / WebSearch / Translate — активируем голосовой ввод
        if (mode == TARSRequestModeTranslate) {
            [QCSDKCmdCreator setDeviceMode:QCOperatorDeviceModeTranslateStart
                                   success:^{}
                                      fail:^(NSInteger __unused c){}];
        }
        [self activateVoiceInput];
    }

    return YES;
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
            // Фото + Vision. В general-режиме: одновременно записываем голосовой вопрос.
            [self setMode:TARSRequestModeVision];
            self.pendingVisionMode = (self.visionMode == GlassesVisionModeGeneral) ? @"general" : @"blind";
            self.pendingVisionQuestion = nil;
            [self.imageBuffer setLength:0];

            if (self.visionMode == GlassesVisionModeGeneral) {
                // Параллельно с фото: записываем голосовой вопрос
                self.isWaitingForVisionQuestion = YES;
                self.isBusy = YES;
                [self _beepReadyAndStartQuery];
            } else {
                self.isWaitingForVisionQuestion = NO;
                self.pendingVisionQuestion = @""; // blind mode: вопроса нет
            }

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

    // Последний чанк — отправляем на сервер (или ждём голосовой вопрос)
    if (index == totalCount - 1) {
        NSLog(@"[GlassesSDKWrapper] Изображение собрано (%lu байт)", (unsigned long)self.imageBuffer.length);

        if (self.isWaitingForVisionQuestion) {
            // Голос ещё записывается — ждём. queryTranscribed вызовет _sendPendingVisionRequest.
            NSLog(@"[GlassesSDKWrapper] Ждём голосового вопроса...");
            return;
        }

        [self _sendPendingVisionRequest];
    }
}

/// Сохраняет JPEG асинхронно в Documents/TARSPhotos/ и уведомляет делегата
- (void)_savePhotoToDisk:(NSData *)jpeg {
    // Статический форматтер: NSDateFormatter дорог при инициализации (~1мс)
    static NSDateFormatter *fmt;
    static dispatch_once_t fmtOnce;
    dispatch_once(&fmtOnce, ^{
        fmt = [[NSDateFormatter alloc] init];
        fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]; // стабильный формат в любой локали
        fmt.dateFormat = @"yyyyMMdd_HHmmss";
    });

    // Имя файла берём сразу (дата — текущий момент вызова, до dispatch)
    NSString *filename = [[fmt stringFromDate:[NSDate date]] stringByAppendingString:@".jpg"];
    NSString *path = [self.photosDir stringByAppendingPathComponent:filename];

    // Запись идёт в фоне: JPEG может быть 1–3 МБ, не блокируем BLE/main-поток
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

/// Отправляет собранное фото (+ опциональный вопрос) на /vision
- (void)_sendPendingVisionRequest {
    NSData *jpeg = [self.imageBuffer copy];
    [self.imageBuffer setLength:0];

    // Сохраняем каждое фото с очков на диск
    if (jpeg.length > 0) {
        [self _savePhotoToDisk:jpeg];
    }

    NSString *visionMode = self.pendingVisionMode ?: @"blind";
    NSString *question = self.pendingVisionQuestion.length > 0 ? self.pendingVisionQuestion : nil;
    self.pendingVisionQuestion = nil;

    if (!self.isBusy) self.isBusy = YES;
    [[TARSHotwordDetector shared] stopListening];
    [QCSDKCmdCreator setAISpeekModel:QGAISpeakModeThinkingStart finished:^(BOOL __unused s, NSError * __unused _e){}];
    [[TTSService shared] playSubmittedBeep];  // "фото и/или вопрос отправлены"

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
    // Fallback: если пришёл сразу весь файл (не чанками)
    if (imageData.length > 0) {
        NSLog(@"[GlassesSDKWrapper] Изображение (цельное, %lu байт)", (unsigned long)imageData.length);
        [self.imageBuffer setLength:0];
        [self.imageBuffer appendData:imageData];
        [self _sendPendingVisionRequest];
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
    // Очки присылают этот колбэк ожидая BLE-аудио (JLAudioUnitPlayer), которое мы не шлём.
    // TTS идёт через AVSpeechSynthesizer → Bluetooth A2DP — очки играют как обычное BT-аудио.
    // Пока isBusy=YES (воспроизводим ответ) — игнорируем. Иначе — пользователь прервал жестом.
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

#pragma mark - TARSHotwordDetectorDelegate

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
        [self activateVoiceInput]; // перезапустит AVAudioEngine для записи запроса
    });

    self.pendingVoiceActivation = block;

    // 0.9с: ~0.06с бип + ~0.84с пауза чтобы «ТАРС» затих до старта записи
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

    // Vision general mode: сохраняем голосовой вопрос и ждём пока фото соберётся
    if (self.isWaitingForVisionQuestion) {
        self.isWaitingForVisionQuestion = NO;
        NSString *q = [[text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] copy];
        self.pendingVisionQuestion = q.length > 0 ? q : @"";
        NSLog(@"[GlassesSDKWrapper] Vision-вопрос получен: '%@'", self.pendingVisionQuestion);
        [[TARSHotwordDetector shared] stopListening];
        if (self.imageBuffer.length > 0) {
            // Фото уже собрано — отправляем сразу
            [self _sendPendingVisionRequest];
        }
        // Иначе ждём последнего чанка в didReceiveAIChatImageDataChunkAtIndex:
        return;
    }

    NSString *trimmed = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        NSLog(@"[GlassesSDKWrapper] Пустой STT — отмена");
        [self cancelCurrentOperation];
        return;
    }

    // Голосовая команда «сделай фото [и скажи ...]» — извлекаем опциональный вопрос
    // и запускаем камеру. Если есть вопрос — будет general-режим с этим вопросом.
    if ([self _isPhotoVoiceCommand:trimmed]) {
        NSString *photoQuestion = [self _extractPhotoCommandQuestion:trimmed];
        NSLog(@"[GlassesSDKWrapper] Голосовая фото-команда: '%@' (вопрос: %@)",
              trimmed, photoQuestion ?: @"нет");
        [self _triggerPhotoViaVoiceCommandWithQuestion:photoQuestion];
        return;
    }

    [[TARSHotwordDetector shared] stopListening];
    [[TTSService shared] playSubmittedBeep];  // "записал, отправляю"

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

#pragma mark - TTSServiceDelegate

- (void)ttsServiceDidFinishSpeaking {
    if (!self.isBusy) return; // уже сброшено через cancelCurrentOperation
    self.isBusy = NO;
    // QGAISpeakModeStop не нужен — мы и не входили в режим Start.
    // AVAudioSession остаётся активной с прошлого startListening, поэтому
    // повторный startListening безопасен и в background.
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
    // TTS прерван (жест назад) — очкам уже послан Stop через cancelCurrentOperation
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
        // NoNet — визуальная анимация на очках. Дальше TTSService вызовет ThinkingStop
        // чтобы выйти из этого режима без звука перед нашим TTS через A2DP.
        [QCSDKCmdCreator setAISpeekModel:QGAISpeakModeNoNet finished:^(BOOL __unused s, NSError * __unused _e){}];

        // Голосовой фидбэк: без этого пользователь не понимает что произошло
        NSString *errorPhrase;
        if (error.code == NSURLErrorTimedOut) {
            errorPhrase = @"Сервер не отвечает, попробуйте ещё раз.";
        } else if (error.code == NSURLErrorNotConnectedToInternet ||
                   error.code == NSURLErrorNetworkConnectionLost) {
            errorPhrase = @"Нет соединения с интернетом.";
        } else {
            errorPhrase = @"Произошла ошибка, попробуйте ещё раз.";
        }
        // isBusy остаётся YES — ttsServiceDidFinishSpeaking/DidStopSpeaking сбросит его
        // и перезапустит hotword после того как фраза озвучится.
        [[TTSService shared] speakText:errorPhrase];
        return;
    }

    NSLog(@"[GlassesSDKWrapper] Ответ: %@", [text substringToIndex:MIN(80, text.length)]);

    // Для режима перевода завершаем режим на очках до начала TTS
    if (self.currentMode == TARSRequestModeTranslate) {
        [QCSDKCmdCreator setDeviceMode:QCOperatorDeviceModeTranslateStop
                               success:^{}
                                  fail:^(NSInteger __unused c){}];
    }

    // Mic должен быть выключен до TTS: конкуренция за AVAudioSession прерывает воспроизведение.
    // stopListening идемпотентен — безопасно вызывать если mic уже выключен.
    [[TARSHotwordDetector shared] stopListening];

    // TTSService сам вызовет QGAISpeakModeThinkingStop перед speakUtterance,
    // чтобы остановить таймер "думаю" на очках без звука.
    // glassesSDKWrapperDidFinishProcessing вызывается только после завершения TTS.
    [[TTSService shared] speakText:text];
}


/// Возвращает массив фото-ключей (упорядочен от длинных к коротким — длинные ищем первыми
/// чтобы "сделай фото" выигрывало у одиночного "сними").
+ (NSArray<NSString *> *)_photoKeywords {
    static NSArray<NSString *> *keywords;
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

/// YES если текст начинается с команды сделать фото
- (BOOL)_isPhotoVoiceCommand:(NSString *)text {
    NSString *lower = [text lowercaseString];
    for (NSString *kw in [GlassesSDKWrapper _photoKeywords]) {
        if ([lower containsString:kw]) return YES;
    }
    return NO;
}

/// Извлекает голосовой вопрос ПОСЛЕ фото-команды.
/// "сделай фото и скажи как пройти к метро" → "как пройти к метро"
/// "сделай фото"                              → nil
/// Возвращает nil если после команды нет осмысленного вопроса.
- (NSString * _Nullable)_extractPhotoCommandQuestion:(NSString *)text {
    NSString *lower = [text lowercaseString];
    NSRange found = (NSRange){NSNotFound, 0};

    for (NSString *kw in [GlassesSDKWrapper _photoKeywords]) {
        NSRange r = [lower rangeOfString:kw];
        if (r.location != NSNotFound) { found = r; break; }
    }
    if (found.location == NSNotFound) return nil;

    NSUInteger after = found.location + found.length;
    if (after >= lower.length) return nil;

    NSCharacterSet *trim = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSString *rest = [[lower substringFromIndex:after] stringByTrimmingCharactersInSet:trim];

    // Срезаем переходные слова и вспомогательные глаголы — оставляем суть вопроса.
    static NSArray<NSString *> *fillers;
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

    if (rest.length < 4) return nil;  // слишком коротко чтобы быть реальным вопросом
    return rest;
}

/// Обрабатывает голосовую фото-команду.
/// Если в команде есть осмысленный вопрос ("...и скажи как пройти к метро") —
/// переключаемся в general-режим с этим вопросом.
/// Иначе — blind (или general если у юзера такая настройка) без вопроса.
- (void)_triggerPhotoViaVoiceCommandWithQuestion:(NSString * _Nullable)question {
    [[TARSHotwordDetector shared] stopListening];

    if (question.length > 0) {
        // Юзер задал конкретный вопрос — отвечаем именно на него (general + question)
        self.pendingVisionMode = @"general";
        self.pendingVisionQuestion = question;
    } else {
        // Без вопроса — уважаем настройку юзера (blind для слабовидящих, general для остальных)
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
                                           success:^{ NSLog(@"[GlassesSDKWrapper] Голосовое фото: камера запущена"); }
                                              fail:^(NSInteger code) {
        NSLog(@"[GlassesSDKWrapper] Голосовое фото: ошибка камеры %ld", (long)code);
        [self cancelCurrentOperation];
    }];
}

/// Обратная совместимость — без вопроса
- (void)_triggerPhotoViaVoiceCommand {
    [self _triggerPhotoViaVoiceCommandWithQuestion:nil];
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

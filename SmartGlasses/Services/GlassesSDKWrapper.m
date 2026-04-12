//
//  GlassesSDKWrapper.m
//  SmartGlasses
//
//  Реализация обёртки над QCSDK очков.
//  Подписывается на QCSDKManagerDelegate и транслирует события через свой делегат.
//

#import "GlassesSDKWrapper.h"
#import <QCSDK/QCSDKManager.h>

@interface GlassesSDKWrapper () <QCSDKManagerDelegate>

/// Внутренняя очередь для безопасной обработки аудио
@property (nonatomic, strong) dispatch_queue_t audioProcessingQueue;

/// Буфер для накопления PCM-данных голоса
@property (nonatomic, strong) NSMutableData *audioBuffer;

/// YES — идёт приём голосовых данных от очков
@property (nonatomic, assign) BOOL isReceivingAudio;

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
        _audioProcessingQueue = dispatch_queue_create("com.smartglasses.audio.processing", DISPATCH_QUEUE_SERIAL);
        _audioBuffer = [NSMutableData data];
        _isReceivingAudio = NO;
        _isActive = NO;
        _visionMode = GlassesVisionModeBlind;
    }
    return self;
}

#pragma mark - Публичные методы

- (void)setupSDK {
    // Подписываемся на события SDK очков
    [QCSDKManager shareInstance].delegate = self;
    self.isActive = YES;
    NSLog(@"[GlassesSDKWrapper] SDK настроен и активен");
}

- (void)teardownSDK {
    // Снимаем делегат при отключении очков
    if ([QCSDKManager shareInstance].delegate == self) {
        [QCSDKManager shareInstance].delegate = nil;
    }
    self.isActive = NO;
    [self.audioBuffer setLength:0];
    self.isReceivingAudio = NO;
    NSLog(@"[GlassesSDKWrapper] SDK деактивирован");
}

- (void)stopAIChat {
    [[QCSDKManager shareInstance] stopAIChat];
    NSLog(@"[GlassesSDKWrapper] AI-чат остановлен");
}

- (void)convertOpusAudioToPCM:(NSData *)opusData
                   completion:(void (^)(NSData * _Nullable pcmData, NSError * _Nullable error))completion {
    // Конвертация Opus → PCM через временный файл с использованием QCSDKHelper
    dispatch_async(self.audioProcessingQueue, ^{
        if (!opusData || opusData.length == 0) {
            NSError *error = [NSError errorWithDomain:@"GlassesSDKWrapper"
                                                 code:-1
                                             userInfo:@{NSLocalizedDescriptionKey: @"Пустые аудиоданные для конвертации"}];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, error);
            });
            return;
        }

        // Создаём временные пути для файлов
        NSString *tempDir = NSTemporaryDirectory();
        NSString *inputPath = [tempDir stringByAppendingPathComponent:@"glasses_audio.opus"];
        NSString *outputPath = [tempDir stringByAppendingPathComponent:@"glasses_audio.pcm"];

        // Сохраняем Opus-данные во временный файл
        BOOL saved = [opusData writeToFile:inputPath atomically:YES];
        if (!saved) {
            NSError *error = [NSError errorWithDomain:@"GlassesSDKWrapper"
                                                 code:-2
                                             userInfo:@{NSLocalizedDescriptionKey: @"Не удалось сохранить Opus-файл"}];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, error);
            });
            return;
        }

        NSLog(@"[GlassesSDKWrapper] Начало конвертации Opus → PCM (%lu байт)", (unsigned long)opusData.length);

        // Используем QCSDKHelper для конвертации через JLOpusDecoder
        // QCSDKHelper является синглтоном из демо-проекта
        // В рамках SmartGlasses-таргета конвертацию можно реализовать напрямую
        // через JLOpusDecoder из фреймворка JLAudioUnitKit

        // Заглушка: в продакшн-версии использовать JLOpusDecoder напрямую
        NSData *pcmData = [NSData dataWithContentsOfFile:outputPath];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (pcmData) {
                if (completion) completion(pcmData, nil);
            } else {
                NSError *error = [NSError errorWithDomain:@"GlassesSDKWrapper"
                                                     code:-3
                                                 userInfo:@{NSLocalizedDescriptionKey: @"PCM-файл не найден после конвертации"}];
                if (completion) completion(nil, error);
            }
        });
    });
}

#pragma mark - QCSDKManagerDelegate

/// Обновление уровня заряда батареи
- (void)didUpdateBatteryLevel:(NSInteger)battery charging:(BOOL)charging {
    NSLog(@"[GlassesSDKWrapper] Батарея: %ld%%, зарядка: %@", (long)battery, charging ? @"да" : @"нет");

    if (self.delegate && [self.delegate respondsToSelector:@selector(glassesSDKWrapperDidUpdateBatteryLevel:isCharging:)]) {
        [self.delegate glassesSDKWrapperDidUpdateBatteryLevel:battery isCharging:charging];
    }
}

/// Предупреждение о низком заряде
- (void)didReceiveLowBatteryWarningWithLevel:(NSInteger)batteryLevel {
    NSLog(@"[GlassesSDKWrapper] Низкий заряд батареи: %ld%%", (long)batteryLevel);

    if (self.delegate && [self.delegate respondsToSelector:@selector(glassesSDKWrapperDidReceiveLowBatteryWarning:)]) {
        [self.delegate glassesSDKWrapperDidReceiveLowBatteryWarning:batteryLevel];
    }
}

/// Touch-жест на очках
- (void)didReceiveDeviceTouchEvent:(QCDeviceTouchAction)event {
    NSLog(@"[GlassesSDKWrapper] Touch-событие от очков: %ld", (long)event);

    // Создаём модель команды из SDK-события
    GlassesCommand *command = [GlassesCommand commandFromSDKTouchAction:(NSInteger)event];

    if (self.delegate && [self.delegate respondsToSelector:@selector(glassesSDKWrapperDidReceiveGesture:)]) {
        [self.delegate glassesSDKWrapperDidReceiveGesture:command];
    }
}

/// Начало приёма голосовых данных
- (void)willReceiveAIChatVoiceData {
    NSLog(@"[GlassesSDKWrapper] Начало приёма голосовых данных от очков");
    self.isReceivingAudio = YES;
    [self.audioBuffer setLength:0];
}

/// Приём PCM-данных голоса по частям
- (void)didReceiveAIChatVoiceData:(NSData *)pcmData {
    [self.audioBuffer appendData:pcmData];
}

/// Завершение приёма голосовых данных
- (void)didFinishReceivingAIChatVoiceData {
    NSLog(@"[GlassesSDKWrapper] Голосовые данные получены (%lu байт)", (unsigned long)self.audioBuffer.length);
    self.isReceivingAudio = NO;

    NSData *fullAudio = [self.audioBuffer copy];
    [self.audioBuffer setLength:0];

    if (self.delegate && [self.delegate respondsToSelector:@selector(glassesSDKWrapperDidReceiveAudioData:)]) {
        [self.delegate glassesSDKWrapperDidReceiveAudioData:fullAudio];
    }
}

/// Получение Opus-данных голоса (необработанные)
- (void)didReceiveAIChatVoiceOpusData:(NSData *)opusData {
    // Opus-данные: можно преобразовать в PCM или отправить напрямую на бэкенд
    NSLog(@"[GlassesSDKWrapper] Получены Opus-данные (%lu байт)", (unsigned long)opusData.length);
}

/// AI-чат: получен текстовый ответ
- (void)didReceiveAIChatTextMessage:(NSString *)message {
    NSLog(@"[GlassesSDKWrapper] AI-текст от очков: %@", message);

    if (self.delegate && [self.delegate respondsToSelector:@selector(glassesSDKWrapperDidReceiveAITextMessage:)]) {
        [self.delegate glassesSDKWrapperDidReceiveAITextMessage:message];
    }
}

/// Предупреждение о перегреве
- (void)didReceiveDeviceTemperatureWarning:(NSInteger)temperature {
    NSLog(@"[GlassesSDKWrapper] Предупреждение о температуре: %ld°", (long)temperature);
}

/// Предупреждение о нехватке памяти на устройстве
- (void)didReceiveDeviceMemoryWarning {
    NSLog(@"[GlassesSDKWrapper] Предупреждение о нехватке памяти на очках");
}

/// Устройство отвязано
- (void)didReceiveDeviceUnbindEvent {
    NSLog(@"[GlassesSDKWrapper] Очки отвязаны от аккаунта");

    NSError *error = [NSError errorWithDomain:@"GlassesSDKWrapper"
                                         code:1001
                                     userInfo:@{NSLocalizedDescriptionKey: @"Очки были отвязаны от устройства"}];
    if (self.delegate && [self.delegate respondsToSelector:@selector(glassesSDKWrapperDidFailWithError:)]) {
        [self.delegate glassesSDKWrapperDidFailWithError:error];
    }
}

@end

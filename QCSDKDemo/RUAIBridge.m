//
//  RUAIBridge.m
//  QCSDKDemo
//
//  Реализация моста между QCSDK и RU_META_SERVICE.
//
//  Поток данных:
//
//  [Голосовой чат]
//    очки → didReceiveAIChatVoiceOpusData (opus-чанки)
//         → QCAIChatOpusDecoder → didReceiveAIChatVoiceData (PCM)
//         → накапливаем PCM → конвертируем в WAV
//         → Speech Recognition (Apple SFSpeechRecognizer) → текст
//         → POST /chat → текстовый ответ
//         → Apple AVSpeechSynthesizer (TTS) → воспроизведение
//
//  [AI-фото (vision)]
//    очки → didReceiveAIChatImageData (JPEG/PNG bytes)
//         → POST /vision (mode=blind или general)
//         → текстовый ответ
//         → Apple AVSpeechSynthesizer (TTS) → воспроизведение
//
//  [Текстовый запрос от очков]
//    очки → didReceiveAIChatTextMessage (готовый текст)
//         → POST /chat → текстовый ответ
//         → Apple AVSpeechSynthesizer (TTS) → воспроизведение
//

#import "RUAIBridge.h"
#import "QCAIChatOpusDecoder.h"
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>
#import <QCSDK/QCSDKManager.h>

// MARK: - Константы

/// Частота дискретизации PCM от очков (16 кГц, 16-бит, моно)
static const int    kRUPCMSampleRate    = 16000;
static const int    kRUPCMBitsPerSample = 16;
static const int    kRUPCMChannels      = 1;

// MARK: - RUAIBridge

@interface RUAIBridge () <AVSpeechSynthesizerDelegate>

/// Накопленные PCM-данные голоса пользователя
@property (nonatomic, strong) NSMutableData *pcmBuffer;

/// Таймер тишины: если 1.5 сек нет новых PCM-данных — считаем фразу завершённой
@property (nonatomic, strong) NSTimer *silenceTimer;

/// Синтезатор речи для воспроизведения ответа
@property (nonatomic, strong) AVSpeechSynthesizer *speechSynthesizer;

/// Идёт ли сейчас обработка запроса
@property (nonatomic, assign, readwrite) BOOL isProcessing;

/// Слабая ссылка на QCSDKManager (не владеем им)
@property (nonatomic, weak) QCSDKManager *sdkManager;

/// Флаг: получаем ли сейчас голосовые данные
@property (nonatomic, assign) BOOL isReceivingVoice;

/// Флаг: получаем ли сейчас данные изображения
@property (nonatomic, assign) BOOL isReceivingImage;

/// Накопленные чанки изображения
@property (nonatomic, strong) NSMutableData *imageBuffer;

@end

@implementation RUAIBridge

// MARK: - Singleton

+ (instancetype)shared {
    static RUAIBridge *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[RUAIBridge alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _isEnabled      = YES;
        _isProcessing   = NO;
        _isReceivingVoice = NO;
        _isReceivingImage = NO;
        _visionMode     = RUVisionModeBlind;
        _visionQuestion = nil;
        _pcmBuffer      = [NSMutableData data];
        _imageBuffer    = [NSMutableData data];
        _speechSynthesizer = [[AVSpeechSynthesizer alloc] init];
        _speechSynthesizer.delegate = self;
    }
    return self;
}

// MARK: - Setup

- (void)setupWithSDKManager:(QCSDKManager *)manager {
    self.sdkManager = manager;
    manager.delegate = self;
    NSLog(@"[RUAIBridge] ✓ Подключён к QCSDKManager. Встроенный AI отключён, используется RU_META_SERVICE (%@)", [RUMetaAPIService shared].baseURL);

    // Проверяем доступность сервера при старте
    [[RUMetaAPIService shared] healthCheckWithCompletion:^(BOOL isAvailable) {
        if (isAvailable) {
            NSLog(@"[RUAIBridge] ✓ RU_META_SERVICE доступен");
        } else {
            NSLog(@"[RUAIBridge] ⚠️ RU_META_SERVICE недоступен. Проверьте baseURL: %@", [RUMetaAPIService shared].baseURL);
        }
    }];
}

// MARK: - Public API

- (void)sendTextQuery:(NSString *)text {
    if (!self.isEnabled || text.length == 0) return;
    [self processTextQuery:text];
}

- (void)sendWebSearchQuery:(NSString *)query {
    if (!self.isEnabled || query.length == 0) return;
    [self processWebSearchQuery:query];
}

- (void)cancelCurrentRequest {
    [self stopSilenceTimer];
    self.isProcessing = NO;
    self.isReceivingVoice = NO;
    self.isReceivingImage = NO;
    [self.pcmBuffer setLength:0];
    [self.imageBuffer setLength:0];
    [self.speechSynthesizer stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
    NSLog(@"[RUAIBridge] Запрос отменён");
}

// MARK: - QCSDKManagerDelegate — Голос

/// Начало приёма голосовых данных от очков
- (void)willReceiveAIChatVoiceData {
    if (!self.isEnabled) return;
    NSLog(@"[RUAIBridge] 🎤 Начало приёма голоса от очков");

    self.isReceivingVoice = YES;
    [self.pcmBuffer setLength:0];

    // Запускаем декодер opus → PCM
    [[QCAIChatOpusDecoder share] start];
}

/// Приём opus-чанков от очков
- (void)didReceiveAIChatVoiceOpusData:(NSData *)opusData {
    if (!self.isEnabled) return;
    [[QCAIChatOpusDecoder share] appendOpusData:opusData];
}

/// Приём декодированных PCM-данных (из QCAIChatOpusDecoder через делегат QCSDKManager)
- (void)didReceiveAIChatVoiceData:(NSData *)pcmData {
    if (!self.isEnabled || !self.isReceivingVoice) return;

    [self.pcmBuffer appendData:pcmData];
    NSLog(@"[RUAIBridge] 🎤 PCM чанк: %zu байт, буфер: %zu байт", pcmData.length, self.pcmBuffer.length);

    // Перезапускаем таймер тишины при каждом новом чанке
    [self resetSilenceTimer];
}

/// Очки сообщили об окончании голосовых данных
- (void)didFinishReceivingAIChatVoiceData {
    if (!self.isEnabled) return;
    NSLog(@"[RUAIBridge] 🎤 Очки сообщили об окончании голоса");
    [self stopSilenceTimer];
    [self processPCMBuffer];
}

/// Очки прервали воспроизведение ответа
- (void)didStopAIChatReplyVoicePlayback {
    NSLog(@"[RUAIBridge] ⏹ Очки прервали воспроизведение");
    [self.speechSynthesizer stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
}

// MARK: - QCSDKManagerDelegate — Изображение

/// Начало приёма изображения от очков
- (void)willReceiveAIChatImageData {
    if (!self.isEnabled) return;
    NSLog(@"[RUAIBridge] 📷 Начало приёма изображения от очков");
    self.isReceivingImage = YES;
    [self.imageBuffer setLength:0];
}

/// Приём чанка изображения
- (void)didReceiveAIChatImageDataChunkAtIndex:(NSInteger)index
                                   totalCount:(NSInteger)totalCount
                                         data:(NSData *)data {
    if (!self.isEnabled) return;
    [self.imageBuffer appendData:data];
    NSLog(@"[RUAIBridge] 📷 Чанк изображения %ld/%ld (%zu байт)", (long)(index+1), (long)totalCount, data.length);

    // Когда получили последний чанк — отправляем на анализ
    if (index == totalCount - 1) {
        NSLog(@"[RUAIBridge] 📷 Все чанки получены, отправляем на /vision");
        [self processImageData:[self.imageBuffer copy]];
        [self.imageBuffer setLength:0];
        self.isReceivingImage = NO;
    }
}

/// Приём полного изображения (если SDK отдаёт сразу целиком)
- (void)didReceiveAIChatImageData:(NSData *)imageData {
    if (!self.isEnabled) return;
    NSLog(@"[RUAIBridge] 📷 Получено изображение целиком: %zu байт", imageData.length);
    self.isReceivingImage = NO;
    [self processImageData:imageData];
}

// MARK: - QCSDKManagerDelegate — Текст от очков

/// Очки прислали готовый текстовый запрос (например, распознанный голос на стороне устройства)
- (void)didReceiveAIChatTextMessage:(NSString *)message {
    if (!self.isEnabled) return;
    NSLog(@"[RUAIBridge] 💬 Текст от очков: %@", message);
    [self processTextQuery:message];
}

// MARK: - QCSDKManagerDelegate — Прочие события (пробрасываем без изменений)

- (void)didUpdateBatteryLevel:(NSInteger)battery charging:(BOOL)charging {
    // Не связано с AI — пробрасываем через уведомление если нужно
}

- (void)didUpdateMediaWithPhotoCount:(NSInteger)photo
                          videoCount:(NSInteger)video
                          audioCount:(NSInteger)audio
                                type:(NSInteger)type {
    // Не связано с AI
}

- (void)didReceiveDeviceTouchEvent:(QCDeviceTouchAction)event {
    NSLog(@"[RUAIBridge] 👆 Touch event: %ld", (long)event);
}

- (void)didReceiveDeviceWorkModeReport:(QCOperatorDeviceMode)mode {
    NSLog(@"[RUAIBridge] ⚙️ Device mode: %ld", (long)mode);
}

- (void)didReceiveDeviceMemoryWarning {
    NSLog(@"[RUAIBridge] ⚠️ Предупреждение: мало памяти на устройстве");
}

- (void)didReceiveLowBatteryWarningWithLevel:(NSInteger)batteryLevel {
    NSLog(@"[RUAIBridge] 🔋 Низкий заряд: %ld%%", (long)batteryLevel);
}

- (void)didReceiveDeviceTemperatureWarning:(NSInteger)temperature {
    NSLog(@"[RUAIBridge] 🌡 Перегрев: %ld°", (long)temperature);
}

- (void)didReceiveDeviceUnbindEvent {
    NSLog(@"[RUAIBridge] 🔌 Устройство отвязано");
    [self cancelCurrentRequest];
}

- (void)didReceiveStreamPushError:(NSInteger)errorCode {
    NSLog(@"[RUAIBridge] ✗ Ошибка стрима: %ld", (long)errorCode);
}

// MARK: - Обработка запросов

/// Обрабатываем накопленный PCM-буфер: распознаём речь → отправляем в /chat
- (void)processPCMBuffer {
    if (self.pcmBuffer.length == 0) {
        NSLog(@"[RUAIBridge] ⚠️ PCM-буфер пуст, пропускаем");
        self.isReceivingVoice = NO;
        return;
    }

    NSLog(@"[RUAIBridge] 🎤 Обрабатываем PCM: %zu байт", self.pcmBuffer.length);
    NSData *pcmData = [self.pcmBuffer copy];
    [self.pcmBuffer setLength:0];
    self.isReceivingVoice = NO;

    // Конвертируем PCM → WAV для Speech Recognition
    NSData *wavData = [self pcmDataToWAV:pcmData
                              sampleRate:kRUPCMSampleRate
                            bitsPerSample:kRUPCMBitsPerSample
                                channels:kRUPCMChannels];

    [self recognizeSpeechFromWAV:wavData completion:^(NSString * _Nullable recognizedText) {
        if (recognizedText.length > 0) {
            NSLog(@"[RUAIBridge] 🗣 Распознано: %@", recognizedText);
            [self processTextQuery:recognizedText];
        } else {
            NSLog(@"[RUAIBridge] ⚠️ Речь не распознана");
            [self notifyError:@"Не удалось распознать речь. Попробуйте ещё раз."];
        }
    }];
}

/// Отправляем текстовый запрос в /chat
- (void)processTextQuery:(NSString *)text {
    if (self.isProcessing) {
        NSLog(@"[RUAIBridge] ⚠️ Уже обрабатывается запрос, пропускаем: %@", text);
        return;
    }

    self.isProcessing = YES;
    [self notifyStartProcessing];

    NSLog(@"[RUAIBridge] → /chat: %@", text);

    [[RUMetaAPIService shared] chatWithText:text completion:^(RUMetaAPIResponse *response, NSError *error) {
        self.isProcessing = NO;

        if (error) {
            NSLog(@"[RUAIBridge] ✗ /chat error: %@", error.localizedDescription);
            [self notifyError:error.localizedDescription];
            return;
        }

        if (!response.ok || response.text.length == 0) {
            NSString *errMsg = response.error ?: @"Пустой ответ от сервера";
            NSLog(@"[RUAIBridge] ✗ /chat ok=NO: %@", errMsg);
            [self notifyError:errMsg];
            return;
        }

        NSLog(@"[RUAIBridge] ✓ /chat ответ: %@", response.text);
        [self notifyResponse:response.text mode:response.mode];
        [self speakText:response.text];
    }];
}

/// Отправляем поисковый запрос в /web_search
- (void)processWebSearchQuery:(NSString *)query {
    if (self.isProcessing) {
        NSLog(@"[RUAIBridge] ⚠️ Уже обрабатывается запрос, пропускаем: %@", query);
        return;
    }

    self.isProcessing = YES;
    [self notifyStartProcessing];

    NSLog(@"[RUAIBridge] → /web_search: %@", query);

    [[RUMetaAPIService shared] webSearchWithQuery:query completion:^(RUMetaAPIResponse *response, NSError *error) {
        self.isProcessing = NO;

        if (error) {
            NSLog(@"[RUAIBridge] ✗ /web_search error: %@", error.localizedDescription);
            [self notifyError:error.localizedDescription];
            return;
        }

        if (!response.ok || response.text.length == 0) {
            NSString *errMsg = response.error ?: @"Пустой ответ от сервера";
            NSLog(@"[RUAIBridge] ✗ /web_search ok=NO: %@", errMsg);
            [self notifyError:errMsg];
            return;
        }

        NSLog(@"[RUAIBridge] ✓ /web_search ответ: %@", response.text);
        if (response.sources.count > 0) {
            NSLog(@"[RUAIBridge] 🔗 Источники (%lu):", (unsigned long)response.sources.count);
            for (RUSearchSource *src in response.sources) {
                NSLog(@"   - %@ (%@)", src.title, src.url);
            }
        }

        [self notifyResponse:response.text mode:response.mode];
        [self speakText:response.text];
    }];
}

/// Отправляем изображение в /vision
- (void)processImageData:(NSData *)imageData {
    if (self.isProcessing) {
        NSLog(@"[RUAIBridge] ⚠️ Уже обрабатывается запрос, пропускаем изображение");
        return;
    }

    self.isProcessing = YES;
    [self notifyStartProcessing];

    NSLog(@"[RUAIBridge] → /vision (mode=%@, %zu байт)",
          self.visionMode == RUVisionModeBlind ? @"blind" : @"general",
          imageData.length);

    [[RUMetaAPIService shared] analyzeImageData:imageData
                                           mode:self.visionMode
                                       question:self.visionQuestion
                                     completion:^(RUMetaAPIResponse *response, NSError *error) {
        self.isProcessing = NO;

        if (error) {
            NSLog(@"[RUAIBridge] ✗ /vision error: %@", error.localizedDescription);
            [self notifyError:error.localizedDescription];
            return;
        }

        if (!response.ok || response.text.length == 0) {
            NSString *errMsg = response.error ?: @"Пустой ответ от сервера";
            NSLog(@"[RUAIBridge] ✗ /vision ok=NO: %@", errMsg);
            [self notifyError:errMsg];
            return;
        }

        NSLog(@"[RUAIBridge] ✓ /vision ответ: %@", response.text);
        [self notifyResponse:response.text mode:response.mode];
        [self speakText:response.text];
    }];
}

// MARK: - Speech Recognition (Apple SFSpeechRecognizer)

- (void)recognizeSpeechFromWAV:(NSData *)wavData
                     completion:(void (^)(NSString * _Nullable recognizedText))completion {

    // Сохраняем WAV во временный файл
    NSString *tmpPath = [NSTemporaryDirectory() stringByAppendingPathComponent:@"ru_ai_bridge_voice.wav"];
    NSURL *tmpURL = [NSURL fileURLWithPath:tmpPath];

    NSError *writeError = nil;
    [wavData writeToURL:tmpURL options:NSDataWritingAtomic error:&writeError];
    if (writeError) {
        NSLog(@"[RUAIBridge] ✗ Не удалось записать WAV: %@", writeError);
        if (completion) completion(nil);
        return;
    }

    SFSpeechRecognizer *recognizer = [[SFSpeechRecognizer alloc]
                                      initWithLocale:[NSLocale localeWithLocaleIdentifier:@"ru-RU"]];

    if (!recognizer.isAvailable) {
        NSLog(@"[RUAIBridge] ⚠️ SFSpeechRecognizer недоступен, пробуем en-US");
        recognizer = [[SFSpeechRecognizer alloc]
                      initWithLocale:[NSLocale localeWithLocaleIdentifier:@"en-US"]];
    }

    SFSpeechURLRecognitionRequest *request = [[SFSpeechURLRecognitionRequest alloc] initWithURL:tmpURL];
    request.shouldReportPartialResults = NO;

    [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus status) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (status != SFSpeechRecognizerAuthorizationStatusAuthorized) {
                NSLog(@"[RUAIBridge] ✗ Speech Recognition не авторизован (status=%ld)", (long)status);
                if (completion) completion(nil);
                return;
            }

            [recognizer recognitionTaskWithRequest:request
                                 resultHandler:^(SFSpeechRecognitionResult *result, NSError *error) {
                if (error) {
                    NSLog(@"[RUAIBridge] ✗ Speech Recognition error: %@", error.localizedDescription);
                    if (completion) completion(nil);
                    return;
                }
                if (result.isFinal) {
                    NSString *text = result.bestTranscription.formattedString;
                    NSLog(@"[RUAIBridge] 🗣 STT результат: %@", text);
                    if (completion) completion(text);
                }
            }];
        });
    }];
}

// MARK: - TTS (AVSpeechSynthesizer)

- (void)speakText:(NSString *)text {
    if (text.length == 0) return;

    [self.speechSynthesizer stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];

    AVSpeechUtterance *utterance = [AVSpeechUtterance speechUtteranceWithString:text];

    // Используем русский голос если доступен
    AVSpeechSynthesisVoice *ruVoice = [AVSpeechSynthesisVoice voiceWithLanguage:@"ru-RU"];
    if (ruVoice) {
        utterance.voice = ruVoice;
    } else {
        utterance.voice = [AVSpeechSynthesisVoice voiceWithLanguage:@"en-US"];
    }

    utterance.rate = AVSpeechUtteranceDefaultSpeechRate;
    utterance.pitchMultiplier = 1.0;
    utterance.volume = 1.0;

    // Настраиваем аудио-сессию для воспроизведения
    AVAudioSession *session = [AVAudioSession sharedInstance];
    [session setCategory:AVAudioSessionCategoryPlayback
             withOptions:AVAudioSessionCategoryOptionDuckOthers
                   error:nil];
    [session setActive:YES error:nil];

    NSLog(@"[RUAIBridge] 🔊 TTS: %@", text);
    [self.speechSynthesizer speakUtterance:utterance];
}

// MARK: - AVSpeechSynthesizerDelegate

- (void)speechSynthesizer:(AVSpeechSynthesizer *)synthesizer
  didFinishSpeechUtterance:(AVSpeechUtterance *)utterance {
    NSLog(@"[RUAIBridge] 🔊 TTS завершён");
    [self notifyFinishProcessing];

    // Останавливаем AI-чат на очках после воспроизведения ответа
    if (self.sdkManager) {
        [self.sdkManager stopAIChat];
    }
}

- (void)speechSynthesizer:(AVSpeechSynthesizer *)synthesizer
   didCancelSpeechUtterance:(AVSpeechUtterance *)utterance {
    NSLog(@"[RUAIBridge] 🔊 TTS отменён");
    [self notifyFinishProcessing];
}

// MARK: - Таймер тишины

- (void)resetSilenceTimer {
    [self stopSilenceTimer];
    // 1.5 секунды тишины = конец фразы
    self.silenceTimer = [NSTimer scheduledTimerWithTimeInterval:1.5
                                                         target:self
                                                       selector:@selector(silenceTimerFired:)
                                                       userInfo:nil
                                                        repeats:NO];
}

- (void)stopSilenceTimer {
    if ([self.silenceTimer isValid]) {
        [self.silenceTimer invalidate];
    }
    self.silenceTimer = nil;
}

- (void)silenceTimerFired:(NSTimer *)timer {
    NSLog(@"[RUAIBridge] 🎤 Тишина 1.5с — считаем фразу завершённой");
    [self processPCMBuffer];
}

// MARK: - PCM → WAV конвертация

/// Оборачивает сырые PCM-данные в WAV-заголовок
- (NSData *)pcmDataToWAV:(NSData *)pcmData
              sampleRate:(int)sampleRate
            bitsPerSample:(int)bitsPerSample
                channels:(int)channels {

    NSMutableData *wav = [NSMutableData data];

    int dataSize    = (int)pcmData.length;
    int byteRate    = sampleRate * channels * (bitsPerSample / 8);
    int blockAlign  = channels * (bitsPerSample / 8);
    int chunkSize   = 36 + dataSize;

    // RIFF заголовок
    [wav appendBytes:"RIFF" length:4];
    [wav appendBytes:&chunkSize length:4];
    [wav appendBytes:"WAVE" length:4];

    // fmt подчанк
    [wav appendBytes:"fmt " length:4];
    int fmtSize = 16;
    [wav appendBytes:&fmtSize length:4];
    short audioFormat = 1; // PCM
    [wav appendBytes:&audioFormat length:2];
    short numChannels = (short)channels;
    [wav appendBytes:&numChannels length:2];
    [wav appendBytes:&sampleRate length:4];
    [wav appendBytes:&byteRate length:4];
    short blockAlignShort = (short)blockAlign;
    [wav appendBytes:&blockAlignShort length:2];
    short bitsPerSampleShort = (short)bitsPerSample;
    [wav appendBytes:&bitsPerSampleShort length:2];

    // data подчанк
    [wav appendBytes:"data" length:4];
    [wav appendBytes:&dataSize length:4];
    [wav appendData:pcmData];

    return [wav copy];
}

// MARK: - Уведомления делегата

- (void)notifyStartProcessing {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.delegate && [self.delegate respondsToSelector:@selector(ruAIBridgeDidStartProcessing)]) {
            [self.delegate ruAIBridgeDidStartProcessing];
        }
    });
}

- (void)notifyResponse:(NSString *)text mode:(NSString *)mode {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.delegate && [self.delegate respondsToSelector:@selector(ruAIBridgeDidReceiveResponse:mode:)]) {
            [self.delegate ruAIBridgeDidReceiveResponse:text mode:mode];
        }
    });
}

- (void)notifyError:(NSString *)errorMessage {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.delegate && [self.delegate respondsToSelector:@selector(ruAIBridgeDidFailWithError:)]) {
            [self.delegate ruAIBridgeDidFailWithError:errorMessage];
        }
        [self notifyFinishProcessing];
    });
}

- (void)notifyFinishProcessing {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.delegate && [self.delegate respondsToSelector:@selector(ruAIBridgeDidFinishProcessing)]) {
            [self.delegate ruAIBridgeDidFinishProcessing];
        }
    });
}

@end

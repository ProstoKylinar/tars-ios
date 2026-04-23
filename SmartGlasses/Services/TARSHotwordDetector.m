//
//  TARSHotwordDetector.m
//  SmartGlasses
//
//  Реализация детектора hotword "ТАРС" через SFSpeechRecognizer (on-device).
//

#import "TARSHotwordDetector.h"
#import <Speech/Speech.h>
#import <AVFoundation/AVFoundation.h>

/// Варианты написания hotword активации (STT может транскрибировать по-разному)
static NSArray<NSString *> *kTARSKeywords;

/// Слова отмены текущей операции
static NSArray<NSString *> *kCancelKeywords;

@interface TARSHotwordDetector ()

@property (nonatomic, strong) SFSpeechRecognizer *speechRecognizer;
@property (nonatomic, strong) AVAudioEngine *audioEngine;
@property (nonatomic, strong, nullable) SFSpeechAudioBufferRecognitionRequest *recognitionRequest;
@property (nonatomic, strong, nullable) SFSpeechRecognitionTask *recognitionTask;
@property (nonatomic, assign) BOOL isListening;

/// YES — слушаем слова отмены ("хватит"), NO — слушаем hotword "ТАРС"
@property (nonatomic, assign) BOOL isInCancelMode;

/// YES — записываем запрос пользователя (iPhone mic STT), также проверяем слова отмены
@property (nonatomic, assign) BOOL isInQueryMode;

/// Время последней активации (защита от двойного срабатывания)
@property (nonatomic, strong, nullable) NSDate *lastActivationTime;

/// Номер поколения задачи распознавания — инкрементируется при каждом _startEngine.
/// Позволяет resultHandler'у отклонять колбэки от предыдущих (уже отменённых) задач.
@property (nonatomic, assign) NSInteger taskGeneration;

/// Таймаут query-режима: если пользователь молчит >8с — возвращаем пустую строку
@property (nonatomic, copy, nullable) dispatch_block_t queryTimeoutBlock;

@end

@implementation TARSHotwordDetector

#pragma mark - Инициализация

+ (void)initialize {
    if (self == [TARSHotwordDetector class]) {
        // Все варианты транскрипции слова "ТАРС" разными STT-движками
        kTARSKeywords = @[@"тарс", @"tars", @"тар", @"tarс", @"tarс", @"тарc"];

        // Слова отмены — проверяем когда запрос уже отправлен
        kCancelKeywords = @[
            @"хватит", @"стоп", @"отмена", @"отмени", @"достаточно",
            @"остановись", @"прекрати", @"прекратить",
            @"stop", @"cancel", @"enough"
        ];
    }
}

+ (instancetype)shared {
    static TARSHotwordDetector *_instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        _instance = [[TARSHotwordDetector alloc] init];
    });
    return _instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        // Пробуем русскую локаль, fallback на английскую
        _speechRecognizer = [[SFSpeechRecognizer alloc] initWithLocale:[NSLocale localeWithLocaleIdentifier:@"ru-RU"]];
        if (!_speechRecognizer || !_speechRecognizer.isAvailable) {
            _speechRecognizer = [[SFSpeechRecognizer alloc] initWithLocale:[NSLocale localeWithLocaleIdentifier:@"en-US"]];
        }
        // Движок пересоздаётся перед каждым запуском в _startEngine
        _audioEngine = nil;
        _isListening = NO;
    }
    return self;
}

#pragma mark - Разрешения

- (void)requestPermissionsWithCompletion:(void (^)(BOOL granted))completion {
    [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus status) {
        if (status != SFSpeechRecognizerAuthorizationStatusAuthorized) {
            NSLog(@"[TARSHotword] Нет разрешения на распознавание речи");
            dispatch_async(dispatch_get_main_queue(), ^{ completion(NO); });
            return;
        }

        [[AVAudioSession sharedInstance] requestRecordPermission:^(BOOL granted) {
            NSLog(@"[TARSHotword] Разрешение микрофона: %@", granted ? @"да" : @"нет");
            dispatch_async(dispatch_get_main_queue(), ^{ completion(granted); });
        }];
    }];
}

#pragma mark - Управление

- (void)startListening {
    // Останавливаем текущий движок перед запуском нового — иначе _startEngine выйдет по guard
    if (self.isListening) [self stopListening];
    self.isInCancelMode = NO;
    [self _startEngine];
}

- (void)startListeningForCancelWord {
    if (self.isListening) [self stopListening];
    self.isInCancelMode = YES;
    self.isInQueryMode = NO;
    [self _startEngine];
}

- (void)startListeningForQuery {
    if (self.isListening) [self stopListening];
    self.isInCancelMode = NO;
    self.isInQueryMode = YES;
    [self _startEngine];
}

/// Запускает аудиодвижок и задачу распознавания (общая логика для обоих режимов)
- (void)_startEngine {
    if (self.isListening) return;
    if (!self.speechRecognizer || !self.speechRecognizer.isAvailable) {
        NSLog(@"[TARSHotword] SFSpeechRecognizer недоступен");
        return;
    }

    NSError *error = nil;

    // Настраиваем аудиосессию.
    // Без AllowBluetooth: BLE-очки не поддерживают HFP mic, эта опция только мешает
    // маршрутизации и может направить ввод через BT вместо встроенного mic iPhone.
    AVAudioSession *session = [AVAudioSession sharedInstance];
    [session setCategory:AVAudioSessionCategoryPlayAndRecord
             withOptions:AVAudioSessionCategoryOptionDefaultToSpeaker
                   error:&error];
    if (error) {
        NSLog(@"[TARSHotword] Ошибка настройки AVAudioSession: %@", error.localizedDescription);
        return;
    }
    [session setActive:YES error:&error];
    if (error) {
        NSLog(@"[TARSHotword] Ошибка активации AVAudioSession: %@", error.localizedDescription);
        return;
    }

    // Пересоздаём движок перед каждым запуском — после stop+removeTap
    // inputNode.outputFormatForBus может вернуть некорректный формат на том же экземпляре,
    // и аудиоданные перестают поступать в recognition request.
    self.audioEngine = [[AVAudioEngine alloc] init];

    // Создаём запрос на распознавание.
    // Предпочитаем on-device чтобы не гнать аудио в Apple, но только если модель скачана.
    // Если нет — падаем на серверное распознавание, иначе task сразу фейлится с ошибкой.
    self.recognitionRequest = [[SFSpeechAudioBufferRecognitionRequest alloc] init];
    if (@available(iOS 13.0, *)) {
        self.recognitionRequest.requiresOnDeviceRecognition = self.speechRecognizer.supportsOnDeviceRecognition;
    }
    self.recognitionRequest.shouldReportPartialResults = YES;

    // Захватываем вывод микрофона и передаём в запрос
    AVAudioInputNode *inputNode = self.audioEngine.inputNode;
    AVAudioFormat *format = [inputNode outputFormatForBus:0];

    __weak typeof(self) weakSelf = self;
    [inputNode installTapOnBus:0
                    bufferSize:1024
                        format:format
                         block:^(AVAudioPCMBuffer *buffer, AVAudioTime *when) {
        [weakSelf.recognitionRequest appendAudioPCMBuffer:buffer];
    }];

    // Инкрементируем поколение: любые колбэки с предыдущим номером — устаревшие
    NSInteger generation = ++self.taskGeneration;

    // Запускаем задачу распознавания
    self.recognitionTask = [self.speechRecognizer recognitionTaskWithRequest:self.recognitionRequest
                                                               resultHandler:^(SFSpeechRecognitionResult *result,
                                                                               NSError *taskError) {
        // Колбэк от отменённой или предыдущей задачи — игнорируем
        if (!weakSelf || weakSelf.taskGeneration != generation) return;

        if (taskError) {
            NSLog(@"[TARSHotword] Ошибка распознавания: %@", taskError.localizedDescription);
            if (weakSelf.isInQueryMode) {
                // В query-режиме ошибка = нет речи → сообщаем пустой результат
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (weakSelf.taskGeneration != generation) return;
                    [weakSelf stopListening];
                    if ([weakSelf.delegate respondsToSelector:@selector(queryTranscribed:)]) {
                        [weakSelf.delegate queryTranscribed:@""];
                    }
                });
            } else {
                [weakSelf restartListening];
            }
            return;
        }

        if (result) {
            NSString *transcript = result.bestTranscription.formattedString.lowercaseString;
            if (weakSelf.isInQueryMode) {
                // В query-режиме всегда проверяем слова отмены на частичных результатах
                [weakSelf checkTranscriptForCancelWord:transcript];
            } else {
                [weakSelf checkTranscript:transcript];
            }
        }

        // Финальный результат
        if (result.isFinal) {
            if (weakSelf.isInQueryMode) {
                NSString *text = result.bestTranscription.formattedString;
                NSLog(@"[TARSHotword] Query транскрипция: '%@'", text);
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (weakSelf.taskGeneration != generation) return;
                    // Отменяем таймаут — речь получена вовремя
                    if (weakSelf.queryTimeoutBlock) {
                        dispatch_block_cancel(weakSelf.queryTimeoutBlock);
                        weakSelf.queryTimeoutBlock = nil;
                    }
                    [weakSelf stopListening];
                    if ([weakSelf.delegate respondsToSelector:@selector(queryTranscribed:)]) {
                        [weakSelf.delegate queryTranscribed:text];
                    }
                });
            } else {
                [weakSelf restartListening];
            }
        }
    }];

    // Запускаем аудиодвижок
    [self.audioEngine prepare];
    [self.audioEngine startAndReturnError:&error];
    if (error) {
        NSLog(@"[TARSHotword] Ошибка запуска AVAudioEngine: %@", error.localizedDescription);
        return;
    }

    self.isListening = YES;
    NSString *modeLabel = self.isInQueryMode ? @"query-режим" : (self.isInCancelMode ? @"cancel-режим" : @"hotword ТАРС");
    NSLog(@"[TARSHotword] Начал слушать (%@)", modeLabel);

    // В query-режиме запускаем таймаут: если пользователь ничего не сказал за 8с →
    // возвращаем пустую строку, чтобы GlassesSDKWrapper снял isBusy и перезапустил hotword.
    if (self.isInQueryMode) {
        NSInteger queryGeneration = generation;
        dispatch_block_t timeoutBlock = dispatch_block_create(0, ^{
            if (!weakSelf || weakSelf.taskGeneration != queryGeneration) return;
            NSLog(@"[TARSHotword] Query-таймаут: нет речи 8с → пустой результат");
            [weakSelf stopListening];
            if ([weakSelf.delegate respondsToSelector:@selector(queryTranscribed:)]) {
                [weakSelf.delegate queryTranscribed:@""];
            }
        });
        self.queryTimeoutBlock = timeoutBlock;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), timeoutBlock);
    }
}

- (void)stopListening {
    if (!self.isListening) return;

    if (self.queryTimeoutBlock) {
        dispatch_block_cancel(self.queryTimeoutBlock);
        self.queryTimeoutBlock = nil;
    }

    // Tap снимаем ДО остановки движка — после stop inputNode может быть невалиден
    [self.audioEngine.inputNode removeTapOnBus:0];
    [self.audioEngine stop];
    [self.recognitionRequest endAudio];
    [self.recognitionTask cancel];

    self.recognitionRequest = nil;
    self.recognitionTask = nil;
    self.isListening = NO;
    self.isInCancelMode = NO;
    self.isInQueryMode = NO;

    NSLog(@"[TARSHotword] Остановил прослушивание");
}

#pragma mark - Приватные методы

/// Маршрутизирует транскрипт в нужный обработчик в зависимости от режима
- (void)checkTranscript:(NSString *)transcript {
    if (self.isInCancelMode) {
        [self checkTranscriptForCancelWord:transcript];
    } else {
        [self checkTranscriptForHotword:transcript];
    }
}

/// Проверяет транскрипт на наличие hotword "ТАРС"
- (void)checkTranscriptForHotword:(NSString *)transcript {
    for (NSString *keyword in kTARSKeywords) {
        if ([transcript containsString:keyword]) {
            // Защита от двойного срабатывания в течение 2 секунд
            if (self.lastActivationTime &&
                [[NSDate date] timeIntervalSinceDate:self.lastActivationTime] < 2.0) {
                return;
            }
            self.lastActivationTime = [NSDate date];
            NSLog(@"[TARSHotword] Hotword обнаружен в: '%@'", transcript);

            [self stopListening];   // прекращаем слушать пока идёт запрос

            dispatch_async(dispatch_get_main_queue(), ^{
                [self.delegate hotwordDetected];
            });
            return;
        }
    }
}

/// Проверяет транскрипт на слова отмены ("хватит", "стоп" и т.д.)
- (void)checkTranscriptForCancelWord:(NSString *)transcript {
    for (NSString *keyword in kCancelKeywords) {
        if ([transcript containsString:keyword]) {
            // Защита от двойного срабатывания в течение 2 секунд
            if (self.lastActivationTime &&
                [[NSDate date] timeIntervalSinceDate:self.lastActivationTime] < 2.0) {
                return;
            }
            self.lastActivationTime = [NSDate date];
            NSLog(@"[TARSHotword] Слово отмены обнаружено: '%@' в '%@'", keyword, transcript);

            [self stopListening];

            dispatch_async(dispatch_get_main_queue(), ^{
                if ([self.delegate respondsToSelector:@selector(cancelWordDetected)]) {
                    [self.delegate cancelWordDetected];
                }
            });
            return;
        }
    }
}

/// Перезапускает прослушивание (вызывается когда задача завершилась)
- (void)restartListening {
    if (!self.isListening) return;

    // Небольшая задержка чтобы избежать мгновенного рестарта
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (self.isListening) {
            self.isListening = NO;
            [self startListening];
        }
    });
}

@end

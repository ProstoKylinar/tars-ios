//
//  TARSHotwordDetector.m
//  SmartGlasses
//
//  Реализация детектора hotword "ТАРС" через SFSpeechRecognizer (on-device).
//
//  Принцип работы:
//  - AVAudioEngine запускается ОДИН раз и живёт до явного stopListening.
//  - При смене режима (hotword → query → hotword ...) только перезапускаем
//    recognition task — движок и AVAudioSession не трогаем.
//  - Это устраняет проблему нулевого формата inputNode на свежем движке
//    и снижает нагрузку на rate-limit Apple SFSpeechRecognizer.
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
/// Отдельный recognizer для query-режима. Обязательно strong: task не удерживает recognizer,
/// если его потерять — task молча умирает без вызова resultHandler.
@property (nonatomic, strong, nullable) SFSpeechRecognizer *activeQueryRecognizer;
@property (nonatomic, strong, nullable) AVAudioEngine *audioEngine;
@property (nonatomic, strong, nullable) SFSpeechAudioBufferRecognitionRequest *recognitionRequest;
@property (nonatomic, strong, nullable) SFSpeechRecognitionTask *recognitionTask;
@property (nonatomic, assign) BOOL isListening;

/// YES — слушаем слова отмены ("хватит"), NO — слушаем hotword "ТАРС"
@property (nonatomic, assign) BOOL isInCancelMode;

/// YES — записываем запрос пользователя (iPhone mic STT), также проверяем слова отмены
@property (nonatomic, assign) BOOL isInQueryMode;

/// Время последней активации (защита от двойного срабатывания)
@property (nonatomic, strong, nullable) NSDate *lastActivationTime;

/// Номер поколения задачи распознавания — инкрементируется при каждом _startNewTask.
/// Позволяет resultHandler'у отклонять колбэки от предыдущих (уже отменённых) задач.
@property (nonatomic, assign) NSInteger taskGeneration;

/// Счётчик буферов от tap в текущей query-сессии (для диагностики)
@property (nonatomic, assign) NSInteger queryTapBufferCount;

/// Таймаут query-режима: если пользователь молчит >8с — возвращаем пустую строку
@property (nonatomic, copy, nullable) dispatch_block_t queryTimeoutBlock;

@end

@implementation TARSHotwordDetector

#pragma mark - Инициализация

+ (void)initialize {
    if (self == [TARSHotwordDetector class]) {
        kTARSKeywords = @[@"тарс", @"tars", @"тар", @"tarс", @"тарc"];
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
        _speechRecognizer = [[SFSpeechRecognizer alloc] initWithLocale:[NSLocale localeWithLocaleIdentifier:@"ru-RU"]];
        if (!_speechRecognizer || !_speechRecognizer.isAvailable) {
            _speechRecognizer = [[SFSpeechRecognizer alloc] initWithLocale:[NSLocale localeWithLocaleIdentifier:@"en-US"]];
        }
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
    [self stopListening];
    // stopListening сбрасывает флаги — устанавливаем нужные после него
    self.isInCancelMode = NO;
    self.isInQueryMode = NO;
    [self _startEngine];
}

- (void)startListeningForCancelWord {
    [self stopListening];
    self.isInCancelMode = YES;
    self.isInQueryMode = NO;
    [self _startEngine];
}

- (void)startListeningForQuery {
    [self stopListening];
    self.isInCancelMode = NO;
    self.isInQueryMode = YES;
    [self _startEngine];
    [self _scheduleQueryTimeout];
}

- (void)stopListening {
    if (!self.isListening && !(self.audioEngine.isRunning)) return;

    [self _cancelQueryTimeout];

    // Tap снимаем ДО остановки движка
    [self.audioEngine.inputNode removeTapOnBus:0];
    [self.audioEngine stop];
    self.audioEngine = nil;

    [self.recognitionRequest endAudio];
    [self.recognitionTask cancel];
    self.recognitionRequest = nil;
    self.recognitionTask = nil;
    self.activeQueryRecognizer = nil;

    self.isListening = NO;
    self.isInCancelMode = NO;
    self.isInQueryMode = NO;

    NSLog(@"[TARSHotword] Остановил прослушивание");
}

#pragma mark - Приватные: движок

/// Первичный запуск движка + сессии (вызывается только когда движок не запущен)
- (void)_startEngine {
    if (!self.speechRecognizer || !self.speechRecognizer.isAvailable) {
        NSLog(@"[TARSHotword] SFSpeechRecognizer недоступен");
        return;
    }

    NSError *error = nil;

    // Без AllowBluetooth: BLE-очки не поддерживают HFP mic, опция может
    // перенаправить ввод через BT-устройство вместо встроенного mic.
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

    self.audioEngine = [[AVAudioEngine alloc] init];

    // installTap первым — обращение к inputNode подключает его к графу движка.
    // prepare() после этого видит граф с узлами и не падает с "inputNode != nullptr".
    [self _installTap];

    // prepare() инициализирует аудиожелезо и валидирует формат inputNode
    [self.audioEngine prepare];

    [self.audioEngine startAndReturnError:&error];
    if (error) {
        NSLog(@"[TARSHotword] Ошибка запуска AVAudioEngine: %@", error.localizedDescription);
        [self.audioEngine.inputNode removeTapOnBus:0];
        self.audioEngine = nil;
        return;
    }

    self.isListening = YES;

    // Запускаем первую recognition task
    [self _startNewTask];

    NSString *modeLabel = self.isInQueryMode ? @"query-режим" : (self.isInCancelMode ? @"cancel-режим" : @"hotword ТАРС");
    NSLog(@"[TARSHotword] Движок запущен (%@)", modeLabel);
}

/// Устанавливает tap с nil-форматом — движок использует нативный формат железа
- (void)_installTap {
    __weak typeof(self) weakSelf = self;
    [self.audioEngine.inputNode installTapOnBus:0
                                    bufferSize:4096
                                        format:nil
                                         block:^(AVAudioPCMBuffer *buffer, AVAudioTime *when) {
        TARSHotwordDetector *s = weakSelf;
        if (!s) return;
        if (s.isInQueryMode) {
            s.queryTapBufferCount++;
            if (s.queryTapBufferCount == 1 || s.queryTapBufferCount == 10) {
                NSLog(@"[TARSHotword] Tap→request буфер #%ld (query, frames=%u)",
                      (long)s.queryTapBufferCount, buffer.frameLength);
            }
        }
        [s.recognitionRequest appendAudioPCMBuffer:buffer];
    }];
}

#pragma mark - Приватные: recognition task

/// Перезапускает recognition task не останавливая движок и не трогая tap.
/// Tap-блок читает self.recognitionRequest при каждом вызове — достаточно
/// обновить указатель. Это устраняет "холодный старт" микрофона после
/// removeTap/installTap, который занимает 1-3 секунды и глушит первые слова.
- (void)_startNewTask {
    [self.recognitionRequest endAudio];
    [self.recognitionTask cancel];
    self.recognitionTask = nil;

    // Для query-режима создаём СВЕЖИЙ recognizer. На iOS 17+ on-device модель "залипает"
    // после cancel предыдущего task — task создаётся, но resultHandler никогда не вызывается.
    // Отдельный инстанс recognizer обходит этот баг.
    SFSpeechRecognizer *recognizer;
    if (self.isInQueryMode) {
        NSLocale *locale = self.speechRecognizer.locale ?: [NSLocale localeWithLocaleIdentifier:@"ru-RU"];
        recognizer = [[SFSpeechRecognizer alloc] initWithLocale:locale];
        if (!recognizer || !recognizer.isAvailable) {
            recognizer = [[SFSpeechRecognizer alloc] initWithLocale:[NSLocale localeWithLocaleIdentifier:@"en-US"]];
        }
        // Критично: task не удерживает recognizer сильной ссылкой на iOS 17+.
        // Без strong property recognizer deallocится и task молча умирает.
        self.activeQueryRecognizer = recognizer;
    } else {
        recognizer = self.speechRecognizer;
        self.activeQueryRecognizer = nil;
    }

    SFSpeechAudioBufferRecognitionRequest *request = [[SFSpeechAudioBufferRecognitionRequest alloc] init];
    request.shouldReportPartialResults = YES;
    if (self.isInQueryMode) {
        request.taskHint = SFSpeechRecognitionTaskHintDictation;
        if (@available(iOS 13.0, *)) {
            // Пробуем on-device: server-based тоже не даёт результатов, а offline работа важна
            request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition;
        }
    } else {
        request.taskHint = SFSpeechRecognitionTaskHintSearch;
        if (@available(iOS 13.0, *)) {
            request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition;
        }
    }

    // Обновляем ПЕРЕД созданием task: буферы от tap сразу идут в новый request
    self.recognitionRequest = request;
    self.queryTapBufferCount = 0;

    NSInteger generation = ++self.taskGeneration;
    __weak typeof(self) weakSelf = self;

    NSLog(@"[TARSHotword] Создаём recognition task (gen %ld, onDevice=%d, recognizer=%@, available=%d)",
          (long)generation,
          (int)request.requiresOnDeviceRecognition,
          recognizer ? @"OK" : @"nil",
          (int)(recognizer.isAvailable));

    self.recognitionTask = [recognizer recognitionTaskWithRequest:self.recognitionRequest
                                                               resultHandler:^(SFSpeechRecognitionResult *result,
                                                                               NSError *taskError) {
        if (!weakSelf || weakSelf.taskGeneration != generation) return;

        if (taskError) {
            NSLog(@"[TARSHotword] Ошибка распознавания (gen %ld): %@", (long)generation, taskError.localizedDescription);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!weakSelf || weakSelf.taskGeneration != generation) return;
                if (weakSelf.isInQueryMode) {
                    [weakSelf _cancelQueryTimeout];
                    [weakSelf stopListening];
                    if ([weakSelf.delegate respondsToSelector:@selector(queryTranscribed:)]) {
                        [weakSelf.delegate queryTranscribed:@""];
                    }
                } else {
                    // Hotword/cancel режим: тихо перезапускаем задачу
                    [weakSelf _scheduleTaskRestart];
                }
            });
            return;
        }

        if (result) {
            NSString *transcript = result.bestTranscription.formattedString.lowercaseString;
            if (weakSelf.isInQueryMode) {
                [weakSelf checkTranscriptForCancelWord:transcript];
            } else {
                [weakSelf checkTranscript:transcript];
            }
        }

        if (result.isFinal) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!weakSelf || weakSelf.taskGeneration != generation) return;
                if (weakSelf.isInQueryMode) {
                    NSString *text = result.bestTranscription.formattedString;
                    NSLog(@"[TARSHotword] Query транскрипция: '%@'", text);
                    [weakSelf _cancelQueryTimeout];
                    [weakSelf stopListening];
                    if ([weakSelf.delegate respondsToSelector:@selector(queryTranscribed:)]) {
                        [weakSelf.delegate queryTranscribed:text];
                    }
                } else {
                    // Hotword/cancel: задача завершилась (1-минутный лимит) — перезапускаем
                    [weakSelf _scheduleTaskRestart];
                }
            });
        }
    }];

    NSString *modeLabel = self.isInQueryMode ? @"query-режим" : (self.isInCancelMode ? @"cancel-режим" : @"hotword ТАРС");
    NSLog(@"[TARSHotword] Начал слушать (%@), task=%@, state=%ld",
          modeLabel,
          self.recognitionTask ? @"OK" : @"nil",
          self.recognitionTask ? (long)self.recognitionTask.state : -1L);

    // Диагностика: периодически логируем состояние task в query-режиме.
    // state: 0=starting, 1=running, 2=finishing, 3=canceling, 4=completed
    if (self.isInQueryMode) {
        __weak SFSpeechRecognitionTask *weakTask = self.recognitionTask;
        for (NSTimeInterval t = 1.0; t <= 7.0; t += 2.0) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                if (!weakSelf || weakSelf.taskGeneration != generation) return;
                SFSpeechRecognitionTask *tk = weakTask;
                NSLog(@"[TARSHotword] +%.0fs gen=%ld task=%@ state=%ld buffers=%ld",
                      t, (long)generation,
                      tk ? @"alive" : @"DEAD",
                      tk ? (long)tk.state : -1L,
                      (long)weakSelf.queryTapBufferCount);
            });
        }
    }
}

/// Запускает перезапуск задачи через 0.3с (вызывается при isFinal/error в hotword/cancel режиме)
- (void)_scheduleTaskRestart {
    if (!self.isListening || self.isInQueryMode) return;
    NSInteger gen = self.taskGeneration;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        // Перезапускаем только если поколение не изменилось (не было hotword или смены режима)
        if (self.isListening && !self.isInQueryMode && self.taskGeneration == gen) {
            [self _startNewTask];
        }
    });
}

#pragma mark - Приватные: таймаут query-режима

- (void)_scheduleQueryTimeout {
    [self _cancelQueryTimeout];
    __weak typeof(self) weakSelf = self;
    NSInteger gen = self.taskGeneration;
    dispatch_block_t block = dispatch_block_create(0, ^{
        if (!weakSelf || weakSelf.taskGeneration != gen) return;
        NSLog(@"[TARSHotword] Query-таймаут: нет речи 8с → пустой результат");
        [weakSelf stopListening];
        if ([weakSelf.delegate respondsToSelector:@selector(queryTranscribed:)]) {
            [weakSelf.delegate queryTranscribed:@""];
        }
    });
    self.queryTimeoutBlock = block;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), block);
}

- (void)_cancelQueryTimeout {
    if (self.queryTimeoutBlock) {
        dispatch_block_cancel(self.queryTimeoutBlock);
        self.queryTimeoutBlock = nil;
    }
}

#pragma mark - Приватные: распознавание

- (void)checkTranscript:(NSString *)transcript {
    if (self.isInCancelMode) {
        [self checkTranscriptForCancelWord:transcript];
    } else {
        [self checkTranscriptForHotword:transcript];
    }
}

- (void)checkTranscriptForHotword:(NSString *)transcript {
    for (NSString *keyword in kTARSKeywords) {
        if ([transcript containsString:keyword]) {
            if (self.lastActivationTime &&
                [[NSDate date] timeIntervalSinceDate:self.lastActivationTime] < 2.0) {
                return;
            }
            self.lastActivationTime = [NSDate date];
            NSLog(@"[TARSHotword] Hotword обнаружен в: '%@'", transcript);

            // Инкрементируем поколение ДО отмены task — чтобы стейл-колбэк (error/isFinal)
            // от отменённого task не прошёл generation-check и не запустил лишний restart.
            self.taskGeneration++;

            // Отменяем task, НО движок и tap остаются.
            // Буферы от tap уходят в nil → no-op.
            // _startNewTask при query-режиме переустановит tap с новым request'ом.
            [self.recognitionRequest endAudio];
            [self.recognitionTask cancel];
            self.recognitionRequest = nil;
            self.recognitionTask = nil;

            dispatch_async(dispatch_get_main_queue(), ^{
                [self.delegate hotwordDetected];
            });
            return;
        }
    }
}

- (void)checkTranscriptForCancelWord:(NSString *)transcript {
    for (NSString *keyword in kCancelKeywords) {
        if ([transcript containsString:keyword]) {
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

@end

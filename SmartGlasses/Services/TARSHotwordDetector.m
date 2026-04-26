//
//  TARSHotwordDetector.m
//  SmartGlasses
//

#import "TARSHotwordDetector.h"
#import <Speech/Speech.h>
#import <AVFoundation/AVFoundation.h>

static NSArray<NSString *> *kTARSKeywords;
static NSArray<NSString *> *kCancelKeywords;

@interface TARSHotwordDetector ()

@property (nonatomic, strong) SFSpeechRecognizer *speechRecognizer;
@property (nonatomic, strong, nullable) SFSpeechRecognizer *activeQueryRecognizer;

@property (nonatomic, strong, nullable) AVAudioEngine *audioEngine;
@property (nonatomic, strong, nullable) SFSpeechAudioBufferRecognitionRequest *recognitionRequest;
@property (nonatomic, strong, nullable) SFSpeechRecognitionTask *recognitionTask;

@property (nonatomic, assign, readwrite) BOOL isListening;
@property (nonatomic, assign) BOOL isEngineRunning;
@property (nonatomic, assign) BOOL tapInstalled;

@property (nonatomic, assign) BOOL isInCancelMode;
@property (nonatomic, assign) BOOL isInQueryMode;

@property (nonatomic, strong, nullable) NSDate *lastActivationTime;
@property (nonatomic, assign) NSInteger taskGeneration;
@property (nonatomic, assign) NSInteger queryTapBufferCount;
@property (nonatomic, copy, nullable) dispatch_block_t queryTimeoutBlock;

@property (nonatomic, copy, nullable) dispatch_block_t queryFinalizeBlock;
@property (nonatomic, strong, nullable) NSDate *lastQuerySpeechTime;
@property (nonatomic, copy, nullable) NSString *latestQueryTranscript;
@property (nonatomic, assign) BOOL queryHadSpeech;
@property (nonatomic, assign) BOOL queryFinishing;

@end

@implementation TARSHotwordDetector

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
        _isEngineRunning = NO;
        _tapInstalled = NO;
    }
    return self;
}

#pragma mark - Permissions

- (void)requestPermissionsWithCompletion:(void (^)(BOOL granted))completion {
    [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus status) {
        if (status != SFSpeechRecognizerAuthorizationStatusAuthorized) {
            NSLog(@"[TARSHotword] Нет разрешения на распознавание речи");
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(NO);
            });
            return;
        }

        [[AVAudioSession sharedInstance] requestRecordPermission:^(BOOL granted) {
            NSLog(@"[TARSHotword] Разрешение микрофона: %@", granted ? @"да" : @"нет");
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(granted);
            });
        }];
    }];
}

#pragma mark - Public control

- (void)startListening {
    [self _switchToCancelMode:NO queryMode:NO];
}

- (void)startListeningForCancelWord {
    [self _switchToCancelMode:YES queryMode:NO];
}

- (void)startListeningForQuery {
    [self _switchToCancelMode:NO queryMode:YES];
    [self _scheduleQueryTimeout];
}

- (void)stopListening {
    [self _cancelQueryTimeout];
    [self _stopRecognitionTaskOnly];

    if (self.audioEngine) {
        if (self.tapInstalled) {
            [self.audioEngine.inputNode removeTapOnBus:0];
            self.tapInstalled = NO;
        }
        if (self.audioEngine.isRunning) {
            [self.audioEngine stop];
        }
    }

    self.audioEngine = nil;
    self.activeQueryRecognizer = nil;
    self.isListening = NO;
    self.isEngineRunning = NO;
    self.isInCancelMode = NO;
    self.isInQueryMode = NO;

    // НЕ деактивируем AVAudioSession — оставляем PlayAndRecord активной.
    // Это критично для работы в background (заблокированный телефон):
    // если деактивировать здесь, после TTS startListening не сможет сделать setActive:YES
    // в background и упадёт с error 560557684 (cannotInterruptOthers).
    // Tap снят выше → оранжевый mic-индикатор гаснет автоматически.
    // Полная деактивация делается в teardownAudioSession при отключении очков.

    NSLog(@"[TARSHotword] Остановил прослушивание (сессия осталась активной)");
}

/// Полностью деактивирует AVAudioSession. Вызывается ТОЛЬКО при отключении очков
/// (teardownSDK), не при обычном stopListening.
- (void)teardownAudioSession {
    [self stopListening];
    NSError *err;
    [[AVAudioSession sharedInstance] setActive:NO
                                   withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation
                                         error:&err];
    NSLog(@"[TARSHotword] Аудиосессия полностью деактивирована");
}

#pragma mark - Mode switching

- (void)_switchToCancelMode:(BOOL)cancelMode queryMode:(BOOL)queryMode {
    self.isInCancelMode = cancelMode;
    self.isInQueryMode = queryMode;
    [self _cancelQueryTimeout];

    if (![self _ensureEngineRunning]) {
        return;
    }

    self.isListening = YES;
    [self _startNewTask];

    NSString *modeLabel = self.isInQueryMode ? @"query-режим" : (self.isInCancelMode ? @"cancel-режим" : @"hotword ТАРС");
    NSLog(@"[TARSHotword] Переключение режима -> %@", modeLabel);
}

#pragma mark - Engine

- (BOOL)_ensureEngineRunning {
    if (!self.speechRecognizer) {
        NSLog(@"[TARSHotword] SFSpeechRecognizer не создан");
        return NO;
    }

    NSError *error = nil;
    AVAudioSession *session = [AVAudioSession sharedInstance];

    // AllowBluetooth = HFP mic через BT (НЕ нужен — iPhone mic используется, а не BT-mic очков).
    // AllowBluetoothA2DP = вывод звука через BT A2DP (нужен — иначе беепы идут в динамик телефона,
    // а не в очки, пока AVAudioEngine активен).
    // DefaultToSpeaker = фоллбэк на динамик если BT недоступен.
    [session setCategory:AVAudioSessionCategoryPlayAndRecord
                   mode:AVAudioSessionModeDefault
                options:AVAudioSessionCategoryOptionAllowBluetoothA2DP
                       | AVAudioSessionCategoryOptionDefaultToSpeaker
                  error:&error];
    if (error) {
        NSLog(@"[TARSHotword] Ошибка настройки AVAudioSession: %@", error.localizedDescription);
        return NO;
    }

    error = nil;
    [session setActive:YES error:&error];
    if (error) {
        NSLog(@"[TARSHotword] Ошибка активации AVAudioSession: %@", error.localizedDescription);
        return NO;
    }

    if (!self.audioEngine) {
        self.audioEngine = [[AVAudioEngine alloc] init];
    }

    if (!self.tapInstalled) {
        [self _installTap];
        self.tapInstalled = YES;
    }

    if (!self.audioEngine.isRunning) {
        [self.audioEngine prepare];
        error = nil;
        [self.audioEngine startAndReturnError:&error];
        if (error) {
            NSLog(@"[TARSHotword] Ошибка запуска AVAudioEngine: %@", error.localizedDescription);
            if (self.tapInstalled) {
                [self.audioEngine.inputNode removeTapOnBus:0];
                self.tapInstalled = NO;
            }
            self.audioEngine = nil;
            self.isEngineRunning = NO;
            return NO;
        }
    }

    self.isEngineRunning = YES;
    return YES;
}

- (void)_installTap {
    __weak typeof(self) weakSelf = self;

    [self.audioEngine.inputNode installTapOnBus:0
                                     bufferSize:2048
                                         format:nil
                                          block:^(AVAudioPCMBuffer *buffer, AVAudioTime *when) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        if (!s.recognitionRequest) return;

        if (s.isInQueryMode) {
            s.queryTapBufferCount++;
            if (s.queryTapBufferCount == 1 || s.queryTapBufferCount == 10) {
                NSLog(@"[TARSHotword] Tap→request буфер #%ld (query, frames=%u)",
                      (long)s.queryTapBufferCount,
                      buffer.frameLength);
            }
        }

        [s.recognitionRequest appendAudioPCMBuffer:buffer];
    }];
}

#pragma mark - Recognition task

- (void)_stopRecognitionTaskOnly {
    [self.recognitionRequest endAudio];
    [self.recognitionTask cancel];
    self.recognitionRequest = nil;
    self.recognitionTask = nil;
    self.activeQueryRecognizer = nil;
}

- (void)_startNewTask {
    [self _stopRecognitionTaskOnly];

    SFSpeechRecognizer *recognizer = nil;
    if (self.isInQueryMode) {
        NSLocale *locale = self.speechRecognizer.locale ?: [NSLocale localeWithLocaleIdentifier:@"ru-RU"];
        recognizer = [[SFSpeechRecognizer alloc] initWithLocale:locale];
        if (!recognizer || !recognizer.isAvailable) {
            recognizer = [[SFSpeechRecognizer alloc] initWithLocale:[NSLocale localeWithLocaleIdentifier:@"en-US"]];
        }
        self.activeQueryRecognizer = recognizer;
    } else {
        recognizer = self.speechRecognizer;
    }

    if (!recognizer) {
        NSLog(@"[TARSHotword] Не удалось создать recognizer");
        return;
    }

    SFSpeechAudioBufferRecognitionRequest *request = [[SFSpeechAudioBufferRecognitionRequest alloc] init];
    request.shouldReportPartialResults = YES;

    if (self.isInQueryMode) {
        request.taskHint = SFSpeechRecognitionTaskHintDictation;
        if (@available(iOS 13.0, *)) {
            request.requiresOnDeviceRecognition = NO;
        }
    } else {
        request.taskHint = SFSpeechRecognitionTaskHintSearch;
        if (@available(iOS 13.0, *)) {
            request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition;
        }
    }

    self.recognitionRequest = request;
    self.queryTapBufferCount = 0;
    self.latestQueryTranscript = @"";
    self.lastQuerySpeechTime = nil;
    self.queryHadSpeech = NO;
    self.queryFinishing = NO;

    NSInteger generation = ++self.taskGeneration;
    __weak typeof(self) weakSelf = self;

    NSLog(@"[TARSHotword] Создаём recognition task (gen %ld, onDevice=%d, recognizer=%@, available=%d)",
          (long)generation,
          (int)request.requiresOnDeviceRecognition,
          recognizer ? @"OK" : @"nil",
          (int)recognizer.isAvailable);

    self.recognitionTask = [recognizer recognitionTaskWithRequest:request
                                                    resultHandler:^(SFSpeechRecognitionResult * _Nullable result,
                                                                    NSError * _Nullable taskError) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.taskGeneration != generation) return;

        if (taskError) {
            NSLog(@"[TARSHotword] Ошибка распознавания (gen %ld): %@",
                  (long)generation, taskError.localizedDescription);

            dispatch_async(dispatch_get_main_queue(), ^{
                if (!self || self.taskGeneration != generation) return;

                if (self.isInQueryMode) {
                    [self _cancelQueryTimeout];
                    [self _stopRecognitionTaskOnly];
                    if ([self.delegate respondsToSelector:@selector(queryTranscribed:)]) {
                        [self.delegate queryTranscribed:@""];
                    }
                } else {
                    [self _scheduleTaskRestart];
                }
            });
            return;
        }

        if (!result) return;

        NSString *transcript = result.bestTranscription.formattedString ?: @"";
        NSString *lower = transcript.lowercaseString;

        if (transcript.length > 0) {
            NSLog(@"[TARSHotword] partial/final(gen %ld): '%@'%@",
                  (long)generation,
                  transcript,
                  result.isFinal ? @" [final]" : @"");
        }

        if (self.isInQueryMode) {
            NSString *trimmed = [transcript stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (trimmed.length > 0) {
                self.queryHadSpeech = YES;
                self.lastQuerySpeechTime = [NSDate date];
                self.latestQueryTranscript = transcript;
                [self _cancelQueryTimeout];
                [self _scheduleQueryTimeout];
            }

            [self checkTranscriptForCancelWord:lower];
        } else {
            [self checkTranscript:lower];
        }

        if (result.isFinal) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!self || self.taskGeneration != generation) return;

                if (self.isInQueryMode) {
                    NSString *text = result.bestTranscription.formattedString ?: self.latestQueryTranscript ?: @"";
                    text = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

                    NSLog(@"[TARSHotword] Query транскрипция: '%@'", text);

                    [self _cancelQueryTimeout];
                    self.queryFinishing = NO;
                    [self _stopRecognitionTaskOnly];

                    if ([self.delegate respondsToSelector:@selector(queryTranscribed:)]) {
                        [self.delegate queryTranscribed:text];
                    }
                } else {
                    [self _scheduleTaskRestart];
                }
            });
        }
    }];

    NSString *modeLabel = self.isInQueryMode ? @"query-режим" : (self.isInCancelMode ? @"cancel-режим" : @"hotword ТАРС");
    NSLog(@"[TARSHotword] Начал слушать (%@), task=%@, state=%ld",
          modeLabel,
          self.recognitionTask ? @"OK" : @"nil",
          self.recognitionTask ? (long)self.recognitionTask.state : -1L);

    if (self.isInQueryMode) {
        __weak SFSpeechRecognitionTask *weakTask = self.recognitionTask;
        for (NSTimeInterval t = 1.0; t <= 7.0; t += 2.0) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (!self || self.taskGeneration != generation) return;

                SFSpeechRecognitionTask *tk = weakTask;
                NSLog(@"[TARSHotword] +%.0fs gen=%ld task=%@ state=%ld buffers=%ld",
                      t,
                      (long)generation,
                      tk ? @"alive" : @"DEAD",
                      tk ? (long)tk.state : -1L,
                      (long)self.queryTapBufferCount);
            });
        }
    }
}

- (void)_scheduleTaskRestart {
    if (!self.isListening || self.isInQueryMode) return;

    NSInteger gen = self.taskGeneration;
    __weak typeof(self) weakSelf = self;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (!self.isListening || self.isInQueryMode) return;
        if (self.taskGeneration != gen) return;

        [self _startNewTask];
    });
}

#pragma mark - Query timeout

- (void)_scheduleQueryTimeout {
    [self _cancelQueryTimeout];

    __weak typeof(self) weakSelf = self;
    NSInteger gen = self.taskGeneration;

    dispatch_block_t block = dispatch_block_create(0, ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self.taskGeneration != gen) return;

        if (self.isInQueryMode && self.queryHadSpeech) {
            NSLog(@"[TARSHotword] Query: тишина после речи -> endAudio");
            self.queryFinishing = YES;
            [self.recognitionRequest endAudio];

            dispatch_block_t finalizeBlock = dispatch_block_create(0, ^{
                __strong typeof(weakSelf) self2 = weakSelf;
                if (!self2 || self2.taskGeneration != gen) return;
                if (!self2.isInQueryMode) return;

                NSString *finalText = [self2.latestQueryTranscript stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                NSLog(@"[TARSHotword] Query fallback finalize: '%@'", finalText);

                [self2 _stopRecognitionTaskOnly];
                self2.queryFinishing = NO;

                if ([self2.delegate respondsToSelector:@selector(queryTranscribed:)]) {
                    [self2.delegate queryTranscribed:finalText ?: @""];
                }
            });

            self.queryFinalizeBlock = finalizeBlock;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(),
                           finalizeBlock);
            return;
        }

        NSLog(@"[TARSHotword] Query-таймаут: речи не было -> пустой результат");
        [self _stopRecognitionTaskOnly];

        if ([self.delegate respondsToSelector:@selector(queryTranscribed:)]) {
            [self.delegate queryTranscribed:@""];
        }
    });

    self.queryTimeoutBlock = block;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(),
                   block);
}

- (void)_cancelQueryTimeout {
    if (self.queryTimeoutBlock) {
        dispatch_block_cancel(self.queryTimeoutBlock);
        self.queryTimeoutBlock = nil;
    }

    if (self.queryFinalizeBlock) {
        dispatch_block_cancel(self.queryFinalizeBlock);
        self.queryFinalizeBlock = nil;
    }
}

#pragma mark - Transcript routing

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

            self.taskGeneration++;
            [self _stopRecognitionTaskOnly];

            dispatch_async(dispatch_get_main_queue(), ^{
                if ([self.delegate respondsToSelector:@selector(hotwordDetected)]) {
                    [self.delegate hotwordDetected];
                }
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

            [self _cancelQueryTimeout];
            [self _stopRecognitionTaskOnly];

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

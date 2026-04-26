//
//  TARSHotwordDetector.m
//  SmartGlasses
//

#import "TARSHotwordDetector.h"
#import <Speech/Speech.h>
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <UIKit/UIKit.h>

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
@property (nonatomic, strong, nullable) AVAudioFormat *tapFormat;
@property (nonatomic, assign) BOOL restartPending;

// ── Тоны (играют через engine → A2DP-очки, не через AudioServicesSystemSound) ──
@property (nonatomic, strong, nullable) AVAudioPlayerNode *tonePlayerNode;
@property (nonatomic, strong, nullable) AVAudioPCMBuffer  *readyToneBuffer;
@property (nonatomic, strong, nullable) AVAudioPCMBuffer  *submittedToneBuffer;
@property (nonatomic, strong, nullable) AVAudioFormat     *toneFormat;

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
        _tapFormat = nil;
        _restartPending = NO;

        // Lifecycle observers — safety net на случай если engine всё-таки упадёт
        // (interruption от звонка, Siri и т.п.) и iOS сможет его поднять только в foreground.
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self selector:@selector(appDidEnterBackground)
                   name:UIApplicationDidEnterBackgroundNotification object:nil];
        [nc addObserver:self selector:@selector(appWillEnterForeground)
                   name:UIApplicationWillEnterForegroundNotification object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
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
    self.restartPending = NO;
    [self _cancelQueryTimeout];
    [self _stopRecognitionTaskOnly];

    self.activeQueryRecognizer = nil;
    self.isListening = NO;
    self.isInCancelMode = NO;
    self.isInQueryMode = NO;

    // КРИТИЧНО для работы в background: НЕ трогаем engine, tap, сессию.
    // Engine продолжает крутиться постоянно (с момента первого setupSDK),
    // tap собирает аудио-буферы — но т.к. recognitionRequest = nil, буферы
    // просто отбрасываются. Это позволяет в background снова создать
    // recognition task без вызовов setCategory/startEngine, которые в фоне
    // падают с error 560557684 / 2003329396.
    // Полная очистка только в teardownAudioSession (при отключении очков).
    NSLog(@"[TARSHotword] Остановил распознавание (engine продолжает работать)");
}

- (void)teardownAudioSession {
    [self stopListening];

    // Очистка тон-генератора
    if (self.tonePlayerNode) {
        if (self.tonePlayerNode.isPlaying) [self.tonePlayerNode stop];
        if (self.audioEngine) [self.audioEngine detachNode:self.tonePlayerNode];
        self.tonePlayerNode = nil;
    }
    self.readyToneBuffer = nil;
    self.submittedToneBuffer = nil;
    self.toneFormat = nil;

    // Полное разрушение engine + сессии
    if (self.audioEngine) {
        if (self.tapInstalled) {
            [self.audioEngine.inputNode removeTapOnBus:0];
            self.tapInstalled = NO;
        }
        if (self.audioEngine.isRunning) {
            [self.audioEngine stop];
        }
        self.audioEngine = nil;
    }
    self.isEngineRunning = NO;
    self.tapFormat = nil;

    NSError *err = nil;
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

    // FAST PATH: engine уже работает с tap — ничего не делаем.
    // Это критично для background: setCategory/setActive/start_audio_engine
    // в фоне падают с error 560557684 / 2003329396 (kAudioUnitErr_FailedInitialization).
    // Если engine был поднят в foreground при первом подключении очков,
    // он продолжает работать и в background — ему не нужна переинициализация.
    if (self.audioEngine && self.audioEngine.isRunning && self.tapInstalled) {
        self.isEngineRunning = YES;
        return YES;
    }

    // SLOW PATH: первая инициализация (foreground gateway, после setupSDK).
    NSError *error = nil;

    if (![self _configureSessionForHotword:&error]) {
        NSLog(@"[TARSHotword] Ошибка настройки AVAudioSession: %@", error.localizedDescription);
        return NO;
    }

    NSLog(@"[TARSHotword] currentRoute before engine start: %@", [AVAudioSession sharedInstance].currentRoute);

    if (!self.audioEngine) {
        self.audioEngine = [[AVAudioEngine alloc] init];
        if (!self.audioEngine) {
            NSLog(@"[TARSHotword] Не удалось создать AVAudioEngine");
            return NO;
        }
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
            // НЕ уничтожаем engine при ошибке — попробуем ещё раз позже из foreground.
            return NO;
        }
        // engine.start может внутренне пересобрать audio-граф — старые connections
        // от tonePlayerNode к mixer теряются (краш "player started when in a disconnected state"
        // при .play). Принудительно пересоздаём player после каждого engine.start.
        if (self.tonePlayerNode) {
            @try { [self.audioEngine detachNode:self.tonePlayerNode]; } @catch (NSException *e) {}
            self.tonePlayerNode = nil;
            self.readyToneBuffer = nil;
            self.submittedToneBuffer = nil;
        }
    }

    [self _attachToneGenerator];

    self.isEngineRunning = YES;
    return YES;
}

#pragma mark - Тоны через engine (играют в A2DP-очки)

/// Подключает AVAudioPlayerNode к работающему engine для воспроизведения тонов.
/// Идемпотентно: если уже подключён к этому engine — выходит.
/// Тоны идут через mainMixer → outputNode → A2DP роут (тот же путь что TTS),
/// поэтому всегда слышны в очках, а не в наушном динамике iPhone.
- (void)_attachToneGenerator {
    if (!self.audioEngine) return;

    // Если player был привязан к старому (уничтоженному) engine — обнуляем,
    // иначе .play на orphan-player крашит "player started when in a disconnected state".
    if (self.tonePlayerNode && self.tonePlayerNode.engine != self.audioEngine) {
        self.tonePlayerNode = nil;
        self.readyToneBuffer = nil;
        self.submittedToneBuffer = nil;
    }
    if (self.tonePlayerNode) return;  // уже подключено к текущему engine

    @try {
        // Стандартный формат — mainMixer сам ресемплирует под hardware (48kHz/A2DP/...).
        // Запрашивать formatForBus у mixer на свежем engine ненадёжно — даёт мусор.
        AVAudioFormat *fmt = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:44100 channels:1];
        self.toneFormat = fmt;

        AVAudioPlayerNode *node = [[AVAudioPlayerNode alloc] init];
        [self.audioEngine attachNode:node];
        [self.audioEngine connect:node to:self.audioEngine.mainMixerNode format:fmt];

        self.tonePlayerNode      = node;
        self.readyToneBuffer     = [self _toneBufferFreq:880.0  duration:0.10 format:fmt]; // A5, 100мс
        self.submittedToneBuffer = [self _toneBufferFreq:587.33 duration:0.12 format:fmt]; // D5, 120мс

        // .play НЕ вызываем здесь — engine может быть ещё не полностью готов.
        // Player запускается лениво при первом scheduleBuffer в _scheduleTone.
        NSLog(@"[TARSHotword] Тоны подключены к engine (format=%@)", fmt);
    } @catch (NSException *e) {
        NSLog(@"[TARSHotword] Ошибка подключения тонов: %@", e);
        self.tonePlayerNode = nil;
        self.readyToneBuffer = nil;
        self.submittedToneBuffer = nil;
    }
}

/// Генерирует короткий синусоидальный тон с attack/release фейдом
/// (чтобы не было щелчков на старте/конце).
- (AVAudioPCMBuffer *)_toneBufferFreq:(double)freq duration:(double)dur format:(AVAudioFormat *)fmt {
    AVAudioFrameCount frames = (AVAudioFrameCount)(fmt.sampleRate * dur);
    AVAudioPCMBuffer *buf = [[AVAudioPCMBuffer alloc] initWithPCMFormat:fmt frameCapacity:frames];
    if (!buf) return nil;
    buf.frameLength = frames;

    AVAudioFrameCount attack  = (AVAudioFrameCount)MIN(frames / 4, (NSUInteger)(fmt.sampleRate * 0.005));  // 5мс
    AVAudioFrameCount release = (AVAudioFrameCount)MIN(frames / 2, (NSUInteger)(fmt.sampleRate * 0.030)); // 30мс
    double phaseInc = 2.0 * M_PI * freq / fmt.sampleRate;

    for (AVAudioChannelCount ch = 0; ch < fmt.channelCount; ch++) {
        float *samples = buf.floatChannelData[ch];
        if (!samples) continue;
        double phase = 0;
        for (AVAudioFrameCount i = 0; i < frames; i++) {
            double envelope = 0.6;  // -4 dB peak — достаточно громко, не оглушает
            if (i < attack) {
                envelope *= (double)i / (double)attack;
            } else if (i > frames - release) {
                envelope *= (double)(frames - i) / (double)release;
            }
            samples[i] = (float)(envelope * sin(phase));
            phase += phaseInc;
        }
    }
    return buf;
}

- (void)playReadyTone {
    [self _scheduleTone:self.readyToneBuffer label:@"ready"];
}

- (void)playSubmittedTone {
    [self _scheduleTone:self.submittedToneBuffer label:@"submitted"];
}

- (void)_scheduleTone:(AVAudioPCMBuffer *)buf label:(NSString *)label {
    if (!buf) return;
    if (!self.audioEngine || !self.audioEngine.isRunning) {
        NSLog(@"[TARSHotword] Тон '%@': engine не работает — пропуск", label);
        return;
    }
    // Пере-подключение если orphan / отсутствует
    [self _attachToneGenerator];
    AVAudioPlayerNode *player = self.tonePlayerNode;
    if (!player) {
        NSLog(@"[TARSHotword] Тон '%@': player недоступен", label);
        return;
    }
    // Доп. защита: если player каким-то образом отвязался от engine между attach и play
    if (player.engine != self.audioEngine) {
        NSLog(@"[TARSHotword] Тон '%@': player engine mismatch — пропуск", label);
        self.tonePlayerNode = nil;
        return;
    }

    @try {
        if (!player.isPlaying) {
            [player play];
        }
        [player scheduleBuffer:buf
                         atTime:nil
                        options:AVAudioPlayerNodeBufferInterrupts
              completionHandler:nil];
    } @catch (NSException *e) {
        // "player started when in a disconnected state" и подобные — не крашим app.
        NSLog(@"[TARSHotword] Тон '%@': исключение от AVAudioPlayerNode: %@", label, e.reason);
        self.tonePlayerNode = nil;
    }
}

- (void)_installTap {
    __weak typeof(self) weakSelf = self;

    AVAudioFormat *inputFormat = [self.audioEngine.inputNode inputFormatForBus:0];
    if (!inputFormat || inputFormat.sampleRate <= 0.0 || inputFormat.channelCount == 0) {
        NSLog(@"[TARSHotword] Не удалось получить валидный input format");
        return;
    }

    self.tapFormat = inputFormat;
    [self.audioEngine.inputNode removeTapOnBus:0];

    NSLog(@"[TARSHotword] installTap format: %@", inputFormat);

    [self.audioEngine.inputNode installTapOnBus:0
                                     bufferSize:1024
                                         format:inputFormat
                                          block:^(AVAudioPCMBuffer *buffer, AVAudioTime *when) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || !self.recognitionRequest) return;
        if (!buffer || buffer.frameLength == 0) return;

        self.queryTapBufferCount++;

        if (self.isInQueryMode && (self.queryTapBufferCount == 1 || self.queryTapBufferCount % 10 == 0)) {
            NSLog(@"[TARSHotword] Tap→request буфер #%ld (query, frames=%u)",
                  (long)self.queryTapBufferCount,
                  (unsigned int)buffer.frameLength);
        }

        [self.recognitionRequest appendAudioPCMBuffer:buffer];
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
            NSLog(@"[TARSHotword] Ошибка распознавания (gen %ld): %@", (long)generation, taskError.localizedDescription);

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
                [self checkTranscriptForCancelWord:lower];
            }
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

#pragma mark - App lifecycle

- (void)appDidEnterBackground {
    NSLog(@"[TARSHotword] App entered background");
}

- (void)appWillEnterForeground {
    NSLog(@"[TARSHotword] App will enter foreground");
    // Если engine жив и listening — ничего не делаем, всё уже работает.
    // Если engine упал (редкий случай — interruption от звонка и т.п.),
    // startListening поднимет его (мы в foreground, setCategory сработает).
    if (!self.audioEngine || !self.audioEngine.isRunning) {
        NSLog(@"[TARSHotword] Engine не работает — поднимаем (мы в foreground)");
        [self startListening];
    }
}

#pragma mark - Restart after TTS

/// УСТАРЕЛО: оставлено для обратной совместимости. Полный рестарт engine
/// в background всегда падает (AUIOClient_StartIO failed 2003329396 =
/// kAudioUnitErr_FailedInitialization). Engine теперь живёт постоянно;
/// после TTS достаточно вызвать обычный startListening — он создаст
/// новый recognition task поверх живого engine без переинициализации.
- (void)restartListeningAfterSpeech {
    [self startListening];
}

#pragma mark - Session

- (BOOL)_configureSessionForHotword:(NSError **)error {
    AVAudioSession *session = [AVAudioSession sharedInstance];

    // PlayAndRecord — для записи и воспроизведения TTS одновременно.
    // mode=Default — обычный режим (не Measurement, который выключает обработку).
    // AllowBluetoothA2DP — TTS играет в очки через A2DP (стерео аудио-выход).
    // НЕ ставим AllowBluetooth — это HFP-профиль с BT-микрофоном, который у нас не нужен
    // (используем iPhone mic) и сильно портит роут (обнаружено в логах: input стал BluetoothHFP).
    // DefaultToSpeaker — без A2DP-устройства звук идёт в спикер, а не в наушный Receiver.
    [session setCategory:AVAudioSessionCategoryPlayAndRecord
                    mode:AVAudioSessionModeDefault
                 options:AVAudioSessionCategoryOptionAllowBluetoothA2DP
                       | AVAudioSessionCategoryOptionDefaultToSpeaker
                   error:error];
    if (*error) return NO;

    [session setActive:YES error:error];
    if (*error) return NO;

    return YES;
}

@end

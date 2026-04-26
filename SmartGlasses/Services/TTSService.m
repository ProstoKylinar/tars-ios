//
//  TTSService.m
//  SmartGlasses
//
//  Реализация TTS через AVSpeechSynthesizer.
//  Аудио маршрутизируется на активный аудиовыход:
//  если очки подключены как BT-устройство — звук идёт туда.
//

#import "TTSService.h"
#import <AVFoundation/AVFoundation.h>
#import <QCSDK/QCSDKCmdCreator.h>
#import <QCSDK/QCDFU_Utils.h>
#import <AudioToolbox/AudioToolbox.h>

@interface TTSService () <AVSpeechSynthesizerDelegate>

@property (nonatomic, strong) AVSpeechSynthesizer *synthesizer;
@property (nonatomic, assign) BOOL isSpeaking;

@end

@implementation TTSService

#pragma mark - Инициализация

+ (instancetype)shared {
    static TTSService *_instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        _instance = [[TTSService alloc] init];
    });
    return _instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _synthesizer = [[AVSpeechSynthesizer alloc] init];
        _synthesizer.delegate = self;
        _language = @"ru-RU";
        _rate = AVSpeechUtteranceDefaultSpeechRate;
        _isSpeaking = NO;
    }
    return self;
}

#pragma mark - Публичные методы

- (void)speakText:(NSString *)text {
    if (!text || text.length == 0) return;

    // Если уже что-то говорим — останавливаем
    if (self.synthesizer.isSpeaking) {
        [self.synthesizer stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
    }

    // Останавливаем встроенный таймер "AI думает" чтобы очки не сыграли свой
    // звук "конец думания" посреди нашего TTS через A2DP. ThinkingStop беззвучен.
    // QGAISpeakModeStart НЕ используем — он включает встроенный AI-голос очков
    // и проигрывает свой звуковой эффект, который накладывается на наше TTS.
    [QCSDKCmdCreator setAISpeekModel:QGAISpeakModeThinkingStop finished:^(BOOL __unused s, NSError * __unused _e){}];

    AVSpeechUtterance *utterance = [[AVSpeechUtterance alloc] initWithString:text];
    utterance.voice = [self _bestVoiceForLanguage:self.language];
    utterance.rate = self.rate;
    utterance.pitchMultiplier = 1.0f;
    utterance.postUtteranceDelay = 0.1f;

    self.isSpeaking = YES;
    [self.synthesizer speakUtterance:utterance];

    NSLog(@"[TTSService] Озвучиваю (%@): %@", self.language, [text substringToIndex:MIN(60, text.length)]);
}

- (void)stopSpeaking {
    if (self.synthesizer.isSpeaking) {
        [self.synthesizer stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
    }
    // QGAISpeakModeStop не вызываем — мы и не входили в режим Start.
    self.isSpeaking = NO;
}

- (void)pauseSpeaking {
    [self.synthesizer pauseSpeakingAtBoundary:AVSpeechBoundaryWord];
}

- (void)continueSpeaking {
    [self.synthesizer continueSpeaking];
}

- (void)playReadyBeep {
    // 1057 — "Tink": короткий, ясный сигнал "можно говорить"
    AudioServicesPlaySystemSound(1057);
}

- (void)playSubmittedBeep {
    // 1054 — "Tock": глуше, чем Tink — сигнал "записал, отправляю"
    AudioServicesPlaySystemSound(1054);
}

- (void)playBeep {
    [self playReadyBeep];
}

#pragma mark - Выбор голоса

/// Возвращает лучший голос для языка: Premium > Enhanced > Default.
/// Apple предоставляет улучшенные голоса (загружаются в Settings → Accessibility → Spoken Content).
- (AVSpeechSynthesisVoice *)_bestVoiceForLanguage:(NSString *)lang {
    NSArray<AVSpeechSynthesisVoice *> *voices = [AVSpeechSynthesisVoice speechVoices];
    AVSpeechSynthesisVoice *premium  = nil;
    AVSpeechSynthesisVoice *enhanced = nil;
    AVSpeechSynthesisVoice *defaultVoice = nil;

    for (AVSpeechSynthesisVoice *v in voices) {
        if (![v.language hasPrefix:[lang substringToIndex:MIN(2, lang.length)]]) continue;
        if (@available(iOS 16.0, *)) {
            if (v.quality == AVSpeechSynthesisVoiceQualityPremium && !premium)   premium  = v;
        }
        if (v.quality == AVSpeechSynthesisVoiceQualityEnhanced && !enhanced) enhanced = v;
        if (v.quality == AVSpeechSynthesisVoiceQualityDefault  && !defaultVoice) defaultVoice = v;
    }
    AVSpeechSynthesisVoice *best = premium ?: (enhanced ?: defaultVoice);
    if (!best) best = [AVSpeechSynthesisVoice voiceWithLanguage:lang];
    return best;
}

#pragma mark - AVSpeechSynthesizerDelegate

- (void)speechSynthesizer:(AVSpeechSynthesizer *)synthesizer
  didFinishSpeechUtterance:(AVSpeechUtterance *)utterance {
    self.isSpeaking = NO;

    // QGAISpeakModeStop не вызываем — мы не входили в режим Start.
    NSLog(@"[TTSService] Воспроизведение завершено");

    if (self.delegate && [self.delegate respondsToSelector:@selector(ttsServiceDidFinishSpeaking)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate ttsServiceDidFinishSpeaking];
        });
    }
}

- (void)speechSynthesizer:(AVSpeechSynthesizer *)synthesizer
   didCancelSpeechUtterance:(AVSpeechUtterance *)utterance {
    self.isSpeaking = NO;

    NSLog(@"[TTSService] Воспроизведение прервано");

    if (self.delegate && [self.delegate respondsToSelector:@selector(ttsServiceDidStopSpeaking)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate ttsServiceDidStopSpeaking];
        });
    }
}

@end

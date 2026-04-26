#import "TTSService.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>

@interface TTSService ()
@property (nonatomic, strong) AVSpeechSynthesizer *synthesizer;
@property (nonatomic, assign) BOOL isSpeaking;
@end

@implementation TTSService

+ (instancetype)shared {
    static TTSService *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[TTSService alloc] init];
    });
    return instance;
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

- (void)speakText:(NSString *)text {
    if (text.length == 0) return;

    if (self.synthesizer.isSpeaking) {
        [self.synthesizer stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
    }

    NSError *error = nil;
    AVAudioSession *session = [AVAudioSession sharedInstance];

    [session setCategory:AVAudioSessionCategoryPlayAndRecord
                    mode:AVAudioSessionModeDefault
                 options:AVAudioSessionCategoryOptionAllowBluetooth
                       | AVAudioSessionCategoryOptionAllowBluetoothA2DP
                       | AVAudioSessionCategoryOptionMixWithOthers
                       | AVAudioSessionCategoryOptionDuckOthers
                   error:&error];
    if (error) {
        NSLog(@"[TTSService] setCategory error: %@", error.localizedDescription);
    }

    error = nil;
    [session setActive:YES error:&error];
    if (error) {
        NSLog(@"[TTSService] setActive error: %@", error.localizedDescription);
    }

    NSLog(@"[TTSService] route before speak: %@", session.currentRoute);

    AVSpeechUtterance *utterance = [[AVSpeechUtterance alloc] initWithString:text];
    utterance.voice = [self bestVoiceForLanguage:self.language];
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
    self.isSpeaking = NO;
}

- (void)pauseSpeaking {
    [self.synthesizer pauseSpeakingAtBoundary:AVSpeechBoundaryWord];
}

- (void)continueSpeaking {
    [self.synthesizer continueSpeaking];
}

- (void)playReadyBeep {
    AudioServicesPlaySystemSound(1057);
}

- (void)playSubmittedBeep {
    AudioServicesPlaySystemSound(1054);
}

- (void)playBeep {
    [self playReadyBeep];
}

- (AVSpeechSynthesisVoice *)bestVoiceForLanguage:(NSString *)lang {
    if (lang.length < 2) {
        return [AVSpeechSynthesisVoice voiceWithLanguage:@"ru-RU"];
    }

    NSArray *voices = [AVSpeechSynthesisVoice speechVoices];
    AVSpeechSynthesisVoice *premium = nil;
    AVSpeechSynthesisVoice *enhanced = nil;
    AVSpeechSynthesisVoice *defaultVoice = nil;

    NSString *prefix = [lang substringToIndex:2];

    for (AVSpeechSynthesisVoice *v in voices) {
        if (![v.language hasPrefix:prefix]) continue;

        if (@available(iOS 16.0, *)) {
            if (v.quality == AVSpeechSynthesisVoiceQualityPremium && !premium) premium = v;
            if (v.quality == AVSpeechSynthesisVoiceQualityEnhanced && !enhanced) enhanced = v;
            if (v.quality == AVSpeechSynthesisVoiceQualityDefault && !defaultVoice) defaultVoice = v;
        } else {
            if (!defaultVoice) defaultVoice = v;
        }
    }

    AVSpeechSynthesisVoice *best = premium ?: (enhanced ?: defaultVoice);
    return best ?: [AVSpeechSynthesisVoice voiceWithLanguage:lang];
}

#pragma mark - AVSpeechSynthesizerDelegate

- (void)speechSynthesizer:(AVSpeechSynthesizer *)synthesizer
 didFinishSpeechUtterance:(AVSpeechUtterance *)utterance {
    self.isSpeaking = NO;

    NSLog(@"[TTSService] Воспроизведение завершено");

    if ([self.delegate respondsToSelector:@selector(ttsServiceDidFinishSpeaking)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate ttsServiceDidFinishSpeaking];
        });
    }
}

- (void)speechSynthesizer:(AVSpeechSynthesizer *)synthesizer
didCancelSpeechUtterance:(AVSpeechUtterance *)utterance {
    self.isSpeaking = NO;

    NSLog(@"[TTSService] Воспроизведение прервано");

    if ([self.delegate respondsToSelector:@selector(ttsServiceDidStopSpeaking)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate ttsServiceDidStopSpeaking];
        });
    }
}

@end

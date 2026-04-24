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

    // Сигнал очкам: начинаем говорить (отображается на дисплее очков)
    [QCSDKCmdCreator setAISpeekModel:QGAISpeakModeStart finished:^(BOOL __unused s, NSError * __unused _e){}];

    AVSpeechUtterance *utterance = [[AVSpeechUtterance alloc] initWithString:text];
    utterance.voice = [AVSpeechSynthesisVoice voiceWithLanguage:self.language];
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
    // Сигнал очкам: стоп
    [QCSDKCmdCreator setAISpeekModel:QGAISpeakModeStop finished:^(BOOL __unused s, NSError * __unused _e){}];
    self.isSpeaking = NO;
}

- (void)pauseSpeaking {
    [self.synthesizer pauseSpeakingAtBoundary:AVSpeechBoundaryWord];
}

- (void)continueSpeaking {
    [self.synthesizer continueSpeaking];
}

- (void)playBeep {
    AudioServicesPlaySystemSound(1057);
}

#pragma mark - AVSpeechSynthesizerDelegate

- (void)speechSynthesizer:(AVSpeechSynthesizer *)synthesizer
  didFinishSpeechUtterance:(AVSpeechUtterance *)utterance {
    self.isSpeaking = NO;

    // Сигнал очкам: завершили речь
    [QCSDKCmdCreator setAISpeekModel:QGAISpeakModeStop finished:^(BOOL __unused s, NSError * __unused _e){}];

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

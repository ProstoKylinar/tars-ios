//
// TTSService.h
// SmartGlasses
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@protocol TTSServiceDelegate <NSObject>
@optional
- (void)ttsServiceDidFinishSpeaking;
- (void)ttsServiceDidStopSpeaking;
@end

@interface TTSService : NSObject

@property (nonatomic, weak, nullable) id<TTSServiceDelegate> delegate;
@property (nonatomic, copy) NSString *language;
@property (nonatomic, assign) float rate;
@property (nonatomic, readonly) BOOL isSpeaking;

+ (instancetype)shared;
- (void)speakText:(NSString *)text;
- (void)stopSpeaking;
- (void)pauseSpeaking;
- (void)continueSpeaking;
- (void)playReadyBeep;
- (void)playSubmittedBeep;
- (void)playBeep;

@end

NS_ASSUME_NONNULL_END

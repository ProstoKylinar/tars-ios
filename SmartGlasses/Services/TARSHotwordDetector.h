//
//  TARSHotwordDetector.h
//  SmartGlasses
//
//  Детектор hotword "ТАРС" / "TARS" на iPhone через SFSpeechRecognizer.
//  Работает полностью on-device (requiresOnDeviceRecognition = YES),
//  аудио не покидает устройство.
//
//  Требует разрешений: NSMicrophoneUsageDescription, NSSpeechRecognitionUsageDescription
//  Background mode: "audio" в Info.plist
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@protocol TARSHotwordDetectorDelegate <NSObject>

/// Вызывается когда обнаружено слово активации "ТАРС" / "TARS"
- (void)hotwordDetected;

@end

/// On-device детектор hotword "ТАРС" для активации голосового ассистента
@interface TARSHotwordDetector : NSObject

@property (nonatomic, weak, nullable) id<TARSHotwordDetectorDelegate> delegate;

/// YES — детектор активен и слушает микрофон
@property (nonatomic, readonly) BOOL isListening;

/// Синглтон
+ (instancetype)shared;

/// Запросить разрешения на микрофон и речь (вызвать при запуске приложения)
/// @param completion YES если оба разрешения получены
- (void)requestPermissionsWithCompletion:(void (^)(BOOL granted))completion;

/// Начать прослушивание микрофона для обнаружения "ТАРС"
- (void)startListening;

/// Остановить прослушивание (вызывать на время запроса и воспроизведения ответа)
- (void)stopListening;

@end

NS_ASSUME_NONNULL_END

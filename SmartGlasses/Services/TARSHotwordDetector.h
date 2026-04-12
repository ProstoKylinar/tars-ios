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

@optional
/// Вызывается когда пользователь сказал слово отмены ("хватит", "стоп" и т.д.)
/// — только когда детектор работает в cancel-режиме (после отправки запроса)
- (void)cancelWordDetected;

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

/// Начать прослушивание микрофона для обнаружения "ТАРС" (обычный режим)
- (void)startListening;

/// Начать прослушивание слов отмены ("хватит", "стоп" и т.д.)
/// Вызывать сразу после отправки запроса на сервер — пока идёт обработка и TTS
- (void)startListeningForCancelWord;

/// Остановить прослушивание полностью
- (void)stopListening;

@end

NS_ASSUME_NONNULL_END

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
- (void)cancelWordDetected;

/// Вызывается когда получена финальная транскрипция запроса пользователя (query-режим)
- (void)queryTranscribed:(NSString *)text;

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
- (void)startListeningForCancelWord;

/// Начать запись запроса пользователя на iPhone mic.
/// Параллельно проверяет слова отмены ("хватит", "стоп").
/// По окончании речи вызывает queryTranscribed: делегата.
- (void)startListeningForQuery;

/// Остановить прослушивание полностью.
/// AVAudioSession ОСТАЁТСЯ активной (PlayAndRecord) — иначе в background
/// startListening не сможет реактивировать сессию (error 560557684).
- (void)stopListening;

/// Полностью деактивировать AVAudioSession — вызывать ТОЛЬКО при отключении очков
/// (teardownSDK). После этого startListening нужно будет активировать сессию заново.
- (void)teardownAudioSession;

- (void)appDidEnterBackground;
- (void)appWillEnterForeground;
- (void)restartListeningAfterSpeech;

/// Бип "можно говорить" — высокий короткий тон.
/// Играет через тот же engine что и mic (AVAudioPlayerNode → mainMixer → output),
/// поэтому ГАРАНТИРОВАННО идёт в A2DP-очки если они подключены, а не в спикер iPhone.
/// Работает в background.
- (void)playReadyTone;

/// Бип "запрос отправлен" — низкий короткий тон.
- (void)playSubmittedTone;

@end

NS_ASSUME_NONNULL_END

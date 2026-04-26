//
//  TTSService.h
//  SmartGlasses
//
//  Сервис синтеза речи (Text-to-Speech) для воспроизведения ответов TARS.
//  Использует AVSpeechSynthesizer — аудио автоматически маршрутизируется
//  на Bluetooth-динамики очков если они подключены как BT-аудиоустройство.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@protocol TTSServiceDelegate <NSObject>
@optional
/// Вызывается когда воспроизведение ответа завершилось
- (void)ttsServiceDidFinishSpeaking;
/// Вызывается когда воспроизведение прервано (пользователь нажал стоп)
- (void)ttsServiceDidStopSpeaking;
@end

/// Сервис TTS — озвучивает текстовые ответы AI через динамики очков
@interface TTSService : NSObject

@property (nonatomic, weak, nullable) id<TTSServiceDelegate> delegate;

/// Язык озвучки (BCP-47: "ru-RU", "en-US"). По умолчанию из настроек.
@property (nonatomic, copy) NSString *language;

/// Скорость речи (0.0 — очень медленно, 1.0 — очень быстро, дефолт 0.5)
@property (nonatomic, assign) float rate;

/// YES — идёт воспроизведение
@property (nonatomic, readonly) BOOL isSpeaking;

/// Синглтон
+ (instancetype)shared;

/// Озвучить текст ответа TARS
/// @param text Чистый текст без markdown (backend уже очистил)
- (void)speakText:(NSString *)text;

/// Остановить воспроизведение немедленно
- (void)stopSpeaking;

/// Поставить воспроизведение на паузу
- (void)pauseSpeaking;

/// Возобновить воспроизведение
- (void)continueSpeaking;

/// Бип "можно говорить" — короткий Tink перед стартом записи запроса
- (void)playReadyBeep;

/// Бип "запрос отправлен" — короткий Tock после фиксации речи и отправки на сервер
- (void)playSubmittedBeep;

/// Совместимость со старым кодом — то же что playReadyBeep
- (void)playBeep;

@end

NS_ASSUME_NONNULL_END

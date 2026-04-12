//
//  GlassesSDKWrapper.h
//  SmartGlasses
//
//  Обёртка над QCSDK очков.
//  Предоставляет удобный интерфейс к возможностям очков:
//  микрофон, камера, touch-жесты, AI-функции.
//
//  ВАЖНО: ViewControllers не должны обращаться к SDK напрямую.
//  Все взаимодействия с очками — только через этот класс.
//

#import <Foundation/Foundation.h>
#import "GlassesCommand.h"

NS_ASSUME_NONNULL_BEGIN

/// Режим работы камеры/анализа изображения
typedef NS_ENUM(NSInteger, GlassesVisionMode) {
    GlassesVisionModeBlind   = 0, ///< Режим для слабовидящих — описание сцены
    GlassesVisionModeGeneral = 1, ///< Общий анализ изображения с вопросом
};

/// Делегат обёртки SDK — уведомляет о событиях очков
@protocol GlassesSDKWrapperDelegate <NSObject>

@optional

/// Вызывается при получении жеста от очков
/// @param command Модель команды с типом жеста
- (void)glassesSDKWrapperDidReceiveGesture:(GlassesCommand *)command;

/// Вызывается при получении аудиоданных (голос пользователя)
/// @param audioData Аудио в формате PCM
- (void)glassesSDKWrapperDidReceiveAudioData:(NSData *)audioData;

/// Вызывается при получении текстового сообщения от AI-чата очков
/// @param message Распознанный или сгенерированный текст
- (void)glassesSDKWrapperDidReceiveAITextMessage:(NSString *)message;

/// Вызывается при изменении уровня заряда батареи
/// @param level Уровень заряда (0–100)
/// @param isCharging YES — очки заряжаются
- (void)glassesSDKWrapperDidUpdateBatteryLevel:(NSInteger)level isCharging:(BOOL)isCharging;

/// Вызывается при предупреждении о низком заряде
/// @param level Текущий уровень заряда
- (void)glassesSDKWrapperDidReceiveLowBatteryWarning:(NSInteger)level;

/// Вызывается при ошибке AI-обработки
/// @param error Описание ошибки
- (void)glassesSDKWrapperDidFailWithError:(NSError *)error;

@end

/// Обёртка над QCSDK для работы с возможностями очков
@interface GlassesSDKWrapper : NSObject

/// Делегат для получения событий от очков
@property (nonatomic, weak, nullable) id<GlassesSDKWrapperDelegate> delegate;

/// Режим анализа изображений (по умолчанию: GlassesVisionModeBlind)
@property (nonatomic, assign) GlassesVisionMode visionMode;

/// Вопрос для общего режима анализа (используется при GlassesVisionModeGeneral)
@property (nonatomic, copy, nullable) NSString *visionQuestion;

/// YES — SDK активен и перехватывает события
@property (nonatomic, assign) BOOL isActive;

/// Единственный экземпляр синглтона
+ (instancetype)shared;

/// Настроить SDK после подключения очков
/// Вызывать после успешного соединения через BluetoothManager
- (void)setupSDK;

/// Остановить SDK при отключении очков
- (void)teardownSDK;

/// Остановить текущий AI-чат
- (void)stopAIChat;

/// Конвертировать аудио из Opus в PCM
/// @param opusData Аудио в формате Opus
/// @param completion Блок завершения с PCM-данными или ошибкой
- (void)convertOpusAudioToPCM:(NSData *)opusData
                   completion:(void (^)(NSData * _Nullable pcmData, NSError * _Nullable error))completion;

@end

NS_ASSUME_NONNULL_END

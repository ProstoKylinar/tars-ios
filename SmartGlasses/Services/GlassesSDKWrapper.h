//
//  GlassesSDKWrapper.h
//  SmartGlasses
//
//  Центральный координатор TARS. Обёртка над QCSDK.
//
//  Полный пайплайн внутри этого класса:
//  жест/hotword → STT очков → GatewayService → TTSService → очки
//
//  ViewControllers видят только делегат для UI-обновлений.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Режим запроса к серверу (переключается жестами)
typedef NS_ENUM(NSInteger, TARSRequestMode) {
    TARSRequestModeChat        = 0, ///< Прямой AI-чат (SingleTap / hotword)
    TARSRequestModeWebSearch   = 1, ///< Поиск в интернете + AI (LongPress)
    TARSRequestModeTranslate   = 2, ///< Перевод речи (TripleTap)
    TARSRequestModeVision      = 3, ///< Анализ кадра с камеры (DoubleTap)
};

/// Режим анализа изображений (настраивается в SettingsViewController)
typedef NS_ENUM(NSInteger, GlassesVisionMode) {
    GlassesVisionModeBlind   = 0, ///< Описание для слабовидящих (mode="blind")
    GlassesVisionModeGeneral = 1, ///< Общий анализ сцены (mode="general")
};

@protocol GlassesSDKWrapperDelegate <NSObject>
@optional

/// Вызывается когда очки подключены и SDK готов
- (void)glassesSDKWrapperDidActivate;

/// Вызывается когда очки отключены
- (void)glassesSDKWrapperDidDeactivate;

/// Вызывается при смене режима запроса (для обновления UI)
- (void)glassesSDKWrapperDidChangeMode:(TARSRequestMode)mode;

/// Вызывается когда TARS начал обрабатывать запрос (для анимации в UI)
- (void)glassesSDKWrapperDidStartProcessing;

/// Вызывается когда TARS закончил отвечать (для остановки анимации)
- (void)glassesSDKWrapperDidFinishProcessing;

/// Уровень заряда батареи очков
- (void)glassesSDKWrapperDidUpdateBatteryLevel:(NSInteger)level isCharging:(BOOL)isCharging;

/// Предупреждение о низком заряде
- (void)glassesSDKWrapperDidReceiveLowBatteryWarning:(NSInteger)level;

/// Критическая ошибка SDK (отвязка устройства и т.п.)
- (void)glassesSDKWrapperDidFailWithError:(NSError *)error;

/// Вызывается после успешного сохранения фото с очков на диск
- (void)glassesSDKWrapperDidSavePhoto;

@end

@interface GlassesSDKWrapper : NSObject

@property (nonatomic, weak, nullable) id<GlassesSDKWrapperDelegate> delegate;

/// Текущий режим запроса
@property (nonatomic, assign, readonly) TARSRequestMode currentMode;

/// Исходный язык перевода ("auto" = определить автоматически). Сохраняется в NSUserDefaults.
@property (nonatomic, copy) NSString *translateFromLang;

/// Язык перевода (цель, например "ru"). Берётся из NSUserDefaults.
@property (nonatomic, copy) NSString *translateToLang;

/// Режим анализа изображений (по умолчанию blind). Сохраняется в NSUserDefaults.
@property (nonatomic, assign) GlassesVisionMode visionMode;

/// Синглтон
+ (instancetype)shared;

/// Настроить SDK после подключения очков (вызывает BluetoothManager)
- (void)setupSDK;

/// Деактивировать SDK при отключении очков
- (void)teardownSDK;

/// Принудительно запустить голосовой запрос (вызывается из TARSHotwordDetector)
- (void)activateVoiceInput;

/// Остановить текущее воспроизведение ответа
- (void)stopCurrentResponse;

/// Запустить действие выбранного режима из UI (чипы на главном экране).
/// Chat/Search/Translate → устанавливает режим + активирует голосовой ввод.
/// Vision → устанавливает режим + делает фото с очков.
/// Возвращает NO если очки не подключены или уже занято.
- (BOOL)triggerAction:(TARSRequestMode)mode;

@end

NS_ASSUME_NONNULL_END

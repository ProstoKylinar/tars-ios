//
//  RUAIBridge.h
//  QCSDKDemo
//
//  Мост между QCSDK (очки) и RU_META_SERVICE (бэкенд).
//
//  Логика работы:
//  ┌─────────────┐   BLE    ┌──────────────┐   HTTP   ┌─────────────────┐
//  │   Очки      │ ───────► │  RUAIBridge  │ ───────► │ RU_META_SERVICE │
//  │  (QCSDK)    │          │              │ ◄─────── │  /chat          │
//  │             │ ◄─────── │  (этот файл) │  ответ  │  /vision        │
//  └─────────────┘  голос   └──────────────┘          │  /web_search    │
//                   TTS                               └─────────────────┘
//
//  Поддерживаемые сценарии:
//  1. Голосовой чат: очки записывают голос → opus → PCM → STT → /chat → TTS → очки
//  2. AI-фото: очки делают снимок → /vision (blind/general) → TTS → очки
//  3. Текстовый запрос: текст от очков → /chat или /web_search → TTS → очки
//

#import <Foundation/Foundation.h>
#import <QCSDK/QCSDKManager.h>
#import "RUMetaAPIService.h"

NS_ASSUME_NONNULL_BEGIN

/// Делегат моста — уведомляет о событиях AI-обработки
@protocol RUAIBridgeDelegate <NSObject>
@optional

/// Вызывается когда мост начал обработку запроса к RU_META_SERVICE
- (void)ruAIBridgeDidStartProcessing;

/// Вызывается когда получен текстовый ответ от RU_META_SERVICE
/// @param text Текст ответа (готов для TTS)
/// @param mode Режим: "chat" | "vision" | "web_search"
- (void)ruAIBridgeDidReceiveResponse:(NSString *)text mode:(NSString *)mode;

/// Вызывается при ошибке обработки
/// @param error Описание ошибки
- (void)ruAIBridgeDidFailWithError:(NSString *)error;

/// Вызывается когда мост завершил обработку (успех или ошибка)
- (void)ruAIBridgeDidFinishProcessing;

@end

/// Мост между QCSDK и RU_META_SERVICE.
/// Реализует QCSDKManagerDelegate для перехвата AI-событий от очков.
@interface RUAIBridge : NSObject <QCSDKManagerDelegate>

/// Делегат для получения уведомлений о результатах
@property (nonatomic, weak, nullable) id<RUAIBridgeDelegate> delegate;

/// Режим анализа изображений. По умолчанию: RUVisionModeBlind
@property (nonatomic, assign) RUVisionMode visionMode;

/// Вопрос для режима general (если nil — используется описание по умолчанию)
@property (nonatomic, copy, nullable) NSString *visionQuestion;

/// YES — мост активен и перехватывает AI-события. По умолчанию: YES
@property (nonatomic, assign) BOOL isEnabled;

/// YES — идёт обработка запроса
@property (nonatomic, assign, readonly) BOOL isProcessing;

+ (instancetype)shared;

/// Настроить мост и подключить к QCSDKManager
/// Вызывать после инициализации QCSDKManager
- (void)setupWithSDKManager:(QCSDKManager *)manager;

/// Отправить текстовый запрос напрямую (без голоса)
/// @param text Текст запроса
- (void)sendTextQuery:(NSString *)text;

/// Отправить поисковый запрос
/// @param query Поисковый запрос
- (void)sendWebSearchQuery:(NSString *)query;

/// Отменить текущий запрос
- (void)cancelCurrentRequest;

@end

NS_ASSUME_NONNULL_END

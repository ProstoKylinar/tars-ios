//
//  GatewayResponse.h
//  SmartGlasses
//
//  Модель ответа от gateway-backend.
//  Используется для типизированной обработки ответов сервера.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Статус ответа сервера
typedef NS_ENUM(NSInteger, GatewayResponseStatus) {
    GatewayResponseStatusOk      = 0,  ///< Успешный ответ
    GatewayResponseStatusError   = 1,  ///< Ошибка сервера
    GatewayResponseStatusTimeout = 2,  ///< Таймаут
    GatewayResponseStatusUnknown = 99, ///< Неизвестный статус
};

/// Типизированная модель ответа от gateway-backend
@interface GatewayResponse : NSObject

/// HTTP-статус код ответа
@property (nonatomic, assign) NSInteger httpStatusCode;

/// Статус ответа в виде перечисления
@property (nonatomic, assign) GatewayResponseStatus status;

/// Сырые данные ответа в виде словаря (из JSON)
@property (nonatomic, strong, nullable) NSDictionary *rawData;

/// Версия сервера (из /status)
@property (nonatomic, copy, nullable) NSString *serverVersion;

/// Временная метка ответа сервера
@property (nonatomic, strong, nullable) NSDate *timestamp;

/// Текстовый ответ (если есть)
@property (nonatomic, copy, nullable) NSString *textResponse;

/// Ошибка (если запрос завершился неудачей)
@property (nonatomic, strong, nullable) NSError *error;

/// YES — ответ успешный
@property (nonatomic, assign, readonly) BOOL isSuccess;

/// Создаёт объект ответа из словаря JSON
/// @param dict Словарь, полученный из JSON-ответа
/// @param httpCode HTTP-код ответа
+ (instancetype)responseFromDictionary:(nullable NSDictionary *)dict httpCode:(NSInteger)httpCode;

/// Создаёт объект ответа об ошибке
/// @param error Объект ошибки
+ (instancetype)responseWithError:(NSError *)error;

@end

NS_ASSUME_NONNULL_END

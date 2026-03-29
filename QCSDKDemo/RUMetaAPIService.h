//
//  RUMetaAPIService.h
//  QCSDKDemo
//
//  Сервис для работы с RU_META_SERVICE бэкендом.
//  Заменяет встроенный AI очков на внешний сервис.
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Режим анализа изображения
typedef NS_ENUM(NSInteger, RUVisionMode) {
    /// Режим для незрячих: описывает пространство, препятствия, навигацию
    RUVisionModeBlind = 0,
    /// Обычный режим: отвечает на вопрос по картинке или описывает содержимое
    RUVisionModeGeneral = 1,
};

/// Источник из web_search ответа
@interface RUSearchSource : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *url;
@end

/// Единый ответ от RU_META_SERVICE
@interface RUMetaAPIResponse : NSObject
/// YES — успех, NO — ошибка
@property (nonatomic, assign) BOOL ok;
/// Режим: "chat" | "web_search" | "vision"
@property (nonatomic, copy) NSString *mode;
/// Текст ответа (при ok=YES)
@property (nonatomic, copy, nullable) NSString *text;
/// Описание ошибки (при ok=NO)
@property (nonatomic, copy, nullable) NSString *error;
/// Источники (только для web_search)
@property (nonatomic, strong, nullable) NSArray<RUSearchSource *> *sources;
@end

/// HTTP-сервис для запросов к RU_META_SERVICE
@interface RUMetaAPIService : NSObject

/// Базовый URL сервера. По умолчанию: http://127.0.0.1:8000
@property (nonatomic, copy) NSString *baseURL;

/// Язык ответов. По умолчанию: "ru"
@property (nonatomic, copy) NSString *lang;

/// Таймаут запросов в секундах. По умолчанию: 65
@property (nonatomic, assign) NSTimeInterval timeout;

+ (instancetype)shared;

/// Голосовой чат — отправить текстовый вопрос, получить краткий ответ
/// @param text Текст вопроса
/// @param completion Блок с ответом или ошибкой
- (void)chatWithText:(NSString *)text
          completion:(void (^)(RUMetaAPIResponse * _Nullable response, NSError * _Nullable error))completion;

/// Поиск в интернете с AI-обработкой результатов
/// @param query Поисковый запрос
/// @param completion Блок с ответом (включая sources) или ошибкой
- (void)webSearchWithQuery:(NSString *)query
                completion:(void (^)(RUMetaAPIResponse * _Nullable response, NSError * _Nullable error))completion;

/// Анализ изображения с камеры очков
/// @param imageData Данные изображения (JPEG/PNG)
/// @param mode Режим анализа (blind / general)
/// @param question Вопрос по картинке (только для general, может быть nil)
/// @param completion Блок с ответом или ошибкой
- (void)analyzeImageData:(NSData *)imageData
                    mode:(RUVisionMode)mode
                question:(nullable NSString *)question
              completion:(void (^)(RUMetaAPIResponse * _Nullable response, NSError * _Nullable error))completion;

/// Проверка доступности сервера
/// @param completion YES — сервер доступен, NO — недоступен
- (void)healthCheckWithCompletion:(void (^)(BOOL isAvailable))completion;

@end

NS_ASSUME_NONNULL_END

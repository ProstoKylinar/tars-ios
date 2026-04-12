//
//  GatewayService.h
//  SmartGlasses
//
//  Сервис для взаимодействия с gateway-backend.
//  Реализует все эндпоинты API через URLSession без сторонних зависимостей.
//
//  Base URL берётся из Info.plist (ключ GatewayBaseURL) или используется дефолтный.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Base URL для gateway-backend (дефолт для разработки)
#define kGatewayBaseURL @"http://localhost:8000"

/// Сервис для работы с gateway-backend API
@interface GatewayService : NSObject

/// JWT-токен авторизации (устанавливается после authenticate)
@property (nonatomic, copy, nullable) NSString *authToken;

/// Base URL сервера (берётся из Info.plist или kGatewayBaseURL)
@property (nonatomic, copy, readonly) NSString *baseURL;

/// Единственный экземпляр синглтона
+ (instancetype)shared;

#pragma mark - Статус

/// Проверка доступности сервера
/// @param completion Блок с результатом: ok — сервер отвечает, version — версия сервера
- (void)getStatusWithCompletion:(void (^)(BOOL ok, NSString * _Nullable version))completion;

#pragma mark - Авторизация

/// Аутентификация устройства по device_id
/// Сохраняет полученный токен в authToken
/// @param deviceId Уникальный идентификатор устройства
/// @param completion Блок с токеном или ошибкой
- (void)authenticateDeviceId:(NSString *)deviceId
                  completion:(void (^)(NSString * _Nullable token, NSError * _Nullable error))completion;

#pragma mark - Отправка данных

/// Отправка аудиозаписи на сервер
/// POST /api/v1/audio — body: {"audio_data": "base64", "duration_ms": N}
/// @param audioData Аудиоданные (будут base64-кодированы)
/// @param duration Длительность в миллисекундах
/// @param completion Блок с ответом сервера или ошибкой
- (void)sendAudioData:(NSData *)audioData
           durationMs:(NSInteger)duration
           completion:(void (^)(NSDictionary * _Nullable response, NSError * _Nullable error))completion;

/// Отправка изображения с камеры на сервер
/// POST /api/v1/image — body: {"image_data": "base64", "width": N, "height": N}
/// @param imageData Данные изображения (будут base64-кодированы)
/// @param width Ширина изображения в пикселях
/// @param height Высота изображения в пикселях
/// @param completion Блок с ответом сервера или ошибкой
- (void)sendImageData:(NSData *)imageData
                width:(NSInteger)width
               height:(NSInteger)height
           completion:(void (^)(NSDictionary * _Nullable response, NSError * _Nullable error))completion;

/// Отправка команды жеста на сервер
/// POST /api/v1/command — body: {"gesture": "tap", "metadata": {}}
/// @param gesture Строка жеста: "tap", "swipe_left", "swipe_right", "hold"
/// @param metadata Дополнительные метаданные жеста
/// @param completion Блок с ответом сервера или ошибкой
- (void)sendCommand:(NSString *)gesture
           metadata:(NSDictionary *)metadata
         completion:(void (^)(NSDictionary * _Nullable response, NSError * _Nullable error))completion;

@end

NS_ASSUME_NONNULL_END

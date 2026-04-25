//
//  GatewayService.h
//  SmartGlasses
//
//  HTTP-клиент к TARS Gateway (gateway-backend).
//  Все запросы — через URLSession без сторонних библиотек.
//  Base URL: Info.plist[GatewayBaseURL] или http://localhost:8000
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface GatewayService : NSObject

/// JWT-токен (устанавливается после authenticateDeviceId:)
@property (nonatomic, copy, nullable) NSString *authToken;

/// Base URL сервера (из Info.plist или дефолт)
@property (nonatomic, copy, readonly) NSString *baseURL;

/// Синглтон
+ (instancetype)shared;

#pragma mark - Статус

/// Проверка доступности сервера (GET /api/v1/status)
/// Вызывать при надевании очков (Wear event)
- (void)getStatusWithCompletion:(void (^)(BOOL ok, NSString * _Nullable version))completion;

#pragma mark - Авторизация

/// Получить JWT-токен по MAC-адресу очков (POST /api/v1/auth/token)
/// Токен сохраняется в authToken и NSUserDefaults
/// @param deviceId MAC-адрес очков ("AA:BB:CC:DD:EE:FF")
- (void)authenticateDeviceId:(NSString *)deviceId
                  completion:(void (^)(NSString * _Nullable token, NSError * _Nullable error))completion;

#pragma mark - AI запросы

/// AI-чат: отправить текст от STT очков (POST /api/v1/chat)
/// @param text  Текст распознанный очками (от didReceiveAIChatTextMessage:)
/// @param mode  "chat" — прямой ответ LLM | "web_search" — поиск + LLM
/// @param completion Чистый текст ответа для TTSService
- (void)sendChatText:(NSString *)text
                mode:(NSString *)mode
          completion:(void (^)(NSString * _Nullable answer, NSError * _Nullable error))completion;

/// Vision: отправить JPEG-кадр с камеры очков (POST /api/v1/vision)
/// @param imageJPEG Собранный JPEG из чанков didReceiveAIChatImageDataChunkAtIndex:
/// @param mode      "blind" — навигация | "general" — общее описание
/// @param completion Текстовое описание для TTSService
- (void)sendVisionImage:(NSData *)imageJPEG
                   mode:(NSString *)mode
             completion:(void (^)(NSString * _Nullable description, NSError * _Nullable error))completion;

// Анализ изображения с голосовым вопросом (general mode)
- (void)sendVisionImage:(NSData *)imageJPEG
                   mode:(NSString *)mode
               question:(nullable NSString *)question
             completion:(void(^)(NSString *description, NSError *error))completion;

/// Перевод: распознанный текст → перевод (POST /api/v1/translate)
/// @param text     Исходный текст от STT очков
/// @param fromLang Язык оригинала ("auto" — определить автоматически)
/// @param toLang   Язык перевода (из SettingsViewController, дефолт "ru")
/// @param completion Переведённый текст для TTSService
- (void)translateText:(NSString *)text
             fromLang:(NSString *)fromLang
               toLang:(NSString *)toLang
           completion:(void (^)(NSString * _Nullable translation, NSError * _Nullable error))completion;

#pragma mark - Управление запросами

/// Отменить текущий активный HTTP-запрос (при прерывании пользователем)
- (void)cancelCurrentRequest;

@end

NS_ASSUME_NONNULL_END

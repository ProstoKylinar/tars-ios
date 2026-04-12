//
//  GatewayService.m
//  SmartGlasses
//
//  Реализация сервиса для работы с gateway-backend API.
//  Использует URLSession для всех сетевых запросов.
//  Авторизация: Bearer JWT в заголовке Authorization.
//

#import "GatewayService.h"

/// Таймаут сетевых запросов (секунды)
static const NSTimeInterval kRequestTimeout = 30.0;

@interface GatewayService ()

/// URLSession для сетевых запросов
@property (nonatomic, strong) NSURLSession *urlSession;

/// Base URL сервера (внутренний, с возможностью записи)
@property (nonatomic, copy, readwrite) NSString *baseURL;

@end

@implementation GatewayService

#pragma mark - Синглтон

+ (instancetype)shared {
    static GatewayService *_instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        _instance = [[GatewayService alloc] init];
    });
    return _instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        // Конфигурируем URLSession
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration defaultSessionConfiguration];
        config.timeoutIntervalForRequest = kRequestTimeout;
        config.timeoutIntervalForResource = kRequestTimeout;
        _urlSession = [NSURLSession sessionWithConfiguration:config];

        // Получаем Base URL из Info.plist или используем дефолтный
        NSString *plistURL = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"GatewayBaseURL"];
        _baseURL = (plistURL.length > 0) ? plistURL : kGatewayBaseURL;

        NSLog(@"[GatewayService] Инициализирован, Base URL: %@", _baseURL);
    }
    return self;
}

#pragma mark - Статус сервера

- (void)getStatusWithCompletion:(void (^)(BOOL ok, NSString * _Nullable version))completion {
    NSURL *url = [self urlForPath:@"/api/v1/status"];
    NSMutableURLRequest *request = [self requestWithURL:url method:@"GET" body:nil];

    // GET /api/v1/status не требует авторизации, но добавляем токен если есть
    [self addAuthHeaderIfNeeded:request];

    NSLog(@"[GatewayService] GET /api/v1/status");

    [self executeRequest:request completion:^(NSDictionary *response, NSError *error) {
        if (error || !response) {
            NSLog(@"[GatewayService] Ошибка /status: %@", error.localizedDescription);
            if (completion) completion(NO, nil);
            return;
        }

        NSString *status = response[@"status"];
        NSString *version = response[@"version"];
        BOOL ok = [status isEqualToString:@"ok"];

        NSLog(@"[GatewayService] Статус сервера: %@, версия: %@", status, version ?: @"—");
        if (completion) completion(ok, version);
    }];
}

#pragma mark - Авторизация

- (void)authenticateDeviceId:(NSString *)deviceId
                  completion:(void (^)(NSString * _Nullable token, NSError * _Nullable error))completion {
    if (!deviceId.length) {
        NSError *error = [self errorWithMessage:@"device_id не может быть пустым" code:-1];
        if (completion) completion(nil, error);
        return;
    }

    NSURL *url = [self urlForPath:@"/api/v1/auth/token"];
    NSDictionary *body = @{@"device_id": deviceId};
    NSMutableURLRequest *request = [self requestWithURL:url method:@"POST" body:body];

    // /auth/token не требует токена авторизации
    NSLog(@"[GatewayService] POST /api/v1/auth/token (device_id: %@)", deviceId);

    [self executeRequest:request completion:^(NSDictionary *response, NSError *error) {
        if (error) {
            NSLog(@"[GatewayService] Ошибка аутентификации: %@", error.localizedDescription);
            if (completion) completion(nil, error);
            return;
        }

        NSString *token = response[@"token"];
        if (!token.length) {
            NSError *parseError = [self errorWithMessage:@"Токен не найден в ответе сервера" code:-2];
            if (completion) completion(nil, parseError);
            return;
        }

        // Сохраняем токен для дальнейших запросов
        self.authToken = token;
        NSLog(@"[GatewayService] Аутентификация успешна, токен получен");
        if (completion) completion(token, nil);
    }];
}

#pragma mark - Отправка данных

- (void)sendAudioData:(NSData *)audioData
           durationMs:(NSInteger)duration
           completion:(void (^)(NSDictionary * _Nullable response, NSError * _Nullable error))completion {
    if (!audioData.length) {
        if (completion) completion(nil, [self errorWithMessage:@"Аудиоданные пусты" code:-1]);
        return;
    }

    NSURL *url = [self urlForPath:@"/api/v1/audio"];

    // Кодируем аудио в base64
    NSString *base64Audio = [audioData base64EncodedStringWithOptions:0];
    NSDictionary *body = @{
        @"audio_data": base64Audio,
        @"duration_ms": @(duration)
    };

    NSMutableURLRequest *request = [self requestWithURL:url method:@"POST" body:body];
    [self addAuthHeaderIfNeeded:request];

    NSLog(@"[GatewayService] POST /api/v1/audio (%lu байт, %ld мс)", (unsigned long)audioData.length, (long)duration);

    [self executeRequest:request completion:completion];
}

- (void)sendImageData:(NSData *)imageData
                width:(NSInteger)width
               height:(NSInteger)height
           completion:(void (^)(NSDictionary * _Nullable response, NSError * _Nullable error))completion {
    if (!imageData.length) {
        if (completion) completion(nil, [self errorWithMessage:@"Данные изображения пусты" code:-1]);
        return;
    }

    NSURL *url = [self urlForPath:@"/api/v1/image"];

    // Кодируем изображение в base64
    NSString *base64Image = [imageData base64EncodedStringWithOptions:0];
    NSDictionary *body = @{
        @"image_data": base64Image,
        @"width": @(width),
        @"height": @(height)
    };

    NSMutableURLRequest *request = [self requestWithURL:url method:@"POST" body:body];
    [self addAuthHeaderIfNeeded:request];

    NSLog(@"[GatewayService] POST /api/v1/image (%ldx%ld, %lu байт)", (long)width, (long)height, (unsigned long)imageData.length);

    [self executeRequest:request completion:completion];
}

- (void)sendCommand:(NSString *)gesture
           metadata:(NSDictionary *)metadata
         completion:(void (^)(NSDictionary * _Nullable response, NSError * _Nullable error))completion {
    if (!gesture.length) {
        if (completion) completion(nil, [self errorWithMessage:@"Жест не указан" code:-1]);
        return;
    }

    NSURL *url = [self urlForPath:@"/api/v1/command"];
    NSDictionary *body = @{
        @"gesture": gesture,
        @"metadata": metadata ?: @{}
    };

    NSMutableURLRequest *request = [self requestWithURL:url method:@"POST" body:body];
    [self addAuthHeaderIfNeeded:request];

    NSLog(@"[GatewayService] POST /api/v1/command (gesture: %@)", gesture);

    [self executeRequest:request completion:completion];
}

#pragma mark - Вспомогательные методы

/// Создаёт NSURL для заданного пути API
- (NSURL *)urlForPath:(NSString *)path {
    NSString *urlString = [self.baseURL stringByAppendingString:path];
    return [NSURL URLWithString:urlString];
}

/// Создаёт NSMutableURLRequest с заголовками JSON и телом запроса
- (NSMutableURLRequest *)requestWithURL:(NSURL *)url method:(NSString *)method body:(nullable NSDictionary *)body {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = method;
    request.timeoutInterval = kRequestTimeout;

    // Устанавливаем заголовки JSON
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];

    // Сериализуем тело запроса
    if (body) {
        NSError *jsonError = nil;
        NSData *bodyData = [NSJSONSerialization dataWithJSONObject:body options:0 error:&jsonError];
        if (jsonError) {
            NSLog(@"[GatewayService] Ошибка сериализации JSON: %@", jsonError.localizedDescription);
        } else {
            request.HTTPBody = bodyData;
        }
    }

    return request;
}

/// Добавляет заголовок Authorization: Bearer {token} если токен установлен
- (void)addAuthHeaderIfNeeded:(NSMutableURLRequest *)request {
    if (self.authToken.length > 0) {
        NSString *authHeader = [NSString stringWithFormat:@"Bearer %@", self.authToken];
        [request setValue:authHeader forHTTPHeaderField:@"Authorization"];
    }
}

/// Выполняет сетевой запрос и возвращает распарсенный JSON или ошибку
- (void)executeRequest:(NSURLRequest *)request
            completion:(void (^)(NSDictionary * _Nullable response, NSError * _Nullable error))completion {

    NSURLSessionDataTask *task = [self.urlSession dataTaskWithRequest:request
                                                   completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            // Обрабатываем сетевую ошибку
            if (error) {
                NSLog(@"[GatewayService] Сетевая ошибка: %@", error.localizedDescription);
                if (completion) completion(nil, error);
                return;
            }

            // Проверяем HTTP-статус
            NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;
            NSInteger statusCode = httpResponse.statusCode;

            if (statusCode < 200 || statusCode >= 300) {
                NSString *message = [NSString stringWithFormat:@"HTTP %ld: %@",
                                     (long)statusCode,
                                     [NSHTTPURLResponse localizedStringForStatusCode:statusCode]];
                NSLog(@"[GatewayService] HTTP ошибка: %@", message);
                NSError *httpError = [self errorWithMessage:message code:statusCode];
                if (completion) completion(nil, httpError);
                return;
            }

            // Парсим JSON
            if (!data.length) {
                if (completion) completion(@{}, nil);
                return;
            }

            NSError *parseError = nil;
            NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data
                                                                 options:0
                                                                   error:&parseError];
            if (parseError) {
                NSLog(@"[GatewayService] Ошибка парсинга JSON: %@", parseError.localizedDescription);
                if (completion) completion(nil, parseError);
                return;
            }

            if (completion) completion(json, nil);
        });
    }];

    [task resume];
}

/// Создаёт NSError с заданным сообщением и кодом
- (NSError *)errorWithMessage:(NSString *)message code:(NSInteger)code {
    return [NSError errorWithDomain:@"GatewayService"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

@end

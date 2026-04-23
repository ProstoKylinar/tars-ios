//
//  GatewayService.m
//  SmartGlasses
//
//  HTTP-клиент к TARS Gateway. URLSession + JSON, без сторонних библиотек.
//  Обменивается только текстом и изображениями — аудио не передаётся.
//

#import "GatewayService.h"

static NSString *const kAuthTokenKey = @"TARSAuthToken";

@interface GatewayService ()
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, copy, readwrite) NSString *baseURL;
/// Текущая активная задача (чтобы её можно было отменить)
@property (nonatomic, strong, nullable) NSURLSessionDataTask *currentTask;
@end

@implementation GatewayService

#pragma mark - Инициализация

+ (instancetype)shared {
    static GatewayService *_instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ _instance = [[GatewayService alloc] init]; });
    return _instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        NSString *plistURL = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"GatewayBaseURL"];
        _baseURL = plistURL.length > 0 ? plistURL : @"http://localhost:8000";

        // Восстанавливаем токен между запусками приложения
        _authToken = [[NSUserDefaults standardUserDefaults] stringForKey:kAuthTokenKey];

        NSURLSessionConfiguration *config = [NSURLSessionConfiguration defaultSessionConfiguration];
        config.timeoutIntervalForRequest  = 60.0;   // AI может думать дольше 30с
        config.timeoutIntervalForResource = 120.0;
        _session = [NSURLSession sessionWithConfiguration:config];

        NSLog(@"[GatewayService] URL: %@, токен: %@", _baseURL, _authToken ? @"есть" : @"нет");
    }
    return self;
}

#pragma mark - Статус

- (void)getStatusWithCompletion:(void (^)(BOOL ok, NSString * _Nullable version))completion {
    NSMutableURLRequest *req = [self GET:@"/api/v1/status" authorized:NO];
    [self execute:req completion:^(NSDictionary *json, NSError *error) {
        BOOL ok = !error && [json[@"status"] isEqualToString:@"ok"];
        completion(ok, json[@"version"]);
    }];
}

#pragma mark - Авторизация

- (void)authenticateDeviceId:(NSString *)deviceId
                  completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion {
    NSMutableURLRequest *req = [self POST:@"/api/v1/auth/token"
                                     body:@{@"device_id": deviceId}
                               authorized:NO];
    [self execute:req completion:^(NSDictionary *json, NSError *error) {
        if (error) { completion(nil, error); return; }
        NSString *token = json[@"token"];
        if (token) {
            self.authToken = token;
            [[NSUserDefaults standardUserDefaults] setObject:token forKey:kAuthTokenKey];
            [[NSUserDefaults standardUserDefaults] synchronize];
            NSLog(@"[GatewayService] Токен сохранён");
        }
        completion(token, nil);
    }];
}

#pragma mark - AI запросы

- (void)sendChatText:(NSString *)text
                mode:(NSString *)mode
          completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion {
    NSMutableURLRequest *req = [self POST:@"/api/v1/chat"
                                     body:@{@"text": text, @"mode": mode, @"lang": @"ru"}
                               authorized:YES];
    [self executeExtractingText:req completion:completion];
}

- (void)sendVisionImage:(NSData *)imageJPEG
                   mode:(NSString *)mode
             completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion {
    NSString *base64 = [imageJPEG base64EncodedStringWithOptions:0];
    NSMutableURLRequest *req = [self POST:@"/api/v1/vision"
                                     body:@{@"image": base64, @"mode": mode}
                               authorized:YES];
    [self executeExtractingText:req completion:completion];
}

- (void)translateText:(NSString *)text
             fromLang:(NSString *)fromLang
               toLang:(NSString *)toLang
           completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion {
    NSMutableURLRequest *req = [self POST:@"/api/v1/translate"
                                     body:@{@"text": text, @"from_lang": fromLang, @"to_lang": toLang}
                               authorized:YES];
    [self executeExtractingText:req completion:completion];
}

#pragma mark - Приватные методы

- (NSMutableURLRequest *)GET:(NSString *)path authorized:(BOOL)authorized {
    NSURL *url = [NSURL URLWithString:[self.baseURL stringByAppendingString:path]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"GET";
    if (authorized && self.authToken) {
        [req setValue:[@"Bearer " stringByAppendingString:self.authToken]
   forHTTPHeaderField:@"Authorization"];
    }
    return req;
}

- (NSMutableURLRequest *)POST:(NSString *)path body:(NSDictionary *)body authorized:(BOOL)authorized {
    NSURL *url = [NSURL URLWithString:[self.baseURL stringByAppendingString:path]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    if (authorized && self.authToken) {
        [req setValue:[@"Bearer " stringByAppendingString:self.authToken]
   forHTTPHeaderField:@"Authorization"];
    }
    return req;
}

/// Выполняет запрос и возвращает поле "text" из ApiResponse
- (void)executeExtractingText:(NSMutableURLRequest *)req
                   completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion {
    [self execute:req completion:^(NSDictionary *json, NSError *error) {
        if (error) { completion(nil, error); return; }
        if ([json[@"ok"] isEqual:@NO]) {
            NSString *msg = json[@"error"] ?: @"Ошибка сервера";
            completion(nil, [NSError errorWithDomain:@"GatewayService" code:500
                                           userInfo:@{NSLocalizedDescriptionKey: msg}]);
            return;
        }
        completion(json[@"text"], nil);
    }];
}

/// Базовый метод выполнения запроса
- (void)execute:(NSMutableURLRequest *)req
     completion:(void (^)(NSDictionary * _Nullable, NSError * _Nullable))completion {
    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:req
                                               completionHandler:^(NSData *data, NSURLResponse *resp, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            // Сбрасываем текущую задачу если это она и есть
            if (self.currentTask && self.currentTask.state != NSURLSessionTaskStateRunning) {
                self.currentTask = nil;
            }

            if (error) { completion(nil, error); return; }

            NSHTTPURLResponse *http = (NSHTTPURLResponse *)resp;
            if (http.statusCode == 401) {
                // Токен истёк — сбрасываем
                self.authToken = nil;
                [[NSUserDefaults standardUserDefaults] removeObjectForKey:kAuthTokenKey];
                completion(nil, [NSError errorWithDomain:@"GatewayService" code:401
                                               userInfo:@{NSLocalizedDescriptionKey: @"Токен истёк"}]);
                return;
            }

            NSError *jsonErr;
            NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonErr];
            if (jsonErr) {
                NSLog(@"[GatewayService] Невалидный JSON от сервера (status %ld): %@",
                      (long)http.statusCode, jsonErr.localizedDescription);
            }
            completion(json, jsonErr);
        });
    }];
    self.currentTask = task;
    [task resume];
}

- (void)cancelCurrentRequest {
    if (self.currentTask) {
        NSLog(@"[GatewayService] Отмена запроса: %@", self.currentTask.currentRequest.URL.path);
        [self.currentTask cancel];
        self.currentTask = nil;
    }
}

@end

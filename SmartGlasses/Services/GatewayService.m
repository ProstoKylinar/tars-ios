//
//  GatewayService.m
//  SmartGlasses
//

#import "GatewayService.h"

static NSString *const kAuthTokenKey = @"TARSAuthToken";

@interface GatewayService ()
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, copy, readwrite) NSString *baseURL;
@property (nonatomic, strong, nullable) NSURLSessionDataTask *currentTask;
@end

@implementation GatewayService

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
        NSString *plistURL = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"GatewayBaseURL"];
        _baseURL = plistURL.length > 0 ? plistURL : @"http://localhost:8000";

        _authToken = [[NSUserDefaults standardUserDefaults] stringForKey:kAuthTokenKey];

        NSURLSessionConfiguration *config = [NSURLSessionConfiguration defaultSessionConfiguration];
        config.timeoutIntervalForRequest  = 90.0;   // меньше nginx 120s → получаем чистый таймаут, не 504
        config.timeoutIntervalForResource = 180.0;  // vision + LLM суммарно могут занять много
        config.waitsForConnectivity = YES;
        _session = [NSURLSession sessionWithConfiguration:config];

        NSLog(@"[GatewayService] URL: %@, токен: %@", _baseURL, _authToken ? @"есть" : @"нет");
    }
    return self;
}

- (void)getStatusWithCompletion:(void (^)(BOOL ok, NSString * _Nullable version))completion {
    NSMutableURLRequest *req = [self GET:@"/api/v1/status" authorized:NO];
    [self execute:req retryCount:1 completion:^(NSDictionary *json, NSError *error) {
        BOOL ok = !error && [json[@"status"] isEqualToString:@"ok"];
        completion(ok, json[@"version"]);
    }];
}

- (void)authenticateDeviceId:(NSString *)deviceId
                  completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion {
    NSMutableURLRequest *req = [self POST:@"/api/v1/auth/token"
                                     body:@{@"device_id": deviceId}
                                authorized:NO];
    [self execute:req retryCount:1 completion:^(NSDictionary *json, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }

        NSString *token = json[@"token"];
        if (token.length > 0) {
            self.authToken = token;
            [[NSUserDefaults standardUserDefaults] setObject:token forKey:kAuthTokenKey];
            [[NSUserDefaults standardUserDefaults] synchronize];
            NSLog(@"[GatewayService] Токен сохранён");
            completion(token, nil);
        } else {
            completion(nil, [NSError errorWithDomain:@"GatewayService"
                                                code:500
                                            userInfo:@{NSLocalizedDescriptionKey: @"Токен не получен"}]);
        }
    }];
}

- (void)sendChatText:(NSString *)text
                mode:(NSString *)mode
          completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion {
    NSMutableURLRequest *req = [self POST:@"/api/v1/chat"
                                     body:@{@"text": text ?: @"", @"mode": mode ?: @"chat", @"lang": @"ru"}
                                authorized:YES];
    [self executeExtractingText:req completion:completion];
}

- (void)sendVisionImage:(NSData *)imageJPEG
                   mode:(NSString *)mode
             completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion {
    [self sendVisionImage:imageJPEG mode:mode question:nil completion:completion];
}

- (void)sendVisionImage:(NSData *)imageJPEG
                   mode:(NSString *)mode
               question:(NSString * _Nullable)question
             completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion {
    NSString *base64 = [imageJPEG base64EncodedStringWithOptions:0];
    NSMutableDictionary *body = [@{@"image": base64 ?: @"", @"mode": mode ?: @"general"} mutableCopy];
    if (question.length > 0) {
        body[@"question"] = question;
    }
    NSMutableURLRequest *req = [self POST:@"/api/v1/vision" body:body authorized:YES];
    [self executeExtractingText:req completion:completion];
}

- (void)translateText:(NSString *)text
             fromLang:(NSString *)fromLang
               toLang:(NSString *)toLang
           completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion {
    NSMutableURLRequest *req = [self POST:@"/api/v1/translate"
                                     body:@{@"text": text ?: @"",
                                            @"from_lang": fromLang ?: @"en",
                                            @"to_lang": toLang ?: @"ru"}
                                authorized:YES];
    [self executeExtractingText:req completion:completion];
}

- (NSMutableURLRequest *)GET:(NSString *)path authorized:(BOOL)authorized {
    NSURL *url = [NSURL URLWithString:[self.baseURL stringByAppendingString:path]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"GET";
    if (authorized && self.authToken.length > 0) {
        [req setValue:[@"Bearer " stringByAppendingString:self.authToken] forHTTPHeaderField:@"Authorization"];
    }
    return req;
}

- (NSMutableURLRequest *)POST:(NSString *)path body:(NSDictionary *)body authorized:(BOOL)authorized {
    NSURL *url = [NSURL URLWithString:[self.baseURL stringByAppendingString:path]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    if (authorized && self.authToken.length > 0) {
        [req setValue:[@"Bearer " stringByAppendingString:self.authToken] forHTTPHeaderField:@"Authorization"];
    }
    return req;
}

- (void)executeExtractingText:(NSMutableURLRequest *)req
                   completion:(void (^)(NSString * _Nullable, NSError * _Nullable))completion {
    [self execute:req retryCount:1 completion:^(NSDictionary *json, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }
        if ([json[@"ok"] isEqual:@NO]) {
            NSString *msg = json[@"error"] ?: @"Ошибка сервера";
            completion(nil, [NSError errorWithDomain:@"GatewayService"
                                                code:500
                                            userInfo:@{NSLocalizedDescriptionKey: msg}]);
            return;
        }
        completion(json[@"text"], nil);
    }];
}

- (void)execute:(NSMutableURLRequest *)req
     retryCount:(NSInteger)retryCount
     completion:(void (^)(NSDictionary * _Nullable, NSError * _Nullable))completion {
    if (self.currentTask && self.currentTask.state == NSURLSessionTaskStateRunning) {
        NSLog(@"[GatewayService] Отмена предыдущего запроса: %@", self.currentTask.currentRequest.URL.path);
        [self.currentTask cancel];
    }
    self.currentTask = nil;

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:req
                                                 completionHandler:^(NSData *data, NSURLResponse *resp, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;

        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.currentTask == task) {
                self.currentTask = nil;
            }

            if (error) {
                if (error.code == -1005 && retryCount > 0) {
                    NSLog(@"[GatewayService] -1005 on %@, retrying once...", req.URL.path);
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                                   dispatch_get_main_queue(), ^{
                        [self execute:req retryCount:retryCount - 1 completion:completion];
                    });
                    return;
                }
                completion(nil, error);
                return;
            }

            NSHTTPURLResponse *http = (NSHTTPURLResponse *)resp;
            if (![http isKindOfClass:[NSHTTPURLResponse class]]) {
                completion(nil, [NSError errorWithDomain:@"GatewayService"
                                                    code:-1
                                                userInfo:@{NSLocalizedDescriptionKey: @"Некорректный ответ сервера"}]);
                return;
            }

            if (http.statusCode == 401) {
                self.authToken = nil;
                [[NSUserDefaults standardUserDefaults] removeObjectForKey:kAuthTokenKey];
                completion(nil, [NSError errorWithDomain:@"GatewayService"
                                                    code:401
                                                userInfo:@{NSLocalizedDescriptionKey: @"Токен истёк"}]);
                return;
            }

            if (data.length == 0) {
                completion(nil, [NSError errorWithDomain:@"GatewayService"
                                                    code:-1
                                                userInfo:@{NSLocalizedDescriptionKey: @"Пустой ответ сервера"}]);
                return;
            }

            NSError *jsonErr = nil;
            NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonErr];
            if (jsonErr) {
                NSLog(@"[GatewayService] Невалидный JSON от сервера (status %ld): %@",
                      (long)http.statusCode, jsonErr.localizedDescription);
                completion(nil, jsonErr);
                return;
            }

            completion(json, nil);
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

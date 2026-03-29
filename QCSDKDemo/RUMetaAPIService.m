//
//  RUMetaAPIService.m
//  QCSDKDemo
//
//  Реализация HTTP-клиента для RU_META_SERVICE.
//  Эндпоинты: POST /chat, POST /vision, POST /web_search, GET /health
//

#import "RUMetaAPIService.h"

// MARK: - RUSearchSource

@implementation RUSearchSource
@end

// MARK: - RUMetaAPIResponse

@implementation RUMetaAPIResponse
@end

// MARK: - RUMetaAPIService

@interface RUMetaAPIService ()
@property (nonatomic, strong) NSURLSession *session;
@end

@implementation RUMetaAPIService

+ (instancetype)shared {
    static RUMetaAPIService *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[RUMetaAPIService alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _baseURL = @"http://127.0.0.1:8000";
        _lang = @"ru";
        _timeout = 65.0;

        NSURLSessionConfiguration *config = [NSURLSessionConfiguration defaultSessionConfiguration];
        config.timeoutIntervalForRequest = _timeout;
        config.timeoutIntervalForResource = _timeout + 10;
        _session = [NSURLSession sessionWithConfiguration:config];
    }
    return self;
}

// MARK: - Public API

- (void)chatWithText:(NSString *)text
          completion:(void (^)(RUMetaAPIResponse * _Nullable, NSError * _Nullable))completion {

    if (text.length == 0) {
        if (completion) completion(nil, [self errorWithMessage:@"text не может быть пустым"]);
        return;
    }

    NSDictionary *body = @{
        @"text": text,
        @"lang": self.lang
    };

    [self postToPath:@"/chat" body:body completion:completion];
}

- (void)webSearchWithQuery:(NSString *)query
                completion:(void (^)(RUMetaAPIResponse * _Nullable, NSError * _Nullable))completion {

    if (query.length == 0) {
        if (completion) completion(nil, [self errorWithMessage:@"query не может быть пустым"]);
        return;
    }

    NSDictionary *body = @{
        @"text": query,
        @"lang": self.lang
    };

    [self postToPath:@"/web_search" body:body completion:completion];
}

- (void)analyzeImageData:(NSData *)imageData
                    mode:(RUVisionMode)mode
                question:(nullable NSString *)question
              completion:(void (^)(RUMetaAPIResponse * _Nullable, NSError * _Nullable))completion {

    if (imageData.length == 0) {
        if (completion) completion(nil, [self errorWithMessage:@"imageData не может быть пустым"]);
        return;
    }

    // Кодируем в base64 без переносов строк (NO_WRAP аналог для iOS)
    NSString *base64 = [imageData base64EncodedStringWithOptions:0];

    NSString *modeStr = (mode == RUVisionModeBlind) ? @"blind" : @"general";

    NSMutableDictionary *body = [@{
        @"image": base64,
        @"mode": modeStr,
        @"lang": self.lang
    } mutableCopy];

    if (question.length > 0) {
        body[@"question"] = question;
    }

    [self postToPath:@"/vision" body:body completion:completion];
}

- (void)healthCheckWithCompletion:(void (^)(BOOL))completion {
    NSString *urlStr = [NSString stringWithFormat:@"%@/health", self.baseURL];
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) {
        if (completion) completion(NO);
        return;
    }

    NSURLRequest *request = [NSURLRequest requestWithURL:url
                                             cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                         timeoutInterval:10.0];

    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:request
                                                completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error) {
                NSLog(@"[RUMetaAPI] health check error: %@", error.localizedDescription);
                if (completion) completion(NO);
                return;
            }
            NSHTTPURLResponse *httpResp = (NSHTTPURLResponse *)response;
            BOOL ok = (httpResp.statusCode == 200);
            NSLog(@"[RUMetaAPI] health check: %@", ok ? @"OK" : @"FAIL");
            if (completion) completion(ok);
        });
    }];
    [task resume];
}

// MARK: - Private

- (void)postToPath:(NSString *)path
              body:(NSDictionary *)bodyDict
        completion:(void (^)(RUMetaAPIResponse * _Nullable, NSError * _Nullable))completion {

    NSString *urlStr = [NSString stringWithFormat:@"%@%@", self.baseURL, path];
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) {
        if (completion) completion(nil, [self errorWithMessage:[NSString stringWithFormat:@"Неверный URL: %@", urlStr]]);
        return;
    }

    NSError *jsonError = nil;
    NSData *bodyData = [NSJSONSerialization dataWithJSONObject:bodyDict options:0 error:&jsonError];
    if (jsonError) {
        if (completion) completion(nil, jsonError);
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:self.timeout];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    request.HTTPBody = bodyData;

    NSLog(@"[RUMetaAPI] → POST %@", path);

    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:request
                                                completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error) {
                NSLog(@"[RUMetaAPI] ✗ %@ error: %@", path, error.localizedDescription);
                if (completion) completion(nil, error);
                return;
            }

            NSHTTPURLResponse *httpResp = (NSHTTPURLResponse *)response;
            NSLog(@"[RUMetaAPI] ← %@ HTTP %ld", path, (long)httpResp.statusCode);

            if (httpResp.statusCode >= 500) {
                NSError *serverErr = [self errorWithMessage:[NSString stringWithFormat:@"Сервер вернул HTTP %ld", (long)httpResp.statusCode]];
                if (completion) completion(nil, serverErr);
                return;
            }

            NSError *parseError = nil;
            NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&parseError];
            if (parseError || ![json isKindOfClass:[NSDictionary class]]) {
                NSLog(@"[RUMetaAPI] ✗ JSON parse error: %@", parseError);
                if (completion) completion(nil, parseError ?: [self errorWithMessage:@"Неверный формат ответа"]);
                return;
            }

            RUMetaAPIResponse *apiResponse = [self parseResponse:json];
            NSLog(@"[RUMetaAPI] ✓ ok=%d text=%@", apiResponse.ok, apiResponse.text ?: apiResponse.error);
            if (completion) completion(apiResponse, nil);
        });
    }];
    [task resume];
}

- (RUMetaAPIResponse *)parseResponse:(NSDictionary *)json {
    RUMetaAPIResponse *resp = [[RUMetaAPIResponse alloc] init];

    resp.ok   = [json[@"ok"] boolValue];
    resp.mode = json[@"mode"] ?: @"";
    resp.text = json[@"text"];
    resp.error = json[@"error"];

    // Парсим sources из meta (только для web_search)
    NSDictionary *meta = json[@"meta"];
    if ([meta isKindOfClass:[NSDictionary class]]) {
        NSArray *sourcesRaw = meta[@"sources"];
        if ([sourcesRaw isKindOfClass:[NSArray class]]) {
            NSMutableArray<RUSearchSource *> *sources = [NSMutableArray array];
            for (NSDictionary *s in sourcesRaw) {
                if (![s isKindOfClass:[NSDictionary class]]) continue;
                RUSearchSource *src = [[RUSearchSource alloc] init];
                src.title = s[@"title"] ?: @"";
                src.url   = s[@"url"] ?: @"";
                [sources addObject:src];
            }
            resp.sources = [sources copy];
        }
    }

    return resp;
}

- (NSError *)errorWithMessage:(NSString *)message {
    return [NSError errorWithDomain:@"RUMetaAPIService"
                               code:-1
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

@end

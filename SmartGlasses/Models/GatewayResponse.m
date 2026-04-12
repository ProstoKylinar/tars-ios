//
//  GatewayResponse.m
//  SmartGlasses
//
//  Реализация модели ответа от gateway-backend.
//

#import "GatewayResponse.h"

@implementation GatewayResponse

+ (instancetype)responseFromDictionary:(nullable NSDictionary *)dict httpCode:(NSInteger)httpCode {
    GatewayResponse *response = [[GatewayResponse alloc] init];
    response.httpStatusCode = httpCode;
    response.rawData = dict;
    response.timestamp = [NSDate date];

    // Определяем статус по HTTP-коду
    if (httpCode >= 200 && httpCode < 300) {
        response.status = GatewayResponseStatusOk;
    } else if (httpCode == 0) {
        response.status = GatewayResponseStatusTimeout;
    } else {
        response.status = GatewayResponseStatusError;
    }

    // Извлекаем версию из ответа /status
    if (dict[@"version"]) {
        response.serverVersion = dict[@"version"];
    }

    // Извлекаем текстовый ответ если есть
    if (dict[@"text"]) {
        response.textResponse = dict[@"text"];
    } else if (dict[@"message"]) {
        response.textResponse = dict[@"message"];
    }

    return response;
}

+ (instancetype)responseWithError:(NSError *)error {
    GatewayResponse *response = [[GatewayResponse alloc] init];
    response.error = error;
    response.httpStatusCode = 0;
    response.status = GatewayResponseStatusError;
    response.timestamp = [NSDate date];
    return response;
}

- (BOOL)isSuccess {
    return self.status == GatewayResponseStatusOk && self.error == nil;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<GatewayResponse: HTTP=%ld, status=%ld, version=%@, error=%@>",
            (long)self.httpStatusCode, (long)self.status, self.serverVersion, self.error.localizedDescription];
}

@end

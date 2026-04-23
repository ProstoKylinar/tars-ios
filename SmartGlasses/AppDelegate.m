//
//  AppDelegate.m
//  SmartGlasses
//
//  Инициализирует сервисы TARS при запуске приложения.
//

#import "AppDelegate.h"
#import "TARSBluetoothManager.h"
#import "GatewayService.h"
#import "GlassesSDKWrapper.h"
#import "TTSService.h"
#import "TARSHotwordDetector.h"
#import <QCSDK/QCSDKManager.h>

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {

    NSLog(@"[AppDelegate] Запуск TARS");

    // Инициализируем синглтоны (порядок важен)
    [TARSBluetoothManager shared];
    [GatewayService shared];
    [TTSService shared];
    [GlassesSDKWrapper shared];   // подписывается на TTSService и TARSHotwordDetector

#ifdef DEBUG
    [QCSDKManager shareInstance].debug = YES;
#endif

    return YES;
}

#pragma mark - UISceneSession lifecycle

- (UISceneConfiguration *)application:(UIApplication *)application
configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession
                               options:(UISceneConnectionOptions *)options {
    return [[UISceneConfiguration alloc] initWithName:@"Default Configuration"
                                          sessionRole:connectingSceneSession.role];
}

- (void)application:(UIApplication *)application
didDiscardSceneSessions:(NSSet<UISceneSession *> *)sceneSessions {}

#pragma mark - Background sessions (для OTA-обновлений прошивки)

- (void)application:(UIApplication *)application
handleEventsForBackgroundURLSession:(NSString *)identifier
  completionHandler:(void (^)(void))completionHandler {
    [[QCSDKManager shareInstance] restoreDownloadSessionWithIdentifier:identifier
                                                     completionHandler:completionHandler];
}

@end

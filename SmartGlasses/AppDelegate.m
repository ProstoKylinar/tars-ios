//
//  AppDelegate.m
//  SmartGlasses
//
//  Реализация AppDelegate для iOS 15+.
//  Инициализирует синглтоны сервисов при запуске приложения.
//

#import "AppDelegate.h"
#import "BluetoothManager.h"
#import "GatewayService.h"
#import "GlassesSDKWrapper.h"
#import <QCSDK/QCSDKManager.h>

@interface AppDelegate ()

@end

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {

    NSLog(@"[AppDelegate] Запуск SmartGlasses приложения");

    // Инициализируем синглтоны сервисов
    [self initializeServices];

    return YES;
}

#pragma mark - UISceneSession lifecycle

- (UISceneConfiguration *)application:(UIApplication *)application
configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession
                               options:(UISceneConnectionOptions *)options {
    // Используем конфигурацию по умолчанию из Info.plist
    return [[UISceneConfiguration alloc] initWithName:@"Default Configuration"
                                          sessionRole:connectingSceneSession.role];
}

- (void)application:(UIApplication *)application
didDiscardSceneSessions:(NSSet<UISceneSession *> *)sceneSessions {
    // Очищаем ресурсы для закрытых сцен
}

#pragma mark - Инициализация сервисов

- (void)initializeServices {
    // Инициализируем Bluetooth Manager (запускает CoreBluetooth)
    BluetoothManager *btManager = [BluetoothManager shared];
    NSLog(@"[AppDelegate] BluetoothManager инициализирован: %@", btManager);

    // Инициализируем Gateway Service
    GatewayService *gatewayService = [GatewayService shared];
    NSLog(@"[AppDelegate] GatewayService инициализирован, URL: %@", gatewayService.baseURL);

    // Инициализируем обёртку SDK (не активируем до подключения очков)
    GlassesSDKWrapper *glassesWrapper = [GlassesSDKWrapper shared];
    NSLog(@"[AppDelegate] GlassesSDKWrapper инициализирован: %@", glassesWrapper);

    // Включаем отладочные логи SDK в Debug-сборках
#ifdef DEBUG
    [QCSDKManager shareInstance].debug = YES;
    NSLog(@"[AppDelegate] Режим отладки QCSDK включён");
#endif
}

#pragma mark - Background Fetch / Download Sessions

- (void)application:(UIApplication *)application
handleEventsForBackgroundURLSession:(NSString *)identifier
  completionHandler:(void (^)(void))completionHandler {
    // Передаём обработчик фонового скачивания в QCSDKManager
    // (необходимо для OTA-обновлений прошивки через WiFi)
    [[QCSDKManager shareInstance] restoreDownloadSessionWithIdentifier:identifier
                                                     completionHandler:completionHandler];
    NSLog(@"[AppDelegate] Восстановление фоновой URL-сессии: %@", identifier);
}

@end

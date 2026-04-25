//
//  SceneDelegate.m
//  SmartGlasses
//
//  Реализация SceneDelegate для iOS 15+.
//  Создаёт главное окно и настраивает корневой UINavigationController
//  с MainViewController в качестве главного экрана.
//

#import "SceneDelegate.h"
#import "MainViewController.h"
#import "OnboardingViewController.h"
#import "BluetoothManager.h"
#import "GatewayService.h"
#import "GlassesSDKWrapper.h"
#import "TARSDesign.h"

@interface SceneDelegate ()

@end

@implementation SceneDelegate

- (void)scene:(UIScene *)scene
willConnectToSession:(UISceneSession *)session
      options:(UISceneConnectionOptions *)connectionOptions {

    // Создаём UIWindow для текущей сцены
    UIWindowScene *windowScene = (UIWindowScene *)scene;
    self.window = [[UIWindow alloc] initWithWindowScene:windowScene];

    // Создаём главный ViewController с dependency injection
    MainViewController *mainVC = [[MainViewController alloc] init];

    // Внедряем зависимости через свойства (не через синглтоны в самом VC)
    mainVC.bluetoothManager = [TARSBluetoothManager shared];
    mainVC.gatewayService = [GatewayService shared];
    mainVC.glassesWrapper = [GlassesSDKWrapper shared];

    // Оборачиваем в NavigationController для поддержки навигации
    UINavigationController *navController = [[UINavigationController alloc] initWithRootViewController:mainVC];

    // Настраиваем внешний вид NavigationBar
    if (@available(iOS 15.0, *)) {
        UINavigationBarAppearance *appearance = [[UINavigationBarAppearance alloc] init];
        [appearance configureWithOpaqueBackground];
        navController.navigationBar.standardAppearance = appearance;
        navController.navigationBar.scrollEdgeAppearance = appearance;
    }

    self.window.rootViewController = navController;
    [self.window makeKeyAndVisible];

    // Показываем онбординг при первом запуске
    BOOL onboardingDone = [[NSUserDefaults standardUserDefaults] boolForKey:kTARSOnboardingDoneKey];
    if (!onboardingDone) {
        OnboardingViewController *onboarding = [[OnboardingViewController alloc] init];
        __weak UINavigationController *weakNav = navController;
        onboarding.onFinish = ^{
            [weakNav dismissViewControllerAnimated:YES completion:nil];
        };
        onboarding.modalPresentationStyle = UIModalPresentationFullScreen;
        // Небольшая задержка — окно должно появиться до презентации
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [navController presentViewController:onboarding animated:NO completion:nil];
        });
    }

    NSLog(@"[SceneDelegate] Главное окно создано, корневой VC: MainViewController");
}

- (void)sceneDidDisconnect:(UIScene *)scene {
    // Сцена отключена (например, смахнута из многозадачности)
    NSLog(@"[SceneDelegate] Сцена отключена");
}

- (void)sceneDidBecomeActive:(UIScene *)scene {
    // Приложение перешло на передний план
    NSLog(@"[SceneDelegate] Приложение активно");
}

- (void)sceneWillResignActive:(UIScene *)scene {
    // Приложение уходит в фон (например, при входящем звонке)
    NSLog(@"[SceneDelegate] Приложение теряет активность");
}

- (void)sceneWillEnterForeground:(UIScene *)scene {
    // Приложение возвращается из фона
    NSLog(@"[SceneDelegate] Приложение выходит из фона");
}

- (void)sceneDidEnterBackground:(UIScene *)scene {
    // Приложение ушло в фон — Bluetooth-соединение может быть сохранено
    NSLog(@"[SceneDelegate] Приложение в фоне (BT-соединение сохраняется)");
}

@end

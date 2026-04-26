//
//  SceneDelegate.m
//  SmartGlasses
//

#import "SceneDelegate.h"
#import "MainViewController.h"
#import "OnboardingViewController.h"
#import "BluetoothManager.h"
#import "GatewayService.h"
#import "GlassesSDKWrapper.h"
#import "TARSHotwordDetector.h"
#import "TARSDesign.h"

@implementation SceneDelegate

- (void)scene:(UIScene *)scene
willConnectToSession:(UISceneSession *)session
      options:(UISceneConnectionOptions *)connectionOptions {
    if (![scene isKindOfClass:[UIWindowScene class]]) {
        return;
    }

    UIWindowScene *windowScene = (UIWindowScene *)scene;
    self.window = [[UIWindow alloc] initWithWindowScene:windowScene];

    MainViewController *mainVC = [[MainViewController alloc] init];
    mainVC.bluetoothManager = [TARSBluetoothManager shared];
    mainVC.gatewayService = [GatewayService shared];
    mainVC.glassesWrapper = [GlassesSDKWrapper shared];

    UINavigationController *navController = [[UINavigationController alloc] initWithRootViewController:mainVC];

    if (@available(iOS 15.0, *)) {
        UINavigationBarAppearance *appearance = [[UINavigationBarAppearance alloc] init];
        [appearance configureWithOpaqueBackground];
        navController.navigationBar.standardAppearance = appearance;
        navController.navigationBar.scrollEdgeAppearance = appearance;
        navController.navigationBar.compactAppearance = appearance;
    }

    self.window.rootViewController = navController;
    [self.window makeKeyAndVisible];

    BOOL onboardingDone = [[NSUserDefaults standardUserDefaults] boolForKey:kTARSOnboardingDoneKey];
    if (!onboardingDone) {
        OnboardingViewController *onboarding = [[OnboardingViewController alloc] init];
        __weak UINavigationController *weakNav = navController;
        onboarding.onFinish = ^{
            [weakNav dismissViewControllerAnimated:YES completion:nil];
        };
        onboarding.modalPresentationStyle = UIModalPresentationFullScreen;

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [navController presentViewController:onboarding animated:NO completion:nil];
        });
    }

    NSLog(@"[SceneDelegate] Главное окно создано, корневой VC: MainViewController");
}

- (void)sceneDidBecomeActive:(UIScene *)scene {
    NSLog(@"[SceneDelegate] Приложение активно");
    [[TARSHotwordDetector shared] appWillEnterForeground];
}

- (void)sceneWillResignActive:(UIScene *)scene {
    NSLog(@"[SceneDelegate] Приложение теряет активность");
}

- (void)sceneWillEnterForeground:(UIScene *)scene {
    NSLog(@"[SceneDelegate] Приложение выходит из фона");
}

- (void)sceneDidEnterBackground:(UIScene *)scene {
    NSLog(@"[SceneDelegate] Приложение в фоне (BT-соединение сохраняется)");
    [[TARSHotwordDetector shared] appDidEnterBackground];
}

- (void)sceneDidDisconnect:(UIScene *)scene {
    NSLog(@"[SceneDelegate] Сцена отключена");
}

@end

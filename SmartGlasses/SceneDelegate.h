//
//  SceneDelegate.h
//  SmartGlasses
//
//  Делегат сцены для поддержки многооконного режима iOS 13+.
//  Управляет настройкой корневого UIWindow и главного ViewController.
//

#import <UIKit/UIKit.h>

@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>

/// Главное окно приложения
@property (strong, nonatomic) UIWindow *window;

@end

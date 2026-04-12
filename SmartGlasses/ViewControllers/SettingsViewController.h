//
//  SettingsViewController.h
//  SmartGlasses
//
//  Экран настроек приложения.
//  Позволяет настроить URL сервера, выполнить аутентификацию,
//  а также управлять параметрами очков.
//

#import <UIKit/UIKit.h>
#import "GatewayService.h"

NS_ASSUME_NONNULL_BEGIN

@interface SettingsViewController : UIViewController

/// Сервис gateway (внедряется извне)
@property (nonatomic, strong) GatewayService *gatewayService;

@end

NS_ASSUME_NONNULL_END

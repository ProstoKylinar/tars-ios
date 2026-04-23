//
//  MainViewController.h
//  SmartGlasses
//
//  Главный экран приложения.
//  Отображает статус соединения с очками (Bluetooth) и с gateway-backend.
//  Содержит только UI-логику — бизнес-логика делегирована сервисам.
//

#import <UIKit/UIKit.h>
#import "TARSBluetoothManager.h"
#import "GatewayService.h"
#import "GlassesSDKWrapper.h"

NS_ASSUME_NONNULL_BEGIN

@interface MainViewController : UIViewController

/// Bluetooth-менеджер (внедряется извне — dependency injection)
@property (nonatomic, strong) TARSBluetoothManager *bluetoothManager;

/// Сервис для работы с backend (внедряется извне)
@property (nonatomic, strong) GatewayService *gatewayService;

/// Обёртка SDK очков (внедряется извне)
@property (nonatomic, strong) GlassesSDKWrapper *glassesWrapper;

@end

NS_ASSUME_NONNULL_END

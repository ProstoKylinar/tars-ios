//
//  TARSHUDPanel.h
//  SmartGlasses
//
//  Единая телеметрийная HUD-панель (заменяет TARSCard×2 — Устройство+Сервер).
//  Слева вертикальная акцентная линия. Внутри две секции: DEVICE и LINK.
//  Поддерживает scan-line анимацию когда busy.
//

#import <UIKit/UIKit.h>
#import "TARSStatusDot.h"

NS_ASSUME_NONNULL_BEGIN

@interface TARSHUDPanel : UIView

/// Состояние индикаторов в правом верхнем углу
@property (nonatomic, assign) TARSStatusDotState deviceState;
@property (nonatomic, assign) TARSStatusDotState linkState;

/// DEVICE-секция: имя + строка статуса
@property (nonatomic, copy, nullable) NSString *deviceTitle;       // "TARS Glasses"
@property (nonatomic, copy, nullable) NSString *deviceStatusText;  // "Connected" / "Не подключены"
@property (nonatomic, strong, nullable) UIColor *deviceStatusColor;

/// Уровень заряда: 0–100, или -1 чтобы скрыть
@property (nonatomic, assign) NSInteger batteryLevel;
@property (nonatomic, assign) BOOL batteryCharging;

/// LINK-секция
@property (nonatomic, copy, nullable) NSString *linkURL;           // "api.tars-tech.ru"
@property (nonatomic, copy, nullable) NSString *linkStatusText;    // "Online · 42ms"
@property (nonatomic, strong, nullable) UIColor *linkStatusColor;

/// Запускает / останавливает scan-line анимацию (для состояния "обрабатывает")
- (void)setBusy:(BOOL)busy;

+ (instancetype)panel;

@end

NS_ASSUME_NONNULL_END

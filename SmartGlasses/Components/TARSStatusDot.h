//
//  TARSStatusDot.h
//  SmartGlasses
//
//  Пульсирующий индикатор статуса — используется в карточках и nav bar.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, TARSStatusDotState) {
    TARSStatusDotStateOff,          ///< Серый — нет данных
    TARSStatusDotStateConnected,    ///< Зелёный — подключено/OK (статичный)
    TARSStatusDotStateBusy,         ///< Синий — обрабатывает (пульсирует)
    TARSStatusDotStateError,        ///< Красный — ошибка/отключено
};

@interface TARSStatusDot : UIView

@property (nonatomic, assign) TARSStatusDotState dotState;

/// Фабрика: размер 8×8 по умолчанию
+ (instancetype)dot;

/// Фабрика: кастомный размер
+ (instancetype)dotWithSize:(CGFloat)size;

@end

NS_ASSUME_NONNULL_END

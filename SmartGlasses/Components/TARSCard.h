//
//  TARSCard.h
//  SmartGlasses
//
//  Базовая карточка TARS: тёмная, с тонкой границей.
//  Поддерживает highlight-свечение при активном состоянии.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface TARSCard : UIView

/// Контентная зона с паддингом (16pt со всех сторон)
@property (nonatomic, strong, readonly) UIView *contentView;

/// Подсвечивает границу карточки цветом (для активных состояний)
- (void)setGlowColor:(nullable UIColor *)color animated:(BOOL)animated;

/// Фабрика с правильными стилями TARS
+ (instancetype)card;

@end

NS_ASSUME_NONNULL_END

//
//  TARSPrimaryButton.h
//  SmartGlasses
//
//  Большая первичная кнопка-команда снизу экрана.
//  Слева — статус-точка, в центре — UPPERCASE заголовок с трекингом.
//  Поддерживает медленный pulse glow границы (для состояния "Establish link").
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface TARSPrimaryButton : UIControl

+ (instancetype)button;

@property (nonatomic, copy) NSString *titleText;
@property (nonatomic, strong) UIColor *dotColor;
@property (nonatomic, assign) BOOL pulsing;

@end

NS_ASSUME_NONNULL_END

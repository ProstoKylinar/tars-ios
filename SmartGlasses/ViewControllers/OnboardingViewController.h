//
//  OnboardingViewController.h
//  SmartGlasses
//
//  3-шаговый онбординг. Показывается один раз при первом запуске.
//  При завершении сохраняет флаг в NSUserDefaults и вызывает completion.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface OnboardingViewController : UIViewController

/// Вызывается когда пользователь завершил онбординг
@property (nonatomic, copy, nullable) dispatch_block_t onFinish;

@end

NS_ASSUME_NONNULL_END

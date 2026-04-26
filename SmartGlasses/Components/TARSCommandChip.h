//
//  TARSCommandChip.h
//  SmartGlasses
//
//  Командная ячейка (заменяет старый round-rect chip).
//  Активное состояние — 4 угловые засечки (HUD-маркеры) + glow.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface TARSCommandChip : UIControl

+ (instancetype)chipWithIcon:(NSString *)iconName caption:(NSString *)caption;

@property (nonatomic, copy) NSString *iconName;
@property (nonatomic, copy) NSString *caption;
@property (nonatomic, assign, getter=isActive) BOOL active;

@end

NS_ASSUME_NONNULL_END

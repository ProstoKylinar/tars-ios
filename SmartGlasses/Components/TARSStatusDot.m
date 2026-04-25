//
//  TARSStatusDot.m
//  SmartGlasses
//

#import "TARSStatusDot.h"
#import "TARSDesign.h"

static const CGFloat kDefaultSize = 8.f;
static NSString *const kPulseKey  = @"tarsPulse";

@interface TARSStatusDot ()
@property (nonatomic, strong) CALayer *glowLayer;
@end

@implementation TARSStatusDot

+ (instancetype)dot {
    return [self dotWithSize:kDefaultSize];
}

+ (instancetype)dotWithSize:(CGFloat)size {
    TARSStatusDot *d = [[TARSStatusDot alloc] initWithFrame:CGRectMake(0, 0, size, size)];
    d.layer.cornerRadius = size / 2.f;
    d.clipsToBounds = NO;
    d.dotState = TARSStatusDotStateOff;
    return d;
}

- (void)setDotState:(TARSStatusDotState)dotState {
    _dotState = dotState;
    [self _applyState];
}

- (void)_applyState {
    [self.layer removeAnimationForKey:kPulseKey];
    [self.glowLayer removeFromSuperlayer];
    self.glowLayer = nil;

    UIColor *color;
    BOOL shouldPulse = NO;

    switch (_dotState) {
        case TARSStatusDotStateConnected: color = TARS_OK;     break;
        case TARSStatusDotStateBusy:      color = TARS_ACCENT; shouldPulse = YES; break;
        case TARSStatusDotStateError:     color = TARS_ERR;    break;
        case TARSStatusDotStateOff:
        default:                          color = TARS_TEXT_MUTED; break;
    }

    self.backgroundColor = color;

    if (shouldPulse) {
        [self _addPulseWithColor:color];
    }
}

- (void)_addPulseWithColor:(UIColor *)color {
    CGFloat size = self.bounds.size.width;

    // Внешнее свечение (glow ring)
    CALayer *glow = [CALayer layer];
    glow.frame = CGRectMake(-size * 0.5f, -size * 0.5f, size * 2.f, size * 2.f);
    glow.cornerRadius = size;
    glow.backgroundColor = color.CGColor;
    glow.opacity = 0;
    [self.layer addSublayer:glow];
    self.glowLayer = glow;

    CABasicAnimation *scale = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
    scale.fromValue = @1.0;
    scale.toValue   = @2.2;

    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @0.5;
    fade.toValue   = @0.0;

    CAAnimationGroup *group = [CAAnimationGroup animation];
    group.animations    = @[scale, fade];
    group.duration      = 1.2;
    group.repeatCount   = HUGE_VALF;
    group.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];

    [glow addAnimation:group forKey:kPulseKey];

    // Сам дот тоже слегка пульсирует
    CABasicAnimation *selfFade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    selfFade.fromValue  = @1.0;
    selfFade.toValue    = @0.55;
    selfFade.duration   = 0.9;
    selfFade.autoreverses = YES;
    selfFade.repeatCount  = HUGE_VALF;
    selfFade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [self.layer addAnimation:selfFade forKey:kPulseKey];
}

- (CGSize)intrinsicContentSize {
    return self.bounds.size;
}

@end

//
//  TARSPrimaryButton.m
//  SmartGlasses
//

#import "TARSPrimaryButton.h"
#import "TARSDesign.h"

static NSString *const kPulseAnimKey = @"tars.primary.pulse";

@interface TARSPrimaryButton ()
@property (nonatomic, strong) UIView  *dot;
@property (nonatomic, strong) UILabel *label;
@end

@implementation TARSPrimaryButton

+ (instancetype)button {
    TARSPrimaryButton *b = [[TARSPrimaryButton alloc] init];
    b.translatesAutoresizingMaskIntoConstraints = NO;
    return b;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor    = TARS_RAISED;
        self.layer.cornerRadius = TARS_RADIUS;
        self.layer.borderWidth  = TARS_BORDER_W;
        self.layer.borderColor  = TARS_BORDER.CGColor;

        _dot = [[UIView alloc] init];
        _dot.translatesAutoresizingMaskIntoConstraints = NO;
        _dot.backgroundColor = TARS_TEXT_MUTED;
        _dot.layer.cornerRadius = 4;
        _dot.userInteractionEnabled = NO;
        [self addSubview:_dot];

        _label = [[UILabel alloc] init];
        _label.translatesAutoresizingMaskIntoConstraints = NO;
        _label.textColor = TARS_TEXT;
        _label.textAlignment = NSTextAlignmentCenter;
        _label.font = TARS_FONT_PRIMARY;
        _label.userInteractionEnabled = NO;
        [self addSubview:_label];

        [NSLayoutConstraint activateConstraints:@[
            [_dot.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_dot.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:18],
            [_dot.widthAnchor   constraintEqualToConstant:8],
            [_dot.heightAnchor  constraintEqualToConstant:8],

            [_label.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [_label.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_label.leadingAnchor  constraintGreaterThanOrEqualToAnchor:_dot.trailingAnchor constant:10],
            [_label.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-18],
        ]];
    }
    return self;
}

- (void)setTitleText:(NSString *)titleText {
    _titleText = [titleText copy];
    NSDictionary *attrs = @{
        NSKernAttributeName: @3.0,
        NSFontAttributeName: TARS_FONT_PRIMARY,
        NSForegroundColorAttributeName: self.label.textColor ?: TARS_TEXT,
    };
    self.label.attributedText = [[NSAttributedString alloc] initWithString:[titleText uppercaseString]
                                                                attributes:attrs];
}

- (void)setDotColor:(UIColor *)dotColor {
    _dotColor = dotColor;
    self.dot.backgroundColor = dotColor ?: TARS_TEXT_MUTED;
}

- (void)setPulsing:(BOOL)pulsing {
    if (_pulsing == pulsing) return;
    _pulsing = pulsing;

    [self.layer removeAnimationForKey:kPulseAnimKey];
    if (!pulsing) return;

    CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"borderColor"];
    anim.fromValue = (__bridge id)TARS_BORDER.CGColor;
    anim.toValue   = (__bridge id)TARS_ACCENT_MID.CGColor;
    anim.duration  = 1.5;
    anim.autoreverses = YES;
    anim.repeatCount  = HUGE_VALF;
    anim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [self.layer addAnimation:anim forKey:kPulseAnimKey];
}

#pragma mark - Highlight feedback

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:0.12 animations:^{
        self.alpha = highlighted ? 0.7 : 1.0;
    }];
}

@end

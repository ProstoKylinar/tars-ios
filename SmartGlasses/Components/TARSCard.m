//
//  TARSCard.m
//  SmartGlasses
//

#import "TARSCard.h"
#import "TARSDesign.h"

@interface TARSCard ()
@property (nonatomic, strong, readwrite) UIView *contentView;
@end

@implementation TARSCard

+ (instancetype)card {
    TARSCard *c = [[TARSCard alloc] init];
    c.translatesAutoresizingMaskIntoConstraints = NO;
    return c;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor  = TARS_SURFACE;
        self.layer.cornerRadius = TARS_RADIUS;
        self.layer.borderWidth  = TARS_BORDER_W;
        self.layer.borderColor  = TARS_BORDER.CGColor;

        _contentView = [[UIView alloc] init];
        _contentView.translatesAutoresizingMaskIntoConstraints = NO;
        _contentView.backgroundColor = UIColor.clearColor;
        [self addSubview:_contentView];

        [NSLayoutConstraint activateConstraints:@[
            [_contentView.topAnchor    constraintEqualToAnchor:self.topAnchor    constant:16],
            [_contentView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-16],
            [_contentView.leadingAnchor  constraintEqualToAnchor:self.leadingAnchor  constant:16],
            [_contentView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-16],
        ]];
    }
    return self;
}

- (void)setGlowColor:(nullable UIColor *)color animated:(BOOL)animated {
    UIColor *borderColor = color ?: TARS_BORDER;
    if (animated) {
        CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"borderColor"];
        anim.fromValue = (__bridge id)self.layer.borderColor;
        anim.toValue   = (__bridge id)borderColor.CGColor;
        anim.duration  = 0.25;
        [self.layer addAnimation:anim forKey:@"borderGlow"];
    }
    self.layer.borderColor = borderColor.CGColor;
}

@end

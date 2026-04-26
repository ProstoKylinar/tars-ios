//
//  TARSCommandChip.m
//  SmartGlasses
//

#import "TARSCommandChip.h"
#import "TARSDesign.h"

static const CGFloat kTickSize   = 9.f;
static const CGFloat kTickInset  = 4.f;
static const CGFloat kTickStroke = 1.f;

@interface TARSCommandChip ()

@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel     *captionLabel;
@property (nonatomic, strong) NSArray<CAShapeLayer *> *cornerTicks;
@property (nonatomic, strong) UIView      *underline;

@end

@implementation TARSCommandChip

+ (instancetype)chipWithIcon:(NSString *)iconName caption:(NSString *)caption {
    TARSCommandChip *c = [[TARSCommandChip alloc] init];
    c.translatesAutoresizingMaskIntoConstraints = NO;
    c.iconName = iconName;
    c.caption  = caption;
    return c;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor    = TARS_RAISED;
        self.layer.cornerRadius = TARS_RADIUS_SM;
        self.layer.borderWidth  = TARS_BORDER_W;
        self.layer.borderColor  = TARS_BORDER.CGColor;

        _iconView = [[UIImageView alloc] init];
        _iconView.translatesAutoresizingMaskIntoConstraints = NO;
        _iconView.contentMode = UIViewContentModeScaleAspectFit;
        _iconView.tintColor   = TARS_TEXT_DIM;
        [self addSubview:_iconView];

        _captionLabel = [[UILabel alloc] init];
        _captionLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _captionLabel.font = TARS_FONT_MONO_LG;
        _captionLabel.textColor = TARS_TEXT_DIM;
        _captionLabel.textAlignment = NSTextAlignmentCenter;
        [self addSubview:_captionLabel];

        _underline = [[UIView alloc] init];
        _underline.translatesAutoresizingMaskIntoConstraints = NO;
        _underline.backgroundColor = TARS_ACCENT;
        _underline.alpha = 0;
        [self addSubview:_underline];

        [NSLayoutConstraint activateConstraints:@[
            [_iconView.topAnchor      constraintEqualToAnchor:self.topAnchor constant:14],
            [_iconView.centerXAnchor  constraintEqualToAnchor:self.centerXAnchor],
            [_iconView.widthAnchor    constraintEqualToConstant:22],
            [_iconView.heightAnchor   constraintEqualToConstant:22],

            [_captionLabel.bottomAnchor   constraintEqualToAnchor:self.bottomAnchor constant:-12],
            [_captionLabel.leadingAnchor  constraintEqualToAnchor:self.leadingAnchor],
            [_captionLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],

            [_underline.bottomAnchor   constraintEqualToAnchor:self.bottomAnchor constant:-3],
            [_underline.centerXAnchor  constraintEqualToAnchor:self.centerXAnchor],
            [_underline.widthAnchor    constraintEqualToConstant:18],
            [_underline.heightAnchor   constraintEqualToConstant:1.5],
        ]];

        [self _buildCornerTicks];
    }
    return self;
}

- (void)_buildCornerTicks {
    NSMutableArray *ticks = [NSMutableArray array];
    for (NSInteger i = 0; i < 4; i++) {
        CAShapeLayer *l = [CAShapeLayer layer];
        l.strokeColor = TARS_ACCENT.CGColor;
        l.fillColor   = nil;
        l.lineWidth   = kTickStroke;
        l.lineCap     = kCALineCapSquare;
        l.opacity     = 0;
        [self.layer addSublayer:l];
        [ticks addObject:l];
    }
    self.cornerTicks = ticks;
}

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    CGFloat t = kTickSize;
    CGFloat o = kTickInset;

    // 0 — top-left, 1 — top-right, 2 — bottom-right, 3 — bottom-left
    CGPoint corners[4] = {
        CGPointMake(o, o),
        CGPointMake(w - o, o),
        CGPointMake(w - o, h - o),
        CGPointMake(o, h - o),
    };

    UIBezierPath *paths[4];
    paths[0] = [UIBezierPath bezierPath];
    [paths[0] moveToPoint:CGPointMake(corners[0].x,     corners[0].y + t)];
    [paths[0] addLineToPoint:corners[0]];
    [paths[0] addLineToPoint:CGPointMake(corners[0].x + t, corners[0].y)];

    paths[1] = [UIBezierPath bezierPath];
    [paths[1] moveToPoint:CGPointMake(corners[1].x - t, corners[1].y)];
    [paths[1] addLineToPoint:corners[1]];
    [paths[1] addLineToPoint:CGPointMake(corners[1].x, corners[1].y + t)];

    paths[2] = [UIBezierPath bezierPath];
    [paths[2] moveToPoint:CGPointMake(corners[2].x,     corners[2].y - t)];
    [paths[2] addLineToPoint:corners[2]];
    [paths[2] addLineToPoint:CGPointMake(corners[2].x - t, corners[2].y)];

    paths[3] = [UIBezierPath bezierPath];
    [paths[3] moveToPoint:CGPointMake(corners[3].x + t, corners[3].y)];
    [paths[3] addLineToPoint:corners[3]];
    [paths[3] addLineToPoint:CGPointMake(corners[3].x, corners[3].y - t)];

    for (NSInteger i = 0; i < 4; i++) {
        CAShapeLayer *l = self.cornerTicks[i];
        l.path = paths[i].CGPath;
    }
}

#pragma mark - Public setters

- (void)setIconName:(NSString *)iconName {
    _iconName = [iconName copy];
    UIImage *img = [UIImage systemImageNamed:iconName];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:18
                                                                                      weight:UIImageSymbolWeightMedium];
    self.iconView.image = [img imageByApplyingSymbolConfiguration:cfg];
}

- (void)setCaption:(NSString *)caption {
    _caption = [caption copy];
    NSDictionary *attrs = @{
        NSKernAttributeName: @1.5,
        NSFontAttributeName: TARS_FONT_MONO_LG,
        NSForegroundColorAttributeName: self.captionLabel.textColor ?: TARS_TEXT_DIM,
    };
    self.captionLabel.attributedText = [[NSAttributedString alloc] initWithString:[caption uppercaseString]
                                                                       attributes:attrs];
}

- (void)setActive:(BOOL)active {
    if (_active == active) return;
    _active = active;

    UIColor *iconColor    = active ? TARS_ACCENT : TARS_TEXT_DIM;
    UIColor *captionColor = active ? TARS_ACCENT : TARS_TEXT_DIM;
    UIColor *border       = active ? TARS_ACCENT_MID : TARS_BORDER;

    [UIView animateWithDuration:0.18 animations:^{
        self.iconView.tintColor      = iconColor;
        self.captionLabel.textColor  = captionColor;
        self.layer.borderColor       = border.CGColor;
        self.underline.alpha         = active ? 1.0 : 0.0;
    }];

    // Перерисовываем атрибутированный caption с новым цветом
    [self setCaption:self.caption];

    // Угловые засечки — fade in/out
    for (CAShapeLayer *l in self.cornerTicks) {
        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
        fade.fromValue = @(l.opacity);
        fade.toValue   = @(active ? 1.0 : 0.0);
        fade.duration  = 0.2;
        [l addAnimation:fade forKey:@"tarsTickFade"];
        l.opacity = active ? 1.0 : 0.0;
    }

    if (active) {
        UISelectionFeedbackGenerator *gen = [[UISelectionFeedbackGenerator alloc] init];
        [gen selectionChanged];
    }
}

@end

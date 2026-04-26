//
//  TARSHUDPanel.m
//  SmartGlasses
//

#import "TARSHUDPanel.h"
#import "TARSDesign.h"

static NSString *const kScanAnimKey = @"tars.hud.scan";

@interface TARSHUDPanel ()

@property (nonatomic, strong) CALayer       *accentLine;
@property (nonatomic, strong) CALayer       *scanLine;
@property (nonatomic, strong) UIView        *divider;

@property (nonatomic, strong) UILabel       *headerLabel;   // TELEMETRY · 14:32 MSK
@property (nonatomic, strong) TARSStatusDot *deviceDot;
@property (nonatomic, strong) TARSStatusDot *linkDot;

@property (nonatomic, strong) UILabel       *deviceLabel;   // DEVICE
@property (nonatomic, strong) UIView        *batteryTrack;
@property (nonatomic, strong) UIView        *batteryFill;
@property (nonatomic, strong) NSLayoutConstraint *batteryFillWidth;
@property (nonatomic, strong) UILabel       *batteryPercent;
@property (nonatomic, strong) UILabel       *deviceNameLabel;
@property (nonatomic, strong) UILabel       *deviceStatusLabel;

@property (nonatomic, strong) UILabel       *linkLabel;     // LINK
@property (nonatomic, strong) UILabel       *linkURLLabel;
@property (nonatomic, strong) UILabel       *linkStatusLabel;

@property (nonatomic, strong) NSTimer       *clockTimer;

@end

@implementation TARSHUDPanel

+ (instancetype)panel {
    TARSHUDPanel *p = [[TARSHUDPanel alloc] init];
    p.translatesAutoresizingMaskIntoConstraints = NO;
    return p;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = TARS_SURFACE;
        self.layer.cornerRadius = TARS_RADIUS;
        self.layer.borderWidth  = TARS_BORDER_W;
        self.layer.borderColor  = TARS_BORDER.CGColor;
        self.layer.masksToBounds = YES;

        [self _buildAccentLine];
        [self _buildScanLine];
        [self _buildHeader];
        [self _buildDeviceSection];
        [self _buildDivider];
        [self _buildLinkSection];

        _batteryLevel = -1;
        [self _setupConstraints];
        [self _updateBattery];
        [self _updateClock];
    }
    return self;
}

- (void)dealloc {
    [_clockTimer invalidate];
}

#pragma mark - Сборка слоёв и подвью

- (void)_buildAccentLine {
    _accentLine = [CALayer layer];
    _accentLine.backgroundColor = TARS_ACCENT.CGColor;
    [self.layer addSublayer:_accentLine];
}

- (void)_buildScanLine {
    _scanLine = [CALayer layer];
    _scanLine.backgroundColor = [TARS_ACCENT colorWithAlphaComponent:0.35].CGColor;
    _scanLine.opacity = 0;
    [self.layer addSublayer:_scanLine];
}

- (void)_buildHeader {
    _headerLabel = [self _monoCapsLabel];
    _headerLabel.textColor = TARS_TEXT_DIM;
    [self addSubview:_headerLabel];

    _deviceDot = [TARSStatusDot dotWithSize:6];
    _deviceDot.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_deviceDot];

    _linkDot = [TARSStatusDot dotWithSize:6];
    _linkDot.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_linkDot];
}

- (void)_buildDeviceSection {
    _deviceLabel = [self _monoCapsLabel];
    _deviceLabel.text = @"DEVICE";
    [self addSubview:_deviceLabel];

    // Battery: track + fill
    _batteryTrack = [[UIView alloc] init];
    _batteryTrack.translatesAutoresizingMaskIntoConstraints = NO;
    _batteryTrack.backgroundColor = TARS_RAISED;
    _batteryTrack.layer.cornerRadius = 2;
    _batteryTrack.clipsToBounds = YES;
    [self addSubview:_batteryTrack];

    _batteryFill = [[UIView alloc] init];
    _batteryFill.translatesAutoresizingMaskIntoConstraints = NO;
    _batteryFill.backgroundColor = TARS_OK;
    [_batteryTrack addSubview:_batteryFill];

    _batteryPercent = [[UILabel alloc] init];
    _batteryPercent.translatesAutoresizingMaskIntoConstraints = NO;
    _batteryPercent.font = TARS_FONT_MONO_SM;
    _batteryPercent.textColor = TARS_TEXT_DIM;
    _batteryPercent.textAlignment = NSTextAlignmentRight;
    [self addSubview:_batteryPercent];

    _deviceNameLabel = [[UILabel alloc] init];
    _deviceNameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _deviceNameLabel.font = TARS_FONT_BODY;
    _deviceNameLabel.textColor = TARS_TEXT;
    _deviceNameLabel.text = @"—";
    [self addSubview:_deviceNameLabel];

    _deviceStatusLabel = [[UILabel alloc] init];
    _deviceStatusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _deviceStatusLabel.font = TARS_FONT_MONO_SM;
    _deviceStatusLabel.textColor = TARS_ERR;
    _deviceStatusLabel.text = @"NO SIGNAL";
    [self addSubview:_deviceStatusLabel];
}

- (void)_buildDivider {
    _divider = [[UIView alloc] init];
    _divider.translatesAutoresizingMaskIntoConstraints = NO;
    _divider.backgroundColor = TARS_BORDER;
    [self addSubview:_divider];
}

- (void)_buildLinkSection {
    _linkLabel = [self _monoCapsLabel];
    _linkLabel.text = @"LINK";
    [self addSubview:_linkLabel];

    _linkURLLabel = [[UILabel alloc] init];
    _linkURLLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _linkURLLabel.font = TARS_FONT_MONO_SM;
    _linkURLLabel.textColor = TARS_TEXT;
    _linkURLLabel.textAlignment = NSTextAlignmentRight;
    _linkURLLabel.text = @"—";
    [self addSubview:_linkURLLabel];

    _linkStatusLabel = [[UILabel alloc] init];
    _linkStatusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _linkStatusLabel.font = TARS_FONT_MONO_SM;
    _linkStatusLabel.textColor = TARS_TEXT_DIM;
    _linkStatusLabel.text = @"Standby";
    [self addSubview:_linkStatusLabel];
}

- (UILabel *)_monoCapsLabel {
    UILabel *l = [[UILabel alloc] init];
    l.translatesAutoresizingMaskIntoConstraints = NO;
    l.font = TARS_FONT_MONO_CAPS;
    l.textColor = TARS_TEXT_DIM;
    return l;
}

#pragma mark - Layout

- (void)layoutSubviews {
    [super layoutSubviews];

    // Левая акцентная линия — 1pt × (height - 24)
    CGFloat lineX = 16;
    _accentLine.frame = CGRectMake(lineX, 14, TARS_HUD_LINE_W, self.bounds.size.height - 28);

    // Scan-line — на всю ширину минус padding, 1pt высоты
    _scanLine.frame = CGRectMake(28, 0, MAX(0, self.bounds.size.width - 44), 1);
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) {
        [self _startClockTimer];
    } else {
        [_clockTimer invalidate];
        _clockTimer = nil;
    }
}

- (void)_setupConstraints {
    CGFloat leftPad  = 32;     // 16 edge + 1 line + 15 gap
    CGFloat rightPad = 16;
    CGFloat topPad   = 14;

    [NSLayoutConstraint activateConstraints:@[
        // Header row
        [_headerLabel.topAnchor      constraintEqualToAnchor:self.topAnchor constant:topPad],
        [_headerLabel.leadingAnchor  constraintEqualToAnchor:self.leadingAnchor constant:leftPad],
        [_linkDot.centerYAnchor      constraintEqualToAnchor:_headerLabel.centerYAnchor],
        [_linkDot.trailingAnchor     constraintEqualToAnchor:self.trailingAnchor constant:-rightPad],
        [_deviceDot.centerYAnchor    constraintEqualToAnchor:_headerLabel.centerYAnchor],
        [_deviceDot.trailingAnchor   constraintEqualToAnchor:_linkDot.leadingAnchor constant:-8],

        // DEVICE section header
        [_deviceLabel.topAnchor      constraintEqualToAnchor:_headerLabel.bottomAnchor constant:14],
        [_deviceLabel.leadingAnchor  constraintEqualToAnchor:self.leadingAnchor constant:leftPad],

        // Battery percent (right side of DEVICE row)
        [_batteryPercent.centerYAnchor constraintEqualToAnchor:_deviceLabel.centerYAnchor],
        [_batteryPercent.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-rightPad],

        // Battery track (slightly inside, to the left of percent)
        [_batteryTrack.centerYAnchor   constraintEqualToAnchor:_deviceLabel.centerYAnchor],
        [_batteryTrack.trailingAnchor  constraintEqualToAnchor:_batteryPercent.leadingAnchor constant:-8],
        [_batteryTrack.widthAnchor     constraintEqualToConstant:60],
        [_batteryTrack.heightAnchor    constraintEqualToConstant:4],

        // Battery fill
        [_batteryFill.leadingAnchor constraintEqualToAnchor:_batteryTrack.leadingAnchor],
        [_batteryFill.topAnchor     constraintEqualToAnchor:_batteryTrack.topAnchor],
        [_batteryFill.bottomAnchor  constraintEqualToAnchor:_batteryTrack.bottomAnchor],

        // Device name + status (one line)
        [_deviceNameLabel.topAnchor      constraintEqualToAnchor:_deviceLabel.bottomAnchor constant:4],
        [_deviceNameLabel.leadingAnchor  constraintEqualToAnchor:self.leadingAnchor constant:leftPad],
        [_deviceStatusLabel.centerYAnchor constraintEqualToAnchor:_deviceNameLabel.centerYAnchor],
        [_deviceStatusLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-rightPad],

        // Divider
        [_divider.topAnchor     constraintEqualToAnchor:_deviceNameLabel.bottomAnchor constant:12],
        [_divider.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:leftPad],
        [_divider.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-rightPad],
        [_divider.heightAnchor  constraintEqualToConstant:0.5],

        // LINK section header
        [_linkLabel.topAnchor      constraintEqualToAnchor:_divider.bottomAnchor constant:12],
        [_linkLabel.leadingAnchor  constraintEqualToAnchor:self.leadingAnchor constant:leftPad],
        [_linkURLLabel.centerYAnchor constraintEqualToAnchor:_linkLabel.centerYAnchor],
        [_linkURLLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-rightPad],
        [_linkURLLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:_linkLabel.trailingAnchor constant:8],

        // Link status (one line below)
        [_linkStatusLabel.topAnchor      constraintEqualToAnchor:_linkLabel.bottomAnchor constant:4],
        [_linkStatusLabel.leadingAnchor  constraintEqualToAnchor:self.leadingAnchor constant:leftPad],
        [_linkStatusLabel.bottomAnchor   constraintLessThanOrEqualToAnchor:self.bottomAnchor constant:-topPad],
    ]];

    _batteryFillWidth = [_batteryFill.widthAnchor constraintEqualToConstant:0];
    _batteryFillWidth.active = YES;
    [self _updateBattery];
}

#pragma mark - Public setters

- (void)setDeviceState:(TARSStatusDotState)deviceState {
    _deviceState = deviceState;
    self.deviceDot.dotState = deviceState;
}

- (void)setLinkState:(TARSStatusDotState)linkState {
    _linkState = linkState;
    self.linkDot.dotState = linkState;
}

- (void)setDeviceTitle:(NSString *)deviceTitle {
    _deviceTitle = [deviceTitle copy];
    self.deviceNameLabel.text = deviceTitle.length ? deviceTitle : @"—";
}

- (void)setDeviceStatusText:(NSString *)deviceStatusText {
    _deviceStatusText = [deviceStatusText copy];
    self.deviceStatusLabel.text = deviceStatusText ?: @"";
}

- (void)setDeviceStatusColor:(UIColor *)deviceStatusColor {
    _deviceStatusColor = deviceStatusColor;
    self.deviceStatusLabel.textColor = deviceStatusColor ?: TARS_TEXT_DIM;
}

- (void)setBatteryLevel:(NSInteger)batteryLevel {
    _batteryLevel = batteryLevel;
    [self _updateBattery];
}

- (void)setBatteryCharging:(BOOL)batteryCharging {
    _batteryCharging = batteryCharging;
    [self _updateBattery];
}

- (void)setLinkURL:(NSString *)linkURL {
    _linkURL = [linkURL copy];
    self.linkURLLabel.text = linkURL.length ? linkURL : @"—";
}

- (void)setLinkStatusText:(NSString *)linkStatusText {
    _linkStatusText = [linkStatusText copy];
    self.linkStatusLabel.text = linkStatusText ?: @"";
}

- (void)setLinkStatusColor:(UIColor *)linkStatusColor {
    _linkStatusColor = linkStatusColor;
    self.linkStatusLabel.textColor = linkStatusColor ?: TARS_TEXT_DIM;
}

#pragma mark - Battery rendering

- (void)_updateBattery {
    BOOL hasBattery = (_batteryLevel >= 0 && _batteryLevel <= 100);
    self.batteryTrack.hidden   = !hasBattery;
    self.batteryPercent.hidden = !hasBattery;
    if (!hasBattery) {
        self.batteryFillWidth.constant = 0;
        return;
    }
    UIColor *color;
    if (_batteryLevel < 20)      color = TARS_ERR;
    else if (_batteryLevel < 50) color = TARS_WARN;
    else                          color = TARS_OK;
    self.batteryFill.backgroundColor = color;

    NSString *suffix = _batteryCharging ? @"⚡" : @"";
    self.batteryPercent.text = [NSString stringWithFormat:@"%ld%%%@", (long)_batteryLevel, suffix];
    self.batteryPercent.textColor = (_batteryLevel < 20) ? TARS_ERR : TARS_TEXT_DIM;

    [self.batteryTrack layoutIfNeeded];
    CGFloat trackW = self.batteryTrack.bounds.size.width ?: 60;
    self.batteryFillWidth.constant = trackW * (_batteryLevel / 100.0);
}

#pragma mark - Clock (TELEMETRY · HH:MM)

- (void)_startClockTimer {
    [_clockTimer invalidate];
    _clockTimer = [NSTimer scheduledTimerWithTimeInterval:30
                                                    target:self
                                                  selector:@selector(_updateClock)
                                                  userInfo:nil
                                                   repeats:YES];
}

- (void)_updateClock {
    static NSDateFormatter *fmt;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fmt = [[NSDateFormatter alloc] init];
        fmt.dateFormat = @"HH:mm";
        fmt.timeZone   = [NSTimeZone timeZoneWithAbbreviation:@"MSK"]
                       ?: [NSTimeZone timeZoneWithName:@"Europe/Moscow"];
    });
    NSString *time = [fmt stringFromDate:[NSDate date]];
    self.headerLabel.text = [NSString stringWithFormat:@"TELEMETRY · %@ MSK", time];
}

#pragma mark - Scan line

- (void)setBusy:(BOOL)busy {
    if (busy) {
        [self _startScan];
    } else {
        [_scanLine removeAnimationForKey:kScanAnimKey];
        _scanLine.opacity = 0;
    }
}

- (void)_startScan {
    [_scanLine removeAnimationForKey:kScanAnimKey];

    CGFloat h = self.bounds.size.height;

    CABasicAnimation *posY = [CABasicAnimation animationWithKeyPath:@"position.y"];
    posY.fromValue = @(8);
    posY.toValue   = @(h - 8);

    CAKeyframeAnimation *opacity = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    opacity.values     = @[@0.0, @0.6, @0.6, @0.0];
    opacity.keyTimes   = @[@0.0, @0.15, @0.85, @1.0];

    CAAnimationGroup *grp = [CAAnimationGroup animation];
    grp.animations  = @[posY, opacity];
    grp.duration    = 1.6;
    grp.repeatCount = HUGE_VALF;
    grp.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];

    [_scanLine addAnimation:grp forKey:kScanAnimKey];
}

@end

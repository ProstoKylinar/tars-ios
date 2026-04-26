//
//  MainViewController.m
//  SmartGlasses
//
//  Главный экран TARS — командный HUD-интерфейс.
//  Только UI; вся бизнес-логика делегирована сервисам.
//

#import "MainViewController.h"
#import "SettingsViewController.h"
#import "PhotoGalleryViewController.h"
#import "TARSDesign.h"
#import "TARSHUDPanel.h"
#import "TARSCommandChip.h"
#import "TARSPrimaryButton.h"

@interface MainViewController () <TARSBluetoothManagerDelegate, GlassesSDKWrapperDelegate>

// ── HUD-панель телеметрии ──────────────────────────────────────────────────
@property (nonatomic, strong) TARSHUDPanel  *hudPanel;
@property (nonatomic, strong) UIView        *commandDivider;       // ── COMMAND ─────
@property (nonatomic, strong) UILabel       *commandLabel;

// ── Mode chips (TARSCommandChip × 4) ───────────────────────────────────────
@property (nonatomic, strong) NSArray<TARSCommandChip *> *modeChips;

// ── Выбор языков перевода ──────────────────────────────────────────────────
@property (nonatomic, strong) UIView                 *langRow;
@property (nonatomic, strong) UIButton               *langFromButton;
@property (nonatomic, strong) UIButton               *langToButton;
@property (nonatomic, strong) NSLayoutConstraint     *langRowHeightConstraint;

// ── Нижние кнопки ──────────────────────────────────────────────────────────
@property (nonatomic, strong) TARSPrimaryButton *primaryButton;
@property (nonatomic, strong) UIButton          *secondaryGalleryButton;
@property (nonatomic, strong) UIButton          *secondarySettingsButton;

// ── Heartbeat в навбаре ────────────────────────────────────────────────────
@property (nonatomic, strong) UIView   *titleHeartbeat;
@property (nonatomic, strong) UILabel  *titleVersionLabel;

// ── Состояние ─────────────────────────────────────────────────────────────
@property (nonatomic, assign) BOOL isConnecting;

@end

@implementation MainViewController

#pragma mark - Жизненный цикл

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = TARS_BG;

    if (!self.bluetoothManager) self.bluetoothManager = [TARSBluetoothManager shared];
    if (!self.gatewayService)   self.gatewayService   = [GatewayService shared];
    if (!self.glassesWrapper)   self.glassesWrapper   = [GlassesSDKWrapper shared];

    self.bluetoothManager.delegate = self;
    self.glassesWrapper.delegate   = self;

    [self _configureNavBar];
    [self _buildUI];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self _refreshGalleryButton];
}

#pragma mark - Nav bar

- (void)_configureNavBar {
    if (@available(iOS 15.0, *)) {
        UINavigationBarAppearance *a = [[UINavigationBarAppearance alloc] init];
        [a configureWithOpaqueBackground];
        a.backgroundColor = TARS_BG;
        a.shadowColor = UIColor.clearColor;
        self.navigationController.navigationBar.standardAppearance   = a;
        self.navigationController.navigationBar.scrollEdgeAppearance = a;
        self.navigationController.navigationBar.compactAppearance    = a;
    }
    self.navigationController.navigationBar.tintColor = TARS_ACCENT;
    self.navigationItem.titleView = [self _makeTitleView];
}

- (UIView *)_makeTitleView {
    // Heartbeat dot (subtle pulse, accent color)
    UIView *dot = [[UIView alloc] init];
    dot.translatesAutoresizingMaskIntoConstraints = NO;
    dot.backgroundColor = TARS_ACCENT;
    dot.layer.cornerRadius = 3;
    [dot.widthAnchor constraintEqualToConstant:6].active  = YES;
    [dot.heightAnchor constraintEqualToConstant:6].active = YES;

    CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"opacity"];
    pulse.fromValue = @1.0;
    pulse.toValue   = @0.35;
    pulse.duration  = 1.2;
    pulse.autoreverses = YES;
    pulse.repeatCount  = HUGE_VALF;
    pulse.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [dot.layer addAnimation:pulse forKey:@"tars.heartbeat"];
    self.titleHeartbeat = dot;

    // TARS title with letter-spacing
    UILabel *title = [[UILabel alloc] init];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    title.attributedText = [[NSAttributedString alloc] initWithString:@"TARS"
                                                           attributes:@{
        NSKernAttributeName: @3.0,
        NSForegroundColorAttributeName: TARS_TEXT,
        NSFontAttributeName: TARS_FONT_TITLE,
    }];

    // Version mono label
    UILabel *version = [[UILabel alloc] init];
    version.translatesAutoresizingMaskIntoConstraints = NO;
    version.font = TARS_FONT_MONO_SM;
    version.textColor = TARS_TEXT_MUTED;
    version.text = @"v1.0";
    self.titleVersionLabel = version;

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[dot, title, version]];
    stack.axis = UILayoutConstraintAxisHorizontal;
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 8;
    return stack;
}

#pragma mark - Построение UI

- (void)_buildUI {
    [self _buildHUDPanel];
    [self _buildCommandDivider];
    [self _buildModeRow];
    [self _buildLangRow];
    [self _buildBottomButtons];
    [self _activateConstraints];
}

// ── HUD-панель ─────────────────────────────────────────────────────────────

- (void)_buildHUDPanel {
    _hudPanel = [TARSHUDPanel panel];
    _hudPanel.deviceState = TARSStatusDotStateError;
    _hudPanel.linkState   = TARSStatusDotStateOff;
    _hudPanel.deviceStatusText = @"NO SIGNAL";
    _hudPanel.deviceStatusColor = TARS_ERR;
    _hudPanel.linkStatusText = @"Standby";
    [self.view addSubview:_hudPanel];
}

// ── Разделитель "── COMMAND ─────" ─────────────────────────────────────────

- (void)_buildCommandDivider {
    _commandLabel = [[UILabel alloc] init];
    _commandLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _commandLabel.attributedText = [[NSAttributedString alloc] initWithString:@"COMMAND"
                                                                   attributes:@{
        NSKernAttributeName: @2.0,
        NSFontAttributeName: TARS_FONT_MONO_CAPS,
        NSForegroundColorAttributeName: TARS_TEXT_MUTED,
    }];
    [self.view addSubview:_commandLabel];

    _commandDivider = [[UIView alloc] init];
    _commandDivider.translatesAutoresizingMaskIntoConstraints = NO;
    _commandDivider.backgroundColor = TARS_BORDER;
    [self.view addSubview:_commandDivider];
}

// ── Mode chips ─────────────────────────────────────────────────────────────

- (void)_buildModeRow {
    NSArray<NSDictionary *> *modes = @[
        @{@"icon": @"message.fill",          @"caption": @"CHAT"},
        @{@"icon": @"camera.viewfinder",     @"caption": @"VIEW"},
        @{@"icon": @"globe",                 @"caption": @"NET"},
        @{@"icon": @"character.book.closed", @"caption": @"TRNS"},
    ];

    NSMutableArray<TARSCommandChip *> *chips = [NSMutableArray array];
    for (NSInteger i = 0; i < (NSInteger)modes.count; i++) {
        NSDictionary *m = modes[i];
        TARSCommandChip *chip = [TARSCommandChip chipWithIcon:m[@"icon"] caption:m[@"caption"]];
        chip.tag = i;
        [chip addTarget:self action:@selector(_chipTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self.view addSubview:chip];
        [chips addObject:chip];
    }
    self.modeChips = [chips copy];
    [self _setActiveChip:0]; // по умолчанию CHAT
}

- (void)_chipTapped:(TARSCommandChip *)sender {
    NSInteger index = sender.tag;
    [self _setActiveChip:index];
    [self _showLangRow:index == 3];

    if (!self.bluetoothManager.isConnected) {
        [self _alert:@"Очки не подключены" msg:@"Подключите очки чтобы использовать этот режим."];
        return;
    }

    static TARSRequestMode const modeMap[] = {
        TARSRequestModeChat,
        TARSRequestModeVision,
        TARSRequestModeWebSearch,
        TARSRequestModeTranslate,
    };
    [self.glassesWrapper triggerAction:modeMap[index]];
}

- (void)_setActiveChip:(NSInteger)index {
    [self.modeChips enumerateObjectsUsingBlock:^(TARSCommandChip *chip, NSUInteger i, BOOL *stop) {
        chip.active = ((NSInteger)i == index);
    }];
}

// ── Строка выбора языков (видна в режиме TRNS) ─────────────────────────────

- (void)_buildLangRow {
    _langRow = [[UIView alloc] init];
    _langRow.translatesAutoresizingMaskIntoConstraints = NO;
    _langRow.clipsToBounds = YES;
    _langRow.alpha = 0;
    [self.view addSubview:_langRow];

    _langFromButton = [self _langPill];
    _langToButton   = [self _langPill];
    [_langFromButton addTarget:self action:@selector(_pickFromLang) forControlEvents:UIControlEventTouchUpInside];
    [_langToButton   addTarget:self action:@selector(_pickToLang)   forControlEvents:UIControlEventTouchUpInside];

    UILabel *arrow = [[UILabel alloc] init];
    arrow.text = @"→";
    arrow.font = [UIFont systemFontOfSize:15 weight:UIFontWeightLight];
    arrow.textColor = TARS_ACCENT;
    arrow.translatesAutoresizingMaskIntoConstraints = NO;
    [arrow setContentHuggingPriority:999 forAxis:UILayoutConstraintAxisHorizontal];
    [arrow setContentCompressionResistancePriority:999 forAxis:UILayoutConstraintAxisHorizontal];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[_langFromButton, arrow, _langToButton]];
    stack.axis = UILayoutConstraintAxisHorizontal;
    stack.spacing = TARS_GAP;
    stack.alignment = UIStackViewAlignmentFill;
    stack.distribution = UIStackViewDistributionFill;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [_langRow addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor      constraintEqualToAnchor:_langRow.topAnchor],
        [stack.bottomAnchor   constraintEqualToAnchor:_langRow.bottomAnchor],
        [stack.leadingAnchor  constraintEqualToAnchor:_langRow.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:_langRow.trailingAnchor],
    ]];

    [self _updateLangButtons];
}

- (UIButton *)_langPill {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.backgroundColor    = TARS_RAISED;
    b.layer.cornerRadius = TARS_RADIUS_SM;
    b.layer.borderWidth  = TARS_BORDER_W;
    b.layer.borderColor  = TARS_ACCENT_MID.CGColor;
    b.tintColor          = TARS_ACCENT;
    b.titleLabel.font    = TARS_FONT_CAPTION;
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    return b;
}

- (void)_updateLangButtons {
    NSString *fromCode = self.glassesWrapper.translateFromLang ?: @"auto";
    NSString *toCode   = self.glassesWrapper.translateToLang   ?: @"ru";
    [_langFromButton setTitle:[self _langName:fromCode] forState:UIControlStateNormal];
    [_langToButton   setTitle:[self _langName:toCode]   forState:UIControlStateNormal];
}

- (NSString *)_langName:(NSString *)code {
    static NSDictionary<NSString *, NSString *> *names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        names = @{
            @"auto": @"Авто",
            @"ru":   @"Русский",
            @"en":   @"Английский",
            @"zh":   @"Китайский",
            @"es":   @"Испанский",
            @"de":   @"Немецкий",
            @"fr":   @"Французский",
            @"ar":   @"Арабский",
            @"ja":   @"Японский",
            @"ko":   @"Корейский",
            @"tr":   @"Турецкий",
            @"it":   @"Итальянский",
            @"pt":   @"Португальский",
            @"uk":   @"Украинский",
        };
    });
    return names[code] ?: code;
}

- (void)_showLangRow:(BOOL)show {
    if (show) {
        _langRowHeightConstraint.constant = 40;
        _langRow.hidden = NO;
        [UIView animateWithDuration:0.2 animations:^{
            self->_langRow.alpha = 1;
            [self.view layoutIfNeeded];
        }];
    } else {
        _langRowHeightConstraint.constant = 0;
        [UIView animateWithDuration:0.15 animations:^{
            self->_langRow.alpha = 0;
            [self.view layoutIfNeeded];
        } completion:^(BOOL __unused f) {
            self->_langRow.hidden = YES;
        }];
    }
}

- (void)_pickFromLang {
    NSArray<NSDictionary *> *langs = @[
        @{@"code": @"auto", @"name": @"Авто (определить)"},
        @{@"code": @"ru",   @"name": @"Русский"},
        @{@"code": @"en",   @"name": @"Английский"},
        @{@"code": @"zh",   @"name": @"Китайский"},
        @{@"code": @"es",   @"name": @"Испанский"},
        @{@"code": @"de",   @"name": @"Немецкий"},
        @{@"code": @"fr",   @"name": @"Французский"},
        @{@"code": @"ar",   @"name": @"Арабский"},
        @{@"code": @"ja",   @"name": @"Японский"},
        @{@"code": @"ko",   @"name": @"Корейский"},
        @{@"code": @"tr",   @"name": @"Турецкий"},
        @{@"code": @"it",   @"name": @"Итальянский"},
        @{@"code": @"pt",   @"name": @"Португальский"},
        @{@"code": @"uk",   @"name": @"Украинский"},
    ];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Язык оригинала"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *lang in langs) {
        NSString *code = lang[@"code"];
        [alert addAction:[UIAlertAction actionWithTitle:lang[@"name"]
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *__unused a) {
            self.glassesWrapper.translateFromLang = code;
            [[NSUserDefaults standardUserDefaults] setObject:code forKey:@"TARSTranslateFrom"];
            [self _updateLangButtons];
        }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    alert.popoverPresentationController.sourceView = _langFromButton;
    alert.popoverPresentationController.sourceRect = _langFromButton.bounds;
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)_pickToLang {
    NSArray<NSDictionary *> *langs = @[
        @{@"code": @"ru",   @"name": @"Русский"},
        @{@"code": @"en",   @"name": @"Английский"},
        @{@"code": @"zh",   @"name": @"Китайский"},
        @{@"code": @"es",   @"name": @"Испанский"},
        @{@"code": @"de",   @"name": @"Немецкий"},
        @{@"code": @"fr",   @"name": @"Французский"},
        @{@"code": @"ar",   @"name": @"Арабский"},
        @{@"code": @"ja",   @"name": @"Японский"},
        @{@"code": @"ko",   @"name": @"Корейский"},
        @{@"code": @"tr",   @"name": @"Турецкий"},
        @{@"code": @"it",   @"name": @"Итальянский"},
        @{@"code": @"pt",   @"name": @"Португальский"},
        @{@"code": @"uk",   @"name": @"Украинский"},
    ];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Язык перевода"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *lang in langs) {
        NSString *code = lang[@"code"];
        [alert addAction:[UIAlertAction actionWithTitle:lang[@"name"]
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *__unused a) {
            self.glassesWrapper.translateToLang = code;
            [[NSUserDefaults standardUserDefaults] setObject:code forKey:@"TARSTranslateTo"];
            [self _updateLangButtons];
        }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    alert.popoverPresentationController.sourceView = _langToButton;
    alert.popoverPresentationController.sourceRect = _langToButton.bounds;
    [self presentViewController:alert animated:YES completion:nil];
}

// ── Нижние кнопки (primary + secondary inline) ─────────────────────────────

- (void)_buildBottomButtons {
    _primaryButton = [TARSPrimaryButton button];
    _primaryButton.titleText = @"ESTABLISH LINK";
    _primaryButton.dotColor  = TARS_TEXT_MUTED;
    _primaryButton.pulsing   = YES;
    [_primaryButton addTarget:self action:@selector(connectTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_primaryButton];

    _secondaryGalleryButton  = [self _secondaryButton:@"Фото с очков" icon:@"photo.on.rectangle.angled" action:@selector(galleryTapped)];
    _secondarySettingsButton = [self _secondaryButton:@"Настройки"    icon:@"gearshape"                  action:@selector(settingsTapped)];

    [self.view addSubview:_secondaryGalleryButton];
    [self.view addSubview:_secondarySettingsButton];
}

- (UIButton *)_secondaryButton:(NSString *)title icon:(NSString *)iconName action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.translatesAutoresizingMaskIntoConstraints = NO;
    b.tintColor = TARS_TEXT_DIM;

    UIImage *icon = [UIImage systemImageNamed:iconName];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:13
                                                                                      weight:UIImageSymbolWeightRegular];
    [b setImage:[icon imageByApplyingSymbolConfiguration:cfg] forState:UIControlStateNormal];
    [b setTitle:[NSString stringWithFormat:@"  %@", title] forState:UIControlStateNormal];
    [b setTitleColor:TARS_TEXT_DIM forState:UIControlStateNormal];
    b.titleLabel.font = TARS_FONT_CAPTION;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

// ── Constraints ────────────────────────────────────────────────────────────

- (void)_activateConstraints {
    CGFloat m  = TARS_MARGIN;
    CGFloat g  = TARS_GAP;
    CGFloat chipH = 88.f;
    CGFloat hudH  = 150.f;
    CGFloat primaryH = 52.f;
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;

    NSArray<TARSCommandChip *> *chips = self.modeChips;

    [NSLayoutConstraint activateConstraints:@[
        // HUD-панель
        [_hudPanel.topAnchor      constraintEqualToAnchor:safe.topAnchor constant:TARS_GAP_LG],
        [_hudPanel.leadingAnchor  constraintEqualToAnchor:self.view.leadingAnchor constant:m],
        [_hudPanel.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-m],
        [_hudPanel.heightAnchor   constraintEqualToConstant:hudH],

        // ── COMMAND ─────
        [_commandLabel.topAnchor      constraintEqualToAnchor:_hudPanel.bottomAnchor constant:TARS_GAP_LG],
        [_commandLabel.leadingAnchor  constraintEqualToAnchor:self.view.leadingAnchor constant:m],

        [_commandDivider.centerYAnchor constraintEqualToAnchor:_commandLabel.centerYAnchor],
        [_commandDivider.leadingAnchor constraintEqualToAnchor:_commandLabel.trailingAnchor constant:10],
        [_commandDivider.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-m],
        [_commandDivider.heightAnchor constraintEqualToConstant:0.5],

        // Чипы (4 в ряд)
        [chips[0].topAnchor      constraintEqualToAnchor:_commandLabel.bottomAnchor constant:TARS_GAP],
        [chips[0].leadingAnchor  constraintEqualToAnchor:self.view.leadingAnchor constant:m],
        [chips[0].heightAnchor   constraintEqualToConstant:chipH],

        [chips[1].topAnchor      constraintEqualToAnchor:chips[0].topAnchor],
        [chips[1].leadingAnchor  constraintEqualToAnchor:chips[0].trailingAnchor constant:g],
        [chips[1].heightAnchor   constraintEqualToConstant:chipH],
        [chips[1].widthAnchor    constraintEqualToAnchor:chips[0].widthAnchor],

        [chips[2].topAnchor      constraintEqualToAnchor:chips[0].topAnchor],
        [chips[2].leadingAnchor  constraintEqualToAnchor:chips[1].trailingAnchor constant:g],
        [chips[2].heightAnchor   constraintEqualToConstant:chipH],
        [chips[2].widthAnchor    constraintEqualToAnchor:chips[0].widthAnchor],

        [chips[3].topAnchor      constraintEqualToAnchor:chips[0].topAnchor],
        [chips[3].leadingAnchor  constraintEqualToAnchor:chips[2].trailingAnchor constant:g],
        [chips[3].trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-m],
        [chips[3].heightAnchor   constraintEqualToConstant:chipH],
        [chips[3].widthAnchor    constraintEqualToAnchor:chips[0].widthAnchor],

        // Lang row (под чипами)
        [_langRow.topAnchor      constraintEqualToAnchor:chips[0].bottomAnchor constant:g],
        [_langRow.leadingAnchor  constraintEqualToAnchor:self.view.leadingAnchor constant:m],
        [_langRow.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-m],

        // Primary button — снизу (для большого пальца)
        [_primaryButton.bottomAnchor   constraintEqualToAnchor:safe.bottomAnchor constant:-TARS_GAP_LG],
        [_primaryButton.leadingAnchor  constraintEqualToAnchor:self.view.leadingAnchor constant:m],
        [_primaryButton.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-m],
        [_primaryButton.heightAnchor   constraintEqualToConstant:primaryH],

        // Secondary — над primary в одну строку
        [_secondaryGalleryButton.bottomAnchor  constraintEqualToAnchor:_primaryButton.topAnchor constant:-TARS_GAP_LG],
        [_secondaryGalleryButton.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:m],

        [_secondarySettingsButton.bottomAnchor   constraintEqualToAnchor:_primaryButton.topAnchor constant:-TARS_GAP_LG],
        [_secondarySettingsButton.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-m],
    ]];

    _langRowHeightConstraint = [_langRow.heightAnchor constraintEqualToConstant:0];
    _langRowHeightConstraint.active = YES;
}

#pragma mark - Действия кнопок

- (void)connectTapped {
    if (self.bluetoothManager.isConnected) {
        [self.bluetoothManager disconnect];
        [self.glassesWrapper teardownSDK];
    } else if (self.isConnecting) {
        [self.bluetoothManager stopScanning];
    } else {
        if (!self.bluetoothManager.isBluetoothAvailable) {
            [self _alert:@"Bluetooth недоступен" msg:@"Включите Bluetooth в настройках."];
            return;
        }
        [self.bluetoothManager startScanning];
    }
}

- (void)serverTapped {
    self.hudPanel.linkState = TARSStatusDotStateBusy;
    [self.gatewayService getStatusWithCompletion:^(BOOL ok, NSString *version) {
        [self updateServerLabel:ok version:version];
    }];
}

- (void)settingsTapped {
    SettingsViewController *vc = [[SettingsViewController alloc] init];
    vc.gatewayService = self.gatewayService;
    [self presentViewController:[[UINavigationController alloc] initWithRootViewController:vc]
                       animated:YES completion:nil];
}

- (void)galleryTapped {
    PhotoGalleryViewController *vc = [[PhotoGalleryViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    [self presentViewController:nav animated:YES completion:nil];
}

#pragma mark - TARSBluetoothManagerDelegate

- (void)bluetoothManagerDidUpdateAvailability:(BOOL)isAvailable {
    if (!isAvailable) [self _alert:@"Bluetooth выключен" msg:@"Включите Bluetooth."];
}

- (void)bluetoothManagerDidChangeConnectionState:(BluetoothConnectionState)state {
    dispatch_async(dispatch_get_main_queue(), ^{
        switch (state) {
            case BluetoothConnectionStateDisconnected:
                self.hudPanel.deviceState       = TARSStatusDotStateError;
                self.hudPanel.deviceTitle       = @"—";
                self.hudPanel.deviceStatusText  = @"NO SIGNAL";
                self.hudPanel.deviceStatusColor = TARS_ERR;
                self.hudPanel.batteryLevel      = -1;
                self.primaryButton.titleText    = @"ESTABLISH LINK";
                self.primaryButton.dotColor     = TARS_TEXT_MUTED;
                self.primaryButton.pulsing      = YES;
                self.isConnecting = NO;
                break;
            case BluetoothConnectionStateScanning:
                self.hudPanel.deviceState       = TARSStatusDotStateBusy;
                self.hudPanel.deviceStatusText  = @"SCANNING";
                self.hudPanel.deviceStatusColor = TARS_WARN;
                self.primaryButton.titleText    = @"ABORT";
                self.primaryButton.dotColor     = TARS_WARN;
                self.primaryButton.pulsing      = NO;
                self.isConnecting = YES;
                break;
            case BluetoothConnectionStateConnecting:
                self.hudPanel.deviceState       = TARSStatusDotStateBusy;
                self.hudPanel.deviceStatusText  = @"LINKING";
                self.hudPanel.deviceStatusColor = TARS_WARN;
                break;
            case BluetoothConnectionStateConnected:
                self.hudPanel.deviceState       = TARSStatusDotStateConnected;
                self.hudPanel.deviceTitle       = self.bluetoothManager.connectedDeviceName ?: @"TARS Glasses";
                self.hudPanel.deviceStatusText  = @"ONLINE";
                self.hudPanel.deviceStatusColor = TARS_OK;
                self.primaryButton.titleText    = @"DISCONNECT";
                self.primaryButton.dotColor     = TARS_OK;
                self.primaryButton.pulsing      = NO;
                self.isConnecting = NO;
                break;
            case BluetoothConnectionStateDisconnecting:
                self.hudPanel.deviceState       = TARSStatusDotStateBusy;
                self.hudPanel.deviceStatusText  = @"DISCONNECTING";
                self.hudPanel.deviceStatusColor = TARS_WARN;
                break;
        }
    });
}

- (void)bluetoothManagerDidConnect {
    [self.glassesWrapper setupSDK];
}

- (void)bluetoothManagerDidDisconnectWithError:(nullable NSError *)error {
    [self.glassesWrapper teardownSDK];
    if (error) [self _alert:@"Соединение прервано" msg:error.localizedDescription];
}

- (void)bluetoothManagerDidFailWithError:(NSError *)error {
    [self _alert:@"Ошибка подключения" msg:error.localizedDescription];
}

- (void)bluetoothManagerDidDiscoverPeripherals:(NSArray<CBPeripheral *> *)peripherals {
    if (peripherals.count > 0 && !self.bluetoothManager.isConnected) {
        [self.bluetoothManager connect:peripherals.firstObject];
    }
}

#pragma mark - GlassesSDKWrapperDelegate

- (void)glassesSDKWrapperDidActivate {
    [self serverTapped];
}

- (void)glassesSDKWrapperDidDeactivate {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.hudPanel.linkState      = TARSStatusDotStateOff;
        self.hudPanel.linkStatusText = @"Standby";
        [self.hudPanel setBusy:NO];
    });
}

- (void)glassesSDKWrapperDidChangeMode:(TARSRequestMode)mode {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSInteger chipIdx = 0;
        switch (mode) {
            case TARSRequestModeWebSearch: chipIdx = 2; break;
            case TARSRequestModeTranslate: chipIdx = 3; break;
            case TARSRequestModeVision:    chipIdx = 1; break;
            default: break;
        }
        [self _setActiveChip:chipIdx];
        [self _showLangRow:mode == TARSRequestModeTranslate];
    });
}

- (void)glassesSDKWrapperDidStartProcessing {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.hudPanel.linkState       = TARSStatusDotStateBusy;
        self.hudPanel.linkStatusText  = @"PROCESSING";
        self.hudPanel.linkStatusColor = TARS_ACCENT;
        [self.hudPanel setBusy:YES];
    });
}

- (void)glassesSDKWrapperDidFinishProcessing {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.hudPanel.linkState       = TARSStatusDotStateConnected;
        self.hudPanel.linkStatusText  = @"READY";
        self.hudPanel.linkStatusColor = TARS_OK;
        [self.hudPanel setBusy:NO];
    });
}

- (void)glassesSDKWrapperDidSavePhoto {
    [self _refreshGalleryButton];
}

- (void)glassesSDKWrapperDidUpdateBatteryLevel:(NSInteger)level isCharging:(BOOL)isCharging {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.hudPanel.batteryLevel    = level;
        self.hudPanel.batteryCharging = isCharging;
    });
}

- (void)glassesSDKWrapperDidReceiveLowBatteryWarning:(NSInteger)level {
    [self _alert:@"Низкий заряд" msg:[NSString stringWithFormat:@"Заряд очков: %ld%%", (long)level]];
}

- (void)glassesSDKWrapperDidFailWithError:(NSError *)error {
    [self _alert:@"Ошибка очков" msg:error.localizedDescription];
}

#pragma mark - Вспомогательные UI-методы

- (void)updateServerLabel:(BOOL)ok version:(nullable NSString *)version {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (ok) {
            self.hudPanel.linkState       = TARSStatusDotStateConnected;
            self.hudPanel.linkURL         = @"api.tars-tech.ru";
            self.hudPanel.linkStatusText  = version ? [NSString stringWithFormat:@"Online · %@", version] : @"Online";
            self.hudPanel.linkStatusColor = TARS_OK;
            [self.hudPanel setBusy:NO];
            // версия в навбаре
            if (version) self.titleVersionLabel.text = [NSString stringWithFormat:@"v%@", version];
        } else {
            self.hudPanel.linkState       = TARSStatusDotStateError;
            self.hudPanel.linkURL         = @"api.tars-tech.ru";
            self.hudPanel.linkStatusText  = @"OFFLINE";
            self.hudPanel.linkStatusColor = TARS_ERR;
            [self.hudPanel setBusy:NO];
        }
    });
}

- (void)_refreshGalleryButton {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        NSString *dir = [docs stringByAppendingPathComponent:@"TARSPhotos"];
        NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil];
        NSUInteger count = [[files filteredArrayUsingPredicate:
            [NSPredicate predicateWithFormat:@"self ENDSWITH[c] '.jpg'"]] count];
        NSString *title = count > 0
            ? [NSString stringWithFormat:@"Фото · %lu", (unsigned long)count]
            : @"Фото";
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.secondaryGalleryButton setTitle:[NSString stringWithFormat:@"  %@", title]
                                         forState:UIControlStateNormal];
        });
    });
}

- (void)_alert:(NSString *)title msg:(NSString *)msg {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIAlertController *a = [UIAlertController alertControllerWithTitle:title
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
    });
}

@end

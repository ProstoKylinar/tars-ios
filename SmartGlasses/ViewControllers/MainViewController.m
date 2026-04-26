//
//  MainViewController.m
//  SmartGlasses
//
//  Главный экран TARS. Только UI — никакой бизнес-логики.
//  Дизайн: тёмный минимализм (Palantir / Anduril style).
//

#import "MainViewController.h"
#import "SettingsViewController.h"
#import "PhotoGalleryViewController.h"
#import "TARSDesign.h"
#import "TARSCard.h"
#import "TARSStatusDot.h"

@interface MainViewController () <TARSBluetoothManagerDelegate, GlassesSDKWrapperDelegate>

// ── Карточка очков ─────────────────────────────────────────────────────────
@property (nonatomic, strong) TARSCard      *glassesCard;
@property (nonatomic, strong) TARSStatusDot *glassesDot;
@property (nonatomic, strong) UILabel       *glassesStatusLabel;
@property (nonatomic, strong) UILabel       *glassesNameLabel;
@property (nonatomic, strong) UILabel       *batteryLabel;

// ── Карточка сервера ───────────────────────────────────────────────────────
@property (nonatomic, strong) TARSCard      *serverCard;
@property (nonatomic, strong) TARSStatusDot *serverDot;
@property (nonatomic, strong) UILabel       *serverStatusLabel;
@property (nonatomic, strong) UILabel       *serverURLLabel;
@property (nonatomic, strong) UILabel       *modeLabel;

// ── Режим ─────────────────────────────────────────────────────────────────
@property (nonatomic, strong) NSArray<UIButton *> *modeChips;

// ── Выбор языков перевода (появляется при выборе чипа "Перевод") ───────────
@property (nonatomic, strong) UIView                 *langRow;
@property (nonatomic, strong) UIButton               *langFromButton;
@property (nonatomic, strong) UIButton               *langToButton;
@property (nonatomic, strong) NSLayoutConstraint     *langRowHeightConstraint;

// ── Нижние кнопки ──────────────────────────────────────────────────────────
@property (nonatomic, strong) UIButton *connectButton;
@property (nonatomic, strong) UIButton *galleryButton;
@property (nonatomic, strong) UIButton *settingsButton;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;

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
    self.title = @"TARS";

    if (@available(iOS 15.0, *)) {
        UINavigationBarAppearance *a = [[UINavigationBarAppearance alloc] init];
        [a configureWithOpaqueBackground];
        a.backgroundColor = TARS_BG;
        a.titleTextAttributes = @{
            NSForegroundColorAttributeName: TARS_TEXT,
            NSFontAttributeName: TARS_FONT_TITLE,
        };
        // Letter spacing для "TARS"
        NSMutableAttributedString *titleAttr = [[NSMutableAttributedString alloc]
            initWithString:@"TARS"
                attributes:@{
                    NSKernAttributeName: @2.5,
                    NSForegroundColorAttributeName: TARS_TEXT,
                    NSFontAttributeName: TARS_FONT_TITLE,
                }];
        a.titleTextAttributes = @{};  // сбрасываем, будем задавать через attributed
        self.navigationItem.titleView = [self _makeTitleView];

        a.shadowColor = UIColor.clearColor;
        self.navigationController.navigationBar.standardAppearance   = a;
        self.navigationController.navigationBar.scrollEdgeAppearance = a;
        self.navigationController.navigationBar.compactAppearance    = a;
    }

    self.navigationController.navigationBar.tintColor = TARS_ACCENT;
}

- (UIView *)_makeTitleView {
    NSMutableAttributedString *attr = [[NSMutableAttributedString alloc]
        initWithString:@"TARS"
            attributes:@{
                NSKernAttributeName: @2.5,
                NSForegroundColorAttributeName: TARS_TEXT,
                NSFontAttributeName: TARS_FONT_TITLE,
            }];
    UILabel *lbl = [[UILabel alloc] init];
    lbl.attributedText = attr;
    [lbl sizeToFit];
    return lbl;
}

#pragma mark - Построение UI

- (void)_buildUI {
    [self _buildGlassesCard];
    [self _buildServerCard];
    [self _buildModeRow];
    [self _buildLangRow];
    [self _buildBottomButtons];
    [self _buildSpinner];
    [self _activateConstraints];
}

// ── Карточка очков ─────────────────────────────────────────────────────────

- (void)_buildGlassesCard {
    _glassesCard = [TARSCard card];
    [self.view addSubview:_glassesCard];

    // Заголовок секции
    UILabel *sectionLabel = [self _sectionLabel:@"УСТРОЙСТВО"];
    [_glassesCard.contentView addSubview:sectionLabel];

    _glassesDot = [TARSStatusDot dotWithSize:8];
    _glassesDot.translatesAutoresizingMaskIntoConstraints = NO;
    _glassesDot.dotState = TARSStatusDotStateError;
    [_glassesCard.contentView addSubview:_glassesDot];

    _glassesStatusLabel = [self _primaryLabel:@"Не подключены"];
    _glassesStatusLabel.textColor = TARS_ERR;
    [_glassesCard.contentView addSubview:_glassesStatusLabel];

    _glassesNameLabel = [self _secondaryLabel:@"—"];
    [_glassesCard.contentView addSubview:_glassesNameLabel];

    _batteryLabel = [self _monoLabel:@""];
    _batteryLabel.textColor = TARS_TEXT_DIM;
    [_glassesCard.contentView addSubview:_batteryLabel];

    for (UIView *v in @[sectionLabel, _glassesStatusLabel, _glassesNameLabel, _batteryLabel]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
    }

    UIView *cv = _glassesCard.contentView;
    [NSLayoutConstraint activateConstraints:@[
        [sectionLabel.topAnchor    constraintEqualToAnchor:cv.topAnchor],
        [sectionLabel.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor],

        [_glassesDot.centerYAnchor constraintEqualToAnchor:sectionLabel.centerYAnchor],
        [_glassesDot.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor],
        [_glassesDot.widthAnchor  constraintEqualToConstant:8],
        [_glassesDot.heightAnchor constraintEqualToConstant:8],

        [_glassesStatusLabel.topAnchor    constraintEqualToAnchor:sectionLabel.bottomAnchor constant:8],
        [_glassesStatusLabel.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor],

        [_batteryLabel.centerYAnchor  constraintEqualToAnchor:_glassesStatusLabel.centerYAnchor],
        [_batteryLabel.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor],

        [_glassesNameLabel.topAnchor    constraintEqualToAnchor:_glassesStatusLabel.bottomAnchor constant:3],
        [_glassesNameLabel.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor],
        [_glassesNameLabel.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor],
    ]];
}

// ── Карточка сервера ───────────────────────────────────────────────────────

- (void)_buildServerCard {
    _serverCard = [TARSCard card];
    [self.view addSubview:_serverCard];

    UILabel *sectionLabel = [self _sectionLabel:@"СЕРВЕР"];
    [_serverCard.contentView addSubview:sectionLabel];

    _serverDot = [TARSStatusDot dotWithSize:8];
    _serverDot.translatesAutoresizingMaskIntoConstraints = NO;
    _serverDot.dotState = TARSStatusDotStateOff;
    [_serverCard.contentView addSubview:_serverDot];

    _serverStatusLabel = [self _primaryLabel:@"Неизвестно"];
    _serverStatusLabel.textColor = TARS_TEXT_DIM;
    [_serverCard.contentView addSubview:_serverStatusLabel];

    _serverURLLabel = [self _monoLabel:@""];
    [_serverCard.contentView addSubview:_serverURLLabel];

    _modeLabel = [self _secondaryLabel:@"Чат"];
    [_serverCard.contentView addSubview:_modeLabel];

    for (UIView *v in @[sectionLabel, _serverStatusLabel, _serverURLLabel, _modeLabel]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
    }

    UIView *cv = _serverCard.contentView;
    [NSLayoutConstraint activateConstraints:@[
        [sectionLabel.topAnchor    constraintEqualToAnchor:cv.topAnchor],
        [sectionLabel.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor],

        [_serverDot.centerYAnchor  constraintEqualToAnchor:sectionLabel.centerYAnchor],
        [_serverDot.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor],
        [_serverDot.widthAnchor  constraintEqualToConstant:8],
        [_serverDot.heightAnchor constraintEqualToConstant:8],

        [_serverStatusLabel.topAnchor    constraintEqualToAnchor:sectionLabel.bottomAnchor constant:8],
        [_serverStatusLabel.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor],

        [_serverURLLabel.centerYAnchor  constraintEqualToAnchor:_serverStatusLabel.centerYAnchor],
        [_serverURLLabel.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor],

        [_modeLabel.topAnchor    constraintEqualToAnchor:_serverStatusLabel.bottomAnchor constant:3],
        [_modeLabel.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor],
        [_modeLabel.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor],
    ]];
}

// ── Mode chips ─────────────────────────────────────────────────────────────

- (void)_buildModeRow {
    NSArray<NSDictionary *> *modes = @[
        @{@"icon": @"message.fill",       @"title": @"Чат"},
        @{@"icon": @"camera.viewfinder",  @"title": @"Камера"},
        @{@"icon": @"globe",              @"title": @"Поиск"},
        @{@"icon": @"character.book.closed", @"title": @"Перевод"},
    ];

    NSMutableArray<UIButton *> *chips = [NSMutableArray array];
    for (NSDictionary *m in modes) {
        UIButton *chip = [self _modeChip:m[@"title"] icon:m[@"icon"]];
        chip.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:chip];
        [chips addObject:chip];
    }
    self.modeChips = [chips copy];
    [self _setActiveChip:0]; // по умолчанию Чат
}

- (UIButton *)_modeChip:(NSString *)title icon:(NSString *)iconName {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.backgroundColor    = TARS_RAISED;
    b.layer.cornerRadius = TARS_RADIUS_SM;
    b.layer.borderWidth  = TARS_BORDER_W;
    b.layer.borderColor  = TARS_BORDER.CGColor;
    b.tintColor = TARS_TEXT_DIM;

    UIImage *icon = [UIImage systemImageNamed:iconName];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:13
                                                                                      weight:UIImageSymbolWeightMedium];
    [b setImage:[icon imageByApplyingSymbolConfiguration:cfg] forState:UIControlStateNormal];

    UILabel *lbl = [[UILabel alloc] init];
    lbl.text = title;
    lbl.font = TARS_FONT_CAPTION;
    lbl.textColor = TARS_TEXT_DIM;
    lbl.textAlignment = NSTextAlignmentCenter;
    lbl.translatesAutoresizingMaskIntoConstraints = NO;
    [b addSubview:lbl];

    [NSLayoutConstraint activateConstraints:@[
        [lbl.bottomAnchor  constraintEqualToAnchor:b.bottomAnchor constant:-8],
        [lbl.centerXAnchor constraintEqualToAnchor:b.centerXAnchor],
    ]];

    b.imageView.translatesAutoresizingMaskIntoConstraints = NO;
    // иконка сверху, текст снизу — позиционируем через layoutSubviews нет нужды, UIButton сам разберётся
    b.imageEdgeInsets = UIEdgeInsetsMake(-14, 0, 14, 0);

    b.tag = (NSInteger)[@[@"message.fill", @"camera.viewfinder", @"globe", @"character.book.closed"]
                        indexOfObject:iconName];
    [b addTarget:self action:@selector(_chipTapped:) forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)_chipTapped:(UIButton *)sender {
    NSInteger index = sender.tag;
    [self _setActiveChip:index];
    [self _showLangRow:index == 3];  // 3 = Перевод

    // Очки должны быть подключены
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
    TARSRequestMode mode = modeMap[index];
    [self.glassesWrapper triggerAction:mode];
}

- (void)_setActiveChip:(NSInteger)index {
    [self.modeChips enumerateObjectsUsingBlock:^(UIButton *chip, NSUInteger i, BOOL *stop) {
        BOOL active = ((NSInteger)i == index);
        chip.backgroundColor   = active ? TARS_ACCENT_DIM : TARS_RAISED;
        chip.layer.borderColor = active ? TARS_ACCENT_MID.CGColor : TARS_BORDER.CGColor;
        chip.tintColor  = active ? TARS_ACCENT : TARS_TEXT_DIM;
        // текстовый лейбл внутри чипа
        for (UIView *sub in chip.subviews) {
            if ([sub isKindOfClass:[UILabel class]]) {
                ((UILabel *)sub).textColor = active ? TARS_ACCENT : TARS_TEXT_DIM;
            }
        }
    }];
}

// ── Строка выбора языков (скрыта по умолчанию, видна в режиме "Перевод") ──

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
    arrow.textColor = TARS_TEXT_DIM;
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

// ── Нижние кнопки ──────────────────────────────────────────────────────────

- (void)_buildBottomButtons {
    _connectButton  = [self _outlineButton:@"Подключить"   icon:@"antenna.radiowaves.left.and.right" action:@selector(connectTapped)];
    _settingsButton = [self _outlineButton:@"Настройки"    icon:@"gearshape"                         action:@selector(settingsTapped)];
    _galleryButton  = [self _outlineButton:@"Фото с очков" icon:@"photo.on.rectangle.angled"         action:@selector(galleryTapped)];

    [self.view addSubview:_connectButton];
    [self.view addSubview:_settingsButton];
    [self.view addSubview:_galleryButton];
}

- (void)_buildSpinner {
    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _spinner.translatesAutoresizingMaskIntoConstraints = NO;
    _spinner.hidesWhenStopped = YES;
    _spinner.color = TARS_ACCENT;
    [self.view addSubview:_spinner];
}

- (void)_activateConstraints {
    CGFloat m  = TARS_MARGIN;
    CGFloat g  = TARS_GAP;
    CGFloat bh = 50.f;
    CGFloat ch = 90.f;
    CGFloat chipH = 68.f;
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;

    for (UIView *v in @[_connectButton, _settingsButton, _galleryButton]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
    }

    NSArray<UIButton *> *chips = self.modeChips;
    CGFloat chipW = (self.view.bounds.size.width - m * 2 - g * 3) / 4.f;

    [NSLayoutConstraint activateConstraints:@[
        // Карточка очков
        [_glassesCard.topAnchor    constraintEqualToAnchor:safe.topAnchor constant:m],
        [_glassesCard.leadingAnchor  constraintEqualToAnchor:self.view.leadingAnchor constant:m],
        [_glassesCard.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-m],
        [_glassesCard.heightAnchor constraintEqualToConstant:ch],

        // Карточка сервера
        [_serverCard.topAnchor    constraintEqualToAnchor:_glassesCard.bottomAnchor constant:g],
        [_serverCard.leadingAnchor  constraintEqualToAnchor:self.view.leadingAnchor constant:m],
        [_serverCard.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-m],
        [_serverCard.heightAnchor constraintEqualToConstant:ch],

        // Чипы режимов
        [chips[0].topAnchor    constraintEqualToAnchor:_serverCard.bottomAnchor constant:g],
        [chips[0].leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:m],
        [chips[0].widthAnchor  constraintEqualToConstant:chipW],
        [chips[0].heightAnchor constraintEqualToConstant:chipH],

        [chips[1].topAnchor    constraintEqualToAnchor:chips[0].topAnchor],
        [chips[1].leadingAnchor constraintEqualToAnchor:chips[0].trailingAnchor constant:g],
        [chips[1].widthAnchor  constraintEqualToConstant:chipW],
        [chips[1].heightAnchor constraintEqualToConstant:chipH],

        [chips[2].topAnchor    constraintEqualToAnchor:chips[0].topAnchor],
        [chips[2].leadingAnchor constraintEqualToAnchor:chips[1].trailingAnchor constant:g],
        [chips[2].widthAnchor  constraintEqualToConstant:chipW],
        [chips[2].heightAnchor constraintEqualToConstant:chipH],

        [chips[3].topAnchor    constraintEqualToAnchor:chips[0].topAnchor],
        [chips[3].leadingAnchor constraintEqualToAnchor:chips[2].trailingAnchor constant:g],
        [chips[3].widthAnchor  constraintEqualToConstant:chipW],
        [chips[3].heightAnchor constraintEqualToConstant:chipH],

        // Строка выбора языков (скрыта пока не активен режим "Перевод")
        [_langRow.topAnchor      constraintEqualToAnchor:chips[0].bottomAnchor constant:g],
        [_langRow.leadingAnchor  constraintEqualToAnchor:self.view.leadingAnchor constant:m],
        [_langRow.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-m],

        // Спиннер — под строкой языков
        [_spinner.topAnchor    constraintEqualToAnchor:_langRow.bottomAnchor constant:g],
        [_spinner.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],

        // Кнопка галереи
        [_galleryButton.topAnchor    constraintEqualToAnchor:_spinner.bottomAnchor constant:g],
        [_galleryButton.leadingAnchor  constraintEqualToAnchor:self.view.leadingAnchor constant:m],
        [_galleryButton.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-m],
        [_galleryButton.heightAnchor constraintEqualToConstant:bh],

        // Кнопки Connect + Settings в ряд
        [_connectButton.topAnchor    constraintEqualToAnchor:_galleryButton.bottomAnchor constant:g],
        [_connectButton.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:m],
        [_connectButton.widthAnchor  constraintEqualToAnchor:self.view.widthAnchor multiplier:0.5 constant:-(m + g/2)],
        [_connectButton.heightAnchor constraintEqualToConstant:bh],

        [_settingsButton.topAnchor    constraintEqualToAnchor:_connectButton.topAnchor],
        [_settingsButton.leadingAnchor constraintEqualToAnchor:_connectButton.trailingAnchor constant:g],
        [_settingsButton.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-m],
        [_settingsButton.heightAnchor constraintEqualToConstant:bh],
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
    self.serverDot.dotState = TARSStatusDotStateBusy;
    [self.spinner startAnimating];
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
                self.glassesDot.dotState = TARSStatusDotStateError;
                self.glassesStatusLabel.text = @"Не подключены";
                self.glassesStatusLabel.textColor = TARS_ERR;
                self.glassesNameLabel.text = @"—";
                self.batteryLabel.text = @"";
                [self.connectButton setTitle:@"Подключить" forState:UIControlStateNormal];
                [self.spinner stopAnimating];
                self.isConnecting = NO;
                [self.glassesCard setGlowColor:nil animated:YES];
                break;
            case BluetoothConnectionStateScanning:
                self.glassesDot.dotState = TARSStatusDotStateBusy;
                self.glassesStatusLabel.text = @"Поиск...";
                self.glassesStatusLabel.textColor = TARS_WARN;
                [self.connectButton setTitle:@"Остановить" forState:UIControlStateNormal];
                [self.spinner startAnimating];
                self.isConnecting = YES;
                break;
            case BluetoothConnectionStateConnecting:
                self.glassesDot.dotState = TARSStatusDotStateBusy;
                self.glassesStatusLabel.text = @"Подключение...";
                self.glassesStatusLabel.textColor = TARS_WARN;
                [self.spinner startAnimating];
                break;
            case BluetoothConnectionStateConnected:
                self.glassesDot.dotState = TARSStatusDotStateConnected;
                self.glassesStatusLabel.text = @"Подключены";
                self.glassesStatusLabel.textColor = TARS_OK;
                self.glassesNameLabel.text = self.bluetoothManager.connectedDeviceName ?: @"TARS Glasses";
                [self.connectButton setTitle:@"Отключить" forState:UIControlStateNormal];
                [self.spinner stopAnimating];
                self.isConnecting = NO;
                [self.glassesCard setGlowColor:TARS_OK animated:YES];
                break;
            case BluetoothConnectionStateDisconnecting:
                self.glassesDot.dotState = TARSStatusDotStateBusy;
                self.glassesStatusLabel.text = @"Отключение...";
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
        self.modeLabel.text = @"—";
        self.serverDot.dotState = TARSStatusDotStateOff;
    });
}

- (void)glassesSDKWrapperDidChangeMode:(TARSRequestMode)mode {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *title = @"Чат";
        NSInteger chipIdx = 0;
        switch (mode) {
            case TARSRequestModeWebSearch: title = @"Поиск";   chipIdx = 2; break;
            case TARSRequestModeTranslate: title = @"Перевод"; chipIdx = 3; break;
            case TARSRequestModeVision:    title = @"Камера";  chipIdx = 1; break;
            default: break;
        }
        self.modeLabel.text = title;
        [self _setActiveChip:chipIdx];
        [self _showLangRow:mode == TARSRequestModeTranslate];
    });
}

- (void)glassesSDKWrapperDidStartProcessing {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.serverDot.dotState = TARSStatusDotStateBusy;
        self.serverStatusLabel.text = @"Обрабатывает...";
        self.serverStatusLabel.textColor = TARS_ACCENT;
        [self.spinner startAnimating];
        [self.serverCard setGlowColor:TARS_ACCENT animated:YES];
    });
}

- (void)glassesSDKWrapperDidFinishProcessing {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.serverDot.dotState = TARSStatusDotStateConnected;
        self.serverStatusLabel.text = @"Готов";
        self.serverStatusLabel.textColor = TARS_OK;
        [self.spinner stopAnimating];
        [self.serverCard setGlowColor:nil animated:YES];
    });
}

- (void)glassesSDKWrapperDidSavePhoto {
    [self _refreshGalleryButton];
}

- (void)glassesSDKWrapperDidUpdateBatteryLevel:(NSInteger)level isCharging:(BOOL)isCharging {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.batteryLabel.text = isCharging
            ? [NSString stringWithFormat:@"%ld%% ⚡", (long)level]
            : [NSString stringWithFormat:@"%ld%%", (long)level];
        self.batteryLabel.textColor = level < 20 ? TARS_ERR : TARS_TEXT_DIM;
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
        [self.spinner stopAnimating];
        if (ok) {
            self.serverDot.dotState = TARSStatusDotStateConnected;
            self.serverStatusLabel.text = @"Доступен";
            self.serverStatusLabel.textColor = TARS_OK;
            self.serverURLLabel.text = version ?: @"";
            [self.serverCard setGlowColor:nil animated:YES];
        } else {
            self.serverDot.dotState = TARSStatusDotStateError;
            self.serverStatusLabel.text = @"Недоступен";
            self.serverStatusLabel.textColor = TARS_ERR;
            self.serverURLLabel.text = @"";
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
            ? [NSString stringWithFormat:@"Фото с очков  %lu", (unsigned long)count]
            : @"Фото с очков";

        dispatch_async(dispatch_get_main_queue(), ^{
            [self _updateButtonTitle:title button:self.galleryButton];
        });
    });
}

- (void)_updateButtonTitle:(NSString *)title button:(UIButton *)button {
    if (@available(iOS 15.0, *)) {
        UIButtonConfiguration *cfg = button.configuration;
        if (cfg) { cfg.title = title; button.configuration = cfg; return; }
    }
    [button setTitle:title forState:UIControlStateNormal];
}

#pragma mark - Фабрики UI-компонентов

- (UILabel *)_sectionLabel:(NSString *)text {
    UILabel *l = [[UILabel alloc] init];
    NSMutableAttributedString *attr = [[NSMutableAttributedString alloc]
        initWithString:text
            attributes:@{
                NSKernAttributeName: @1.5,
                NSFontAttributeName: TARS_FONT_LABEL,
                NSForegroundColorAttributeName: TARS_TEXT_MUTED,
            }];
    l.attributedText = attr;
    return l;
}

- (UILabel *)_primaryLabel:(NSString *)text {
    UILabel *l = [[UILabel alloc] init];
    l.text = text;
    l.font = TARS_FONT_HEADLINE;
    l.textColor = TARS_TEXT;
    return l;
}

- (UILabel *)_secondaryLabel:(NSString *)text {
    UILabel *l = [[UILabel alloc] init];
    l.text = text;
    l.font = TARS_FONT_MONO_SM;
    l.textColor = TARS_TEXT_DIM;
    return l;
}

- (UILabel *)_monoLabel:(NSString *)text {
    UILabel *l = [[UILabel alloc] init];
    l.text = text;
    l.font = TARS_FONT_MONO;
    l.textColor = TARS_TEXT_DIM;
    return l;
}

- (UIButton *)_outlineButton:(NSString *)title icon:(NSString *)iconName action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.backgroundColor    = TARS_RAISED;
    b.layer.cornerRadius = TARS_RADIUS;
    b.layer.borderWidth  = TARS_BORDER_W;
    b.layer.borderColor  = TARS_BORDER.CGColor;
    b.tintColor = TARS_TEXT_DIM;

    UIImage *icon = [UIImage systemImageNamed:iconName];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:14
                                                                                      weight:UIImageSymbolWeightRegular];
    [b setImage:[icon imageByApplyingSymbolConfiguration:cfg] forState:UIControlStateNormal];
    [b setTitle:[NSString stringWithFormat:@"  %@", title] forState:UIControlStateNormal];
    b.titleLabel.font = TARS_FONT_CAPTION;

    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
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

//
//  SettingsViewController.m
//  SmartGlasses
//
//  Реализация экрана настроек.
//  Содержит поля для настройки сервера и кнопки управления авторизацией.
//

#import "SettingsViewController.h"
#import "GlassesSDKWrapper.h"

@interface SettingsViewController () <UITextFieldDelegate>

/// Поле ввода URL сервера
@property (nonatomic, strong) UITextField *serverURLField;

/// Поле ввода Device ID для аутентификации
@property (nonatomic, strong) UITextField *deviceIdField;

/// Кнопка аутентификации
@property (nonatomic, strong) UIButton *authenticateButton;

/// Метка статуса авторизации
@property (nonatomic, strong) UILabel *authStatusLabel;

/// Кнопка переключения режима анализа изображений
@property (nonatomic, strong) UISegmentedControl *visionModeControl;

/// Индикатор активности
@property (nonatomic, strong) UIActivityIndicatorView *activityIndicator;

@end

@implementation SettingsViewController

#pragma mark - Жизненный цикл

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"Настройки";
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    // Кнопка закрытия
    UIBarButtonItem *closeButton = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
                                                                                 target:self
                                                                                 action:@selector(closeTapped)];
    self.navigationItem.rightBarButtonItem = closeButton;

    if (!self.gatewayService) {
        self.gatewayService = [GatewayService shared];
    }

    [self setupUI];
    [self loadCurrentSettings];
}

#pragma mark - Настройка интерфейса

- (void)setupUI {
    UIScrollView *scrollView = [[UIScrollView alloc] init];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scrollView];

    UIView *contentView = [[UIView alloc] init];
    contentView.translatesAutoresizingMaskIntoConstraints = NO;
    [scrollView addSubview:contentView];

    // --- Секция сервера ---
    UILabel *serverSectionLabel = [self makeSectionLabel:@"СЕРВЕР"];
    [contentView addSubview:serverSectionLabel];

    self.serverURLField = [self makeTextField:@"URL сервера (например: http://localhost:8000)"];
    self.serverURLField.keyboardType = UIKeyboardTypeURL;
    self.serverURLField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.serverURLField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.serverURLField.delegate = self;
    [contentView addSubview:self.serverURLField];

    // --- Секция авторизации ---
    UILabel *authSectionLabel = [self makeSectionLabel:@"АВТОРИЗАЦИЯ"];
    [contentView addSubview:authSectionLabel];

    self.deviceIdField = [self makeTextField:@"Device ID (UUID вашего iPhone)"];
    self.deviceIdField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.deviceIdField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.deviceIdField.delegate = self;
    [contentView addSubview:self.deviceIdField];

    self.authenticateButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.authenticateButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.authenticateButton setTitle:@"Получить токен" forState:UIControlStateNormal];
    [self.authenticateButton addTarget:self action:@selector(authenticateTapped) forControlEvents:UIControlEventTouchUpInside];
    [contentView addSubview:self.authenticateButton];

    self.authStatusLabel = [[UILabel alloc] init];
    self.authStatusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.authStatusLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
    self.authStatusLabel.textColor = [UIColor secondaryLabelColor];
    self.authStatusLabel.text = @"Не авторизован";
    self.authStatusLabel.numberOfLines = 0;
    [contentView addSubview:self.authStatusLabel];

    // --- Секция очков ---
    UILabel *glassesSectionLabel = [self makeSectionLabel:@"ОЧКИ — РЕЖИМ АНАЛИЗА"];
    [contentView addSubview:glassesSectionLabel];

    self.visionModeControl = [[UISegmentedControl alloc] initWithItems:@[@"Для слабовидящих", @"Общий анализ"]];
    self.visionModeControl.translatesAutoresizingMaskIntoConstraints = NO;
    self.visionModeControl.selectedSegmentIndex = 0;
    [self.visionModeControl addTarget:self action:@selector(visionModeChanged:) forControlEvents:UIControlEventValueChanged];
    [contentView addSubview:self.visionModeControl];

    // --- Индикатор активности ---
    self.activityIndicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.activityIndicator.translatesAutoresizingMaskIntoConstraints = NO;
    self.activityIndicator.hidesWhenStopped = YES;
    [contentView addSubview:self.activityIndicator];

    // --- Constraints ---
    CGFloat margin = 20.0;

    [NSLayoutConstraint activateConstraints:@[
        [scrollView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scrollView.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],

        [contentView.topAnchor constraintEqualToAnchor:scrollView.topAnchor],
        [contentView.leadingAnchor constraintEqualToAnchor:scrollView.leadingAnchor],
        [contentView.trailingAnchor constraintEqualToAnchor:scrollView.trailingAnchor],
        [contentView.bottomAnchor constraintEqualToAnchor:scrollView.bottomAnchor],
        [contentView.widthAnchor constraintEqualToAnchor:scrollView.widthAnchor],

        // Секция сервера
        [serverSectionLabel.topAnchor constraintEqualToAnchor:contentView.topAnchor constant:margin],
        [serverSectionLabel.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:margin],

        [self.serverURLField.topAnchor constraintEqualToAnchor:serverSectionLabel.bottomAnchor constant:8],
        [self.serverURLField.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:margin],
        [self.serverURLField.trailingAnchor constraintEqualToAnchor:contentView.trailingAnchor constant:-margin],
        [self.serverURLField.heightAnchor constraintEqualToConstant:44],

        // Секция авторизации
        [authSectionLabel.topAnchor constraintEqualToAnchor:self.serverURLField.bottomAnchor constant:24],
        [authSectionLabel.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:margin],

        [self.deviceIdField.topAnchor constraintEqualToAnchor:authSectionLabel.bottomAnchor constant:8],
        [self.deviceIdField.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:margin],
        [self.deviceIdField.trailingAnchor constraintEqualToAnchor:contentView.trailingAnchor constant:-margin],
        [self.deviceIdField.heightAnchor constraintEqualToConstant:44],

        [self.authenticateButton.topAnchor constraintEqualToAnchor:self.deviceIdField.bottomAnchor constant:12],
        [self.authenticateButton.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:margin],
        [self.authenticateButton.trailingAnchor constraintEqualToAnchor:contentView.trailingAnchor constant:-margin],
        [self.authenticateButton.heightAnchor constraintEqualToConstant:44],

        [self.authStatusLabel.topAnchor constraintEqualToAnchor:self.authenticateButton.bottomAnchor constant:8],
        [self.authStatusLabel.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:margin],
        [self.authStatusLabel.trailingAnchor constraintEqualToAnchor:contentView.trailingAnchor constant:-margin],

        // Секция очков
        [glassesSectionLabel.topAnchor constraintEqualToAnchor:self.authStatusLabel.bottomAnchor constant:24],
        [glassesSectionLabel.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:margin],

        [self.visionModeControl.topAnchor constraintEqualToAnchor:glassesSectionLabel.bottomAnchor constant:8],
        [self.visionModeControl.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:margin],
        [self.visionModeControl.trailingAnchor constraintEqualToAnchor:contentView.trailingAnchor constant:-margin],

        // Индикатор
        [self.activityIndicator.topAnchor constraintEqualToAnchor:self.visionModeControl.bottomAnchor constant:20],
        [self.activityIndicator.centerXAnchor constraintEqualToAnchor:contentView.centerXAnchor],
        [self.activityIndicator.bottomAnchor constraintEqualToAnchor:contentView.bottomAnchor constant:-margin],
    ]];
}

/// Создаёт секционный заголовок в стиле iOS Settings
- (UILabel *)makeSectionLabel:(NSString *)text {
    UILabel *label = [[UILabel alloc] init];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = text;
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
    label.textColor = [UIColor secondaryLabelColor];
    return label;
}

/// Создаёт UITextField с placeholder и стандартным стилем
- (UITextField *)makeTextField:(NSString *)placeholder {
    UITextField *field = [[UITextField alloc] init];
    field.translatesAutoresizingMaskIntoConstraints = NO;
    field.placeholder = placeholder;
    field.borderStyle = UITextBorderStyleRoundedRect;
    field.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    field.clearButtonMode = UITextFieldViewModeWhileEditing;
    return field;
}

#pragma mark - Загрузка текущих настроек

- (void)loadCurrentSettings {
    // Загружаем текущий URL сервера
    self.serverURLField.text = self.gatewayService.baseURL;

    // Загружаем Device ID из UserDefaults
    NSString *savedDeviceId = [[NSUserDefaults standardUserDefaults] stringForKey:@"SmartGlassesDeviceId"];
    if (savedDeviceId.length == 0) {
        // Генерируем UUID устройства по умолчанию
        savedDeviceId = [[[UIDevice currentDevice] identifierForVendor] UUIDString];
    }
    self.deviceIdField.text = savedDeviceId;

    // Статус авторизации
    if (self.gatewayService.authToken.length > 0) {
        self.authStatusLabel.text = @"Авторизован ✓";
        self.authStatusLabel.textColor = [UIColor systemGreenColor];
    }

    // Загружаем режим анализа изображений
    GlassesVisionMode visionMode = [GlassesSDKWrapper shared].visionMode;
    self.visionModeControl.selectedSegmentIndex = (NSInteger)visionMode;
}

#pragma mark - Действия

- (void)authenticateTapped {
    NSString *deviceId = [self.deviceIdField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];

    if (!deviceId.length) {
        [self showAlertWithTitle:@"Ошибка" message:@"Введите Device ID для авторизации"];
        return;
    }

    // Сохраняем Device ID
    [[NSUserDefaults standardUserDefaults] setObject:deviceId forKey:@"SmartGlassesDeviceId"];
    [[NSUserDefaults standardUserDefaults] synchronize];

    self.authenticateButton.enabled = NO;
    [self.activityIndicator startAnimating];

    [self.gatewayService authenticateDeviceId:deviceId completion:^(NSString *token, NSError *error) {
        self.authenticateButton.enabled = YES;
        [self.activityIndicator stopAnimating];

        if (error) {
            self.authStatusLabel.text = [NSString stringWithFormat:@"Ошибка: %@", error.localizedDescription];
            self.authStatusLabel.textColor = [UIColor systemRedColor];
            NSLog(@"[SettingsVC] Ошибка аутентификации: %@", error.localizedDescription);
        } else {
            self.authStatusLabel.text = @"Авторизован ✓";
            self.authStatusLabel.textColor = [UIColor systemGreenColor];
            NSLog(@"[SettingsVC] Аутентификация успешна");
        }
    }];
}

- (void)visionModeChanged:(UISegmentedControl *)control {
    GlassesVisionMode mode = (GlassesVisionMode)control.selectedSegmentIndex;
    [GlassesSDKWrapper shared].visionMode = mode;
    NSLog(@"[SettingsVC] Режим анализа изображений изменён на: %ld", (long)mode);
}

- (void)closeTapped {
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - UITextFieldDelegate

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    if (textField == self.serverURLField) {
        [self.deviceIdField becomeFirstResponder];
    } else {
        [textField resignFirstResponder];
    }
    return YES;
}

#pragma mark - Вспомогательные методы

- (void)showAlertWithTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

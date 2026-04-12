//
//  MainViewController.m
//  SmartGlasses
//
//  Реализация главного экрана приложения.
//  Отображает статус Bluetooth-соединения с очками и доступности backend.
//  Не содержит бизнес-логику — только UI и делегирование сервисам.
//

#import "MainViewController.h"
#import "GlassesCommand.h"
#import "GatewayResponse.h"
#import "SettingsViewController.h"

@interface MainViewController () <BluetoothManagerDelegate, GlassesSDKWrapperDelegate>

// --- UI-элементы ---

/// Метка статуса Bluetooth-соединения с очками
@property (nonatomic, strong) UILabel *bluetoothStatusLabel;

/// Метка статуса соединения с backend
@property (nonatomic, strong) UILabel *serverStatusLabel;

/// Метка с именем подключённых очков
@property (nonatomic, strong) UILabel *deviceNameLabel;

/// Метка версии backend
@property (nonatomic, strong) UILabel *serverVersionLabel;

/// Кнопка подключения/отключения очков
@property (nonatomic, strong) UIButton *connectButton;

/// Кнопка проверки доступности сервера
@property (nonatomic, strong) UIButton *testServerButton;

/// Кнопка перехода в настройки
@property (nonatomic, strong) UIButton *settingsButton;

/// Индикатор активности для асинхронных операций
@property (nonatomic, strong) UIActivityIndicatorView *activityIndicator;

/// Контейнер для статусных блоков
@property (nonatomic, strong) UIStackView *statusStackView;

/// YES — идёт сканирование/подключение BT
@property (nonatomic, assign) BOOL isConnecting;

@end

@implementation MainViewController

#pragma mark - Жизненный цикл

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"Smart Glasses";
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    // Настраиваем сервисы по умолчанию если не были инжектированы
    if (!self.bluetoothManager) {
        self.bluetoothManager = [BluetoothManager shared];
    }
    if (!self.gatewayService) {
        self.gatewayService = [GatewayService shared];
    }
    if (!self.glassesWrapper) {
        self.glassesWrapper = [GlassesSDKWrapper shared];
    }

    // Подписываемся на события
    self.bluetoothManager.delegate = self;
    self.glassesWrapper.delegate = self;

    [self setupUI];
    [self updateUIForConnectionState:BluetoothConnectionStateDisconnected];
}

#pragma mark - Настройка интерфейса

- (void)setupUI {
    // Создаём основной scroll view для поддержки разных размеров экрана
    UIScrollView *scrollView = [[UIScrollView alloc] init];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scrollView];

    UIView *contentView = [[UIView alloc] init];
    contentView.translatesAutoresizingMaskIntoConstraints = NO;
    [scrollView addSubview:contentView];

    // --- Блок статуса очков ---
    UIView *glassesCard = [self makeStatusCardWithTitle:@"Очки"];
    [contentView addSubview:glassesCard];

    self.bluetoothStatusLabel = [self makeLabelWithText:@"Не подключено" style:UIFontTextStyleBody];
    self.bluetoothStatusLabel.textColor = [UIColor systemRedColor];
    [glassesCard addSubview:self.bluetoothStatusLabel];

    self.deviceNameLabel = [self makeLabelWithText:@"—" style:UIFontTextStyleCaption1];
    self.deviceNameLabel.textColor = [UIColor secondaryLabelColor];
    [glassesCard addSubview:self.deviceNameLabel];

    // --- Блок статуса сервера ---
    UIView *serverCard = [self makeStatusCardWithTitle:@"Gateway Backend"];
    [contentView addSubview:serverCard];

    self.serverStatusLabel = [self makeLabelWithText:@"Неизвестно" style:UIFontTextStyleBody];
    self.serverStatusLabel.textColor = [UIColor systemOrangeColor];
    [serverCard addSubview:self.serverStatusLabel];

    self.serverVersionLabel = [self makeLabelWithText:@"v—" style:UIFontTextStyleCaption1];
    self.serverVersionLabel.textColor = [UIColor secondaryLabelColor];
    [serverCard addSubview:self.serverVersionLabel];

    // --- Кнопки управления ---
    self.connectButton = [self makeButtonWithTitle:@"Подключить очки"
                                             style:UIButtonConfigurationStyleFilled
                                            action:@selector(connectButtonTapped)];

    self.testServerButton = [self makeButtonWithTitle:@"Проверить сервер"
                                               style:UIButtonConfigurationStyleBordered
                                              action:@selector(testServerButtonTapped)];

    self.settingsButton = [self makeButtonWithTitle:@"Настройки"
                                             style:UIButtonConfigurationStyleBordered
                                            action:@selector(settingsButtonTapped)];

    // --- Индикатор активности ---
    self.activityIndicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.activityIndicator.translatesAutoresizingMaskIntoConstraints = NO;
    self.activityIndicator.hidesWhenStopped = YES;
    [contentView addSubview:self.activityIndicator];

    // Добавляем кнопки в контейнер
    self.statusStackView = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.connectButton,
        self.testServerButton,
        self.settingsButton
    ]];
    self.statusStackView.axis = UILayoutConstraintAxisVertical;
    self.statusStackView.spacing = 12.0;
    self.statusStackView.distribution = UIStackViewDistributionFillEqually;
    self.statusStackView.translatesAutoresizingMaskIntoConstraints = NO;
    [contentView addSubview:self.statusStackView];

    // --- Настройка constraints ---
    CGFloat margin = 20.0;
    CGFloat cardHeight = 90.0;

    [NSLayoutConstraint activateConstraints:@[
        // ScrollView
        [scrollView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scrollView.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],

        // ContentView
        [contentView.topAnchor constraintEqualToAnchor:scrollView.topAnchor],
        [contentView.leadingAnchor constraintEqualToAnchor:scrollView.leadingAnchor],
        [contentView.trailingAnchor constraintEqualToAnchor:scrollView.trailingAnchor],
        [contentView.bottomAnchor constraintEqualToAnchor:scrollView.bottomAnchor],
        [contentView.widthAnchor constraintEqualToAnchor:scrollView.widthAnchor],

        // Карточка очков
        [glassesCard.topAnchor constraintEqualToAnchor:contentView.topAnchor constant:margin],
        [glassesCard.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:margin],
        [glassesCard.trailingAnchor constraintEqualToAnchor:contentView.trailingAnchor constant:-margin],
        [glassesCard.heightAnchor constraintEqualToConstant:cardHeight],

        // Лейблы внутри карточки очков
        [self.bluetoothStatusLabel.topAnchor constraintEqualToAnchor:glassesCard.topAnchor constant:12],
        [self.bluetoothStatusLabel.leadingAnchor constraintEqualToAnchor:glassesCard.leadingAnchor constant:16],
        [self.bluetoothStatusLabel.trailingAnchor constraintEqualToAnchor:glassesCard.trailingAnchor constant:-16],

        [self.deviceNameLabel.topAnchor constraintEqualToAnchor:self.bluetoothStatusLabel.bottomAnchor constant:4],
        [self.deviceNameLabel.leadingAnchor constraintEqualToAnchor:glassesCard.leadingAnchor constant:16],
        [self.deviceNameLabel.trailingAnchor constraintEqualToAnchor:glassesCard.trailingAnchor constant:-16],

        // Карточка сервера
        [serverCard.topAnchor constraintEqualToAnchor:glassesCard.bottomAnchor constant:12],
        [serverCard.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:margin],
        [serverCard.trailingAnchor constraintEqualToAnchor:contentView.trailingAnchor constant:-margin],
        [serverCard.heightAnchor constraintEqualToConstant:cardHeight],

        // Лейблы внутри карточки сервера
        [self.serverStatusLabel.topAnchor constraintEqualToAnchor:serverCard.topAnchor constant:12],
        [self.serverStatusLabel.leadingAnchor constraintEqualToAnchor:serverCard.leadingAnchor constant:16],
        [self.serverStatusLabel.trailingAnchor constraintEqualToAnchor:serverCard.trailingAnchor constant:-16],

        [self.serverVersionLabel.topAnchor constraintEqualToAnchor:self.serverStatusLabel.bottomAnchor constant:4],
        [self.serverVersionLabel.leadingAnchor constraintEqualToAnchor:serverCard.leadingAnchor constant:16],
        [self.serverVersionLabel.trailingAnchor constraintEqualToAnchor:serverCard.trailingAnchor constant:-16],

        // Индикатор активности
        [self.activityIndicator.topAnchor constraintEqualToAnchor:serverCard.bottomAnchor constant:20],
        [self.activityIndicator.centerXAnchor constraintEqualToAnchor:contentView.centerXAnchor],

        // Кнопки
        [self.statusStackView.topAnchor constraintEqualToAnchor:self.activityIndicator.bottomAnchor constant:20],
        [self.statusStackView.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor constant:margin],
        [self.statusStackView.trailingAnchor constraintEqualToAnchor:contentView.trailingAnchor constant:-margin],
        [self.statusStackView.bottomAnchor constraintEqualToAnchor:contentView.bottomAnchor constant:-margin],
    ]];
}

/// Создаёт карточку-контейнер для статусной информации
- (UIView *)makeStatusCardWithTitle:(NSString *)title {
    UIView *card = [[UIView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = [UIColor secondarySystemBackgroundColor];
    card.layer.cornerRadius = 12.0;
    card.layer.masksToBounds = YES;

    // Заголовок карточки
    UILabel *titleLabel = [self makeLabelWithText:title style:UIFontTextStyleHeadline];
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:titleLabel];

    // Горизонтальная линия-разделитель
    UIView *separator = [[UIView alloc] init];
    separator.translatesAutoresizingMaskIntoConstraints = NO;
    separator.backgroundColor = [UIColor separatorColor];
    [card addSubview:separator];

    [NSLayoutConstraint activateConstraints:@[
        [titleLabel.topAnchor constraintEqualToAnchor:card.topAnchor constant:8],
        [titleLabel.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [titleLabel.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],

        [separator.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:8],
        [separator.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [separator.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [separator.heightAnchor constraintEqualToConstant:0.5],
    ]];

    return card;
}

/// Создаёт UILabel с заданным текстом и стилем
- (UILabel *)makeLabelWithText:(NSString *)text style:(UIFontTextStyle)style {
    UILabel *label = [[UILabel alloc] init];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = text;
    label.font = [UIFont preferredFontForTextStyle:style];
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = 1;
    return label;
}

/// Создаёт UIButton с заданным стилем и действием
- (UIButton *)makeButtonWithTitle:(NSString *)title
                            style:(UIButtonConfigurationStyle)style
                           action:(SEL)action {
    UIButton *button;

    if (@available(iOS 15.0, *)) {
        UIButtonConfiguration *config = [UIButtonConfiguration configurationWithStyle:style];
        config.title = title;
        button = [UIButton buttonWithConfiguration:config primaryAction:nil];
    } else {
        button = [UIButton buttonWithType:UIButtonTypeSystem];
        [button setTitle:title forState:UIControlStateNormal];
    }

    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [button.heightAnchor constraintEqualToConstant:50.0].active = YES;

    return button;
}

#pragma mark - Обновление UI

/// Обновляет UI в соответствии с текущим состоянием Bluetooth-соединения
- (void)updateUIForConnectionState:(BluetoothConnectionState)state {
    dispatch_async(dispatch_get_main_queue(), ^{
        switch (state) {
            case BluetoothConnectionStateDisconnected:
                self.bluetoothStatusLabel.text = @"Не подключено";
                self.bluetoothStatusLabel.textColor = [UIColor systemRedColor];
                self.deviceNameLabel.text = @"—";
                [self.connectButton setTitle:@"Подключить очки" forState:UIControlStateNormal];
                self.connectButton.enabled = YES;
                [self.activityIndicator stopAnimating];
                self.isConnecting = NO;
                break;

            case BluetoothConnectionStateScanning:
                self.bluetoothStatusLabel.text = @"Поиск устройств...";
                self.bluetoothStatusLabel.textColor = [UIColor systemOrangeColor];
                [self.connectButton setTitle:@"Остановить поиск" forState:UIControlStateNormal];
                [self.activityIndicator startAnimating];
                self.isConnecting = YES;
                break;

            case BluetoothConnectionStateConnecting:
                self.bluetoothStatusLabel.text = @"Подключение...";
                self.bluetoothStatusLabel.textColor = [UIColor systemOrangeColor];
                [self.connectButton setTitle:@"Отмена" forState:UIControlStateNormal];
                [self.activityIndicator startAnimating];
                self.isConnecting = YES;
                break;

            case BluetoothConnectionStateConnected:
                self.bluetoothStatusLabel.text = @"Подключено";
                self.bluetoothStatusLabel.textColor = [UIColor systemGreenColor];
                self.deviceNameLabel.text = self.bluetoothManager.connectedDeviceName ?: @"Очки";
                [self.connectButton setTitle:@"Отключить очки" forState:UIControlStateNormal];
                self.connectButton.enabled = YES;
                [self.activityIndicator stopAnimating];
                self.isConnecting = NO;
                break;

            case BluetoothConnectionStateDisconnecting:
                self.bluetoothStatusLabel.text = @"Отключение...";
                self.bluetoothStatusLabel.textColor = [UIColor systemOrangeColor];
                self.connectButton.enabled = NO;
                [self.activityIndicator startAnimating];
                break;
        }
    });
}

/// Обновляет UI статуса сервера
- (void)updateServerStatus:(BOOL)isAvailable version:(nullable NSString *)version {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (isAvailable) {
            self.serverStatusLabel.text = @"Доступен";
            self.serverStatusLabel.textColor = [UIColor systemGreenColor];
            self.serverVersionLabel.text = version ? [NSString stringWithFormat:@"v%@", version] : @"v—";
        } else {
            self.serverStatusLabel.text = @"Недоступен";
            self.serverStatusLabel.textColor = [UIColor systemRedColor];
            self.serverVersionLabel.text = @"v—";
        }
    });
}

#pragma mark - Действия кнопок

- (void)connectButtonTapped {
    if (self.bluetoothManager.isConnected) {
        // Отключаем очки
        [self.bluetoothManager disconnect];
        [self.glassesWrapper teardownSDK];
    } else if (self.isConnecting) {
        // Останавливаем сканирование
        [self.bluetoothManager stopScanning];
    } else {
        // Начинаем сканирование
        if (!self.bluetoothManager.isBluetoothAvailable) {
            [self showAlertWithTitle:@"Bluetooth недоступен"
                             message:@"Пожалуйста, включите Bluetooth в настройках устройства."];
            return;
        }
        [self.bluetoothManager startScanning];
        [self updateUIForConnectionState:BluetoothConnectionStateScanning];
    }
}

- (void)testServerButtonTapped {
    self.testServerButton.enabled = NO;
    [self.activityIndicator startAnimating];

    [self.gatewayService getStatusWithCompletion:^(BOOL ok, NSString *version) {
        self.testServerButton.enabled = YES;
        [self updateServerStatus:ok version:version];

        if (!ok) {
            [self showAlertWithTitle:@"Сервер недоступен"
                             message:@"Не удалось подключиться к gateway-backend. Проверьте настройки сети."];
        }
    }];
}

- (void)settingsButtonTapped {
    SettingsViewController *settingsVC = [[SettingsViewController alloc] init];
    settingsVC.gatewayService = self.gatewayService;
    UINavigationController *navVC = [[UINavigationController alloc] initWithRootViewController:settingsVC];
    [self presentViewController:navVC animated:YES completion:nil];
}

#pragma mark - BluetoothManagerDelegate

- (void)bluetoothManagerDidUpdateAvailability:(BOOL)isAvailable {
    if (!isAvailable) {
        [self showAlertWithTitle:@"Bluetooth выключен"
                         message:@"Включите Bluetooth для работы с очками."];
    }
}

- (void)bluetoothManagerDidChangeConnectionState:(BluetoothConnectionState)state {
    [self updateUIForConnectionState:state];
}

- (void)bluetoothManagerDidConnect {
    // Активируем SDK после подключения
    [self.glassesWrapper setupSDK];
    NSLog(@"[MainViewController] Очки подключены, SDK активирован");
}

- (void)bluetoothManagerDidDisconnectWithError:(nullable NSError *)error {
    [self.glassesWrapper teardownSDK];

    if (error) {
        [self showAlertWithTitle:@"Соединение прервано"
                         message:error.localizedDescription ?: @"Очки были неожиданно отключены."];
    }
}

- (void)bluetoothManagerDidFailWithError:(NSError *)error {
    [self showAlertWithTitle:@"Ошибка подключения"
                     message:error.localizedDescription ?: @"Не удалось подключиться к очкам."];
}

- (void)bluetoothManagerDidDiscoverPeripherals:(NSArray<CBPeripheral *> *)peripherals {
    // Автоматически подключаемся к первому найденному устройству
    // В продакшн-версии: показать список и предложить выбрать
    if (peripherals.count > 0 && !self.bluetoothManager.isConnected) {
        CBPeripheral *firstDevice = peripherals.firstObject;
        NSLog(@"[MainViewController] Найдено устройство: %@, подключаемся...", firstDevice.name);
        [self.bluetoothManager connect:firstDevice];
    }
}

#pragma mark - GlassesSDKWrapperDelegate

- (void)glassesSDKWrapperDidReceiveGesture:(GlassesCommand *)command {
    NSLog(@"[MainViewController] Жест от очков: %@", command.gesture);

    // Отправляем команду на backend
    [self.gatewayService sendCommand:command.gesture
                            metadata:command.metadata ?: @{}
                          completion:^(NSDictionary *response, NSError *error) {
        if (error) {
            NSLog(@"[MainViewController] Ошибка отправки команды: %@", error.localizedDescription);
        } else {
            NSLog(@"[MainViewController] Команда отправлена, ответ: %@", response);
        }
    }];
}

- (void)glassesSDKWrapperDidReceiveAudioData:(NSData *)audioData {
    NSLog(@"[MainViewController] Получены аудиоданные от очков (%lu байт)", (unsigned long)audioData.length);

    // Отправляем аудио на backend
    // TODO: определить длительность из реального размера данных
    NSInteger estimatedDurationMs = (NSInteger)(audioData.length / 32); // грубая оценка для 16kHz PCM
    [self.gatewayService sendAudioData:audioData
                            durationMs:estimatedDurationMs
                            completion:^(NSDictionary *response, NSError *error) {
        if (error) {
            NSLog(@"[MainViewController] Ошибка отправки аудио: %@", error.localizedDescription);
        } else {
            NSLog(@"[MainViewController] Аудио отправлено, ответ: %@", response);
        }
    }];
}

- (void)glassesSDKWrapperDidUpdateBatteryLevel:(NSInteger)level isCharging:(BOOL)isCharging {
    NSLog(@"[MainViewController] Батарея очков: %ld%%, зарядка: %@", (long)level, isCharging ? @"да" : @"нет");
    // TODO: обновить UI с уровнем заряда очков
}

- (void)glassesSDKWrapperDidFailWithError:(NSError *)error {
    [self showAlertWithTitle:@"Ошибка очков" message:error.localizedDescription];
}

#pragma mark - Вспомогательные методы

/// Показывает UIAlertController с заданным заголовком и сообщением
- (void)showAlertWithTitle:(NSString *)title message:(NSString *)message {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        UIAlertAction *ok = [UIAlertAction actionWithTitle:@"OK"
                                                     style:UIAlertActionStyleDefault
                                                   handler:nil];
        [alert addAction:ok];
        [self presentViewController:alert animated:YES completion:nil];
    });
}

@end

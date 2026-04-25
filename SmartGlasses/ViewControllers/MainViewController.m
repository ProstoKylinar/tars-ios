//
//  MainViewController.m
//  SmartGlasses
//
//  Главный экран TARS. Только UI — никакой бизнес-логики.
//  Вся обработка очков и сервера — в GlassesSDKWrapper.
//

#import "MainViewController.h"
#import "SettingsViewController.h"
#import "PhotoGalleryViewController.h"

/// Названия режимов для отображения в UI
static NSString *modeTitle(TARSRequestMode mode) {
    switch (mode) {
        case TARSRequestModeChat:       return @"Чат";
        case TARSRequestModeWebSearch:  return @"Поиск";
        case TARSRequestModeTranslate:  return @"Перевод";
        case TARSRequestModeVision:     return @"Камера";
    }
}

@interface MainViewController () <TARSBluetoothManagerDelegate, GlassesSDKWrapperDelegate>

// UI
@property (nonatomic, strong) UILabel *glassesStatusLabel;
@property (nonatomic, strong) UILabel *deviceNameLabel;
@property (nonatomic, strong) UILabel *serverStatusLabel;
@property (nonatomic, strong) UILabel *modeLabel;
@property (nonatomic, strong) UILabel *batteryLabel;
@property (nonatomic, strong) UIButton *connectButton;
@property (nonatomic, strong) UIButton *serverButton;
@property (nonatomic, strong) UIButton *settingsButton;
@property (nonatomic, strong) UIButton *galleryButton;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;

// Состояние
@property (nonatomic, assign) BOOL isConnecting;

@end

@implementation MainViewController

#pragma mark - Жизненный цикл

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"TARS";
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    // Берём синглтоны если не инжектированы
    if (!self.bluetoothManager) self.bluetoothManager = [TARSBluetoothManager shared];
    if (!self.gatewayService)   self.gatewayService   = [GatewayService shared];
    if (!self.glassesWrapper)   self.glassesWrapper   = [GlassesSDKWrapper shared];

    self.bluetoothManager.delegate = self;
    self.glassesWrapper.delegate   = self;

    [self buildUI];
}

#pragma mark - Построение UI

- (void)buildUI {
    // ── Карточка очков ────────────────────────────────────────────────────────
    UIView *glassesCard = [self card];
    [self.view addSubview:glassesCard];

    UILabel *glassesTitle = [self label:@"Очки" style:UIFontTextStyleHeadline];
    self.glassesStatusLabel = [self label:@"Не подключены" style:UIFontTextStyleBody];
    self.glassesStatusLabel.textColor = [UIColor systemRedColor];
    self.deviceNameLabel = [self label:@"—" style:UIFontTextStyleCaption1];
    self.deviceNameLabel.textColor = [UIColor secondaryLabelColor];
    self.batteryLabel = [self label:@"" style:UIFontTextStyleCaption2];
    self.batteryLabel.textColor = [UIColor secondaryLabelColor];

    [glassesCard addSubview:glassesTitle];
    [glassesCard addSubview:self.glassesStatusLabel];
    [glassesCard addSubview:self.deviceNameLabel];
    [glassesCard addSubview:self.batteryLabel];

    // ── Карточка сервера ──────────────────────────────────────────────────────
    UIView *serverCard = [self card];
    [self.view addSubview:serverCard];

    UILabel *serverTitle = [self label:@"Сервер" style:UIFontTextStyleHeadline];
    self.serverStatusLabel = [self label:@"Неизвестно" style:UIFontTextStyleBody];
    self.serverStatusLabel.textColor = [UIColor systemOrangeColor];
    self.modeLabel = [self label:@"Режим: Чат" style:UIFontTextStyleCaption1];
    self.modeLabel.textColor = [UIColor secondaryLabelColor];

    [serverCard addSubview:serverTitle];
    [serverCard addSubview:self.serverStatusLabel];
    [serverCard addSubview:self.modeLabel];

    // ── Кнопки ────────────────────────────────────────────────────────────────
    self.connectButton = [self buttonTitle:@"Подключить очки" action:@selector(connectTapped) filled:YES];
    self.serverButton  = [self buttonTitle:@"Проверить сервер" action:@selector(serverTapped) filled:NO];
    self.settingsButton = [self buttonTitle:@"Настройки" action:@selector(settingsTapped) filled:NO];
    self.galleryButton  = [self buttonTitle:[self galleryButtonTitle] action:@selector(galleryTapped) filled:NO];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.spinner.translatesAutoresizingMaskIntoConstraints = NO;
    self.spinner.hidesWhenStopped = YES;

    [self.view addSubview:self.connectButton];
    [self.view addSubview:self.serverButton];
    [self.view addSubview:self.settingsButton];
    [self.view addSubview:self.galleryButton];
    [self.view addSubview:self.spinner];

    // ── Constraints ───────────────────────────────────────────────────────────
    CGFloat m = 20, bh = 50, ch = 100;
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;

    for (UIView *v in @[glassesCard, serverCard,
                        glassesTitle, self.glassesStatusLabel, self.deviceNameLabel, self.batteryLabel,
                        serverTitle, self.serverStatusLabel, self.modeLabel,
                        self.connectButton, self.serverButton, self.settingsButton, self.galleryButton]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
    }

    [NSLayoutConstraint activateConstraints:@[
        // Карточка очков
        [glassesCard.topAnchor constraintEqualToAnchor:safe.topAnchor constant:m],
        [glassesCard.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:m],
        [glassesCard.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-m],
        [glassesCard.heightAnchor constraintEqualToConstant:ch],

        [glassesTitle.topAnchor constraintEqualToAnchor:glassesCard.topAnchor constant:12],
        [glassesTitle.leadingAnchor constraintEqualToAnchor:glassesCard.leadingAnchor constant:16],
        [self.glassesStatusLabel.topAnchor constraintEqualToAnchor:glassesTitle.bottomAnchor constant:6],
        [self.glassesStatusLabel.leadingAnchor constraintEqualToAnchor:glassesCard.leadingAnchor constant:16],
        [self.deviceNameLabel.topAnchor constraintEqualToAnchor:self.glassesStatusLabel.bottomAnchor constant:2],
        [self.deviceNameLabel.leadingAnchor constraintEqualToAnchor:glassesCard.leadingAnchor constant:16],
        [self.batteryLabel.centerYAnchor constraintEqualToAnchor:glassesTitle.centerYAnchor],
        [self.batteryLabel.trailingAnchor constraintEqualToAnchor:glassesCard.trailingAnchor constant:-16],

        // Карточка сервера
        [serverCard.topAnchor constraintEqualToAnchor:glassesCard.bottomAnchor constant:12],
        [serverCard.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:m],
        [serverCard.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-m],
        [serverCard.heightAnchor constraintEqualToConstant:ch],

        [serverTitle.topAnchor constraintEqualToAnchor:serverCard.topAnchor constant:12],
        [serverTitle.leadingAnchor constraintEqualToAnchor:serverCard.leadingAnchor constant:16],
        [self.serverStatusLabel.topAnchor constraintEqualToAnchor:serverTitle.bottomAnchor constant:6],
        [self.serverStatusLabel.leadingAnchor constraintEqualToAnchor:serverCard.leadingAnchor constant:16],
        [self.modeLabel.topAnchor constraintEqualToAnchor:self.serverStatusLabel.bottomAnchor constant:2],
        [self.modeLabel.leadingAnchor constraintEqualToAnchor:serverCard.leadingAnchor constant:16],

        // Спиннер
        [self.spinner.topAnchor constraintEqualToAnchor:serverCard.bottomAnchor constant:16],
        [self.spinner.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],

        // Кнопки
        [self.connectButton.topAnchor constraintEqualToAnchor:self.spinner.bottomAnchor constant:16],
        [self.connectButton.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:m],
        [self.connectButton.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-m],
        [self.connectButton.heightAnchor constraintEqualToConstant:bh],

        [self.serverButton.topAnchor constraintEqualToAnchor:self.connectButton.bottomAnchor constant:12],
        [self.serverButton.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:m],
        [self.serverButton.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-m],
        [self.serverButton.heightAnchor constraintEqualToConstant:bh],

        [self.settingsButton.topAnchor constraintEqualToAnchor:self.serverButton.bottomAnchor constant:12],
        [self.settingsButton.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:m],
        [self.settingsButton.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-m],
        [self.settingsButton.heightAnchor constraintEqualToConstant:bh],

        [self.galleryButton.topAnchor constraintEqualToAnchor:self.settingsButton.bottomAnchor constant:12],
        [self.galleryButton.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:m],
        [self.galleryButton.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-m],
        [self.galleryButton.heightAnchor constraintEqualToConstant:bh],
    ]];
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
            [self alert:@"Bluetooth недоступен" msg:@"Включите Bluetooth в настройках."];
            return;
        }
        [self.bluetoothManager startScanning];
    }
}

- (void)serverTapped {
    self.serverButton.enabled = NO;
    [self.spinner startAnimating];
    [self.gatewayService getStatusWithCompletion:^(BOOL ok, NSString *version) {
        self.serverButton.enabled = YES;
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

/// Возвращает заголовок кнопки галереи с количеством сохранённых фото.
/// Вызывать только из фонового потока — выполняет I/O.
- (NSString *)galleryButtonTitle {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *photosDir = [docs stringByAppendingPathComponent:@"TARSPhotos"];
    NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:photosDir error:nil];
    NSUInteger count = [[files filteredArrayUsingPredicate:
        [NSPredicate predicateWithFormat:@"self ENDSWITH[c] '.jpg'"]] count];
    return count > 0
        ? [NSString stringWithFormat:@"Фото с очков (%lu)", (unsigned long)count]
        : @"Фото с очков";
}

/// Обновляет заголовок кнопки галереи: I/O в фоне, UI-обновление на main
- (void)refreshGalleryButtonTitle {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSString *title = [self galleryButtonTitle];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (@available(iOS 15.0, *)) {
                UIButtonConfiguration *cfg = self.galleryButton.configuration;
                cfg.title = title;
                self.galleryButton.configuration = cfg;
            } else {
                [self.galleryButton setTitle:title forState:UIControlStateNormal];
            }
        });
    });
}

#pragma mark - TARSBluetoothManagerDelegate

- (void)bluetoothManagerDidUpdateAvailability:(BOOL)isAvailable {
    if (!isAvailable) [self alert:@"Bluetooth выключен" msg:@"Включите Bluetooth."];
}

- (void)bluetoothManagerDidChangeConnectionState:(BluetoothConnectionState)state {
    dispatch_async(dispatch_get_main_queue(), ^{
        switch (state) {
            case BluetoothConnectionStateDisconnected:
                self.glassesStatusLabel.text  = @"Не подключены";
                self.glassesStatusLabel.textColor = [UIColor systemRedColor];
                self.deviceNameLabel.text = @"—";
                [self.connectButton setTitle:@"Подключить очки" forState:UIControlStateNormal];
                [self.spinner stopAnimating];
                self.isConnecting = NO;
                break;
            case BluetoothConnectionStateScanning:
                self.glassesStatusLabel.text = @"Поиск...";
                self.glassesStatusLabel.textColor = [UIColor systemOrangeColor];
                [self.connectButton setTitle:@"Остановить" forState:UIControlStateNormal];
                [self.spinner startAnimating];
                self.isConnecting = YES;
                break;
            case BluetoothConnectionStateConnecting:
                self.glassesStatusLabel.text = @"Подключение...";
                [self.spinner startAnimating];
                break;
            case BluetoothConnectionStateConnected:
                self.glassesStatusLabel.text = @"Подключены";
                self.glassesStatusLabel.textColor = [UIColor systemGreenColor];
                self.deviceNameLabel.text = self.bluetoothManager.connectedDeviceName ?: @"TARS Glasses";
                [self.connectButton setTitle:@"Отключить" forState:UIControlStateNormal];
                [self.spinner stopAnimating];
                self.isConnecting = NO;
                break;
            case BluetoothConnectionStateDisconnecting:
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
    if (error) [self alert:@"Соединение прервано" msg:error.localizedDescription];
}

- (void)bluetoothManagerDidFailWithError:(NSError *)error {
    [self alert:@"Ошибка подключения" msg:error.localizedDescription];
}

- (void)bluetoothManagerDidDiscoverPeripherals:(NSArray<CBPeripheral *> *)peripherals {
    if (peripherals.count > 0 && !self.bluetoothManager.isConnected) {
        [self.bluetoothManager connect:peripherals.firstObject];
    }
}

#pragma mark - GlassesSDKWrapperDelegate

- (void)glassesSDKWrapperDidActivate {
    [self serverTapped];   // автоматически проверяем сервер при подключении
}

- (void)glassesSDKWrapperDidDeactivate {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.modeLabel.text = @"Режим: —";
    });
}

- (void)glassesSDKWrapperDidChangeMode:(TARSRequestMode)mode {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.modeLabel.text = [NSString stringWithFormat:@"Режим: %@", modeTitle(mode)];
    });
}

- (void)glassesSDKWrapperDidStartProcessing {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.spinner startAnimating];
        self.serverStatusLabel.text = @"Обрабатывает...";
        self.serverStatusLabel.textColor = [UIColor systemBlueColor];
    });
}

- (void)glassesSDKWrapperDidFinishProcessing {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.spinner stopAnimating];
        self.serverStatusLabel.text = @"Готов";
        self.serverStatusLabel.textColor = [UIColor systemGreenColor];
    });
}

- (void)glassesSDKWrapperDidSavePhoto {
    // Фото успешно записано на диск — обновляем счётчик на кнопке
    [self refreshGalleryButtonTitle];
}

- (void)glassesSDKWrapperDidUpdateBatteryLevel:(NSInteger)level isCharging:(BOOL)isCharging {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.batteryLabel.text = isCharging
            ? [NSString stringWithFormat:@"🔋 %ld%% ⚡", (long)level]
            : [NSString stringWithFormat:@"🔋 %ld%%", (long)level];
    });
}

- (void)glassesSDKWrapperDidReceiveLowBatteryWarning:(NSInteger)level {
    [self alert:@"Низкий заряд" msg:[NSString stringWithFormat:@"Заряд очков: %ld%%", (long)level]];
}

- (void)glassesSDKWrapperDidFailWithError:(NSError *)error {
    [self alert:@"Ошибка очков" msg:error.localizedDescription];
}

#pragma mark - Вспомогательные методы

- (void)updateServerLabel:(BOOL)ok version:(nullable NSString *)version {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.spinner stopAnimating];
        self.serverStatusLabel.text = ok ? @"Доступен" : @"Недоступен";
        self.serverStatusLabel.textColor = ok ? [UIColor systemGreenColor] : [UIColor systemRedColor];
    });
}

- (UIView *)card {
    UIView *v = [[UIView alloc] init];
    v.translatesAutoresizingMaskIntoConstraints = NO;
    v.backgroundColor = [UIColor secondarySystemBackgroundColor];
    v.layer.cornerRadius = 12;
    return v;
}

- (UILabel *)label:(NSString *)text style:(UIFontTextStyle)style {
    UILabel *l = [[UILabel alloc] init];
    l.text = text;
    l.font = [UIFont preferredFontForTextStyle:style];
    l.adjustsFontForContentSizeCategory = YES;
    l.numberOfLines = 1;
    return l;
}

- (UIButton *)buttonTitle:(NSString *)title action:(SEL)action filled:(BOOL)filled {
    UIButton *b;
    if (@available(iOS 15.0, *)) {
        UIButtonConfiguration *cfg = filled
            ? [UIButtonConfiguration filledButtonConfiguration]
            : [UIButtonConfiguration borderedButtonConfiguration];
        cfg.title = title;
        b = [UIButton buttonWithConfiguration:cfg primaryAction:nil];
    } else {
        b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:title forState:UIControlStateNormal];
    }
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)alert:(NSString *)title msg:(NSString *)msg {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIAlertController *a = [UIAlertController alertControllerWithTitle:title
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
    });
}

@end

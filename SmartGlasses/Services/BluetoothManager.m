//
//  BluetoothManager.m
//  SmartGlasses
//
//  Реализация синглтона управления Bluetooth-соединением с очками.
//  Использует QCCentralManager из QCSDK для управления периферией.
//

#import "BluetoothManager.h"

// Импортируем SDK очков — работаем только через обёртку, не из ViewControllers
#import <QCSDK/QCSDKManager.h>

// Внутренний импорт заголовка QCCentralManager из демо-проекта
// В реальном проекте QCCentralManager должен быть включён в сборку
// и импортироваться аналогично
// #import "QCCentralManager.h"

@interface BluetoothManager () <CBCentralManagerDelegate>

/// Центральный менеджер CoreBluetooth (используем напрямую, т.к. QCCentralManager — в demo)
@property (nonatomic, strong) CBCentralManager *centralManager;

/// Подключённое периферийное устройство
@property (nonatomic, strong, nullable) CBPeripheral *connectedPeripheral;

/// Список найденных устройств при сканировании
@property (nonatomic, strong) NSMutableArray<CBPeripheral *> *discoveredPeripherals;

/// Текущее состояние соединения (внутреннее, с возможностью записи)
@property (nonatomic, assign, readwrite) BluetoothConnectionState connectionState;

/// YES — Bluetooth доступен (внутреннее)
@property (nonatomic, assign, readwrite) BOOL isBluetoothAvailable;

/// Имя подключённого устройства (внутреннее)
@property (nonatomic, copy, readwrite, nullable) NSString *connectedDeviceName;

@end

@implementation BluetoothManager

#pragma mark - Синглтон

+ (instancetype)shared {
    static BluetoothManager *_instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        _instance = [[BluetoothManager alloc] init];
    });
    return _instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        // Инициализируем CoreBluetooth на главном потоке
        NSDictionary *options = @{
            CBCentralManagerOptionShowPowerAlertKey: @YES,
            CBCentralManagerOptionRestoreIdentifierKey: @"SmartGlassesBTRestore"
        };
        _centralManager = [[CBCentralManager alloc] initWithDelegate:self
                                                               queue:dispatch_get_main_queue()
                                                             options:options];
        _discoveredPeripherals = [NSMutableArray array];
        _connectionState = BluetoothConnectionStateDisconnected;
        _isBluetoothAvailable = NO;
    }
    return self;
}

#pragma mark - Публичные методы

- (BOOL)isConnected {
    return self.connectionState == BluetoothConnectionStateConnected;
}

- (void)startScanning {
    if (!self.isBluetoothAvailable) {
        NSLog(@"[BluetoothManager] Bluetooth недоступен — сканирование невозможно");
        return;
    }

    [self.discoveredPeripherals removeAllObjects];
    self.connectionState = BluetoothConnectionStateScanning;

    // Сканируем без фильтрации по UUID, чтобы найти все устройства
    NSDictionary *scanOptions = @{CBCentralManagerScanOptionAllowDuplicatesKey: @NO};
    [self.centralManager scanForPeripheralsWithServices:nil options:scanOptions];

    NSLog(@"[BluetoothManager] Начато сканирование Bluetooth-устройств");

    // Автоматическая остановка сканирования через 30 секунд
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self stopScanning];
    });
}

- (void)stopScanning {
    [self.centralManager stopScan];

    if (self.connectionState == BluetoothConnectionStateScanning) {
        self.connectionState = BluetoothConnectionStateDisconnected;
    }
    NSLog(@"[BluetoothManager] Сканирование остановлено");
}

- (void)connect:(CBPeripheral *)peripheral {
    if (!peripheral) {
        NSLog(@"[BluetoothManager] Ошибка: попытка подключения к nil-периферии");
        return;
    }

    [self stopScanning];

    self.connectedPeripheral = peripheral;
    self.connectionState = BluetoothConnectionStateConnecting;

    NSDictionary *connectOptions = @{
        CBConnectPeripheralOptionNotifyOnDisconnectionKey: @YES
    };
    [self.centralManager connectPeripheral:peripheral options:connectOptions];

    NSLog(@"[BluetoothManager] Подключение к устройству: %@", peripheral.name ?: @"(без имени)");
}

- (void)disconnect {
    if (!self.connectedPeripheral) {
        NSLog(@"[BluetoothManager] Нет подключённого устройства для отключения");
        return;
    }

    self.connectionState = BluetoothConnectionStateDisconnecting;
    [self.centralManager cancelPeripheralConnection:self.connectedPeripheral];

    NSLog(@"[BluetoothManager] Отключение от устройства: %@", self.connectedPeripheral.name ?: @"(без имени)");
}

- (void)sendData:(NSData *)data {
    if (!self.isConnected) {
        NSLog(@"[BluetoothManager] Ошибка: отправка данных невозможна — нет соединения");
        return;
    }

    // Передача данных осуществляется через QCSDKManager, который управляет
    // GATT-характеристиками подключённого периферийного устройства
    NSLog(@"[BluetoothManager] Отправка данных (%lu байт) на очки", (unsigned long)data.length);

    // TODO: Реализовать через QCSDKManager или соответствующую GATT-характеристику
    // при наличии конкретного UUID write-характеристики из документации SDK
}

#pragma mark - CBCentralManagerDelegate

- (void)centralManagerDidUpdateState:(CBCentralManager *)central {
    BOOL available = NO;

    switch (central.state) {
        case CBManagerStatePoweredOn:
            available = YES;
            NSLog(@"[BluetoothManager] Bluetooth включён");
            break;
        case CBManagerStatePoweredOff:
            NSLog(@"[BluetoothManager] Bluetooth выключен");
            break;
        case CBManagerStateUnauthorized:
            NSLog(@"[BluetoothManager] Bluetooth: нет разрешения");
            break;
        case CBManagerStateUnsupported:
            NSLog(@"[BluetoothManager] Bluetooth не поддерживается устройством");
            break;
        case CBManagerStateResetting:
            NSLog(@"[BluetoothManager] Bluetooth сбрасывается");
            break;
        default:
            NSLog(@"[BluetoothManager] Bluetooth: неизвестное состояние");
            break;
    }

    self.isBluetoothAvailable = available;

    if (self.delegate && [self.delegate respondsToSelector:@selector(bluetoothManagerDidUpdateAvailability:)]) {
        [self.delegate bluetoothManagerDidUpdateAvailability:available];
    }
}

- (void)centralManager:(CBCentralManager *)central
 didDiscoverPeripheral:(CBPeripheral *)peripheral
     advertisementData:(NSDictionary<NSString *, id> *)advertisementData
                  RSSI:(NSNumber *)RSSI {

    // Фильтруем устройства без имени
    if (peripheral.name.length == 0) return;

    // Проверяем, не добавили ли уже это устройство
    for (CBPeripheral *existing in self.discoveredPeripherals) {
        if ([existing.identifier.UUIDString isEqualToString:peripheral.identifier.UUIDString]) {
            return;
        }
    }

    [self.discoveredPeripherals addObject:peripheral];
    NSLog(@"[BluetoothManager] Обнаружено устройство: %@ (RSSI: %@)", peripheral.name, RSSI);

    if (self.delegate && [self.delegate respondsToSelector:@selector(bluetoothManagerDidDiscoverPeripherals:)]) {
        [self.delegate bluetoothManagerDidDiscoverPeripherals:[self.discoveredPeripherals copy]];
    }
}

- (void)centralManager:(CBCentralManager *)central
  didConnectPeripheral:(CBPeripheral *)peripheral {

    self.connectedDeviceName = peripheral.name;
    self.connectionState = BluetoothConnectionStateConnected;

    // Регистрируем периферию в SDK для полноценной работы
    [[QCSDKManager shareInstance] addPeripheral:peripheral finished:^(BOOL success) {
        if (success) {
            NSLog(@"[BluetoothManager] Очки успешно добавлены в QCSDKManager");
        } else {
            NSLog(@"[BluetoothManager] Ошибка добавления очков в QCSDKManager");
        }
    }];

    NSLog(@"[BluetoothManager] Подключено к устройству: %@", peripheral.name ?: @"(без имени)");

    if (self.delegate && [self.delegate respondsToSelector:@selector(bluetoothManagerDidConnect)]) {
        [self.delegate bluetoothManagerDidConnect];
    }

    if (self.delegate && [self.delegate respondsToSelector:@selector(bluetoothManagerDidChangeConnectionState:)]) {
        [self.delegate bluetoothManagerDidChangeConnectionState:BluetoothConnectionStateConnected];
    }
}

- (void)centralManager:(CBCentralManager *)central
didDisconnectPeripheral:(CBPeripheral *)peripheral
                 error:(nullable NSError *)error {

    self.connectedDeviceName = nil;
    self.connectionState = BluetoothConnectionStateDisconnected;

    // Удаляем периферию из SDK
    [[QCSDKManager shareInstance] removePeripheral:peripheral];

    if (error) {
        NSLog(@"[BluetoothManager] Неожиданное отключение: %@", error.localizedDescription);
    } else {
        NSLog(@"[BluetoothManager] Устройство отключено");
    }

    if (self.delegate && [self.delegate respondsToSelector:@selector(bluetoothManagerDidDisconnectWithError:)]) {
        [self.delegate bluetoothManagerDidDisconnectWithError:error];
    }

    if (self.delegate && [self.delegate respondsToSelector:@selector(bluetoothManagerDidChangeConnectionState:)]) {
        [self.delegate bluetoothManagerDidChangeConnectionState:BluetoothConnectionStateDisconnected];
    }
}

- (void)centralManager:(CBCentralManager *)central
didFailToConnectPeripheral:(CBPeripheral *)peripheral
                 error:(nullable NSError *)error {

    self.connectionState = BluetoothConnectionStateDisconnected;

    NSLog(@"[BluetoothManager] Ошибка подключения к %@: %@",
          peripheral.name ?: @"(без имени)",
          error.localizedDescription ?: @"неизвестная ошибка");

    if (self.delegate && [self.delegate respondsToSelector:@selector(bluetoothManagerDidFailWithError:)]) {
        NSError *reportError = error ?: [NSError errorWithDomain:@"BluetoothManager"
                                                            code:-1
                                                        userInfo:@{NSLocalizedDescriptionKey: @"Не удалось подключиться к устройству"}];
        [self.delegate bluetoothManagerDidFailWithError:reportError];
    }
}

- (void)centralManager:(CBCentralManager *)central willRestoreState:(NSDictionary *)dict {
    // Восстановление состояния после фонового режима
    NSArray *peripherals = dict[CBCentralManagerRestoredStatePeripheralsKey];
    NSLog(@"[BluetoothManager] Восстановление состояния BT, устройств: %lu", (unsigned long)peripherals.count);

    if (peripherals.count > 0) {
        self.connectedPeripheral = peripherals.firstObject;
    }
}

@end

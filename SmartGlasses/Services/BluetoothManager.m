//
//  TARSBluetoothManager.m
//  SmartGlasses
//
//  Реализация синглтона управления Bluetooth-соединением с очками.
//  Использует QCCentralManager из QCSDK для управления периферией.
//

#import "BluetoothManager.h"

// Импортируем SDK очков — работаем только через обёртку, не из ViewControllers
#import <QCSDK/QCSDKManager.h>
#import <QCSDK/QCSDKCmdCreator.h>

// Внутренний импорт заголовка QCCentralManager из демо-проекта
// В реальном проекте QCCentralManager должен быть включён в сборку
// и импортироваться аналогично
// #import "QCCentralManager.h"

@interface TARSBluetoothManager () <CBCentralManagerDelegate>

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

@implementation TARSBluetoothManager

#pragma mark - Синглтон

+ (instancetype)shared {
    static TARSBluetoothManager *_instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        _instance = [[TARSBluetoothManager alloc] init];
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
        NSLog(@"[TARSBluetoothManager] Bluetooth недоступен — сканирование невозможно");
        return;
    }

    [self.discoveredPeripherals removeAllObjects];
    self.connectionState = BluetoothConnectionStateScanning;

    // Фильтруем по UUID сервисов QCSDK — подключаемся только к совместимым очкам
    NSMutableArray *uuids = [NSMutableArray array];
    if (QCSDKSERVERUUID1.length > 0) [uuids addObject:[CBUUID UUIDWithString:QCSDKSERVERUUID1]];
    if (QCSDKSERVERUUID2.length > 0) [uuids addObject:[CBUUID UUIDWithString:QCSDKSERVERUUID2]];

    NSDictionary *scanOptions = @{CBCentralManagerScanOptionAllowDuplicatesKey: @NO};
    [self.centralManager scanForPeripheralsWithServices:(uuids.count > 0 ? uuids : nil)
                                               options:scanOptions];
    NSLog(@"[TARSBluetoothManager] Сканирование с фильтром QCSDK UUID: %@", uuids);

    NSLog(@"[TARSBluetoothManager] Начато сканирование Bluetooth-устройств");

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
    NSLog(@"[TARSBluetoothManager] Сканирование остановлено");
}

- (void)connect:(CBPeripheral *)peripheral {
    if (!peripheral) {
        NSLog(@"[TARSBluetoothManager] Ошибка: попытка подключения к nil-периферии");
        return;
    }

    [self stopScanning];

    self.connectedPeripheral = peripheral;
    self.connectionState = BluetoothConnectionStateConnecting;

    NSDictionary *connectOptions = @{
        CBConnectPeripheralOptionNotifyOnDisconnectionKey: @YES
    };
    [self.centralManager connectPeripheral:peripheral options:connectOptions];

    NSLog(@"[TARSBluetoothManager] Подключение к устройству: %@", peripheral.name ?: @"(без имени)");
}

- (void)disconnect {
    if (!self.connectedPeripheral) {
        NSLog(@"[TARSBluetoothManager] Нет подключённого устройства для отключения");
        return;
    }

    self.connectionState = BluetoothConnectionStateDisconnecting;
    [self.centralManager cancelPeripheralConnection:self.connectedPeripheral];

    NSLog(@"[TARSBluetoothManager] Отключение от устройства: %@", self.connectedPeripheral.name ?: @"(без имени)");
}

- (void)sendData:(NSData *)data {
    if (!self.isConnected) {
        NSLog(@"[TARSBluetoothManager] Ошибка: отправка данных невозможна — нет соединения");
        return;
    }

    // Передача данных осуществляется через QCSDKManager, который управляет
    // GATT-характеристиками подключённого периферийного устройства
    NSLog(@"[TARSBluetoothManager] Отправка данных (%lu байт) на очки", (unsigned long)data.length);

    // TODO: Реализовать через QCSDKManager или соответствующую GATT-характеристику
    // при наличии конкретного UUID write-характеристики из документации SDK
}

#pragma mark - CBCentralManagerDelegate

- (void)centralManagerDidUpdateState:(CBCentralManager *)central {
    BOOL available = NO;

    switch (central.state) {
        case CBManagerStatePoweredOn:
            available = YES;
            NSLog(@"[TARSBluetoothManager] Bluetooth включён");
            break;
        case CBManagerStatePoweredOff:
            NSLog(@"[TARSBluetoothManager] Bluetooth выключен");
            break;
        case CBManagerStateUnauthorized:
            NSLog(@"[TARSBluetoothManager] Bluetooth: нет разрешения");
            break;
        case CBManagerStateUnsupported:
            NSLog(@"[TARSBluetoothManager] Bluetooth не поддерживается устройством");
            break;
        case CBManagerStateResetting:
            NSLog(@"[TARSBluetoothManager] Bluetooth сбрасывается");
            break;
        default:
            NSLog(@"[TARSBluetoothManager] Bluetooth: неизвестное состояние");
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
    NSLog(@"[TARSBluetoothManager] Обнаружено устройство: %@ (RSSI: %@)", peripheral.name, RSSI);

    if (self.delegate && [self.delegate respondsToSelector:@selector(bluetoothManagerDidDiscoverPeripherals:)]) {
        [self.delegate bluetoothManagerDidDiscoverPeripherals:[self.discoveredPeripherals copy]];
    }
}

- (void)centralManager:(CBCentralManager *)central
  didConnectPeripheral:(CBPeripheral *)peripheral {

    self.connectedDeviceName = peripheral.name;
    self.connectionState = BluetoothConnectionStateConnected;

    NSLog(@"[TARSBluetoothManager] Подключено к устройству: %@", peripheral.name ?: @"(без имени)");

    if (self.delegate && [self.delegate respondsToSelector:@selector(bluetoothManagerDidChangeConnectionState:)]) {
        [self.delegate bluetoothManagerDidChangeConnectionState:BluetoothConnectionStateConnected];
    }

    // Регистрируем периферию в SDK — вызываем setupSDK ТОЛЬКО после завершения регистрации
    [[QCSDKManager shareInstance] addPeripheral:peripheral finished:^(BOOL success) {
        if (success) {
            NSLog(@"[TARSBluetoothManager] Очки добавлены в QCSDKManager — запускаем SDK");
            if (self.delegate && [self.delegate respondsToSelector:@selector(bluetoothManagerDidConnect)]) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self.delegate bluetoothManagerDidConnect];
                });
            }
        } else {
            NSLog(@"[TARSBluetoothManager] Ошибка добавления очков в QCSDKManager");
        }
    }];
}

- (void)centralManager:(CBCentralManager *)central
didDisconnectPeripheral:(CBPeripheral *)peripheral
                 error:(nullable NSError *)error {

    self.connectedDeviceName = nil;
    self.connectionState = BluetoothConnectionStateDisconnected;

    // Удаляем периферию из SDK
    [[QCSDKManager shareInstance] removePeripheral:peripheral];

    if (error) {
        NSLog(@"[TARSBluetoothManager] Неожиданное отключение: %@", error.localizedDescription);
    } else {
        NSLog(@"[TARSBluetoothManager] Устройство отключено");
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

    NSLog(@"[TARSBluetoothManager] Ошибка подключения к %@: %@",
          peripheral.name ?: @"(без имени)",
          error.localizedDescription ?: @"неизвестная ошибка");

    if (self.delegate && [self.delegate respondsToSelector:@selector(bluetoothManagerDidFailWithError:)]) {
        NSError *reportError = error ?: [NSError errorWithDomain:@"TARSBluetoothManager"
                                                            code:-1
                                                        userInfo:@{NSLocalizedDescriptionKey: @"Не удалось подключиться к устройству"}];
        [self.delegate bluetoothManagerDidFailWithError:reportError];
    }
}

- (void)centralManager:(CBCentralManager *)central willRestoreState:(NSDictionary *)dict {
    // Восстановление состояния после фонового режима
    NSArray *peripherals = dict[CBCentralManagerRestoredStatePeripheralsKey];
    NSLog(@"[TARSBluetoothManager] Восстановление состояния BT, устройств: %lu", (unsigned long)peripherals.count);

    if (peripherals.count > 0) {
        self.connectedPeripheral = peripherals.firstObject;
    }
}

@end

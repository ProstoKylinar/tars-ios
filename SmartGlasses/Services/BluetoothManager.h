//
//  TARSBluetoothManager.h
//  SmartGlasses
//
//  Синглтон для управления Bluetooth-соединением с очками.
//  Использует QCCentralManager из SDK для поиска и подключения к устройствам.
//  Все события соединения передаются через протокол TARSBluetoothManagerDelegate.
//

#import <Foundation/Foundation.h>
#import <CoreBluetooth/CoreBluetooth.h>

NS_ASSUME_NONNULL_BEGIN

/// Состояние Bluetooth-соединения с очками
typedef NS_ENUM(NSInteger, BluetoothConnectionState) {
    BluetoothConnectionStateDisconnected  = 0, ///< Не подключено
    BluetoothConnectionStateScanning      = 1, ///< Сканирование устройств
    BluetoothConnectionStateConnecting    = 2, ///< Подключение
    BluetoothConnectionStateConnected     = 3, ///< Подключено
    BluetoothConnectionStateDisconnecting = 4, ///< Отключение
};

@protocol TARSBluetoothManagerDelegate <NSObject>

@optional

/// Вызывается при изменении состояния Bluetooth на устройстве
/// @param isAvailable YES — Bluetooth включён и доступен
- (void)bluetoothManagerDidUpdateAvailability:(BOOL)isAvailable;

/// Вызывается при изменении состояния соединения с очками
/// @param state Новое состояние соединения
- (void)bluetoothManagerDidChangeConnectionState:(BluetoothConnectionState)state;

/// Вызывается при успешном подключении к очкам
- (void)bluetoothManagerDidConnect;

/// Вызывается при отключении от очков
/// @param error Ошибка, если отключение произошло неожиданно (nil = нормальное отключение)
- (void)bluetoothManagerDidDisconnectWithError:(nullable NSError *)error;

/// Вызывается при получении данных от очков
/// @param data Полученные данные
- (void)bluetoothManagerDidReceiveData:(NSData *)data;

/// Вызывается при ошибке подключения
/// @param error Описание ошибки
- (void)bluetoothManagerDidFailWithError:(NSError *)error;

/// Вызывается при обнаружении Bluetooth-устройств в ходе сканирования
/// @param peripherals Список найденных периферийных устройств
- (void)bluetoothManagerDidDiscoverPeripherals:(NSArray<CBPeripheral *> *)peripherals;

@end

/// Синглтон для управления BT-соединением с очками через QCSDK
@interface TARSBluetoothManager : NSObject

/// Делегат для получения событий соединения
@property (nonatomic, weak, nullable) id<TARSBluetoothManagerDelegate> delegate;

/// Текущее состояние соединения
@property (nonatomic, assign, readonly) BluetoothConnectionState connectionState;

/// YES — очки подключены
@property (nonatomic, assign, readonly) BOOL isConnected;

/// YES — Bluetooth доступен и включён
@property (nonatomic, assign, readonly) BOOL isBluetoothAvailable;

/// Имя подключённого устройства (nil если не подключено)
@property (nonatomic, copy, readonly, nullable) NSString *connectedDeviceName;

/// Единственный экземпляр синглтона
+ (instancetype)shared;

/// Начать сканирование Bluetooth-устройств
- (void)startScanning;

/// Остановить сканирование
- (void)stopScanning;

/// Подключиться к периферийному устройству
/// @param peripheral Устройство для подключения
- (void)connect:(CBPeripheral *)peripheral;

/// Отключиться от текущих очков
- (void)disconnect;

/// Отправить данные на очки
/// @param data Данные для отправки
- (void)sendData:(NSData *)data;

@end

NS_ASSUME_NONNULL_END

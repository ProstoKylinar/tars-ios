//
//  GlassesCommand.h
//  SmartGlasses
//
//  Модель команды жеста от очков.
//  Описывает жест пользователя, переданный через touch-сенсор очков.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Типы жестов, поддерживаемые очками
typedef NS_ENUM(NSInteger, GlassesGestureType) {
    GlassesGestureTypeTap        = 0,   ///< Одиночное касание
    GlassesGestureTypeDoubleTap  = 1,   ///< Двойное касание
    GlassesGestureTypeSwipeLeft  = 2,   ///< Свайп влево
    GlassesGestureTypeSwipeRight = 3,   ///< Свайп вправо
    GlassesGestureTypeHold       = 4,   ///< Долгое нажатие
    GlassesGestureTypeUnknown    = 99,  ///< Неизвестный жест
};

/// Модель команды жеста очков
@interface GlassesCommand : NSObject

/// Строковое представление жеста для отправки на бэкенд
@property (nonatomic, copy) NSString *gesture;

/// Тип жеста в виде перечисления
@property (nonatomic, assign) GlassesGestureType gestureType;

/// Дополнительные метаданные команды
@property (nonatomic, strong) NSDictionary *metadata;

/// Временная метка создания команды
@property (nonatomic, strong) NSDate *timestamp;

/// Создаёт команду из SDK-типа касания
/// @param sdkTouchAction Тип действия из SDK (QCDeviceTouchAction)
+ (instancetype)commandFromSDKTouchAction:(NSInteger)sdkTouchAction;

/// Создаёт команду с явным жестом
/// @param gesture Строка жеста: "tap", "swipe_left", "swipe_right", "hold"
/// @param metadata Дополнительные данные
+ (instancetype)commandWithGesture:(NSString *)gesture metadata:(nullable NSDictionary *)metadata;

/// Возвращает строковое представление жеста для API
- (NSString *)gestureString;

@end

NS_ASSUME_NONNULL_END

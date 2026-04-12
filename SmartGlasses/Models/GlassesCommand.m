//
//  GlassesCommand.m
//  SmartGlasses
//
//  Реализация модели команды жеста очков.
//  Преобразует SDK-константы касания в типизированные команды для API.
//

#import "GlassesCommand.h"

// Константы SDK-типов касаний (из QCSDKManager.h)
// QCDeviceTouchActionSingleTap    = 0x06
// QCDeviceTouchActionDoubleTap    = 0x07
// QCDeviceTouchActionForward      = 0x03  — свайп вперёд
// QCDeviceTouchActionBackward     = 0x04  — свайп назад
// QCDeviceTouchActionLongPress    = 0x05
static const NSInteger kSDKTouchSingleTap   = 0x06;
static const NSInteger kSDKTouchDoubleTap   = 0x07;
static const NSInteger kSDKTouchForward     = 0x03;
static const NSInteger kSDKTouchBackward    = 0x04;
static const NSInteger kSDKTouchLongPress   = 0x05;

@implementation GlassesCommand

+ (instancetype)commandFromSDKTouchAction:(NSInteger)sdkTouchAction {
    GlassesCommand *command = [[GlassesCommand alloc] init];
    command.timestamp = [NSDate date];
    command.metadata = @{@"sdk_action": @(sdkTouchAction)};

    // Маппинг SDK-констант на строки API
    switch (sdkTouchAction) {
        case kSDKTouchSingleTap:
            command.gesture = @"tap";
            command.gestureType = GlassesGestureTypeTap;
            break;

        case kSDKTouchDoubleTap:
            command.gesture = @"tap"; // двойное касание тоже — tap на API
            command.gestureType = GlassesGestureTypeDoubleTap;
            command.metadata = @{@"sdk_action": @(sdkTouchAction), @"double": @YES};
            break;

        case kSDKTouchForward:
            command.gesture = @"swipe_right";
            command.gestureType = GlassesGestureTypeSwipeRight;
            break;

        case kSDKTouchBackward:
            command.gesture = @"swipe_left";
            command.gestureType = GlassesGestureTypeSwipeLeft;
            break;

        case kSDKTouchLongPress:
            command.gesture = @"hold";
            command.gestureType = GlassesGestureTypeHold;
            break;

        default:
            command.gesture = @"tap"; // дефолтное значение
            command.gestureType = GlassesGestureTypeUnknown;
            NSLog(@"[GlassesCommand] Неизвестный SDK touch action: %ld", (long)sdkTouchAction);
            break;
    }

    return command;
}

+ (instancetype)commandWithGesture:(NSString *)gesture metadata:(nullable NSDictionary *)metadata {
    GlassesCommand *command = [[GlassesCommand alloc] init];
    command.gesture = gesture;
    command.metadata = metadata ?: @{};
    command.timestamp = [NSDate date];

    // Определяем тип жеста из строки
    if ([gesture isEqualToString:@"tap"]) {
        command.gestureType = GlassesGestureTypeTap;
    } else if ([gesture isEqualToString:@"swipe_left"]) {
        command.gestureType = GlassesGestureTypeSwipeLeft;
    } else if ([gesture isEqualToString:@"swipe_right"]) {
        command.gestureType = GlassesGestureTypeSwipeRight;
    } else if ([gesture isEqualToString:@"hold"]) {
        command.gestureType = GlassesGestureTypeHold;
    } else {
        command.gestureType = GlassesGestureTypeUnknown;
    }

    return command;
}

- (NSString *)gestureString {
    return self.gesture ?: @"tap";
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<GlassesCommand: gesture=%@, type=%ld, time=%@>",
            self.gesture, (long)self.gestureType, self.timestamp];
}

@end

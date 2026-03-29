//
//  QCSDKManager.h
//  QCSDK
//
//  Created by steve on 2021/7/7.
//

#import <Foundation/Foundation.h>
#import <CoreBluetooth/CoreBluetooth.h>
#import <UIKit/UIKit.h>
#import <QCSDK/QCDFU_Utils.h>

@class QCVolumeInfoModel;
NS_ASSUME_NONNULL_BEGIN

/*!
 *  @discussion Service IDs supported by the device
 */

typedef NS_ENUM(NSInteger, QCErrorCode) {
    QCErrorCodeInvalidWifiOrPassword      = 2000, ///< WiFi or password is empty
    QCErrorCodeFailedToGetGlassesIP       = 2001, ///< Failed to get glasses IP address
    QCErrorCodeFailedToGetAppIP           = 2002, ///< Failed to get app IP address
    QCErrorCodeLocalNetworkNotAuthorized  = 2003, ///< Local network authorization denied
    QCErrorCodeDownloadConfigFileFailed   = 2004, ///< Failed to download config file
    QCErrorCodeDownloadFileFailed         = 2005, ///< Failed to download file
    QCErrorCodeFileListEmpty               = 2006, ///< File list is empty
    QCErrorCodeFilePathEmpty               = 2007, ///< File path is empty
    QCErrorCodeFileNotExist                = 2008, ///< File not Exist
    QCErrorCodeFileReadFailed              = 2009, ///< File read fail
    QCErrorCodeFileDeviceResponseFail      = 2010, ///< Device Response Fail
};

typedef NS_ENUM(NSInteger, QCDeviceTouchAction) {
    QCDeviceTouchActionNone         = 0x00,
    QCDeviceTouchActionWear         = 0x01,
    QCDeviceTouchActionRemove       = 0x02,
    QCDeviceTouchActionForward      = 0x03,
    QCDeviceTouchActionBackward     = 0x04,
    QCDeviceTouchActionLongPress    = 0x05,
    QCDeviceTouchActionSingleTap    = 0x06,
    QCDeviceTouchActionDoubleTap    = 0x07,
    QCDeviceTouchActionTripleTap    = 0x08,
};

extern NSString *const QCSDKSERVERUUID1;
extern NSString *const QCSDKSERVERUUID2;

@protocol QCSDKManagerDelegate <NSObject>

@optional
/// Called when the device battery status is updated.
/// @param battery Battery level percentage (0–100).
/// @param charging YES if the device is currently charging, NO otherwise.
- (void)didUpdateBatteryLevel:(NSInteger)battery charging:(BOOL)charging;

/// Called when media information is updated.
/// @param photo Number of photo files.
/// @param video Number of video files.
/// @param audio Number of audio files.
/// @param type  Media update type identifier (custom defined).
- (void)didUpdateMediaWithPhotoCount:(NSInteger)photo
                          videoCount:(NSInteger)video
                          audioCount:(NSInteger)audio
                                type:(NSInteger)type;

/// Called when WiFi firmware upgrade progress is updated.
- (void)didUpdateWiFiUpgradeProgressWithDownload:(NSInteger)download
                                        upgrade1:(NSInteger)upgrade1
                                        upgrade2:(NSInteger)upgrade2;

/// Called when WiFi firmware upgrade result is reported.
- (void)didReceiveWiFiUpgradeResult:(BOOL)success;

/// Called before receiving AI chat image data.
///
/// This method is triggered once before a batch or stream of image data
/// is delivered via `didReceiveAIChatImageData:`.
/// You can use this callback to prepare UI state, reset image buffers,
/// or indicate that image generation has started.
- (void)willReceiveAIChatImageData;

/// Called when a chunk of AI chat image data is received.
///
/// @param index The index of the current image data chunk (starting from 0).
/// @param totalCount The total number of chunks for the complete image.
/// @param data The raw image data chunk.
- (void)didReceiveAIChatImageDataChunkAtIndex:(NSInteger)index
                                   totalCount:(NSInteger)totalCount
                                         data:(NSData *)data;

/// Called when raw image data is received from AI chat response.
///
/// @param imageData The raw binary data (e.g. PNG, JPEG) of the image.
- (void)didReceiveAIChatImageData:(NSData *)imageData;

/// Called before receiving AI chat voice data.
///
/// This method is triggered once before a continuous stream of audio data
/// is delivered via `didReceiveAIChatVoiceData:`.
/// It is typically used to prepare audio playback resources,
/// reset audio buffers, or update UI state (e.g. showing a speaking indicator).
- (void)willReceiveAIChatVoiceData;

/// Called Callback for receiving AI chat voice opus data
///
/// @param opusData Audio data in NSData format.
- (void)didReceiveAIChatVoiceOpusData:(NSData *)opusData;

/// Called Callback for receiving AI chat voice data
///
/// @param pcmData Audio data in NSData format, usually raw PCM (16kHz, 16-bit, mono).
- (void)didReceiveAIChatVoiceData:(NSData *)pcmData;

/// Called when AI chat voice data reception finishes.
- (void)didFinishReceivingAIChatVoiceData;

/// Called when the playback of the AI chat reply voice is interrupted by the device.
///
/// This callback indicates that during an AI conversation, the device
/// actively stopped the playback of the AI-generated reply voice
/// before it naturally finished.
- (void)didStopAIChatReplyVoicePlayback;

/// Called when the device reports a low memory warning.
- (void)didReceiveDeviceMemoryWarning;

/// Called when the device reports a low battery warning.
///
/// @param batteryLevel Current battery level percentage (0–100).
- (void)didReceiveLowBatteryWarningWithLevel:(NSInteger)batteryLevel;

/// Called when the device reports an abnormal temperature warning.
///
/// @param temperature Current device temperature value (unit defined by device, e.g. °C).
- (void)didReceiveDeviceTemperatureWarning:(NSInteger)temperature;

/// Called when translated audio streaming starts.
- (void)didStartReceivingTranslateAudio;

/// Called when translated audio streaming is paused.
- (void)didPauseReceivingTranslateAudio;

/// Called when a streaming push error or exception occurs.
///
/// @param errorCode Error code representing the stream push failure reason.
- (void)didReceiveStreamPushError:(NSInteger)errorCode;

/// Called when the device is unbound or disconnected from the current account.
- (void)didReceiveDeviceUnbindEvent;

/// Called when a touch or gesture event is detected on the device.
///
/// @param event The touch action reported by the device.
- (void)didReceiveDeviceTouchEvent:(QCDeviceTouchAction)event;

/// Called when the device reports its current working or operating mode.
///
/// @param mode The current device operating mode.
- (void)didReceiveDeviceWorkModeReport:(QCOperatorDeviceMode)mode;

/// Called when AI chat generates a text message.
///
/// @param message The recognized or generated text message from AI chat.
- (void)didReceiveAIChatTextMessage:(NSString *)message;

/// Called when device volume information is updated.
///
/// This callback is triggered when the device reports updated volume
/// configuration or current volume values for different audio categories,
/// such as music, call, or system sounds.
///
/// @param volumeModel A `QCVolumeInfoModel` instance containing the latest
///                    volume configuration and current volume levels.
- (void)didReceiveVolumeUpdate:(QCVolumeInfoModel *)volumeModel;
@end

@interface QCSDKManager : NSObject

@property(nonatomic,assign)BOOL debug;

@property (nonatomic, weak) id<QCSDKManagerDelegate> delegate;
// 单例类实例
+ (instancetype)shareInstance;

#pragma mark - 外围设备相关

/// Add peripherals
///
/// @param peripheral     :peripheral equipment
/// @param finished         :add completion callback
- (void)addPeripheral:(CBPeripheral *)peripheral finished:(void (^)(BOOL))finished;

/// remove peripherals
///
/// @param peripheral peripheral equipment
- (void)removePeripheral:(CBPeripheral *)peripheral;

/// remove all peripherals
- (void)removeAllPeripheral;

#pragma mark - AI Functions

- (void)stopAIChat;

#pragma mark - Wifi Funcutions
- (void)startToDownloadMediaResourceWithProgress:(void (^)(NSInteger receivedSize, NSInteger expectedSize, CGFloat progress))progress
                                      completion:(void (^)(NSString * _Nullable, NSError * _Nullable,NSInteger, NSInteger))completion;
- (void)cancelDownloadMediaResource;

- (void)restoreDownloadSessionWithIdentifier:(NSString *)identifier
                   completionHandler:(void(^)(void))completionHandler;
#pragma mark - OTA(Ble & WiFi)
- (void)startToBleOTAFirmwareUpdateWithFilePath:(NSString*)filePath
                                      start:(nullable void (^)(void))start
                                   progress:(nullable void (^)(int percentage))progress
                                     success:(nullable void (^)(int seconds))success
                                       failed:(nullable void (^)(NSError *_Nullable error))failed;

- (void)startToWiFiOTAFirmwareUpdateWithFilePath:(NSString*)filePath
                                       start:(nullable void (^)(void))start
                                    progress:(nullable void (^)(int percentage))progress
                                      success:(nullable void (^)(int seconds))success
                                        failed:(nullable void (^)(NSError *_Nullable error))failed;
@end

NS_ASSUME_NONNULL_END

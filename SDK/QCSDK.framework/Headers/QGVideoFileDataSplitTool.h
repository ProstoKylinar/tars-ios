#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSErrorDomain const QGMediaContainerDemuxErrorDomain;

typedef NS_ENUM(NSInteger, QGMediaContainerDemuxErrorCode) {
    /// Input file path is empty.
    QGMediaContainerDemuxErrorCodeInvalidInputPath = 1000,
    /// File does not exist or path is not a regular file.
    QGMediaContainerDemuxErrorCodeFileNotFound,
    /// Failed to open input file.
    QGMediaContainerDemuxErrorCodeOpenFileFailed,
    /// Magic number at file tail does not match.
    QGMediaContainerDemuxErrorCodeMagicNumberMismatch,
    /// Metadata format is invalid or parsing failed.
    QGMediaContainerDemuxErrorCodeMetadataInvalid,
    /// Failed to create output cache directory.
    QGMediaContainerDemuxErrorCodeCacheDirectoryCreateFailed,
    /// Failed to read input file data.
    QGMediaContainerDemuxErrorCodeReadDataFailed,
    /// Failed to write split output file.
    QGMediaContainerDemuxErrorCodeWriteDataFailed
};

typedef void(^QGMediaContainerDemuxSuccessBlock)(NSArray<NSString *> *filePaths);
typedef void(^QGMediaContainerDemuxFailureBlock)(NSError *error);

@interface QGVideoFileDataSplitTool : NSObject

/// Input source file path and optional output directory.
/// Success returns an array containing exactly three split file paths; failure returns an error.
+ (void)demuxMediaContainerAtPath:(NSString *)containerFilePath
                outputDirectory:(nullable NSString *)outputDirectoryPath
                         success:(nullable QGMediaContainerDemuxSuccessBlock)success
                         failure:(nullable QGMediaContainerDemuxFailureBlock)failure;

@end

NS_ASSUME_NONNULL_END

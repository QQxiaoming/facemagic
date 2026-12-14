#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, FaceComputeMode) {
    FaceComputeModeCPU = 0,
    FaceComputeModeAll,
    FaceComputeModeCPUAndGPU
};

typedef NS_ENUM(NSInteger, FaceProcessorErrorCode) {
    FaceProcessorErrorCodeCancelled = 3
};

@interface FaceProcessor : NSObject
// Call at launch, before any video task can create an active frame directory.
+ (BOOL)removeAbandonedVideoFramesInDirectory:(NSURL *)directory error:(NSError **)error;
+ (nullable NSURL *)modelDirectoryInDocumentsURL:(NSURL *)documentsURL error:(NSError **)error;
+ (BOOL)validateModelDirectory:(NSURL *)modelURL error:(NSError **)error;
+ (nullable UIImage *)swapSource:(UIImage *)source
                          target:(UIImage *)target
                        modelURL:(NSURL *)modelURL
                           error:(NSError **)error;
+ (nullable UIImage *)swapSource:(UIImage *)source
                          target:(UIImage *)target
                        modelURL:(NSURL *)modelURL
                        progress:(nullable void (^)(double progress))progress
                           error:(NSError **)error;
+ (nullable UIImage *)swapSource:(UIImage *)source
                          target:(UIImage *)target
                        modelURL:(NSURL *)modelURL
                     computeMode:(FaceComputeMode)computeMode
                        progress:(nullable void (^)(double progress))progress
                           error:(NSError **)error;
+ (nullable NSURL *)swapSource:(UIImage *)source
                     videoURL:(NSURL *)videoURL
                     modelURL:(NSURL *)modelURL
                     progress:(nullable void (^)(double progress))progress
                        error:(NSError **)error;
+ (nullable NSURL *)swapSource:(UIImage *)source
                     videoURL:(NSURL *)videoURL
                     modelURL:(NSURL *)modelURL
                  computeMode:(FaceComputeMode)computeMode
                     progress:(nullable void (^)(double progress))progress
                        error:(NSError **)error;
+ (nullable NSURL *)swapSource:(UIImage *)source
                     videoURL:(NSURL *)videoURL
                     modelURL:(NSURL *)modelURL
                  computeMode:(FaceComputeMode)computeMode
                     progress:(nullable void (^)(double progress))progress
                      preview:(nullable void (^)(UIImage *frame))preview
                 shouldCancel:(nullable BOOL (^)(void))shouldCancel
                        error:(NSError **)error;
// Frame progress starts after extraction, counts all processed frames, and remains complete during encoding.
+ (nullable NSURL *)swapSource:(UIImage *)source
                     videoURL:(NSURL *)videoURL
                     modelURL:(NSURL *)modelURL
                  computeMode:(FaceComputeMode)computeMode
                     progress:(nullable void (^)(double progress))progress
                frameProgress:(nullable void (^)(NSUInteger completedFrames, NSUInteger totalFrames))frameProgress
                      preview:(nullable void (^)(UIImage *frame))preview
                 shouldCancel:(nullable BOOL (^)(void))shouldCancel
                        error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END

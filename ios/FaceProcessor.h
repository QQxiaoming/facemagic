#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, FaceComputeMode) {
    FaceComputeModeCPU = 0,
    FaceComputeModeAll,
    FaceComputeModeCPUAndGPU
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
@end

NS_ASSUME_NONNULL_END

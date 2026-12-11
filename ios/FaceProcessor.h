#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface FaceProcessor : NSObject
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
+ (nullable NSURL *)swapSource:(UIImage *)source
                     videoURL:(NSURL *)videoURL
                     modelURL:(NSURL *)modelURL
                     progress:(nullable void (^)(double progress))progress
                        error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END

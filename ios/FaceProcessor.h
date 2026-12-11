#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface FaceProcessor : NSObject
+ (nullable UIImage *)swapSource:(UIImage *)source
                          target:(UIImage *)target
                        modelURL:(NSURL *)modelURL
                           error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END

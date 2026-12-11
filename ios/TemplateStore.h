#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface TemplateStore : NSObject
+ (nullable NSURL *)directoryInDocumentsURL:(NSURL *)documentsURL error:(NSError **)error;
+ (nullable NSArray<NSURL *> *)imageURLsInDirectory:(NSURL *)directory error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END

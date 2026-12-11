#import "TemplateStore.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@implementation TemplateStore

+ (NSURL *)directoryInDocumentsURL:(NSURL *)documentsURL error:(NSError **)error {
    NSURL *directory = [documentsURL URLByAppendingPathComponent:@"Templates" isDirectory:YES];
    if (![[NSFileManager defaultManager] createDirectoryAtURL:directory
                                withIntermediateDirectories:YES attributes:nil error:error]) {
        return nil;
    }
    return directory;
}

+ (NSArray<NSURL *> *)imageURLsInDirectory:(NSURL *)directory error:(NSError **)error {
    NSArray<NSURL *> *contents = [[NSFileManager defaultManager] contentsOfDirectoryAtURL:directory
        includingPropertiesForKeys:@[NSURLIsRegularFileKey]
                           options:NSDirectoryEnumerationSkipsHiddenFiles error:error];
    if (!contents) return nil;

    NSMutableArray<NSURL *> *images = [NSMutableArray array];
    for (NSURL *url in contents) {
        id isFile = nil;
        if (![url getResourceValue:&isFile forKey:NSURLIsRegularFileKey error:error]) return nil;
        if (![isFile boolValue]) continue;
        NSString *extension = url.pathExtension.lowercaseString;
        if (extension.length == 0) continue;
        UTType *type = [UTType typeWithFilenameExtension:extension];
        if ([type conformsToType:UTTypeImage]) [images addObject:url];
    }
    [images sortUsingComparator:^NSComparisonResult(NSURL *first, NSURL *second) {
        return [first.lastPathComponent localizedStandardCompare:second.lastPathComponent];
    }];
    return images;
}
@end

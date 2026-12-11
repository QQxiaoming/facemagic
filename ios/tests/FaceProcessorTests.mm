#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "FaceProcessor.h"

int main(void) {
    @autoreleasepool {
        NSError *error = nil;
        UIImage *nullResult = [FaceProcessor swapSource:nil target:nil modelURL:nil error:&error];
        if (nullResult || ![error.localizedDescription containsString:@"请选择"]) {
            NSLog(@"Null input was not reported: %@", error);
            return 1;
        }

        NSFileManager *files = NSFileManager.defaultManager;
        NSURL *directory = [NSURL fileURLWithPath:
            [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]
                                        isDirectory:YES];
        if (![files createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:&error]) {
            NSLog(@"Cannot create test directory: %@", error);
            return 1;
        }
        UIImage *empty = [UIImage new];
        UIImage *output = [FaceProcessor swapSource:empty target:empty modelURL:directory error:&error];
        if (output || ![error.localizedDescription containsString:@"yoloface_8n.onnx"]) {
            NSLog(@"Missing model was not reported: %@", error);
            return 1;
        }
        NSArray<NSString *> *names = @[@"yoloface_8n.onnx", @"2dfan4.onnx",
            @"arcface_w600k_r50.onnx", @"inswapper_128_fp16.onnx", @"gfpgan_1.4.onnx"];
        for (NSString *name in names) {
            if (![[NSData data] writeToURL:[directory URLByAppendingPathComponent:name]
                                   options:NSDataWritingAtomic error:&error]) {
                NSLog(@"Cannot create test model: %@", error);
                return 1;
            }
        }
        error = nil;
        output = [FaceProcessor swapSource:empty target:empty modelURL:directory error:&error];
        if (output || ![error.localizedDescription containsString:@"解码"]) {
            NSLog(@"Invalid image was not reported: %@", error);
            return 1;
        }
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(8, 8)];
        UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            [UIColor.redColor setFill];
            [context fillRect:CGRectMake(0, 0, 8, 8)];
        }];
        error = nil;
        output = [FaceProcessor swapSource:image target:image modelURL:directory error:&error];
        if (output || ![error.localizedDescription containsString:@"处理失败"]) {
            NSLog(@"Invalid model was not reported: %@", error);
            return 1;
        }
        if (![files removeItemAtURL:directory error:&error]) {
            NSLog(@"Cannot remove test directory: %@", error);
            return 1;
        }
        return 0;
    }
}

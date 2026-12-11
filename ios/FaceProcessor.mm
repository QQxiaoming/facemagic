#include "qfacefusion_api.h"
#include <opencv2/imgcodecs.hpp>
#include <algorithm>

#import "FaceProcessor.h"

static NSError *ProcessingError(NSString *message) {
    return [NSError errorWithDomain:@"FaceMagic" code:1
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

static cv::Mat DecodeImage(UIImage *image) {
    @autoreleasepool {
        CGSize size = CGSizeMake(image.size.width * image.scale, image.size.height * image.scale);
        if (size.width < 1 || size.height < 1) return {};
        UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
        format.scale = 1;
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
        UIImage *normalized = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            [image drawInRect:CGRectMake(0, 0, size.width, size.height)];
        }];
        NSData *data = UIImagePNGRepresentation(normalized);
        if (!data) return {};
        const auto *bytes = static_cast<const unsigned char *>(data.bytes);
        return cv::imdecode(std::vector<unsigned char>(bytes, bytes + data.length), cv::IMREAD_COLOR);
    }
}

@implementation FaceProcessor

+ (NSURL *)modelDirectoryInDocumentsURL:(NSURL *)documentsURL error:(NSError **)error {
    NSURL *directory = [documentsURL URLByAppendingPathComponent:@"Models" isDirectory:YES];
    if (![[NSFileManager defaultManager] createDirectoryAtURL:directory
                                withIntermediateDirectories:YES attributes:nil error:error]) {
        return nil;
    }
    return directory;
}

+ (BOOL)validateModelDirectory:(NSURL *)modelURL error:(NSError **)error {
    if (!modelURL) {
        if (error) *error = ProcessingError(@"模型文件夹不可用。");
        return NO;
    }
    BOOL isDirectory = NO;
    if (![[NSFileManager defaultManager] fileExistsAtPath:modelURL.path isDirectory:&isDirectory] ||
        !isDirectory) {
        if (error) *error = ProcessingError(@"模型路径不是有效文件夹。");
        return NO;
    }

    NSArray<NSString *> *required = @[@"yoloface_8n.onnx", @"2dfan4.onnx",
        @"arcface_w600k_r50.onnx", @"inswapper_128_fp16.onnx", @"gfpgan_1.4.onnx"];
    for (NSString *name in required) {
        NSString *path = [[modelURL URLByAppendingPathComponent:name] path];
        BOOL isModelDirectory = NO;
        if (![[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isModelDirectory] ||
            isModelDirectory || ![[NSFileManager defaultManager] isReadableFileAtPath:path]) {
            if (error) *error = ProcessingError([NSString stringWithFormat:@"无法读取模型：%@", name]);
            return NO;
        }
    }
    return YES;
}

+ (UIImage *)swapSource:(UIImage *)source target:(UIImage *)target
               modelURL:(NSURL *)modelURL error:(NSError **)error {
    return [self swapSource:source target:target modelURL:modelURL progress:nil error:error];
}

+ (UIImage *)swapSource:(UIImage *)source target:(UIImage *)target
               modelURL:(NSURL *)modelURL progress:(void (^)(double))progress error:(NSError **)error {
    if (!source || !target) {
        if (error) *error = ProcessingError(@"请选择源照片和目标照片。");
        return nil;
    }
    if (![self validateModelDirectory:modelURL error:error]) return nil;

    try {
        cv::Mat sourceImage = DecodeImage(source);
        cv::Mat targetImage = DecodeImage(target);
        if (sourceImage.empty() || targetImage.empty()) {
            if (error) *error = ProcessingError(@"无法解码输入图片。");
            return nil;
        }
        FaceFusion engine(modelURL.fileSystemRepresentation);
        cv::Mat output;
        std::function<void(uint64_t)> report;
        if (progress) {
            report = [progress](uint64_t value) {
                progress(std::min(value, uint64_t(99)) / 100.0);
            };
        }
        if (engine.runSwap(sourceImage, targetImage, output, 0, 0, 0, 0, report) != 0 || output.empty()) {
            if (error) *error = ProcessingError(@"未能完成人脸融合，请检查两张图片中是否有人脸。");
            return nil;
        }
        std::vector<unsigned char> png;
        if (!cv::imencode(".png", output, png)) {
            if (error) *error = ProcessingError(@"无法编码结果图片。");
            return nil;
        }
        UIImage *result = [UIImage imageWithData:[NSData dataWithBytes:png.data() length:png.size()]];
        if (!result && error) *error = ProcessingError(@"无法读取结果图片。");
        if (result && progress) progress(1.0);
        return result;
    } catch (const std::exception &exception) {
        NSString *detail = [NSString stringWithUTF8String:exception.what()];
        if (error) *error = ProcessingError([NSString stringWithFormat:@"处理失败：%@", detail ?: @"未知错误"]);
        return nil;
    }
}
@end

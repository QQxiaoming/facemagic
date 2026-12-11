#include "qfacefusion_api.h"
#include <opencv2/imgcodecs.hpp>
#include <opencv2/imgproc.hpp>
#include <algorithm>
#include <cmath>
#include <memory>

#import <AVFoundation/AVFoundation.h>
#import "FaceProcessor.h"
#import "VideoFrameUtilities.h"
#include "VideoAudioPacing.h"

static NSError *ProcessingError(NSString *message) {
    return [NSError errorWithDomain:@"FaceMagic" code:1
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

static NSError *VideoProcessingError(NSError *underlying, NSUInteger frameCount) {
    if (!underlying) underlying = ProcessingError(@"未知媒体处理错误。");
    NSMutableArray<NSString *> *details = [NSMutableArray array];
    for (NSError *cause = underlying; cause; cause = cause.userInfo[NSUnderlyingErrorKey]) {
        [details addObject:[NSString stringWithFormat:@"%@ (%@ %ld)",
            cause.localizedDescription, cause.domain, (long)cause.code]];
        if (details.count == 5) break;
    }
    NSString *message = [NSString stringWithFormat:
        @"视频处理失败（已处理 %lu 帧）：%@。请保持应用在前台；若仍失败，可先用较短、较低分辨率的视频重试。",
        (unsigned long)frameCount, [details componentsJoinedByString:@"；"]];
    NSLog(@"%@", message);
    return [NSError errorWithDomain:@"FaceMagic" code:2 userInfo:@{
        NSLocalizedDescriptionKey: message, NSUnderlyingErrorKey: underlying
    }];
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

class ScopedFileRemoval {
public:
    explicit ScopedFileRemoval(NSURL *url) : url_(url) {}
    ~ScopedFileRemoval() {
        if (!keep_) [[NSFileManager defaultManager] removeItemAtURL:url_ error:nil];
    }
    void keep() { keep_ = true; }

private:
    __strong NSURL *url_;
    bool keep_ = false;
};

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

+ (NSURL *)swapSource:(UIImage *)source videoURL:(NSURL *)videoURL modelURL:(NSURL *)modelURL
             progress:(void (^)(double))progress error:(NSError **)error {
    if (!source || !videoURL) {
        if (error) *error = ProcessingError(@"请选择源人脸照片和目标视频。");
        return nil;
    }
    if (![self validateModelDirectory:modelURL error:error]) return nil;

    NSURL *outputURL = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
        URLByAppendingPathComponent:[NSString stringWithFormat:@"FaceMagic-%@.mp4", NSUUID.UUID.UUIDString]];
    ScopedFileRemoval outputCleanup(outputURL);
    NSError *failure = nil;
    AVAssetReader *reader = nil;
    AVAssetReader *audioReader = nil;
    AVAssetWriter *writer = nil;
    NSUInteger frameCount = 0;

    try {
        cv::Mat sourceImage = DecodeImage(source);
        if (sourceImage.empty()) {
            if (error) *error = ProcessingError(@"无法解码源人脸照片。");
            return nil;
        }

        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:videoURL options:nil];
        NSArray<AVAssetTrack *> *videoTracks = [asset tracksWithMediaType:AVMediaTypeVideo];
        AVAssetTrack *videoTrack = videoTracks.firstObject;
        if (!videoTrack) {
            if (error) *error = ProcessingError(@"所选文件中没有可处理的视频。");
            return nil;
        }
        CMTime duration = asset.duration;
        double durationSeconds = CMTimeGetSeconds(duration);
        if (!CMTIME_IS_NUMERIC(duration) || !std::isfinite(durationSeconds) || durationSeconds <= 0) {
            if (error) *error = ProcessingError(@"无法读取视频时长。");
            return nil;
        }

        CGRect transformedBounds = CGRectApplyAffineTransform(
            CGRectMake(0, 0, videoTrack.naturalSize.width, videoTrack.naturalSize.height),
            videoTrack.preferredTransform);
        int outputWidth = (int)llround(fabs(transformedBounds.size.width));
        int outputHeight = (int)llround(fabs(transformedBounds.size.height));
        int frameWidth = (int)llround(videoTrack.naturalSize.width);
        int frameHeight = (int)llround(videoTrack.naturalSize.height);
        if (outputWidth < 1 || outputHeight < 1) {
            if (error) *error = ProcessingError(@"无法读取视频画面尺寸。");
            return nil;
        }

        reader = [[AVAssetReader alloc] initWithAsset:asset error:&failure];
        if (!reader) {
            if (error) *error = ProcessingError(failure.localizedDescription ?: @"无法打开视频。");
            return nil;
        }
        NSDictionary *pixelSettings = @{
            (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA)
        };
        AVAssetReaderTrackOutput *videoOutput =
            [[AVAssetReaderTrackOutput alloc] initWithTrack:videoTrack outputSettings:pixelSettings];
        videoOutput.alwaysCopiesSampleData = NO;
        if (![reader canAddOutput:videoOutput]) {
            if (error) *error = ProcessingError(@"无法读取视频画面。");
            return nil;
        }
        [reader addOutput:videoOutput];

        AVAssetTrack *audioTrack = [[asset tracksWithMediaType:AVMediaTypeAudio] firstObject];
        AVAssetReaderTrackOutput *audioOutput = nil;
        AVAssetWriterInput *audioInput = nil;
        if (audioTrack) {
            // A shared reader can retain video packets while audio runs ahead of inference.
            audioReader = [[AVAssetReader alloc] initWithAsset:asset error:&failure];
            if (!audioReader) {
                if (error) *error = VideoProcessingError(failure, frameCount);
                return nil;
            }
            NSDictionary *pcmSettings = @{
                AVFormatIDKey: @(kAudioFormatLinearPCM),
                AVSampleRateKey: @44100,
                AVNumberOfChannelsKey: @2,
                AVLinearPCMBitDepthKey: @16,
                AVLinearPCMIsFloatKey: @NO,
                AVLinearPCMIsBigEndianKey: @NO,
                AVLinearPCMIsNonInterleaved: @NO
            };
            audioOutput = [[AVAssetReaderTrackOutput alloc] initWithTrack:audioTrack outputSettings:pcmSettings];
            audioOutput.alwaysCopiesSampleData = NO;
            if (![audioReader canAddOutput:audioOutput]) {
                if (error) *error = ProcessingError(@"无法读取视频音轨。");
                return nil;
            }
            [audioReader addOutput:audioOutput];
        }

        writer = [[AVAssetWriter alloc] initWithURL:outputURL fileType:AVFileTypeMPEG4 error:&failure];
        if (!writer) {
            if (error) *error = ProcessingError(failure.localizedDescription ?: @"无法创建视频文件。");
            return nil;
        }
        int64_t bitRate = std::min<int64_t>(30'000'000,
            std::max<int64_t>(2'000'000, (int64_t)outputWidth * outputHeight * 4));
        NSDictionary *videoSettings = @{
            AVVideoCodecKey: AVVideoCodecTypeH264,
            AVVideoWidthKey: @(frameWidth),
            AVVideoHeightKey: @(frameHeight),
            AVVideoCompressionPropertiesKey: @{
                AVVideoAverageBitRateKey: @(bitRate),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            }
        };
        AVAssetWriterInput *videoInput =
            [[AVAssetWriterInput alloc] initWithMediaType:AVMediaTypeVideo outputSettings:videoSettings];
        videoInput.transform = videoTrack.preferredTransform;
        videoInput.expectsMediaDataInRealTime = NO;
        AVAssetWriterInputPixelBufferAdaptor *adaptor =
            [[AVAssetWriterInputPixelBufferAdaptor alloc] initWithAssetWriterInput:videoInput
                sourcePixelBufferAttributes:@{
                    (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
                    (id)kCVPixelBufferWidthKey: @(frameWidth),
                    (id)kCVPixelBufferHeightKey: @(frameHeight),
                    (id)kCVPixelBufferIOSurfacePropertiesKey: @{}
                }];
        if (![writer canAddInput:videoInput]) {
            if (error) *error = ProcessingError(@"无法创建视频画面编码器。");
            return nil;
        }
        [writer addInput:videoInput];

        if (audioTrack) {
            NSDictionary *audioSettings = @{
                AVFormatIDKey: @(kAudioFormatMPEG4AAC),
                AVSampleRateKey: @44100,
                AVNumberOfChannelsKey: @2,
                AVEncoderBitRateKey: @128000
            };
            audioInput = [[AVAssetWriterInput alloc] initWithMediaType:AVMediaTypeAudio
                outputSettings:audioSettings];
            audioInput.expectsMediaDataInRealTime = NO;
            if (![writer canAddInput:audioInput]) {
                if (error) *error = ProcessingError(@"无法创建视频音轨编码器。");
                return nil;
            }
            [writer addInput:audioInput];
        }

        FaceFusion engine(modelURL.fileSystemRepresentation);
        engine.setReleaseModelsAfterSwap(false);
        if (engine.setSource(sourceImage) != 0) {
            if (error) *error = ProcessingError(@"源人脸照片中未检测到人脸。");
            return nil;
        }
        sourceImage.release();
        if (![reader startReading]) {
            if (error) *error = VideoProcessingError(reader.error ?: ProcessingError(@"无法开始读取视频。"), frameCount);
            return nil;
        }
        if (audioReader && ![audioReader startReading]) {
            [reader cancelReading];
            if (error) *error = VideoProcessingError(audioReader.error ?: ProcessingError(@"无法开始读取视频音轨。"), frameCount);
            return nil;
        }
        if (![writer startWriting]) {
            [reader cancelReading];
            [audioReader cancelReading];
            if (error) *error = VideoProcessingError(writer.error ?: ProcessingError(@"无法开始写入结果视频。"), frameCount);
            return nil;
        }
        [writer startSessionAtSourceTime:kCMTimeZero];

        CVPixelBufferPoolRef pool = adaptor.pixelBufferPool;
        if (!pool) {
            [reader cancelReading];
            [audioReader cancelReading];
            [writer cancelWriting];
            if (error) *error = ProcessingError(@"无法创建视频帧缓冲区。");
            return nil;
        }
        CGRect bounds = CGRectApplyAffineTransform(
            CGRectMake(0, 0, videoTrack.naturalSize.width, videoTrack.naturalSize.height),
            videoTrack.preferredTransform);
        cv::Mat transform = VideoAffineMatrix(videoTrack.preferredTransform,
                                             CGRectGetMinX(bounds), CGRectGetMinY(bounds));
        cv::Mat inverseTransform;
        cv::invertAffineTransform(transform, inverseTransform);

        __block NSError *audioFailure = nil;
        dispatch_group_t audioGroup = dispatch_group_create();
        auto audioPacing = std::make_shared<VideoAudioPacing>();
        // Feed both writer inputs independently so either track can finish first.
        if (audioInput) {
            dispatch_group_async(audioGroup, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                @autoreleasepool {
                    ScopedCFRef<CMSampleBufferRef> audioSample([audioOutput copyNextSampleBuffer]);
                    while (audioSample.get()) {
                        @autoreleasepool {
                        double audioTime = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(audioSample.get()));
                        if (!std::isfinite(audioTime)) {
                            audioFailure = ProcessingError(@"无法读取音频时间戳。");
                            break;
                        }
                        while (!audioInput.readyForMoreMediaData && writer.status == AVAssetWriterStatusWriting) {
                            [NSThread sleepForTimeInterval:0.005];
                        }
                        if (writer.status != AVAssetWriterStatusWriting ||
                            ![audioInput appendSampleBuffer:audioSample.get()]) {
                            audioFailure = writer.error ?: ProcessingError(@"无法写入视频音轨。");
                            break;
                        }
                        // Submit one lookahead sample so gaps or a delayed audio start cannot stall the writer.
                        if (!audioPacing->waitUntilAllowed(audioTime)) break;
                        audioSample.reset([audioOutput copyNextSampleBuffer]);
                        }
                    }
                    if (!audioFailure && audioReader.status == AVAssetReaderStatusFailed) {
                        audioFailure = audioReader.error ?: ProcessingError(@"读取视频音轨失败。");
                    }
                    if (audioFailure) {
                        audioPacing->cancel();
                        [reader cancelReading];
                        [writer cancelWriting];
                    } else if (writer.status == AVAssetWriterStatusWriting) {
                        [audioInput markAsFinished];
                    }
                }
            });
        }

        ScopedCFRef<CMSampleBufferRef> videoSample;
        NSUInteger swappedFrameCount = 0;
        try {
        videoSample.reset([videoOutput copyNextSampleBuffer]);
        while (videoSample.get()) {
            @autoreleasepool {
                CVPixelBufferRef inputBuffer = CMSampleBufferGetImageBuffer(videoSample.get());
                if (!inputBuffer) {
                    failure = ProcessingError(@"无法读取视频帧缓冲区。");
                    break;
                }
                int frameWidth = (int)CVPixelBufferGetWidth(inputBuffer);
                int frameHeight = (int)CVPixelBufferGetHeight(inputBuffer);
                CMTime presentationTime = CMSampleBufferGetPresentationTimeStamp(videoSample.get());
                double videoTime = CMTimeGetSeconds(presentationTime);
                if (!std::isfinite(videoTime)) {
                    failure = ProcessingError(@"无法读取视频时间戳。");
                    break;
                }
                cv::Mat frame;
                {
                    ScopedPixelBufferLock inputLock(inputBuffer, kCVPixelBufferLock_ReadOnly);
                    if (!inputLock.locked()) {
                        failure = ProcessingError(@"无法读取视频帧缓冲区。");
                        break;
                    }
                    cv::Mat bgra(frameHeight, frameWidth, CV_8UC4,
                        CVPixelBufferGetBaseAddress(inputBuffer), CVPixelBufferGetBytesPerRow(inputBuffer));
                    cv::cvtColor(bgra, frame, cv::COLOR_BGRA2BGR);
                }
                videoSample.reset();

                if (frameWidth != (int)llround(videoTrack.naturalSize.width) ||
                    frameHeight != (int)llround(videoTrack.naturalSize.height)) {
                    failure = ProcessingError(@"视频帧尺寸与视频轨道信息不一致。");
                    break;
                }

                cv::Mat oriented;
                cv::warpAffine(frame, oriented, transform, cv::Size(outputWidth, outputHeight),
                               cv::INTER_LINEAR, cv::BORDER_REPLICATE);
                frame.release();
                cv::Mat swapped;
                bool didSwap = engine.runSwap(oriented, swapped) == 0 && !swapped.empty();
                if (!didSwap) {
                    swapped = oriented;
                } else {
                    ++swappedFrameCount;
                }
                cv::Mat outputFrame;
                cv::warpAffine(swapped, outputFrame, inverseTransform,
                    cv::Size(frameWidth, frameHeight), cv::INTER_LINEAR, cv::BORDER_REPLICATE);
                oriented.release();
                swapped.release();

                CVPixelBufferRef allocatedBuffer = nullptr;
                CVReturn allocation = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &allocatedBuffer);
                ScopedCFRef<CVPixelBufferRef> outputBuffer(allocatedBuffer);
                if (allocation != kCVReturnSuccess || !outputBuffer.get()) {
                    failure = ProcessingError(@"无法分配输出视频帧。");
                    break;
                }
                {
                    ScopedPixelBufferLock outputLock(outputBuffer.get(), 0);
                    if (!outputLock.locked()) {
                        failure = ProcessingError(@"无法锁定输出视频帧缓冲区。");
                        break;
                    }
                    cv::Mat outputBGRA(frameHeight, frameWidth, CV_8UC4,
                        CVPixelBufferGetBaseAddress(outputBuffer.get()), CVPixelBufferGetBytesPerRow(outputBuffer.get()));
                    cv::cvtColor(outputFrame, outputBGRA, cv::COLOR_BGR2BGRA);
                }
                outputFrame.release();

                audioPacing->advanceVideo(videoTime);
                while (!videoInput.readyForMoreMediaData && writer.status == AVAssetWriterStatusWriting) {
                    [NSThread sleepForTimeInterval:0.005];
                }
                BOOL appended = writer.status == AVAssetWriterStatusWriting &&
                    [adaptor appendPixelBuffer:outputBuffer.get() withPresentationTime:presentationTime];
                if (!appended) {
                    failure = writer.error ?: ProcessingError(@"无法写入处理后的视频帧。");
                    break;
                }

                ++frameCount;
                if (progress) {
                    double fraction = videoTime / durationSeconds;
                    progress(0.05 + 0.9 * std::clamp(fraction, 0.0, 1.0));
                }
            }
            videoSample.reset([videoOutput copyNextSampleBuffer]);
        }
        } catch (...) {
            audioPacing->cancel();
            [reader cancelReading];
            [audioReader cancelReading];
            [writer cancelWriting];
            dispatch_group_wait(audioGroup, DISPATCH_TIME_FOREVER);
            throw;
        }
        if (!failure && reader.status == AVAssetReaderStatusFailed) {
            failure = reader.error ?: ProcessingError(@"读取视频失败。");
        }
        if (!failure && frameCount == 0) failure = ProcessingError(@"视频中没有可处理的画面。");
        if (!failure && swappedFrameCount == 0) failure = ProcessingError(@"视频中未检测到可融合的人脸。");
        if (failure) {
            audioPacing->cancel();
            [reader cancelReading];
            [audioReader cancelReading];
            [writer cancelWriting];
        } else {
            if (writer.status == AVAssetWriterStatusWriting &&
                reader.status != AVAssetReaderStatusCancelled) {
                [videoInput markAsFinished];
            }
            audioPacing->finishVideo();
        }
        dispatch_group_wait(audioGroup, DISPATCH_TIME_FOREVER);
        if (!failure && audioFailure) failure = audioFailure;
        if (!failure && audioReader.status == AVAssetReaderStatusFailed) {
            failure = audioReader.error ?: ProcessingError(@"读取视频音轨失败。");
        }
        if (!failure && (reader.status == AVAssetReaderStatusCancelled ||
                         writer.status != AVAssetWriterStatusWriting)) {
            failure = writer.error ?: reader.error ?: ProcessingError(@"视频处理被中断。");
        }
        if (failure) {
            [reader cancelReading];
            [audioReader cancelReading];
            [writer cancelWriting];
            if (error) *error = VideoProcessingError(failure, frameCount);
            return nil;
        }

        dispatch_semaphore_t finished = dispatch_semaphore_create(0);
        [writer finishWritingWithCompletionHandler:^{
            dispatch_semaphore_signal(finished);
        }];
        dispatch_semaphore_wait(finished, DISPATCH_TIME_FOREVER);
        if (writer.status != AVAssetWriterStatusCompleted) {
            if (error) *error = VideoProcessingError(writer.error ?: ProcessingError(@"无法完成结果视频。"), frameCount);
            return nil;
        }
        outputCleanup.keep();
        if (progress) progress(1.0);
        return outputURL;
    } catch (const std::exception &exception) {
        if (reader.status == AVAssetReaderStatusReading) [reader cancelReading];
        if (audioReader.status == AVAssetReaderStatusReading) [audioReader cancelReading];
        if (writer.status == AVAssetWriterStatusWriting) [writer cancelWriting];
        NSString *detail = [NSString stringWithUTF8String:exception.what()];
        if (error) *error = VideoProcessingError(
            ProcessingError([NSString stringWithFormat:@"处理失败：%@", detail ?: @"未知错误"]), frameCount);
    }
    return nil;
}
@end

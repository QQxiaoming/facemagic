#include "qfacefusion_api.h"
#include <opencv2/imgcodecs.hpp>
#include <opencv2/imgproc.hpp>
#include <algorithm>
#include <cmath>
#include <memory>
#include <string>
#include <vector>

#import <AVFoundation/AVFoundation.h>
#import "FaceProcessor.h"
#import "VideoFrameUtilities.h"
#import "VideoProcessingErrors.h"
#include "VideoAudioPacing.h"

static NSError *ProcessingError(NSString *message) {
    return [NSError errorWithDomain:@"FaceMagic" code:1
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

static NSError *ProcessingCancelledError(void) {
    return [NSError errorWithDomain:@"FaceMagic" code:FaceProcessorErrorCodeCancelled
                           userInfo:@{NSLocalizedDescriptionKey: @"视频处理已停止。"}];
}

static BOOL IsProcessingCancelled(NSError *error) {
    return [error.domain isEqualToString:@"FaceMagic"] &&
        error.code == FaceProcessorErrorCodeCancelled;
}

static OnnxBase::ComputeMode EngineComputeMode(FaceComputeMode mode) {
    switch (mode) {
        case FaceComputeModeCPU: return OnnxBase::ComputeMode::CPU;
        case FaceComputeModeAll: return OnnxBase::ComputeMode::All;
        case FaceComputeModeCPUAndGPU: return OnnxBase::ComputeMode::CPUAndGPU;
    }
    throw std::invalid_argument("Invalid compute mode");
}

static NSError *VideoProcessingError(NSError *underlying, NSString *stage) {
    if (!underlying) underlying = ProcessingError(@"未知媒体处理错误。");
    NSMutableArray<NSString *> *details = [NSMutableArray array];
    for (NSError *cause = underlying; cause; cause = cause.userInfo[NSUnderlyingErrorKey]) {
        [details addObject:[NSString stringWithFormat:@"%@ (%@ %ld)",
            cause.localizedDescription, cause.domain, (long)cause.code]];
        if (details.count == 5) break;
    }
    NSString *message = [NSString stringWithFormat:
        @"视频处理失败（%@）：%@。请保持应用在前台；若仍失败，可先用较短、较低分辨率的视频重试。",
        stage, [details componentsJoinedByString:@"；"]];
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

static std::string VideoFramePath(NSURL *directory, size_t index) {
    NSURL *url = [directory URLByAppendingPathComponent:
        [NSString stringWithFormat:@"%06zu.jpg", index] isDirectory:NO];
    return url.fileSystemRepresentation;
}

static UIImage *VideoPreviewImage(const cv::Mat &frame) {
    if (frame.empty()) return nil;
    constexpr int maxDimension = 640;
    double scale = std::min(1.0, double(maxDimension) / std::max(frame.cols, frame.rows));
    cv::Mat resized;
    const cv::Mat *preview = &frame;
    if (scale < 1.0) {
        cv::resize(frame, resized, cv::Size(), scale, scale, cv::INTER_AREA);
        preview = &resized;
    }
    std::vector<unsigned char> bytes;
    if (!cv::imencode(".jpg", *preview, bytes, {cv::IMWRITE_JPEG_QUALITY, 78})) return nil;
    NSData *data = [NSData dataWithBytes:bytes.data() length:bytes.size()];
    return [UIImage imageWithData:data];
}

static const std::vector<int> kVideoFrameJPEGParams = {cv::IMWRITE_JPEG_QUALITY, 95};

struct VideoGeometry {
    int frameWidth = 0;
    int frameHeight = 0;
    int outputWidth = 0;
    int outputHeight = 0;
    CGAffineTransform preferredTransform = CGAffineTransformIdentity;
    cv::Mat transform;
    cv::Mat inverseTransform;
};

// Decoded frames are stored on disk so that slow inference runs with no AVFoundation session open;
// long-lived reader/writer sessions can be interrupted by the system (AVErrorOperationInterrupted).
static NSError *ExtractVideoFrames(AVAsset *asset, AVAssetTrack *track, const VideoGeometry &geometry,
                                   NSURL *directory, std::vector<CMTime> &times, double durationSeconds,
                                   void (^progress)(double), BOOL (^shouldCancel)(void)) {
    NSDictionary *pixelSettings = @{
        (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA)
    };
    for (int attempt = 0;; ++attempt) {
        NSError *failure = nil;
        AVAssetReader *reader = [[AVAssetReader alloc] initWithAsset:asset error:&failure];
        if (!reader) return failure ?: ProcessingError(@"无法打开视频。");
        if (!times.empty()) reader.timeRange = CMTimeRangeMake(times.back(), kCMTimePositiveInfinity);
        AVAssetReaderTrackOutput *output =
            [[AVAssetReaderTrackOutput alloc] initWithTrack:track outputSettings:pixelSettings];
        output.alwaysCopiesSampleData = NO;
        if (![reader canAddOutput:output]) return ProcessingError(@"无法读取视频画面。");
        [reader addOutput:output];
        if (![reader startReading]) {
            failure = reader.error ?: ProcessingError(@"无法开始读取视频。");
        }
        while (!failure) {
            @autoreleasepool {
                if (shouldCancel && shouldCancel()) {
                    failure = ProcessingCancelledError();
                    break;
                }
                ScopedCFRef<CMSampleBufferRef> sample([output copyNextSampleBuffer]);
                if (!sample.get()) break;
                CMTime time = CMSampleBufferGetPresentationTimeStamp(sample.get());
                if (!CMTIME_IS_NUMERIC(time)) {
                    failure = ProcessingError(@"无法读取视频时间戳。");
                    break;
                }
                if (!times.empty() && CMTimeCompare(time, times.back()) <= 0) continue;
                CVPixelBufferRef buffer = CMSampleBufferGetImageBuffer(sample.get());
                if (!buffer) {
                    failure = ProcessingError(@"无法读取视频帧缓冲区。");
                    break;
                }
                int width = (int)CVPixelBufferGetWidth(buffer);
                int height = (int)CVPixelBufferGetHeight(buffer);
                if (width != geometry.frameWidth || height != geometry.frameHeight) {
                    failure = ProcessingError(@"视频帧尺寸与视频轨道信息不一致。");
                    break;
                }
                cv::Mat frame;
                {
                    ScopedPixelBufferLock lock(buffer, kCVPixelBufferLock_ReadOnly);
                    if (!lock.locked()) {
                        failure = ProcessingError(@"无法读取视频帧缓冲区。");
                        break;
                    }
                    cv::Mat bgra(height, width, CV_8UC4,
                        CVPixelBufferGetBaseAddress(buffer), CVPixelBufferGetBytesPerRow(buffer));
                    cv::cvtColor(bgra, frame, cv::COLOR_BGRA2BGR);
                }
                sample.reset();
                cv::Mat oriented;
                cv::warpAffine(frame, oriented, geometry.transform,
                    cv::Size(geometry.outputWidth, geometry.outputHeight),
                    cv::INTER_LINEAR, cv::BORDER_REPLICATE);
                frame.release();
                if (!cv::imwrite(VideoFramePath(directory, times.size()), oriented, kVideoFrameJPEGParams)) {
                    failure = ProcessingError(@"无法保存临时视频帧，请检查剩余存储空间。");
                    break;
                }
                times.push_back(time);
                if (progress) {
                    progress(0.1 * std::clamp(CMTimeGetSeconds(time) / durationSeconds, 0.0, 1.0));
                }
            }
        }
        if (!failure && reader.status == AVAssetReaderStatusFailed) {
            failure = reader.error ?: ProcessingError(@"读取视频失败。");
        }
        if (reader.status == AVAssetReaderStatusReading) [reader cancelReading];
        if (!failure) return nil;
        if (IsProcessingCancelled(failure)) return failure;
        if (attempt >= 2 || !IsMediaInterruption(failure)) return failure;
        NSLog(@"Video reading interrupted after %zu frames; retrying", times.size());
        [NSThread sleepForTimeInterval:0.5];
    }
}

static NSError *WriteVideoFramesOnce(AVAsset *asset, AVAssetTrack *audioTrack, const VideoGeometry &geometry,
                                     NSURL *directory, const std::vector<CMTime> &times, NSURL *outputURL,
                                     size_t &completedFrames, void (^progress)(double),
                                     BOOL (^shouldCancel)(void)) {
    completedFrames = 0;
    NSError *failure = nil;
    AVAssetReader *audioReader = nil;
    AVAssetReaderTrackOutput *audioOutput = nil;
    if (audioTrack) {
        audioReader = [[AVAssetReader alloc] initWithAsset:asset error:&failure];
        if (!audioReader) return failure ?: ProcessingError(@"无法读取视频音轨。");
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
        if (![audioReader canAddOutput:audioOutput]) return ProcessingError(@"无法读取视频音轨。");
        [audioReader addOutput:audioOutput];
    }

    AVAssetWriter *writer = [[AVAssetWriter alloc] initWithURL:outputURL fileType:AVFileTypeMPEG4 error:&failure];
    if (!writer) return failure ?: ProcessingError(@"无法创建视频文件。");
    int frameWidth = geometry.frameWidth;
    int frameHeight = geometry.frameHeight;
    int64_t bitRate = std::min<int64_t>(30'000'000,
        std::max<int64_t>(2'000'000, (int64_t)geometry.outputWidth * geometry.outputHeight * 4));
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
    videoInput.transform = geometry.preferredTransform;
    videoInput.expectsMediaDataInRealTime = NO;
    AVAssetWriterInputPixelBufferAdaptor *adaptor =
        [[AVAssetWriterInputPixelBufferAdaptor alloc] initWithAssetWriterInput:videoInput
            sourcePixelBufferAttributes:@{
                (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
                (id)kCVPixelBufferWidthKey: @(frameWidth),
                (id)kCVPixelBufferHeightKey: @(frameHeight),
                (id)kCVPixelBufferIOSurfacePropertiesKey: @{}
            }];
    if (![writer canAddInput:videoInput]) return ProcessingError(@"无法创建视频画面编码器。");
    [writer addInput:videoInput];

    AVAssetWriterInput *audioInput = nil;
    if (audioTrack) {
        NSDictionary *audioSettings = @{
            AVFormatIDKey: @(kAudioFormatMPEG4AAC),
            AVSampleRateKey: @44100,
            AVNumberOfChannelsKey: @2,
            AVEncoderBitRateKey: @128000
        };
        audioInput = [[AVAssetWriterInput alloc] initWithMediaType:AVMediaTypeAudio outputSettings:audioSettings];
        audioInput.expectsMediaDataInRealTime = NO;
        if (![writer canAddInput:audioInput]) return ProcessingError(@"无法创建视频音轨编码器。");
        [writer addInput:audioInput];
    }

    if (audioReader && ![audioReader startReading]) {
        return audioReader.error ?: ProcessingError(@"无法开始读取视频音轨。");
    }
    if (![writer startWriting]) {
        [audioReader cancelReading];
        return writer.error ?: ProcessingError(@"无法开始写入结果视频。");
    }
    [writer startSessionAtSourceTime:kCMTimeZero];
    CVPixelBufferPoolRef pool = adaptor.pixelBufferPool;
    if (!pool) {
        [audioReader cancelReading];
        [writer cancelWriting];
        return ProcessingError(@"无法创建视频帧缓冲区。");
    }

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
                    if (shouldCancel && shouldCancel()) {
                        audioFailure = ProcessingCancelledError();
                        break;
                    }
                    double audioTime = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(audioSample.get()));
                    if (!std::isfinite(audioTime)) {
                        audioFailure = ProcessingError(@"无法读取音频时间戳。");
                        break;
                    }
                    while (!audioInput.readyForMoreMediaData && writer.status == AVAssetWriterStatusWriting &&
                           !(shouldCancel && shouldCancel())) {
                        [NSThread sleepForTimeInterval:0.005];
                    }
                    if (shouldCancel && shouldCancel()) {
                        audioFailure = ProcessingCancelledError();
                        break;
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
                    [audioReader cancelReading];
                    [writer cancelWriting];
                } else if (writer.status == AVAssetWriterStatusWriting) {
                    [audioInput markAsFinished];
                }
            }
        });
    }

    try {
        for (size_t index = 0; index < times.size() && !failure; ++index) {
            @autoreleasepool {
                if (shouldCancel && shouldCancel()) {
                    failure = ProcessingCancelledError();
                    break;
                }
                cv::Mat swapped = cv::imread(VideoFramePath(directory, index), cv::IMREAD_COLOR);
                if (swapped.empty()) {
                    failure = ProcessingError(@"无法读取临时视频帧。");
                    break;
                }
                cv::Mat outputFrame;
                cv::warpAffine(swapped, outputFrame, geometry.inverseTransform,
                    cv::Size(frameWidth, frameHeight), cv::INTER_LINEAR, cv::BORDER_REPLICATE);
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

                audioPacing->advanceVideo(CMTimeGetSeconds(times[index]));
                while (!videoInput.readyForMoreMediaData && writer.status == AVAssetWriterStatusWriting &&
                       !(shouldCancel && shouldCancel())) {
                    [NSThread sleepForTimeInterval:0.005];
                }
                if (shouldCancel && shouldCancel()) {
                    failure = ProcessingCancelledError();
                    break;
                }
                BOOL appended = writer.status == AVAssetWriterStatusWriting &&
                    [adaptor appendPixelBuffer:outputBuffer.get() withPresentationTime:times[index]];
                if (!appended) {
                    failure = writer.error ?: ProcessingError(@"无法写入处理后的视频帧。");
                    break;
                }
                completedFrames = index + 1;
                if (progress) progress(0.9 + 0.09 * double(completedFrames) / double(times.size()));
            }
        }
    } catch (...) {
        audioPacing->cancel();
        [audioReader cancelReading];
        [writer cancelWriting];
        dispatch_group_wait(audioGroup, DISPATCH_TIME_FOREVER);
        throw;
    }

    if (!failure && shouldCancel && shouldCancel()) failure = ProcessingCancelledError();
    if (failure) {
        audioPacing->cancel();
        [audioReader cancelReading];
        [writer cancelWriting];
    } else {
        if (writer.status == AVAssetWriterStatusWriting) [videoInput markAsFinished];
        audioPacing->finishVideo();
    }
    BOOL cancelled = WaitForVideoCompletion(^long(dispatch_time_t timeout) {
        return dispatch_group_wait(audioGroup, timeout);
    }, shouldCancel, ^{
        audioPacing->cancel();
        [audioReader cancelReading];
        [writer cancelWriting];
    });
    if (cancelled || IsProcessingCancelled(audioFailure)) failure = ProcessingCancelledError();
    if (IsProcessingCancelled(failure)) return failure;
    failure = VideoWritingFailure(failure, audioFailure);
    if (!failure && audioReader.status == AVAssetReaderStatusFailed) {
        failure = audioReader.error ?: ProcessingError(@"读取视频音轨失败。");
    }
    if (!failure && writer.status != AVAssetWriterStatusWriting) {
        failure = writer.error ?: ProcessingError(@"视频处理被中断。");
    }
    if (failure) {
        [audioReader cancelReading];
        if (writer.status == AVAssetWriterStatusWriting) [writer cancelWriting];
        return failure;
    }

    dispatch_semaphore_t finished = dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{
        dispatch_semaphore_signal(finished);
    }];
    cancelled = WaitForVideoCompletion(^long(dispatch_time_t timeout) {
        return dispatch_semaphore_wait(finished, timeout);
    }, shouldCancel, ^{
        [writer cancelWriting];
    });
    if (cancelled) return ProcessingCancelledError();
    if (writer.status != AVAssetWriterStatusCompleted) {
        return writer.error ?: ProcessingError(@"无法完成结果视频。");
    }
    return nil;
}

static NSError *WriteVideoFrames(AVAsset *asset, AVAssetTrack *audioTrack, const VideoGeometry &geometry,
                                 NSURL *directory, const std::vector<CMTime> &times, NSURL *outputURL,
                                 size_t &completedFrames, void (^progress)(double),
                                 BOOL (^shouldCancel)(void)) {
    for (int attempt = 0;; ++attempt) {
        [[NSFileManager defaultManager] removeItemAtURL:outputURL error:nil];
        NSError *failure = WriteVideoFramesOnce(asset, audioTrack, geometry, directory, times, outputURL,
                                               completedFrames, progress, shouldCancel);
        if (!failure) return nil;
        if (IsProcessingCancelled(failure)) return failure;
        if (attempt >= 2 || !IsMediaInterruption(failure)) return failure;
        NSLog(@"Video writing interrupted; retrying");
        [NSThread sleepForTimeInterval:0.5];
    }
}

@implementation FaceProcessor

+ (BOOL)removeAbandonedVideoFramesInDirectory:(NSURL *)directory error:(NSError **)error {
    NSFileManager *files = NSFileManager.defaultManager;
    NSArray<NSURL *> *contents = [files contentsOfDirectoryAtURL:directory
        includingPropertiesForKeys:@[NSURLIsDirectoryKey, NSURLIsSymbolicLinkKey] options:0 error:error];
    if (!contents) return NO;
    NSString *prefix = @"FaceMagic-frames-";
    for (NSURL *url in contents) {
        NSString *name = url.lastPathComponent;
        if (![name hasPrefix:prefix] ||
            ![[NSUUID alloc] initWithUUIDString:[name substringFromIndex:prefix.length]]) continue;
        NSNumber *isDirectory = nil;
        NSNumber *isSymbolicLink = nil;
        if (![url getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:error] ||
            ![url getResourceValue:&isSymbolicLink forKey:NSURLIsSymbolicLinkKey error:error]) return NO;
        if (isDirectory.boolValue && !isSymbolicLink.boolValue &&
            ![files removeItemAtURL:url error:error]) return NO;
    }
    return YES;
}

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
    return [self swapSource:source target:target modelURL:modelURL
                computeMode:FaceComputeModeCPU progress:progress error:error];
}

+ (UIImage *)swapSource:(UIImage *)source target:(UIImage *)target
               modelURL:(NSURL *)modelURL computeMode:(FaceComputeMode)computeMode
               progress:(void (^)(double))progress error:(NSError **)error {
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
        FaceFusion engine(modelURL.fileSystemRepresentation, nullptr, nullptr, EngineComputeMode(computeMode));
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
    return [self swapSource:source videoURL:videoURL modelURL:modelURL
                computeMode:FaceComputeModeCPU progress:progress error:error];
}

+ (NSURL *)swapSource:(UIImage *)source videoURL:(NSURL *)videoURL modelURL:(NSURL *)modelURL
          computeMode:(FaceComputeMode)computeMode progress:(void (^)(double))progress error:(NSError **)error {
    return [self swapSource:source videoURL:videoURL modelURL:modelURL computeMode:computeMode
                   progress:progress preview:nil shouldCancel:nil error:error];
}

+ (NSURL *)swapSource:(UIImage *)source videoURL:(NSURL *)videoURL modelURL:(NSURL *)modelURL
          computeMode:(FaceComputeMode)computeMode progress:(void (^)(double))progress
             preview:(void (^)(UIImage *))preview shouldCancel:(BOOL (^)(void))shouldCancel
              error:(NSError **)error {
    return [self swapSource:source videoURL:videoURL modelURL:modelURL computeMode:computeMode
                   progress:progress frameProgress:nil preview:preview shouldCancel:shouldCancel error:error];
}

+ (NSURL *)swapSource:(UIImage *)source videoURL:(NSURL *)videoURL modelURL:(NSURL *)modelURL
          computeMode:(FaceComputeMode)computeMode progress:(void (^)(double))progress
        frameProgress:(void (^)(NSUInteger, NSUInteger))frameProgress
              preview:(void (^)(UIImage *))preview shouldCancel:(BOOL (^)(void))shouldCancel
                error:(NSError **)error {
    if (!source || !videoURL) {
        if (error) *error = ProcessingError(@"请选择源人脸照片和目标视频。");
        return nil;
    }
    if (![self validateModelDirectory:modelURL error:error]) return nil;

    NSURL *temporary = [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES];
    NSString *identifier = NSUUID.UUID.UUIDString;
    NSURL *outputURL = [temporary URLByAppendingPathComponent:
        [NSString stringWithFormat:@"FaceMagic-%@.mp4", identifier]];
    NSURL *frameDirectory = [temporary URLByAppendingPathComponent:
        [NSString stringWithFormat:@"FaceMagic-frames-%@", identifier] isDirectory:YES];
    ScopedFileRemoval outputCleanup(outputURL);
    ScopedFileRemoval frameCleanup(frameDirectory);
    NSString *stage = @"准备";
    std::vector<CMTime> times;
    size_t completedFrames = 0;

    try {
        cv::Mat sourceImage = DecodeImage(source);
        if (sourceImage.empty()) {
            if (error) *error = ProcessingError(@"无法解码源人脸照片。");
            return nil;
        }

        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:videoURL options:nil];
        AVAssetTrack *videoTrack = [[asset tracksWithMediaType:AVMediaTypeVideo] firstObject];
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

        VideoGeometry geometry;
        geometry.preferredTransform = videoTrack.preferredTransform;
        CGRect bounds = CGRectApplyAffineTransform(
            CGRectMake(0, 0, videoTrack.naturalSize.width, videoTrack.naturalSize.height),
            videoTrack.preferredTransform);
        geometry.outputWidth = (int)llround(fabs(bounds.size.width));
        geometry.outputHeight = (int)llround(fabs(bounds.size.height));
        geometry.frameWidth = (int)llround(videoTrack.naturalSize.width);
        geometry.frameHeight = (int)llround(videoTrack.naturalSize.height);
        if (geometry.outputWidth < 1 || geometry.outputHeight < 1 ||
            geometry.frameWidth < 1 || geometry.frameHeight < 1) {
            if (error) *error = ProcessingError(@"无法读取视频画面尺寸。");
            return nil;
        }
        geometry.transform = VideoAffineMatrix(videoTrack.preferredTransform,
                                               CGRectGetMinX(bounds), CGRectGetMinY(bounds));
        cv::invertAffineTransform(geometry.transform, geometry.inverseTransform);
        AVAssetTrack *audioTrack = [[asset tracksWithMediaType:AVMediaTypeAudio] firstObject];

        double frameRate = videoTrack.nominalFrameRate > 0 ? videoTrack.nominalFrameRate : 30;
        double estimatedBytes = durationSeconds * frameRate * geometry.outputWidth * geometry.outputHeight * 0.5 +
            durationSeconds * 30'000'000 / 8.0;
        NSNumber *available = nil;
        if ([temporary getResourceValue:&available forKey:NSURLVolumeAvailableCapacityForImportantUsageKey error:nil] &&
            available && available.doubleValue < estimatedBytes) {
            if (error) *error = ProcessingError([NSString stringWithFormat:
                @"存储空间不足：处理该视频约需 %.0f MB 临时空间，请清理空间或使用较短、较低分辨率的视频。",
                estimatedBytes / 1'000'000.0]);
            return nil;
        }
        NSError *failure = nil;
        if (![[NSFileManager defaultManager] createDirectoryAtURL:frameDirectory
                                       withIntermediateDirectories:YES attributes:nil error:&failure]) {
            if (error) *error = VideoProcessingError(failure, stage);
            return nil;
        }

        auto engine = std::make_unique<FaceFusion>(modelURL.fileSystemRepresentation, nullptr, nullptr,
                                                   EngineComputeMode(computeMode));
        engine->setReleaseModelsAfterSwap(false);
        engine->setLowMemoryVideoMode(NSProcessInfo.processInfo.physicalMemory <= 4ULL * 1024 * 1024 * 1024);
        if (engine->setSource(sourceImage) != 0) {
            if (error) *error = ProcessingError(@"源人脸照片中未检测到人脸。");
            return nil;
        }
        engine->releaseSourceEncoder();
        sourceImage.release();

        stage = @"读取视频画面";
        failure = ExtractVideoFrames(asset, videoTrack, geometry, frameDirectory, times, durationSeconds,
                                     progress, shouldCancel);
        if (failure) {
            if (IsProcessingCancelled(failure)) {
                if (error) *error = failure;
                return nil;
            }
            if (error) *error = VideoProcessingError(failure,
                [NSString stringWithFormat:@"%@，已读取 %zu 帧", stage, times.size()]);
            return nil;
        }
        if (times.empty()) {
            if (error) *error = ProcessingError(@"视频中没有可处理的画面。");
            return nil;
        }

        stage = @"融合画面";
        if (frameProgress) frameProgress(0, times.size());
        size_t swappedFrameCount = 0;
        for (size_t index = 0; index < times.size(); ++index) {
            @autoreleasepool {
                if (shouldCancel && shouldCancel()) {
                    if (error) *error = ProcessingCancelledError();
                    return nil;
                }
                std::string path = VideoFramePath(frameDirectory, index);
                cv::Mat frame = cv::imread(path, cv::IMREAD_COLOR);
                if (frame.empty()) {
                    if (error) *error = VideoProcessingError(ProcessingError(@"无法读取临时视频帧。"),
                        [NSString stringWithFormat:@"%@，已处理 %zu/%zu 帧", stage, index, times.size()]);
                    return nil;
                }
                cv::Mat swapped;
                bool didSwapFrame = engine->runSwap(frame, swapped) == 0 && !swapped.empty();
                if (didSwapFrame) {
                    if (!cv::imwrite(path, swapped, kVideoFrameJPEGParams)) {
                        if (error) *error = VideoProcessingError(
                            ProcessingError(@"无法保存临时视频帧，请检查剩余存储空间。"),
                            [NSString stringWithFormat:@"%@，已处理 %zu/%zu 帧", stage, index, times.size()]);
                        return nil;
                    }
                    ++swappedFrameCount;
                }
                completedFrames = index + 1;
                if (preview && didSwapFrame) {
                    UIImage *framePreview = VideoPreviewImage(swapped);
                    if (!framePreview) {
                        if (error) *error = VideoProcessingError(
                            ProcessingError(@"无法生成实时融合预览。"),
                            [NSString stringWithFormat:@"%@，已处理 %zu/%zu 帧", stage, completedFrames, times.size()]);
                        return nil;
                    }
                    preview(framePreview);
                }
                if (frameProgress) frameProgress(completedFrames, times.size());
                if (progress) progress(0.1 + 0.8 * double(completedFrames) / double(times.size()));
            }
        }
        engine.reset();
        if (swappedFrameCount == 0) {
            if (error) *error = ProcessingError(@"视频中未检测到可融合的人脸。");
            return nil;
        }

        stage = @"编码结果视频";
        if (shouldCancel && shouldCancel()) {
            if (error) *error = ProcessingCancelledError();
            return nil;
        }
        completedFrames = 0;
        failure = WriteVideoFrames(asset, audioTrack, geometry, frameDirectory, times, outputURL,
                                   completedFrames, progress, shouldCancel);
        if (failure) {
            if (IsProcessingCancelled(failure)) {
                if (error) *error = failure;
                return nil;
            }
            if (error) *error = VideoProcessingError(failure,
                [NSString stringWithFormat:@"%@，已处理 %zu/%zu 帧", stage, completedFrames, times.size()]);
            return nil;
        }
        outputCleanup.keep();
        if (progress) progress(1.0);
        return outputURL;
    } catch (const std::exception &exception) {
        NSString *detail = [NSString stringWithUTF8String:exception.what()];
        NSString *context = [stage isEqualToString:@"读取视频画面"]
            ? [NSString stringWithFormat:@"%@，已读取 %zu 帧", stage, times.size()]
            : [NSString stringWithFormat:@"%@，已处理 %zu/%zu 帧", stage, completedFrames, times.size()];
        if (error) *error = VideoProcessingError(
            ProcessingError([NSString stringWithFormat:@"处理失败：%@", detail ?: @"未知错误"]), context);
    }
    return nil;
}
@end

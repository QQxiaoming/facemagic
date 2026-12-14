#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "FaceProcessor.h"
#import "TemplateStore.h"
#import "VideoFrameUtilities.h"
#import "VideoProcessingErrors.h"
#include "onnxbase.h"
#include <opencv2/imgproc.hpp>
#include <atomic>
#include <stdexcept>

static void releaseTestPixels(void *context, const void *) {
    ++*static_cast<int *>(context);
}

static bool testComputeModes() {
    NSString *base64 = @"CAg6QwoMCgF4EgF5IgRSZWx1EglyZWx1X3Rlc3RaEwoBeBIOCgwIARIICgIIAQoCCARiEwoBeRIOCgwIARIICgIIAQoCCARCBAoAEBE=";
    NSData *model = [[NSData alloc] initWithBase64EncodedString:base64 options:0];
    NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"compute-mode-%@.onnx", NSUUID.UUID.UUIDString]]];
    NSError *error = nil;
    if (![model writeToURL:url options:NSDataWritingAtomic error:&error]) {
        NSLog(@"Cannot create inference fixture: %@", error);
        return false;
    }
    bool passed = true;
    try {
        for (auto mode : {OnnxBase::ComputeMode::CPU, OnnxBase::ComputeMode::All,
                          OnnxBase::ComputeMode::CPUAndGPU}) {
            OnnxBase session(url.fileSystemRepresentation, nullptr, nullptr, mode);
            float input[] = {-2, 0, 1, 3};
            int64_t shape[] = {1, 4};
            auto tensor = Ort::Value::CreateTensor<float>(session.memory_info_handler, input, 4, shape, 2);
            Ort::RunOptions options;
            auto outputs = session.runInferenceWithProgress(options, session.input_names.data(), &tensor, 1,
                                                             session.output_names.data(), 1);
            const float *values = outputs.at(0).GetTensorData<float>();
            if (values[0] != 0 || values[1] != 0 || values[2] != 1 || values[3] != 3) {
                passed = false;
            }
            if (mode == OnnxBase::ComputeMode::CPU) {
                std::atomic<int> starts{0}, completions{0}, intermediate{0};
                dispatch_semaphore_t monitorStarted = dispatch_semaphore_create(0);
                session.setProgressCallback([&](float value, const std::string &, void *) {
                    if (value == 0.0f) {
                        int start = ++starts;
                        if (start == 1) [NSThread sleepForTimeInterval:0.3];
                        if (start == 2 && dispatch_semaphore_wait(monitorStarted,
                                dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) != 0) {
                            intermediate = -100;
                        }
                    } else if (value == 1.0f) {
                        ++completions;
                    } else {
                        ++intermediate;
                        dispatch_semaphore_signal(monitorStarted);
                    }
                });
                session.runInferenceWithProgress(options, session.input_names.data(), &tensor, 1,
                                                  session.output_names.data(), 1);
                session.runInferenceWithProgress(options, session.input_names.data(), &tensor, 1,
                                                  session.output_names.data(), 1);
                int64_t badShape[] = {1, 3};
                auto badTensor = Ort::Value::CreateTensor<float>(session.memory_info_handler, input, 3, badShape, 2);
                try {
                    session.runInferenceWithProgress(options, session.input_names.data(), &badTensor, 1,
                                                      session.output_names.data(), 1);
                    passed = false;
                } catch (const Ort::Exception &) {
                }
                session.setProgressCallback(nullptr);
                session.runInferenceWithProgress(options, session.input_names.data(), &tensor, 1,
                                                  session.output_names.data(), 1);
                if (starts != 3 || completions != 2 || intermediate < 1) passed = false;
            }
        }
        try {
            OnnxBase invalid(url.fileSystemRepresentation, nullptr, nullptr,
                             static_cast<OnnxBase::ComputeMode>(99));
            passed = false;
        } catch (const std::invalid_argument &) {
        }
    } catch (const std::exception &exception) {
        NSLog(@"Compute mode inference failed: %s", exception.what());
        passed = false;
    }
    if (![[NSFileManager defaultManager] removeItemAtURL:url error:&error]) {
        NSLog(@"Cannot remove inference fixture: %@", error);
        return false;
    }
    return passed;
}

static bool testVideoWritingFailure() {
    NSError *interruption = [NSError errorWithDomain:AVFoundationErrorDomain
        code:AVErrorOperationInterrupted userInfo:nil];
    NSError *wrappedInterruption = [NSError errorWithDomain:@"FaceMagic" code:2
        userInfo:@{NSUnderlyingErrorKey: interruption}];
    NSError *videoFailure = [NSError errorWithDomain:@"FaceMagic" code:1 userInfo:nil];
    NSError *audioFailure = [NSError errorWithDomain:NSOSStatusErrorDomain code:-1 userInfo:nil];

    return VideoWritingFailure(videoFailure, interruption) == interruption &&
        IsMediaInterruption(VideoWritingFailure(videoFailure, wrappedInterruption)) &&
        VideoWritingFailure(nil, audioFailure) == audioFailure &&
        VideoWritingFailure(videoFailure, audioFailure) == videoFailure &&
        VideoWritingFailure(interruption, audioFailure) == interruption &&
        VideoWritingFailure(videoFailure, nil) == videoFailure &&
        VideoWritingFailure(nil, nil) == nil;
}

static bool testVideoCancellationWait(bool finalization) {
    dispatch_group_t worker = dispatch_group_create();
    dispatch_semaphore_t finished = dispatch_semaphore_create(0);
    dispatch_semaphore_t stop = dispatch_semaphore_create(0);
    std::atomic<bool> workerExited{false};
    auto *workerExitFlag = &workerExited;
    __block BOOL releasedByCancellation = NO;
    dispatch_group_async(worker, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        releasedByCancellation = dispatch_semaphore_wait(stop,
            dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) == 0;
        [NSThread sleepForTimeInterval:0.1];
        workerExitFlag->store(true);
        dispatch_semaphore_signal(finished);
    });
    __block int checks = 0;
    __block int cancellations = 0;
    BOOL cancelled = WaitForVideoCompletion(^long(dispatch_time_t timeout) {
        return finalization ? dispatch_semaphore_wait(finished, timeout) : dispatch_group_wait(worker, timeout);
    }, ^BOOL {
        return ++checks >= 2;
    }, ^{
        ++cancellations;
        dispatch_semaphore_signal(stop);
    });
    bool waitedForCleanup = workerExited.load();
    dispatch_group_wait(worker, DISPATCH_TIME_FOREVER);
    return cancelled && cancellations == 1 && waitedForCleanup && releasedByCancellation;
}

static bool testVideoCompletionWithoutCancellation() {
    dispatch_group_t worker = dispatch_group_create();
    dispatch_semaphore_t finished = dispatch_semaphore_create(0);
    dispatch_semaphore_signal(finished);
    __block BOOL cancelCalled = NO;
    BOOL audioCancelled = WaitForVideoCompletion(^long(dispatch_time_t timeout) {
        return dispatch_group_wait(worker, timeout);
    }, nil, ^{
        cancelCalled = YES;
    });
    BOOL finalizationCancelled = WaitForVideoCompletion(^long(dispatch_time_t timeout) {
        return dispatch_semaphore_wait(finished, timeout);
    }, ^BOOL {
        return NO;
    }, ^{
        cancelCalled = YES;
    });
    return !audioCancelled && !finalizationCancelled && !cancelCalled;
}

static bool testAbandonedVideoFrameCleanup(NSURL *directory) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *temporary = [directory URLByAppendingPathComponent:@"cleanup-test" isDirectory:YES];
    NSURL *stale = [temporary URLByAppendingPathComponent:
        [@"FaceMagic-frames-" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSURL *unrelated = [temporary URLByAppendingPathComponent:@"other-task" isDirectory:YES];
    NSURL *invalidName = [temporary URLByAppendingPathComponent:@"FaceMagic-frames-not-a-uuid" isDirectory:YES];
    NSURL *regularFile = [temporary URLByAppendingPathComponent:
        [@"FaceMagic-frames-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    NSURL *symbolicLink = [temporary URLByAppendingPathComponent:
        [@"FaceMagic-frames-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    NSError *error = nil;
    for (NSURL *url in @[stale, unrelated, invalidName]) {
        if (![files createDirectoryAtURL:url withIntermediateDirectories:YES attributes:nil error:&error]) {
            NSLog(@"Cannot create cleanup fixture: %@", error);
            return false;
        }
    }
    if (![[NSData data] writeToURL:[stale URLByAppendingPathComponent:@"000000.jpg"]
                          options:0 error:&error] ||
        ![[NSData data] writeToURL:regularFile options:0 error:&error] ||
        ![files createSymbolicLinkAtURL:symbolicLink withDestinationURL:unrelated error:&error]) {
        NSLog(@"Cannot create cleanup file fixture: %@", error);
        return false;
    }
    if (![FaceProcessor removeAbandonedVideoFramesInDirectory:temporary error:&error] ||
        [files fileExistsAtPath:stale.path]) {
        NSLog(@"Abandoned frame directory was not removed: %@", error);
        return false;
    }
    for (NSURL *url in @[unrelated, invalidName, regularFile, symbolicLink]) {
        if (![files fileExistsAtPath:url.path]) {
            NSLog(@"Cleanup removed an unrelated entry: %@", url);
            return false;
        }
    }
    error = nil;
    return ![FaceProcessor removeAbandonedVideoFramesInDirectory:
        [temporary URLByAppendingPathComponent:@"missing"] error:&error] && error != nil;
}

static bool testVideoFrameUtilities() {
    cv::Mat frame(2, 3, CV_8UC1);
    for (int y = 0; y < frame.rows; ++y) {
        for (int x = 0; x < frame.cols; ++x) frame.at<unsigned char>(y, x) = y * 3 + x;
    }
    struct Rotation {
        CGAffineTransform transform;
        int code;
    };
    Rotation rotations[] = {
        {CGAffineTransformMake(0, 1, -1, 0, 2, 0), cv::ROTATE_90_CLOCKWISE},
        {CGAffineTransformMake(-1, 0, 0, -1, 3, 2), cv::ROTATE_180},
        {CGAffineTransformMake(0, -1, 1, 0, 0, 3), cv::ROTATE_90_COUNTERCLOCKWISE}
    };
    for (const Rotation &rotation : rotations) {
        CGRect bounds = CGRectApplyAffineTransform(CGRectMake(0, 0, 3, 2), rotation.transform);
        cv::Mat transform = VideoAffineMatrix(rotation.transform, CGRectGetMinX(bounds), CGRectGetMinY(bounds));
        cv::Mat rotated, expected, inverse, restored;
        cv::rotate(frame, expected, rotation.code);
        cv::warpAffine(frame, rotated, transform, expected.size(), cv::INTER_LINEAR, cv::BORDER_REPLICATE);
        cv::invertAffineTransform(transform, inverse);
        cv::warpAffine(rotated, restored, inverse, frame.size(), cv::INTER_LINEAR, cv::BORDER_REPLICATE);
        if (cv::norm(rotated, expected, cv::NORM_INF) != 0 ||
            cv::norm(restored, frame, cv::NORM_INF) != 0) return false;
    }

    unsigned char pixels[64] = {};
    int releases = 0;
    CVPixelBufferRef buffer = nullptr;
    if (CVPixelBufferCreateWithBytes(kCFAllocatorDefault, 4, 4, kCVPixelFormatType_32BGRA,
                                    pixels, 16, releaseTestPixels, &releases, nullptr, &buffer) != kCVReturnSuccess) {
        return false;
    }
    try {
        ScopedCFRef<CVPixelBufferRef> owned(buffer);
        ScopedPixelBufferLock lock(owned.get(), 0);
        if (!lock.locked()) return false;
        throw std::runtime_error("test cleanup");
    } catch (const std::runtime_error &) {
    }
    return releases == 1;
}

int main(void) {
    @autoreleasepool {
        if (!testComputeModes()) {
            NSLog(@"Compute mode inference failed");
            return 1;
        }
        if (!testVideoWritingFailure()) {
            NSLog(@"Video writing lost the original media interruption error");
            return 1;
        }
        if (!testVideoCancellationWait(false) || !testVideoCancellationWait(true) ||
            !testVideoCompletionWithoutCancellation()) {
            NSLog(@"Video cancellation did not stop a pending task or wait for cleanup");
            return 1;
        }
        if (!testVideoFrameUtilities()) {
            NSLog(@"Video rotation or exception cleanup failed");
            return 1;
        }
        NSError *error = nil;
        UIImage *nullResult = [FaceProcessor swapSource:nil target:nil modelURL:nil error:&error];
        if (nullResult || ![error.localizedDescription containsString:@"请选择"]) {
            NSLog(@"Null input was not reported: %@", error);
            return 1;
        }
        __block BOOL progressCalled = NO;
        error = nil;
        nullResult = [FaceProcessor swapSource:nil target:nil modelURL:nil
            progress:^(double progress) { progressCalled = YES; } error:&error];
        if (nullResult || !error || progressCalled) {
            NSLog(@"Invalid input unexpectedly reported progress: %@", error);
            return 1;
        }
        error = nil;
        NSURL *nullVideoResult = [FaceProcessor swapSource:nil videoURL:nil modelURL:nil
            progress:nil error:&error];
        if (nullVideoResult || ![error.localizedDescription containsString:@"源人脸照片"]) {
            NSLog(@"Null video input was not reported: %@", error);
            return 1;
        }
        __block BOOL frameProgressCalled = NO;
        error = nil;
        nullVideoResult = [FaceProcessor swapSource:nil videoURL:nil modelURL:nil
            computeMode:FaceComputeModeCPU progress:nil
            frameProgress:^(NSUInteger completed, NSUInteger total) { frameProgressCalled = YES; }
            preview:nil shouldCancel:nil error:&error];
        if (nullVideoResult || !error || frameProgressCalled) {
            NSLog(@"Invalid video input unexpectedly reported frame progress: %@", error);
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
        if (!testAbandonedVideoFrameCleanup(directory)) {
            NSLog(@"Abandoned video frame cleanup failed");
            return 1;
        }
        NSURL *templates = [TemplateStore directoryInDocumentsURL:directory error:&error];
        NSArray<NSURL *> *templateURLs = templates ? [TemplateStore imageURLsInDirectory:templates error:&error] : nil;
        if (!templates || ![templates.lastPathComponent isEqualToString:@"Templates"] ||
            !templateURLs || templateURLs.count != 0) {
            NSLog(@"Empty template directory was not created: %@", error);
            return 1;
        }
        for (NSString *name in @[@"face2.jpg", @"face10.PNG", @"notes.txt", @"no-extension", @".hidden.jpg"]) {
            if (![[NSData data] writeToURL:[templates URLByAppendingPathComponent:name]
                                   options:NSDataWritingAtomic error:&error]) {
                NSLog(@"Cannot create template fixture: %@", error);
                return 1;
            }
        }
        if (![files createDirectoryAtURL:[templates URLByAppendingPathComponent:@"folder.jpg" isDirectory:YES]
             withIntermediateDirectories:NO attributes:nil error:&error]) {
            NSLog(@"Cannot create template subdirectory: %@", error);
            return 1;
        }
        NSURL *reopenedTemplates = [TemplateStore directoryInDocumentsURL:directory error:&error];
        templateURLs = reopenedTemplates ? [TemplateStore imageURLsInDirectory:reopenedTemplates error:&error] : nil;
        if (![reopenedTemplates isEqual:templates] || templateURLs.count != 2 ||
            ![templateURLs[0].lastPathComponent isEqualToString:@"face2.jpg"] ||
            ![templateURLs[1].lastPathComponent isEqualToString:@"face10.PNG"]) {
            NSLog(@"Template listing is incorrect: %@, %@", templateURLs, error);
            return 1;
        }
        error = nil;
        if ([TemplateStore imageURLsInDirectory:[directory URLByAppendingPathComponent:@"missing"] error:&error] || !error) {
            NSLog(@"Missing template directory was not reported: %@", error);
            return 1;
        }
        error = nil;
        NSURL *modelDirectory = [FaceProcessor modelDirectoryInDocumentsURL:directory error:&error];
        BOOL isDirectory = NO;
        if (!modelDirectory || ![modelDirectory.lastPathComponent isEqualToString:@"Models"] ||
            ![files fileExistsAtPath:modelDirectory.path isDirectory:&isDirectory] || !isDirectory) {
            NSLog(@"Model directory was not created: %@", error);
            return 1;
        }
        NSURL *again = [FaceProcessor modelDirectoryInDocumentsURL:directory error:&error];
        if (![again isEqual:modelDirectory]) {
            NSLog(@"Existing model directory was not reused: %@", error);
            return 1;
        }
        error = nil;
        if ([FaceProcessor validateModelDirectory:modelDirectory error:&error] ||
            ![error.localizedDescription containsString:@"yoloface_8n.onnx"]) {
            NSLog(@"Missing model was not detected: %@", error);
            return 1;
        }
        UIImage *empty = [UIImage new];
        UIImage *output = [FaceProcessor swapSource:empty target:empty modelURL:modelDirectory error:&error];
        if (output || ![error.localizedDescription containsString:@"yoloface_8n.onnx"]) {
            NSLog(@"Missing model was not reported: %@", error);
            return 1;
        }
        NSArray<NSString *> *names = @[@"yoloface_8n.onnx", @"2dfan4.onnx",
            @"arcface_w600k_r50.onnx", @"inswapper_128_fp16.onnx", @"gfpgan_1.4.onnx"];
        for (NSString *name in names) {
            if (![[NSData data] writeToURL:[modelDirectory URLByAppendingPathComponent:name]
                                   options:NSDataWritingAtomic error:&error]) {
                NSLog(@"Cannot create test model: %@", error);
                return 1;
            }
        }
        error = nil;
        if (![FaceProcessor modelDirectoryInDocumentsURL:directory error:&error] ||
            ![files fileExistsAtPath:[[modelDirectory URLByAppendingPathComponent:names.firstObject] path]]) {
            NSLog(@"Reopening model directory removed existing models: %@", error);
            return 1;
        }
        if (![FaceProcessor validateModelDirectory:modelDirectory error:&error]) {
            NSLog(@"Complete model directory was rejected: %@", error);
            return 1;
        }
        NSURL *invalidVideoURL = [directory URLByAppendingPathComponent:@"invalid.mov"];
        if (![[NSData data] writeToURL:invalidVideoURL options:NSDataWritingAtomic error:&error]) {
            NSLog(@"Cannot create invalid video fixture: %@", error);
            return 1;
        }
        UIGraphicsImageRenderer *sourceRenderer =
            [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(8, 8)];
        UIImage *sourceImage = [sourceRenderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            [UIColor.redColor setFill];
            [context fillRect:CGRectMake(0, 0, 8, 8)];
        }];
        error = nil;
        NSURL *videoResult = [FaceProcessor swapSource:sourceImage videoURL:invalidVideoURL
            modelURL:modelDirectory progress:nil error:&error];
        if (videoResult || !error) {
            NSLog(@"Invalid video was not reported: %@", error);
            return 1;
        }
        NSURL *modelFile = [modelDirectory URLByAppendingPathComponent:names.lastObject];
        if (![files removeItemAtURL:modelFile error:&error] ||
            ![files createDirectoryAtURL:modelFile withIntermediateDirectories:NO attributes:nil error:&error]) {
            NSLog(@"Cannot create invalid model entry: %@", error);
            return 1;
        }
        error = nil;
        if ([FaceProcessor validateModelDirectory:modelDirectory error:&error] ||
            ![error.localizedDescription containsString:names.lastObject]) {
            NSLog(@"A directory was accepted as a model: %@", error);
            return 1;
        }
        if (![files removeItemAtURL:modelFile error:&error] ||
            ![[NSData data] writeToURL:modelFile options:NSDataWritingAtomic error:&error]) {
            NSLog(@"Cannot restore test model: %@", error);
            return 1;
        }
        error = nil;
        output = [FaceProcessor swapSource:empty target:empty modelURL:modelDirectory error:&error];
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
        output = [FaceProcessor swapSource:image target:image modelURL:modelDirectory error:&error];
        if (output || ![error.localizedDescription containsString:@"处理失败"]) {
            NSLog(@"Invalid model was not reported: %@", error);
            return 1;
        }
        NSURL *blocked = [directory URLByAppendingPathComponent:@"blocked" isDirectory:YES];
        error = nil;
        if (![files createDirectoryAtURL:blocked withIntermediateDirectories:NO attributes:nil error:&error] ||
            ![[NSData data] writeToURL:[blocked URLByAppendingPathComponent:@"Models"]
                               options:NSDataWritingAtomic error:&error]) {
            NSLog(@"Cannot create blocked model directory: %@", error);
            return 1;
        }
        error = nil;
        if ([FaceProcessor modelDirectoryInDocumentsURL:blocked error:&error] || !error) {
            NSLog(@"Blocked model directory was not reported: %@", error);
            return 1;
        }
        error = nil;
        if (![[NSData data] writeToURL:[blocked URLByAppendingPathComponent:@"Templates"]
                               options:NSDataWritingAtomic error:&error]) {
            NSLog(@"Cannot create blocked template fixture: %@", error);
            return 1;
        }
        error = nil;
        if ([TemplateStore directoryInDocumentsURL:blocked error:&error] || !error) {
            NSLog(@"Blocked template directory was not reported: %@", error);
            return 1;
        }
        if (![files removeItemAtURL:directory error:&error]) {
            NSLog(@"Cannot remove test directory: %@", error);
            return 1;
        }
        return 0;
    }
}

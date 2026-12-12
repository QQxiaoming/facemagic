#pragma once

#import <AVFoundation/AVFoundation.h>
#import <dispatch/dispatch.h>

// Cancellation stops the media task, but cleanup must still wait for its worker or callback to exit.
inline BOOL WaitForVideoCompletion(long (^wait)(dispatch_time_t), BOOL (^shouldCancel)(void),
                                   void (^cancel)(void)) {
    BOOL cancelled = NO;
    while (wait(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC)) != 0) {
        if (!cancelled && shouldCancel && shouldCancel()) {
            cancelled = YES;
            cancel();
        }
    }
    if (!cancelled && shouldCancel && shouldCancel()) {
        cancelled = YES;
        cancel();
    }
    return cancelled;
}

inline bool IsMediaInterruption(NSError *error) {
    for (NSError *cause = error; cause; cause = cause.userInfo[NSUnderlyingErrorKey]) {
        if ([cause.domain isEqualToString:AVFoundationErrorDomain] &&
            cause.code == AVErrorOperationInterrupted) return true;
    }
    return false;
}

inline NSError *VideoWritingFailure(NSError *videoFailure, NSError *audioFailure) {
    if (audioFailure && (!videoFailure || IsMediaInterruption(audioFailure))) return audioFailure;
    return videoFailure;
}

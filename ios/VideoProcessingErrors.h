#pragma once

#import <AVFoundation/AVFoundation.h>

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

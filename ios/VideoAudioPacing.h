#pragma once

#include <algorithm>
#include <condition_variable>
#include <mutex>

class VideoAudioPacing {
public:
    bool waitUntilAllowed(double audioTime) {
        std::unique_lock<std::mutex> lock(mutex_);
        condition_.wait(lock, [&] {
            return cancelled_ || videoFinished_ || audioTime <= videoTime_ + 1.0;
        });
        return !cancelled_;
    }

    void advanceVideo(double time) {
        std::lock_guard<std::mutex> lock(mutex_);
        videoTime_ = std::max(videoTime_, time);
        condition_.notify_all();
    }

    void finishVideo() {
        std::lock_guard<std::mutex> lock(mutex_);
        videoFinished_ = true;
        condition_.notify_all();
    }

    void cancel() {
        std::lock_guard<std::mutex> lock(mutex_);
        cancelled_ = true;
        condition_.notify_all();
    }

private:
    std::mutex mutex_;
    std::condition_variable condition_;
    double videoTime_ = 0;
    bool videoFinished_ = false;
    bool cancelled_ = false;
};

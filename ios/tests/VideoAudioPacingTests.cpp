#include "VideoAudioPacing.h"
#include <chrono>
#include <future>
#include <iostream>

using namespace std::chrono_literals;

static bool testLeadLimit() {
    VideoAudioPacing pacing;
    if (!pacing.waitUntilAllowed(0) || !pacing.waitUntilAllowed(1)) return false;
    std::promise<void> started;
    auto audio = std::async(std::launch::async, [&] {
        started.set_value();
        return pacing.waitUntilAllowed(1.01);
    });
    started.get_future().wait();
    bool blocked = audio.wait_for(50ms) == std::future_status::timeout;
    pacing.advanceVideo(0.01);
    bool resumed = audio.wait_for(2s) == std::future_status::ready;
    pacing.cancel();
    bool allowed = audio.get();
    return blocked && resumed && allowed;
}

static bool testCompletionAndCancellation(bool cancel) {
    VideoAudioPacing pacing;
    std::promise<void> started;
    auto audio = std::async(std::launch::async, [&] {
        started.set_value();
        return pacing.waitUntilAllowed(100);
    });
    started.get_future().wait();
    bool blocked = audio.wait_for(50ms) == std::future_status::timeout;
    if (cancel) pacing.cancel();
    else pacing.finishVideo();
    bool resumed = audio.wait_for(2s) == std::future_status::ready;
    bool allowed = audio.get();
    bool subsequent = pacing.waitUntilAllowed(200);
    return blocked && resumed && allowed == !cancel && subsequent == !cancel;
}

static bool testCancellationAfterCompletion() {
    VideoAudioPacing pacing;
    pacing.finishVideo();
    pacing.cancel();
    return !pacing.waitUntilAllowed(0);
}

int main() {
    if (!testLeadLimit() || !testCompletionAndCancellation(false) ||
        !testCompletionAndCancellation(true) || !testCancellationAfterCompletion()) {
        std::cerr << "Video/audio pacing failed\n";
        return 1;
    }
    return 0;
}

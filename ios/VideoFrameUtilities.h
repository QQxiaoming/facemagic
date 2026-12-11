#pragma once

#import <CoreGraphics/CoreGraphics.h>
#import <CoreVideo/CoreVideo.h>
#include <opencv2/core.hpp>

inline cv::Mat VideoAffineMatrix(CGAffineTransform transform, double offsetX, double offsetY) {
    return (cv::Mat_<double>(2, 3) << transform.a, transform.c,
            transform.tx - offsetX + 0.5 * (transform.a + transform.c - 1.0),
            transform.b, transform.d,
            transform.ty - offsetY + 0.5 * (transform.b + transform.d - 1.0));
}

template<typename T>
class ScopedCFRef {
public:
    explicit ScopedCFRef(T value = nullptr) : value_(value) {}
    ~ScopedCFRef() { reset(); }
    ScopedCFRef(const ScopedCFRef &) = delete;
    ScopedCFRef &operator=(const ScopedCFRef &) = delete;
    T get() const { return value_; }
    void reset(T value = nullptr) {
        if (value_) CFRelease(value_);
        value_ = value;
    }

private:
    T value_;
};

class ScopedPixelBufferLock {
public:
    ScopedPixelBufferLock(CVPixelBufferRef buffer, CVPixelBufferLockFlags flags)
        : buffer_(buffer), flags_(flags),
          locked_(buffer && CVPixelBufferLockBaseAddress(buffer, flags) == kCVReturnSuccess) {}
    ~ScopedPixelBufferLock() {
        if (locked_) CVPixelBufferUnlockBaseAddress(buffer_, flags_);
    }
    ScopedPixelBufferLock(const ScopedPixelBufferLock &) = delete;
    ScopedPixelBufferLock &operator=(const ScopedPixelBufferLock &) = delete;
    bool locked() const { return locked_; }

private:
    CVPixelBufferRef buffer_;
    CVPixelBufferLockFlags flags_;
    bool locked_;
};

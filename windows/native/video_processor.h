#pragma once

#include <opencv2/core/mat.hpp>
#include <atomic>
#include <functional>
#include <string>

void processVideo(const std::string &inputPath, const std::string &outputPath,
                  const std::function<bool(const cv::Mat &, cv::Mat &)> &swapFrame,
                  const std::atomic_bool &cancelled,
                  const std::function<void(double, const std::string &)> &progress,
                  const char *encoderName = nullptr);

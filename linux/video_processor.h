#pragma once

#include <QImage>
#include <QString>
#include <opencv2/core/mat.hpp>
#include <atomic>
#include <functional>

void processVideo(const QString &inputPath, const QString &outputPath,
                  const std::function<bool(const cv::Mat &, cv::Mat &)> &swapFrame,
                  const std::atomic_bool &cancelled,
                  const std::function<void(double, const QString &)> &progress,
                  const std::function<void(const QImage &)> &preview,
                  const char *encoderName = nullptr);

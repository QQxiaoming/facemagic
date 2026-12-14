#pragma once

#include <QImage>
#include <QString>
#include <opencv2/core/mat.hpp>

namespace ImageProcessing {
cv::Mat readImage(const QString &path);
QImage makeImage(const cv::Mat &bgr);
}

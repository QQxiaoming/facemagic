#pragma once

#include <filesystem>
#include <opencv2/core/mat.hpp>

cv::Mat readImage(const std::filesystem::path &path);
void saveImage(const cv::Mat &image, const std::filesystem::path &path);

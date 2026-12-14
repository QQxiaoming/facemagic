#include "image_io.h"

#include <opencv2/core.hpp>
#include <filesystem>
#include <iostream>
#include <stdexcept>

namespace {
int run(const std::filesystem::path &path) {
    cv::Mat original(2, 3, CV_8UC3);
    original.at<cv::Vec3b>(0, 0) = {0, 1, 255};
    original.at<cv::Vec3b>(0, 1) = {3, 240, 2};
    original.at<cv::Vec3b>(0, 2) = {250, 4, 5};
    original.at<cv::Vec3b>(1, 0) = {20, 40, 60};
    original.at<cv::Vec3b>(1, 1) = {80, 100, 120};
    original.at<cv::Vec3b>(1, 2) = {140, 160, 180};
    saveImage(original, path);
    const cv::Mat decoded = readImage(path);
    if (decoded.size() != original.size() || decoded.type() != original.type() ||
        cv::norm(decoded, original, cv::NORM_INF) != 0) {
        throw std::runtime_error("Image pixels changed");
    }
    if (!std::filesystem::remove(path)) throw std::runtime_error("Cannot remove test image");
    try {
        readImage(path);
    } catch (const std::exception &) {
        return 0;
    }
    throw std::runtime_error("Missing image was accepted");
}
}

#ifdef _WIN32
int wmain(int argc, wchar_t **argv) {
#else
int main(int argc, char **argv) {
#endif
    if (argc != 2) return 2;
    try {
        return run(argv[1]);
    } catch (const std::exception &error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}

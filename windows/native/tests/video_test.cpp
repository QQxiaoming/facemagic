#include "video_processor.h"
#include "image_io.h"

#include <atomic>
#include <cmath>
#include <filesystem>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
int run(const std::vector<std::filesystem::path> &args) {
    if (args.size() < 4) return 2;
    const std::string mode = args[3].u8string();
    int calls = 0;
    std::atomic_bool cancelled{false};
    try {
        const cv::Mat reference = mode == "rotation" && args.size() >= 7 ? readImage(args[6]) : cv::Mat();
        processVideo(args[1].u8string(), args[2].u8string(),
            [&](const cv::Mat &frame, cv::Mat &result) {
                ++calls;
                if (args.size() >= 6 &&
                    (frame.cols != std::stoi(args[4].string()) || frame.rows != std::stoi(args[5].string()))) {
                    throw std::runtime_error("Incorrect inference frame dimensions");
                }
                if (mode == "color" || mode == "color-mpeg4") {
                    const cv::Vec3b pixel = frame.at<cv::Vec3b>(frame.rows / 2, frame.cols / 2);
                    if (std::abs(int(pixel[0]) - 185) > 20 ||
                        std::abs(int(pixel[1]) - 35) > 20 ||
                        std::abs(int(pixel[2]) - 245) > 20) {
                        throw std::runtime_error("Incorrect video frame colors: BGR " +
                            std::to_string(pixel[0]) + "," + std::to_string(pixel[1]) + "," +
                            std::to_string(pixel[2]));
                    }
                }
                if (mode == "rotation") {
                    if (reference.empty() || reference.size() != frame.size()) {
                        throw std::runtime_error("Incorrect rotation reference");
                    }
                    const cv::Vec3b actual = frame.at<cv::Vec3b>(10, 10);
                    const cv::Vec3b expected = reference.at<cv::Vec3b>(10, 10);
                    for (int c = 0; c < 3; ++c) {
                        if (std::abs(int(actual[c]) - int(expected[c])) > 20) {
                            throw std::runtime_error("Video inference frame was not rotated correctly");
                        }
                    }
                }
                if (mode == "no-face") return false;
                result = frame.clone();
                if (mode == "cancel") cancelled = true;
                return true;
            }, cancelled, [](double, const std::string &) {},
            mode == "mpeg4" || mode == "color-mpeg4" ? "mpeg4" : nullptr);
        if (mode == "cancel" || mode == "no-face" || mode == "hdr") {
            std::cerr << "Expected processing to fail\n";
            return 1;
        }
        if (!calls) throw std::runtime_error("No video frames processed");
        std::cout << "frames=" << calls << '\n';
        return 0;
    } catch (const std::exception &error) {
        const std::string message = error.what();
        if ((mode == "cancel" && calls == 1 && message.find("取消") != std::string::npos) ||
            (mode == "no-face" && calls > 0 && message.find("人脸") != std::string::npos) ||
            (mode == "hdr" && message.find("HDR") != std::string::npos &&
             (args.size() < 7 || calls == std::stoi(args[6].string())))) {
            std::cout << "frames=" << calls << '\n';
            return 0;
        }
        std::cerr << message << '\n';
        return 1;
    }
}
}

#ifdef _WIN32
int wmain(int argc, wchar_t **argv) {
#else
int main(int argc, char **argv) {
#endif
    std::vector<std::filesystem::path> args;
    for (int i = 0; i < argc; ++i) args.emplace_back(argv[i]);
    return run(args);
}

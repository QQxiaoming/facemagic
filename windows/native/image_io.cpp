#include "image_io.h"

#include <opencv2/imgcodecs.hpp>
#include <fstream>
#include <iterator>
#include <stdexcept>
#include <vector>

#ifdef _WIN32
#include "wic_image.h"
#endif

cv::Mat readImage(const std::filesystem::path &path) {
#ifdef _WIN32
    cv::Mat image;
    try {
        readWicImage(path, [&image](int width, int height) {
            image.create(height, width, CV_8UC3);
            return image.data;
        });
    } catch (const std::exception &error) {
        throw std::runtime_error("无法读取图片 " + path.u8string() + "：" + error.what());
    }
    return image;
#else
    std::ifstream input(path, std::ios::binary);
    if (!input) throw std::runtime_error("无法读取图片：" + path.u8string());
    const std::vector<unsigned char> data((std::istreambuf_iterator<char>(input)),
                                           std::istreambuf_iterator<char>());
    if (input.bad() || data.empty()) throw std::runtime_error("无法读取图片：" + path.u8string());
    cv::Mat image = cv::imdecode(data, cv::IMREAD_COLOR);
    if (image.empty()) throw std::runtime_error("无法解码图片：" + path.u8string());
    return image;
#endif
}

void saveImage(const cv::Mat &image, const std::filesystem::path &path) {
    std::vector<unsigned char> data;
    if (!cv::imencode(".png", image, data)) throw std::runtime_error("无法编码结果图片。");
    std::ofstream output(path, std::ios::binary | std::ios::trunc);
    if (!output || !output.write(reinterpret_cast<const char *>(data.data()),
                                  static_cast<std::streamsize>(data.size()))) {
        throw std::runtime_error("无法保存结果图片：" + path.u8string());
    }
    output.close();
    if (!output) throw std::runtime_error("无法完成结果图片写入：" + path.u8string());
}

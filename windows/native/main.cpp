#include "image_io.h"
#include "qfacefusion_api.h"
#include "video_processor.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <cstdio>
#include <filesystem>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
constexpr std::array<const char *, 7> RequiredModels = {
    "yoloface_8n.onnx", "2dfan4.onnx", "arcface_w600k_r50.onnx",
    "fairface.onnx", "inswapper_128_fp16.onnx", "gfpgan_1.4.onnx",
    "styleganex_age.onnx"
};

void progress(double value, const std::string &message) {
    std::fprintf(stdout, "FM_PROGRESS\t%d\t%s\n",
                 static_cast<int>(std::clamp(value, 0.0, 1.0) * 100), message.c_str());
    std::fflush(stdout);
}

bool sameFile(const std::filesystem::path &first, const std::filesystem::path &second) {
    const auto a = std::filesystem::absolute(first).lexically_normal();
    const auto b = std::filesystem::absolute(second).lexically_normal();
#ifdef _WIN32
    if (_wcsicmp(a.c_str(), b.c_str()) == 0) return true;
#else
    if (a == b) return true;
#endif
    if (!std::filesystem::exists(a) || !std::filesystem::exists(b)) return false;
    return std::filesystem::equivalent(a, b);
}

int run(const std::vector<std::filesystem::path> &args) {
    if (args.size() != 6 || (args[1] != "image" && args[1] != "video")) {
        std::fprintf(stderr, "Usage: FaceMagicBackend image|video models source target output\n");
        return 2;
    }
    try {
        const auto outputPath = std::filesystem::absolute(args[5]);
        if (sameFile(outputPath, args[3]) || sameFile(outputPath, args[4])) {
            throw std::runtime_error("不能覆盖输入文件。");
        }
        progress(0, "正在读取源照片…");
        const cv::Mat source = readImage(args[3]);
        for (const char *name : RequiredModels) {
            const auto path = args[2] / name;
            if (!std::filesystem::is_regular_file(path)) {
                throw std::runtime_error("缺少模型文件：" + path.u8string());
            }
        }
        FaceFusion engine(args[2].u8string());
        if (args[1] == "video") {
            if (engine.setSource(source) != 0) throw std::runtime_error("源照片中未检测到人脸。");
            engine.releaseSourceEncoder();
            engine.setReleaseModelsAfterSwap(false);
            std::atomic_bool cancelled{false};
            processVideo(args[4].u8string(), outputPath.u8string(),
                [&engine](const cv::Mat &frame, cv::Mat &output) {
                    return engine.runSwap(frame, output) == 0;
                }, cancelled, progress);
        } else {
            const cv::Mat target = readImage(args[4]);
            cv::Mat output;
            const int result = engine.runSwap(source, target, output, 0, 0, 0, 0,
                [](uint64_t value) { progress(std::min(value, uint64_t(99)) / 100.0,
                                              "正在融合图片…"); });
            if (result != 0 || output.empty()) {
                throw std::runtime_error("未能完成人脸融合，请检查两张照片中是否有人脸。");
            }
            saveImage(output, outputPath);
        }
        progress(1, "处理完成。");
        return 0;
    } catch (const std::exception &error) {
        std::fprintf(stderr, "%s\n", error.what());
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
    args.reserve(argc);
    for (int i = 0; i < argc; ++i) args.emplace_back(argv[i]);
    return run(args);
}

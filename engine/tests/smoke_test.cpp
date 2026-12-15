#include "qfacefusion_api.h"
#include "model_path.h"

#include <iostream>

static cv::Mat referencePasteBack(const cv::Mat &frame, const cv::Mat &crop,
                                  const cv::Mat &mask, const cv::Mat &affine) {
    cv::Mat inverse;
    cv::invertAffineTransform(affine, inverse);
    cv::Mat warpedMask, warpedCrop;
    cv::warpAffine(mask, warpedMask, inverse, frame.size());
    warpedMask.setTo(0, warpedMask < 0);
    warpedMask.setTo(1, warpedMask > 1);
    cv::warpAffine(crop, warpedCrop, inverse, frame.size(), cv::INTER_LINEAR, cv::BORDER_REPLICATE);
    std::vector<cv::Mat> cropChannels, frameChannels, resultChannels(3);
    cv::split(warpedCrop, cropChannels);
    cv::split(frame, frameChannels);
    for (int c = 0; c < 3; ++c) {
        cropChannels[c].convertTo(cropChannels[c], CV_32FC1);
        frameChannels[c].convertTo(frameChannels[c], CV_32FC1);
        resultChannels[c] = warpedMask.mul(cropChannels[c]) + frameChannels[c].mul(1 - warpedMask);
    }
    cv::Mat result;
    cv::merge(resultChannels, result);
    result.convertTo(result, CV_8UC3);
    return result;
}

int main() {
#ifdef _WIN32
    const auto modelPath = FaceFusionUtils::modelPathFromUtf8(
        "C:/\xe6\xa8\xa1\xe5\x9e\x8b/model.onnx");
    if (modelPath.native() != L"C:/\u6a21\u578b/model.onnx") {
        std::cerr << "UTF-8 model path conversion failed\n";
        return 1;
    }
#endif
    FaceFusion engine(".");
    cv::Mat result;
    cv::Mat empty;
    cv::Mat wrongChannels(16, 16, CV_8UC1, cv::Scalar(0));
    if (engine.setSource(empty) == 0 ||
        engine.setSource(wrongChannels) == 0 ||
        engine.runSwap(wrongChannels, result) == 0) {
        std::cerr << "Invalid input was accepted\n";
        return 1;
    }

    cv::RNG rng(12345);
    cv::Mat frame(79, 91, CV_8UC3), mask(29, 37, CV_32FC1);
    rng.fill(frame, cv::RNG::UNIFORM, 0, 256);
    rng.fill(mask, cv::RNG::UNIFORM, -0.2, 1.2);
    cv::Mat affine = (cv::Mat_<double>(2, 3) << 0.8, -0.2, 5, 0.2, 0.8, -3);
    for (int type : {CV_8UC3, CV_32FC3}) {
        cv::Mat crop(mask.size(), type);
        rng.fill(crop, cv::RNG::UNIFORM, 0, 256);
        cv::Mat expected = referencePasteBack(frame, crop, mask, affine);
        cv::Mat actual = FaceFusionUtils::paste_back(frame, crop, mask, affine);
        if (actual.size() != frame.size() || actual.type() != CV_8UC3 ||
            cv::norm(expected, actual, cv::NORM_INF) != 0) {
            std::cerr << "Strip-based blending changed the output\n";
            return 1;
        }
    }
    return 0;
}

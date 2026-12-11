#include "qfacefusion_api.h"

#include <iostream>

int main() {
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
    return 0;
}

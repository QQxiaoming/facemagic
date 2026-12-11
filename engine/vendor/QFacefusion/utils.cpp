#include "utils.h"

using namespace std;
using namespace cv;

namespace FaceFusionUtils {

float GetIoU(const Bbox box1, const Bbox box2)
{
    float x1 = max(box1.xmin, box2.xmin);
    float y1 = max(box1.ymin, box2.ymin);
    float x2 = min(box1.xmax, box2.xmax);
    float y2 = min(box1.ymax, box2.ymax);
    float w = max(0.f, x2 - x1);
    float h = max(0.f, y2 - y1);
    float over_area = w * h;
    if (over_area == 0)
        return 0.0;
    float union_area = (box1.xmax - box1.xmin) * (box1.ymax - box1.ymin) + (box2.xmax - box2.xmin) * (box2.ymax - box2.ymin) - over_area;
    return over_area / union_area;
}

vector<int> nms(vector<Bbox> boxes, vector<float> confidences, const float nms_thresh)
{
    sort(confidences.begin(), confidences.end(), [&confidences](size_t index_1, size_t index_2)
         { return confidences[index_1] > confidences[index_2]; });
    const int num_box = confidences.size();
    vector<bool> isSuppressed(num_box, false);
    for (int i = 0; i < num_box; ++i)
    {
        if (isSuppressed[i])
        {
            continue;
        }
        for (int j = i + 1; j < num_box; ++j)
        {
            if (isSuppressed[j])
            {
                continue;
            }

            float ovr = GetIoU(boxes[i], boxes[j]);
            if (ovr > nms_thresh)
            {
                isSuppressed[j] = true;
            }
        }
    }

    vector<int> keep_inds;
    for (size_t i = 0; i < isSuppressed.size(); i++)
    {
        if (!isSuppressed[i])
        {
            keep_inds.emplace_back(i);
        }
    }
    return keep_inds;
}

Mat warp_face_by_face_landmark_5(const Mat temp_vision_frame, Mat &crop_img, const vector<Point2f> face_landmark_5, const vector<Point2f> normed_template, const Size crop_size)
{
    vector<uchar> inliers(face_landmark_5.size(), 0);
    Mat affine_matrix = cv::estimateAffinePartial2D(face_landmark_5, normed_template, cv::noArray(), cv::RANSAC, 100.0);
    warpAffine(temp_vision_frame, crop_img, affine_matrix, crop_size, cv::INTER_AREA, cv::BORDER_REPLICATE);
    return affine_matrix;
}

vector<Point2f> scale_face_landmark_5(const vector<Point2f> face_landmark_5, const float scale)
{
    vector<Point2f> face_landmark_5_scale(face_landmark_5.size());
    for (size_t i = 0; i < face_landmark_5.size(); i++)
    {
        face_landmark_5_scale[i] = face_landmark_5[i] - face_landmark_5[2];
        face_landmark_5_scale[i] *= scale;
        face_landmark_5_scale[i] += face_landmark_5[2];
    }
    return face_landmark_5_scale;
}

Mat create_static_box_mask(const int *crop_size, const float face_mask_blur, const int *face_mask_padding)
{
    const float blur_amount = int(crop_size[0] * 0.5 * face_mask_blur);
    const int blur_area = max(int(blur_amount / 2), 1);
    Mat box_mask = Mat::ones(crop_size[0], crop_size[1], CV_32FC1);

    int sub = max(blur_area, int(crop_size[1] * face_mask_padding[0] / 100));
    // Mat roi = box_mask(cv::Rect(0,0,sub,crop_size[1]));
    box_mask(cv::Rect(0, 0, crop_size[1], sub)).setTo(0);

    sub = crop_size[0] - max(blur_area, int(crop_size[1] * face_mask_padding[2] / 100));
    box_mask(cv::Rect(0, sub, crop_size[1], crop_size[0] - sub)).setTo(0);

    sub = max(blur_area, int(crop_size[0] * face_mask_padding[3] / 100));
    box_mask(cv::Rect(0, 0, sub, crop_size[0])).setTo(0);

    sub = crop_size[1] - max(blur_area, int(crop_size[0] * face_mask_padding[1] / 100));
    box_mask(cv::Rect(sub, 0, crop_size[1] - sub, crop_size[0])).setTo(0);

    if (blur_amount > 0)
    {
        GaussianBlur(box_mask, box_mask, Size(0, 0), blur_amount * 0.25);
    }
    return box_mask;
}

Mat paste_back(Mat temp_vision_frame, Mat crop_vision_frame, Mat crop_mask, Mat affine_matrix)
{
    Mat inverse_matrix;
    cv::invertAffineTransform(affine_matrix, inverse_matrix);
    Mat inverse_mask;
    Size temp_size(temp_vision_frame.cols, temp_vision_frame.rows);
    warpAffine(crop_mask, inverse_mask, inverse_matrix, temp_size);
    inverse_mask.setTo(0, inverse_mask < 0);
    inverse_mask.setTo(1, inverse_mask > 1);
    Mat inverse_vision_frame;
    warpAffine(crop_vision_frame, inverse_vision_frame, inverse_matrix, temp_size, cv::INTER_LINEAR, cv::BORDER_REPLICATE);

    Mat paste_vision_frame(temp_size, CV_8UC3);
    // Limit temporary floating-point channels to a strip instead of the full photo.
    for (int top = 0; top < temp_size.height; top += 32)
    {
        int bottom = min(top + 32, temp_size.height);
        Mat mask = inverse_mask.rowRange(top, bottom);
        vector<Mat> inverse_channels, temp_channels, channel_mats(3);
        split(inverse_vision_frame.rowRange(top, bottom), inverse_channels);
        split(temp_vision_frame.rowRange(top, bottom), temp_channels);
        for (int c = 0; c < 3; c++)
        {
            inverse_channels[c].convertTo(inverse_channels[c], CV_32FC1);
            temp_channels[c].convertTo(temp_channels[c], CV_32FC1);
            channel_mats[c] = mask.mul(inverse_channels[c]) + temp_channels[c].mul(1 - mask);
        }
        Mat merged;
        merge(channel_mats, merged);
        Mat output_strip = paste_vision_frame.rowRange(top, bottom);
        merged.convertTo(output_strip, CV_8UC3);
    }
    return paste_vision_frame;
}

Mat blend_frame(Mat temp_vision_frame, Mat paste_vision_frame, const int FACE_ENHANCER_BLEND)
{
    const float face_enhancer_blend = 1 - ((float)FACE_ENHANCER_BLEND / 100.f);
    Mat dstimg;
    cv::addWeighted(temp_vision_frame, face_enhancer_blend, paste_vision_frame, 1 - face_enhancer_blend, 0, dstimg);
    return dstimg;
}

float dot_product(const std::vector<float>& vec1, const std::vector<float>& vec2) {
    if (vec1.size() != vec2.size()) {
        throw std::invalid_argument("Vectors must be of the same length");
    }

    vector<float> normed_vec1(vec1.size());
    float norm1 = std::sqrt(std::inner_product(vec1.begin(), vec1.end(), vec1.begin(), 0.0f));
    std::transform(vec1.begin(), vec1.end(), normed_vec1.begin(), [norm1](float val) { return val / norm1; });

    vector<float> normed_vec2(vec1.size());
    float norm2 = std::sqrt(std::inner_product(vec2.begin(), vec2.end(), vec2.begin(), 0.0f));
    std::transform(vec2.begin(), vec2.end(), normed_vec2.begin(), [norm2](float val) { return val / norm2; });

    return std::inner_product(normed_vec1.begin(), normed_vec1.end(), normed_vec2.begin(), 0.0f);
}

}

#include "video_processor.h"
#include <opencv2/imgproc.hpp>

extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/display.h>
#include <libavutil/error.h>
#include <libavutil/imgutils.h>
#include <libavutil/opt.h>
#include <libavutil/pixdesc.h>
#include <libswscale/swscale.h>
}

#include <algorithm>
#include <cmath>
#include <cstring>
#include <stdexcept>
#include <unordered_map>

namespace {
void check(int result, const char *operation) {
    if (result >= 0) return;
    char error[AV_ERROR_MAX_STRING_SIZE];
    av_strerror(result, error, sizeof(error));
    throw std::runtime_error(std::string(operation) + ": " + error);
}

void checkCancelled(const std::atomic_bool &cancelled) {
    if (cancelled.load()) throw std::runtime_error("处理已取消。");
}

struct MediaResources {
    AVFormatContext *input = nullptr;
    AVFormatContext *output = nullptr;
    AVCodecContext *decoder = nullptr;
    AVCodecContext *encoder = nullptr;
    AVFrame *decoded = nullptr;
    AVFrame *encoded = nullptr;
    AVPacket *packet = nullptr;
    AVPacket *encodedPacket = nullptr;
    SwsContext *toBgr = nullptr;
    SwsContext *fromBgr = nullptr;

    ~MediaResources() {
        sws_freeContext(toBgr);
        sws_freeContext(fromBgr);
        av_packet_free(&packet);
        av_packet_free(&encodedPacket);
        av_frame_free(&decoded);
        av_frame_free(&encoded);
        avcodec_free_context(&decoder);
        avcodec_free_context(&encoder);
        avformat_close_input(&input);
        if (output) {
            if (output->pb) avio_closep(&output->pb);
            avformat_free_context(output);
        }
    }
};

int rotation(const AVStream *stream) {
    const AVPacketSideData *sideData = av_packet_side_data_get(
        stream->codecpar->coded_side_data, stream->codecpar->nb_coded_side_data,
        AV_PKT_DATA_DISPLAYMATRIX);
    if (!sideData) return 0;
    if (sideData->size < 9 * sizeof(int32_t)) throw std::runtime_error("视频旋转信息无效。");
    const auto *matrix = reinterpret_cast<const int32_t *>(sideData->data);
    const double determinant = static_cast<double>(matrix[0]) * matrix[4] -
                               static_cast<double>(matrix[1]) * matrix[3];
    if (determinant <= 0) throw std::runtime_error("暂不支持带镜像变换的视频。");
    const double angle = av_display_rotation_get(matrix);
    if (!std::isfinite(angle)) throw std::runtime_error("视频旋转信息无效。");
    const int quarterTurns = static_cast<int>(std::lround(angle / 90.0));
    if (std::abs(angle - quarterTurns * 90.0) > 0.01) {
        throw std::runtime_error("暂不支持非直角旋转的视频。");
    }
    return (quarterTurns % 4 + 4) % 4;
}

cv::Mat rotateImage(const cv::Mat &image, int turns) {
    cv::Mat result;
    switch (turns) {
    case 1: cv::rotate(image, result, cv::ROTATE_90_COUNTERCLOCKWISE); break;
    case 2: cv::rotate(image, result, cv::ROTATE_180); break;
    case 3: cv::rotate(image, result, cv::ROTATE_90_CLOCKWISE); break;
    default: return image;
    }
    return result;
}

AVColorSpace colorSpace(AVColorSpace value) {
    switch (value) {
    case AVCOL_SPC_BT709:
    case AVCOL_SPC_FCC:
    case AVCOL_SPC_BT470BG:
    case AVCOL_SPC_SMPTE170M:
    case AVCOL_SPC_SMPTE240M:
    case AVCOL_SPC_BT2020_NCL:
        return value;
    case AVCOL_SPC_UNSPECIFIED:
    case AVCOL_SPC_RGB:
        return AVCOL_SPC_SMPTE170M;
    default:
        throw std::runtime_error("暂不支持此视频色彩矩阵。");
    }
}

int swsColorSpace(AVColorSpace value) {
    switch (colorSpace(value)) {
    case AVCOL_SPC_BT709: return SWS_CS_ITU709;
    case AVCOL_SPC_FCC: return SWS_CS_FCC;
    case AVCOL_SPC_SMPTE240M: return SWS_CS_SMPTE240M;
    case AVCOL_SPC_BT2020_NCL: return SWS_CS_BT2020;
    default: return SWS_CS_ITU601;
    }
}

bool fullRange(const AVFrame *frame, const AVCodecContext *decoder, AVColorRange streamRange) {
    const auto format = static_cast<AVPixelFormat>(frame->format);
    const AVPixFmtDescriptor *descriptor = av_pix_fmt_desc_get(format);
    if ((descriptor && (descriptor->flags & AV_PIX_FMT_FLAG_RGB)) ||
        format == AV_PIX_FMT_YUVJ420P || format == AV_PIX_FMT_YUVJ422P ||
        format == AV_PIX_FMT_YUVJ444P || format == AV_PIX_FMT_YUVJ440P ||
        format == AV_PIX_FMT_YUVJ411P) return true;
    AVColorRange range = frame->color_range;
    if (range == AVCOL_RANGE_UNSPECIFIED) range = decoder->color_range;
    if (range == AVCOL_RANGE_UNSPECIFIED) range = streamRange;
    return range == AVCOL_RANGE_JPEG;
}

SwsContext *makeScaler(int width, int height, AVPixelFormat source, AVPixelFormat destination,
                       int sourceRange, int destinationRange, AVColorSpace space) {
    SwsContext *scaler = sws_alloc_context();
    if (!scaler) throw std::runtime_error("无法创建视频颜色转换器。");
    try {
        check(av_opt_set_int(scaler, "srcw", width, 0), "设置转换宽度");
        check(av_opt_set_int(scaler, "srch", height, 0), "设置转换高度");
        check(av_opt_set_int(scaler, "dstw", width, 0), "设置转换宽度");
        check(av_opt_set_int(scaler, "dsth", height, 0), "设置转换高度");
        check(av_opt_set_int(scaler, "src_format", source, 0), "设置输入像素格式");
        check(av_opt_set_int(scaler, "dst_format", destination, 0), "设置输出像素格式");
        check(av_opt_set_int(scaler, "src_range", sourceRange, 0), "设置输入色彩范围");
        check(av_opt_set_int(scaler, "dst_range", destinationRange, 0), "设置输出色彩范围");
        check(av_opt_set_int(scaler, "sws_flags", SWS_BICUBIC, 0), "设置视频转换选项");
        check(sws_init_context(scaler, nullptr, nullptr), "初始化视频颜色转换器");
        const int *coefficients = sws_getCoefficients(swsColorSpace(space));
        check(sws_setColorspaceDetails(scaler, coefficients, sourceRange, coefficients, destinationRange,
                                       0, 1 << 16, 1 << 16), "设置视频色彩空间");
    } catch (...) {
        sws_freeContext(scaler);
        throw;
    }
    return scaler;
}
}

void processVideo(const std::string &inputPath, const std::string &outputPath,
                  const std::function<bool(const cv::Mat &, cv::Mat &)> &swapFrame,
                  const std::atomic_bool &cancelled,
                  const std::function<void(double, const std::string &)> &progress,
                  const char *encoderName) {
    MediaResources media;
    check(avformat_open_input(&media.input, inputPath.c_str(), nullptr, nullptr), "打开视频");
    check(avformat_find_stream_info(media.input, nullptr), "读取视频信息");
    const int videoIndex = av_find_best_stream(media.input, AVMEDIA_TYPE_VIDEO, -1, -1, nullptr, 0);
    check(videoIndex, "查找视频轨道");
    int audioIndex = -1;
    for (unsigned int index = 0; index < media.input->nb_streams; ++index) {
        if (media.input->streams[index]->codecpar->codec_type == AVMEDIA_TYPE_AUDIO) {
            audioIndex = static_cast<int>(index);
            break;
        }
    }
    AVStream *inputVideo = media.input->streams[videoIndex];
    const int turns = rotation(inputVideo);

    const AVCodec *decoder = avcodec_find_decoder(inputVideo->codecpar->codec_id);
    if (!decoder) throw std::runtime_error("没有可用的视频解码器。");
    media.decoder = avcodec_alloc_context3(decoder);
    if (!media.decoder) throw std::runtime_error("无法创建视频解码器。");
    check(avcodec_parameters_to_context(media.decoder, inputVideo->codecpar), "读取解码参数");
    check(avcodec_open2(media.decoder, decoder, nullptr), "打开视频解码器");
    if (media.decoder->width <= 0 || media.decoder->height <= 0 ||
        media.decoder->width % 2 || media.decoder->height % 2) {
        throw std::runtime_error("视频尺寸无效或不是偶数，无法编码为 MP4。");
    }
    if (inputVideo->codecpar->color_trc == AVCOL_TRC_SMPTE2084 ||
        inputVideo->codecpar->color_trc == AVCOL_TRC_ARIB_STD_B67) {
        throw std::runtime_error("暂不支持 HDR 视频，请先转换为 SDR。");
    }

    check(avformat_alloc_output_context2(&media.output, nullptr, "mp4", outputPath.c_str()),
          "创建 MP4 输出");
    if (!media.output) throw std::runtime_error("无法创建 MP4 输出。");
    const AVCodec *encoder = avcodec_find_encoder_by_name(encoderName ? encoderName : "libx264");
    if (!encoder && !encoderName) encoder = avcodec_find_encoder(AV_CODEC_ID_MPEG4);
    if (!encoder) throw std::runtime_error("没有可用的 H.264 或 MPEG-4 编码器。");
    media.encoder = avcodec_alloc_context3(encoder);
    if (!media.encoder) throw std::runtime_error("无法创建视频编码器。");
    media.encoder->width = media.decoder->width;
    media.encoder->height = media.decoder->height;
    media.encoder->pix_fmt = AV_PIX_FMT_YUV420P;
    media.encoder->time_base = inputVideo->time_base;
    media.encoder->framerate = av_guess_frame_rate(media.input, inputVideo, nullptr);
    if (media.encoder->time_base.num <= 0 || media.encoder->time_base.den <= 0 ||
        media.encoder->framerate.num <= 0 || media.encoder->framerate.den <= 0) {
        throw std::runtime_error("无法读取视频的时间基准或帧率。");
    }
    if (encoder->id == AV_CODEC_ID_MPEG4) {
        av_reduce(&media.encoder->time_base.num, &media.encoder->time_base.den,
                  inputVideo->time_base.num, inputVideo->time_base.den, 65535);
    }
    media.encoder->bit_rate = std::max<int64_t>(media.decoder->bit_rate, 4000000);
    media.encoder->sample_aspect_ratio = media.decoder->sample_aspect_ratio;
    media.encoder->color_primaries = media.decoder->color_primaries == AVCOL_PRI_UNSPECIFIED
                                         ? inputVideo->codecpar->color_primaries : media.decoder->color_primaries;
    media.encoder->color_trc = media.decoder->color_trc == AVCOL_TRC_UNSPECIFIED
                                   ? inputVideo->codecpar->color_trc : media.decoder->color_trc;
    const AVColorSpace streamSpace = media.decoder->colorspace == AVCOL_SPC_UNSPECIFIED
                                         ? inputVideo->codecpar->color_space : media.decoder->colorspace;
    media.encoder->colorspace = colorSpace(streamSpace);
    const AVColorRange streamRange = media.decoder->color_range == AVCOL_RANGE_UNSPECIFIED
                                         ? inputVideo->codecpar->color_range : media.decoder->color_range;
    media.encoder->color_range = streamRange == AVCOL_RANGE_JPEG
                                     ? AVCOL_RANGE_JPEG : AVCOL_RANGE_MPEG;
    if (media.output->oformat->flags & AVFMT_GLOBALHEADER) media.encoder->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
    AVDictionary *options = nullptr;
    if (encoder->id == AV_CODEC_ID_H264) av_dict_set(&options, "preset", "medium", 0);
    const int openResult = avcodec_open2(media.encoder, encoder, &options);
    av_dict_free(&options);
    check(openResult, "打开视频编码器");

    AVStream *outputVideo = avformat_new_stream(media.output, nullptr);
    if (!outputVideo) throw std::runtime_error("无法创建输出视频轨道。");
    check(avcodec_parameters_from_context(outputVideo->codecpar, media.encoder), "设置输出视频参数");
    outputVideo->time_base = media.encoder->time_base;
    outputVideo->sample_aspect_ratio = inputVideo->sample_aspect_ratio;
    const AVPacketSideData *matrix = av_packet_side_data_get(
        inputVideo->codecpar->coded_side_data, inputVideo->codecpar->nb_coded_side_data,
        AV_PKT_DATA_DISPLAYMATRIX);
    if (matrix) {
        AVPacketSideData *destination = av_packet_side_data_new(
            &outputVideo->codecpar->coded_side_data, &outputVideo->codecpar->nb_coded_side_data,
            AV_PKT_DATA_DISPLAYMATRIX, matrix->size, 0);
        if (!destination) throw std::runtime_error("无法保存视频旋转信息。");
        std::memcpy(destination->data, matrix->data, matrix->size);
    }
    AVStream *outputAudio = nullptr;
    if (audioIndex >= 0) {
        AVStream *inputAudio = media.input->streams[audioIndex];
        if (avformat_query_codec(media.output->oformat, inputAudio->codecpar->codec_id,
                                 FF_COMPLIANCE_NORMAL) <= 0) {
            throw std::runtime_error("原音轨编码格式不受 MP4 支持，请先转换音轨。");
        }
        outputAudio = avformat_new_stream(media.output, nullptr);
        if (!outputAudio) throw std::runtime_error("无法创建输出音轨。");
        check(avcodec_parameters_copy(outputAudio->codecpar, inputAudio->codecpar), "复制音轨参数");
        outputAudio->codecpar->codec_tag = 0;
        outputAudio->time_base = inputAudio->time_base;
    }
    check(avio_open(&media.output->pb, outputPath.c_str(), AVIO_FLAG_WRITE), "打开输出文件");
    // MPEG-4 does not carry color metadata in its bitstream; preserve even partial metadata in MP4.
    check(av_dict_set(&options, "movflags", "+write_colr", 0), "设置 MP4 色彩信息");
    const int headerResult = avformat_write_header(media.output, &options);
    av_dict_free(&options);
    check(headerResult, "写入 MP4 文件头");

    media.decoded = av_frame_alloc();
    media.encoded = av_frame_alloc();
    media.packet = av_packet_alloc();
    media.encodedPacket = av_packet_alloc();
    if (!media.decoded || !media.encoded || !media.packet || !media.encodedPacket) {
        throw std::runtime_error("无法分配视频缓冲区。");
    }
    media.encoded->format = media.encoder->pix_fmt;
    media.encoded->width = media.encoder->width;
    media.encoded->height = media.encoder->height;
    media.encoded->colorspace = media.encoder->colorspace;
    media.encoded->color_range = media.encoder->color_range;
    media.encoded->color_primaries = media.encoder->color_primaries;
    media.encoded->color_trc = media.encoder->color_trc;
    check(av_frame_get_buffer(media.encoded, 32), "分配输出帧");
    media.fromBgr = makeScaler(media.encoder->width, media.encoder->height, AV_PIX_FMT_BGR24,
                               media.encoder->pix_fmt, 1, media.encoder->color_range == AVCOL_RANGE_JPEG,
                               media.encoder->colorspace);

    int64_t processed = 0;
    int64_t swapped = 0;
    int64_t previousPts = AV_NOPTS_VALUE;
    int64_t previousEncoderPts = AV_NOPTS_VALUE;
    AVPixelFormat previousFormat = AV_PIX_FMT_NONE;
    AVColorSpace previousSpace = AVCOL_SPC_UNSPECIFIED;
    int previousRange = -1;
    std::unordered_map<int64_t, int64_t> frameDurations;
    auto writeEncoded = [&] {
        for (;;) {
            const int result = avcodec_receive_packet(media.encoder, media.encodedPacket);
            if (result == AVERROR(EAGAIN) || result == AVERROR_EOF) return;
            check(result, "编码视频帧");
            const auto duration = frameDurations.find(media.encodedPacket->pts);
            if (duration != frameDurations.end()) {
                if (media.encodedPacket->duration <= 0) media.encodedPacket->duration = duration->second;
                frameDurations.erase(duration);
            }
            av_packet_rescale_ts(media.encodedPacket, media.encoder->time_base, outputVideo->time_base);
            media.encodedPacket->stream_index = outputVideo->index;
            check(av_interleaved_write_frame(media.output, media.encodedPacket), "写入视频帧");
            av_packet_unref(media.encodedPacket);
        }
    };
    auto processFrame = [&] {
        checkCancelled(cancelled);
        const AVColorTransferCharacteristic transfer =
            media.decoded->color_trc == AVCOL_TRC_UNSPECIFIED
                ? media.decoder->color_trc : media.decoded->color_trc;
        if (transfer == AVCOL_TRC_SMPTE2084 || transfer == AVCOL_TRC_ARIB_STD_B67) {
            throw std::runtime_error("暂不支持 HDR 视频，请先转换为 SDR。");
        }
        if (media.decoded->width != media.encoder->width || media.decoded->height != media.encoder->height) {
            throw std::runtime_error("暂不支持中途改变分辨率的视频。");
        }
        if (media.decoded->best_effort_timestamp == AV_NOPTS_VALUE) {
            throw std::runtime_error("视频帧缺少时间戳，无法保持音画同步。");
        }
        const int64_t pts = media.decoded->best_effort_timestamp;
        if (previousPts != AV_NOPTS_VALUE && pts <= previousPts) {
            throw std::runtime_error("视频帧时间戳不是严格递增，无法保持音画同步。");
        }
        previousPts = pts;
        const int64_t encoderPts = av_rescale_q(pts, inputVideo->time_base, media.encoder->time_base);
        if (previousEncoderPts != AV_NOPTS_VALUE && encoderPts <= previousEncoderPts) {
            throw std::runtime_error("视频帧时间戳超出编码器的时间精度。");
        }
        previousEncoderPts = encoderPts;
        AVColorSpace inputSpace = media.decoded->colorspace;
        if (inputSpace == AVCOL_SPC_UNSPECIFIED) inputSpace = media.decoder->colorspace;
        if (inputSpace == AVCOL_SPC_UNSPECIFIED) inputSpace = inputVideo->codecpar->color_space;
        const auto format = static_cast<AVPixelFormat>(media.decoded->format);
        const int range = fullRange(media.decoded, media.decoder, inputVideo->codecpar->color_range);
        if (!media.toBgr || format != previousFormat || inputSpace != previousSpace || range != previousRange) {
            sws_freeContext(media.toBgr);
            media.toBgr = nullptr;
            media.toBgr = makeScaler(media.decoded->width, media.decoded->height, format, AV_PIX_FMT_BGR24,
                                     range, 1, inputSpace);
            previousFormat = format;
            previousSpace = inputSpace;
            previousRange = range;
        }
        cv::Mat bgr(media.encoder->height, media.encoder->width, CV_8UC3);
        uint8_t *planes[4] = {bgr.data};
        int strides[4] = {static_cast<int>(bgr.step)};
        if (sws_scale(media.toBgr, media.decoded->data, media.decoded->linesize, 0,
                      media.decoded->height, planes, strides) != media.encoder->height) {
            throw std::runtime_error("无法转换视频帧。");
        }
        cv::Mat upright = rotateImage(bgr, turns);
        cv::Mat output;
        if (swapFrame(upright, output) && !output.empty()) {
            ++swapped;
            bgr = rotateImage(output, (4 - turns) % 4);
        }
        checkCancelled(cancelled);
        check(av_frame_make_writable(media.encoded), "准备输出帧");
        const uint8_t *bgrPlanes[4] = {bgr.data};
        const int bgrStrides[4] = {static_cast<int>(bgr.step)};
        if (sws_scale(media.fromBgr, bgrPlanes, bgrStrides, 0, bgr.rows,
                      media.encoded->data, media.encoded->linesize) != media.encoder->height) {
            throw std::runtime_error("无法转换输出视频帧。");
        }
        media.encoded->pts = encoderPts;
        const int64_t fallbackDuration = av_rescale_q(1, av_inv_q(media.encoder->framerate),
                                                     media.encoder->time_base);
        media.encoded->duration = media.decoded->duration > 0
                                      ? std::max<int64_t>(1, av_rescale_q(media.decoded->duration,
                                          inputVideo->time_base, media.encoder->time_base))
                                      : std::max<int64_t>(1, fallbackDuration);
        frameDurations.emplace(encoderPts, media.encoded->duration);
        check(avcodec_send_frame(media.encoder, media.encoded), "提交视频帧");
        writeEncoded();
        ++processed;
        const double seconds = (pts - (inputVideo->start_time == AV_NOPTS_VALUE ? 0 : inputVideo->start_time)) *
                               av_q2d(inputVideo->time_base);
        const double duration = media.input->duration > 0
                                    ? static_cast<double>(media.input->duration) / AV_TIME_BASE : 0;
        progress(duration > 0 ? std::clamp(seconds / duration, 0.0, 0.99) : 0,
                 "正在融合视频，已处理 " + std::to_string(processed) + " 帧");
    };
    auto drainDecoder = [&] {
        for (;;) {
            const int result = avcodec_receive_frame(media.decoder, media.decoded);
            if (result == AVERROR(EAGAIN) || result == AVERROR_EOF) return;
            check(result, "解码视频帧");
            processFrame();
            av_frame_unref(media.decoded);
        }
    };

    try {
        int readResult;
        while ((readResult = av_read_frame(media.input, media.packet)) >= 0) {
            checkCancelled(cancelled);
            if (media.packet->stream_index == videoIndex) {
                check(avcodec_send_packet(media.decoder, media.packet), "提交视频数据");
                drainDecoder();
            } else if (outputAudio && media.packet->stream_index == audioIndex) {
                av_packet_rescale_ts(media.packet, media.input->streams[audioIndex]->time_base,
                                     outputAudio->time_base);
                media.packet->stream_index = outputAudio->index;
                check(av_interleaved_write_frame(media.output, media.packet), "写入音轨");
            }
            av_packet_unref(media.packet);
        }
        if (readResult != AVERROR_EOF) check(readResult, "读取视频数据");
        check(avcodec_send_packet(media.decoder, nullptr), "结束视频解码");
        drainDecoder();
        if (!processed) throw std::runtime_error("视频中没有可处理的画面。");
        if (!swapped) throw std::runtime_error("视频中未检测到可融合的人脸。");
        checkCancelled(cancelled);
        progress(0.99, "正在完成视频封装…");
        check(avcodec_send_frame(media.encoder, nullptr), "结束视频编码");
        writeEncoded();
        check(av_write_trailer(media.output), "完成视频封装");
        check(avio_closep(&media.output->pb), "关闭输出文件");
    } catch (const std::exception &error) {
        throw std::runtime_error("已处理 " + std::to_string(processed) + " 帧：" + error.what());
    }
}

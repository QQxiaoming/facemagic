#include "wic_image.h"

#include <climits>
#include <stdexcept>
#include <vector>

#include <windows.h>
#include <wincodec.h>
#include <wrl/client.h>
#include <propvarutil.h>
#include <sstream>

using Microsoft::WRL::ComPtr;

namespace {
void check(HRESULT result, const char *operation) {
    if (SUCCEEDED(result)) return;
    std::ostringstream message;
    message << operation << " (HRESULT 0x" << std::hex << static_cast<unsigned long>(result) << ")";
    throw std::runtime_error(message.str());
}

struct ComApartment {
    ComApartment() { check(CoInitializeEx(nullptr, COINIT_MULTITHREADED), "无法初始化 Windows 图像组件"); }
    ~ComApartment() { CoUninitialize(); }
};

WICBitmapTransformOptions orientation(IWICBitmapFrameDecode *frame) {
    ComPtr<IWICMetadataQueryReader> reader;
    const HRESULT result = frame->GetMetadataQueryReader(&reader);
    if (result == WINCODEC_ERR_UNSUPPORTEDOPERATION || result == WINCODEC_ERR_PROPERTYNOTFOUND) {
        return WICBitmapTransformRotate0;
    }
    check(result, "无法读取图片方向信息");
    PROPVARIANT value;
    PropVariantInit(&value);
    HRESULT query = reader->GetMetadataByName(L"/app1/ifd/{ushort=274}", &value);
    if (query == WINCODEC_ERR_PROPERTYNOTFOUND) {
        query = reader->GetMetadataByName(L"/ifd/{ushort=274}", &value);
    }
    if (query == WINCODEC_ERR_PROPERTYNOTFOUND || query == WINCODEC_ERR_UNSUPPORTEDOPERATION) {
        PropVariantClear(&value);
        return WICBitmapTransformRotate0;
    }
    if (FAILED(query)) {
        PropVariantClear(&value);
        check(query, "无法读取图片方向信息");
    }
    const unsigned int code = value.vt == VT_UI2 ? value.uiVal :
                              value.vt == VT_UI4 ? value.ulVal : 0;
    PropVariantClear(&value);
    switch (code) {
    case 1: return WICBitmapTransformRotate0;
    case 2: return WICBitmapTransformFlipHorizontal;
    case 3: return WICBitmapTransformRotate180;
    case 4: return WICBitmapTransformFlipVertical;
    case 5: return static_cast<WICBitmapTransformOptions>(WICBitmapTransformRotate90 | WICBitmapTransformFlipHorizontal);
    case 6: return WICBitmapTransformRotate90;
    case 7: return static_cast<WICBitmapTransformOptions>(WICBitmapTransformRotate270 | WICBitmapTransformFlipHorizontal);
    case 8: return WICBitmapTransformRotate270;
    default: throw std::runtime_error("图片方向信息无效。");
    }
}
}

void readWicImage(const std::filesystem::path &path,
                  const std::function<unsigned char *(int, int)> &allocate) {
    ComApartment apartment;
    ComPtr<IWICImagingFactory> factory;
    check(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                           IID_PPV_ARGS(&factory)), "无法创建 Windows 图像解码器");
    ComPtr<IWICBitmapDecoder> decoder;
    check(factory->CreateDecoderFromFilename(path.c_str(), nullptr, GENERIC_READ,
                                             WICDecodeMetadataCacheOnDemand, &decoder),
          "无法读取图片");
    ComPtr<IWICBitmapFrameDecode> frame;
    check(decoder->GetFrame(0, &frame), "无法解码图片");

    UINT count = 0;
    const HRESULT contextsResult = frame->GetColorContexts(0, nullptr, &count);
    if (contextsResult != WINCODEC_ERR_UNSUPPORTEDOPERATION &&
        contextsResult != WINCODEC_ERR_PROPERTYNOTFOUND) {
        check(contextsResult, "无法读取图片色彩配置");
    }
    ComPtr<IWICBitmapSource> source;
    if (SUCCEEDED(contextsResult) && count > 0) {
        std::vector<ComPtr<IWICColorContext>> inputContexts(count);
        std::vector<IWICColorContext *> contexts(count);
        for (UINT i = 0; i < count; ++i) {
            check(factory->CreateColorContext(&inputContexts[i]), "无法创建图片色彩配置");
            contexts[i] = inputContexts[i].Get();
        }
        UINT actual = 0;
        check(frame->GetColorContexts(count, contexts.data(), &actual), "无法读取图片色彩配置");
        if (actual == 0) throw std::runtime_error("图片色彩配置不可用。");
        ComPtr<IWICColorContext> outputContext;
        check(factory->CreateColorContext(&outputContext), "无法创建 sRGB 色彩配置");
        check(outputContext->InitializeFromExifColorSpace(1), "无法初始化 sRGB 色彩配置");
        ComPtr<IWICColorTransform> transform;
        check(factory->CreateColorTransformer(&transform), "无法创建图片色彩转换器");
        check(transform->Initialize(frame.Get(), inputContexts[0].Get(), outputContext.Get(),
                                    GUID_WICPixelFormat24bppBGR), "无法将图片转换为 sRGB");
        check(transform.As(&source), "无法读取转换后的图片");
    } else {
        ComPtr<IWICFormatConverter> converter;
        check(factory->CreateFormatConverter(&converter), "无法创建图片格式转换器");
        check(converter->Initialize(frame.Get(), GUID_WICPixelFormat24bppBGR,
                                    WICBitmapDitherTypeNone, nullptr, 0,
                                    WICBitmapPaletteTypeCustom), "无法转换图片格式");
        check(converter.As(&source), "无法读取转换后的图片");
    }

    const int transform = orientation(frame.Get());
    const auto applyTransform = [&](WICBitmapTransformOptions operation) {
        ComPtr<IWICBitmapFlipRotator> rotated;
        check(factory->CreateBitmapFlipRotator(&rotated), "无法创建图片方向转换器");
        check(rotated->Initialize(source.Get(), operation), "无法调整图片方向");
        check(rotated.As(&source), "无法读取调整后的图片");
    };
    if ((transform & 3) != 0) {
        applyTransform(static_cast<WICBitmapTransformOptions>(transform & 3));
    }
    if (transform & WICBitmapTransformFlipHorizontal) applyTransform(WICBitmapTransformFlipHorizontal);
    if (transform & WICBitmapTransformFlipVertical) applyTransform(WICBitmapTransformFlipVertical);
    UINT width = 0, height = 0;
    check(source->GetSize(&width, &height), "无法读取图片尺寸");
    const uint64_t stride = static_cast<uint64_t>(width) * 3;
    const uint64_t bytes = stride * height;
    if (!width || !height || width > INT_MAX || height > INT_MAX ||
        stride > UINT_MAX || bytes > UINT_MAX) {
        throw std::runtime_error("图片尺寸过大或无效。");
    }
    unsigned char *pixels = allocate(static_cast<int>(width), static_cast<int>(height));
    if (!pixels) throw std::runtime_error("无法分配图片内存。");
    check(source->CopyPixels(nullptr, static_cast<UINT>(stride), static_cast<UINT>(bytes),
                             pixels), "无法读取图片像素");
}

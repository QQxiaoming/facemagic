# FaceMagic

FaceMagic 是开发中的 iPhone 和 iPad 本地人脸融合应用。当前版本支持选择源人脸照片和目标照片或视频，融合后可预览、分享或保存图片和视频到相册。摄像头功能尚未实现；模型推理效果和真机性能尚待验证。

在底部“输入”页面轻点“源人脸”，可从模板或照片图库选择；再选择目标照片或视频，模型就绪后开始融合。视频会在设备本地逐帧处理并保留音轨。完成后自动切换到“结果”页面，可预览、分享或保存结果；也可使用底部标签切换页面。

图片融合时显示基于处理阶段的估算进度，并非准确的耗时百分比。

选择输入照片时，应用会请求相册访问权限；即使拒绝，也可以通过系统照片选择器选择照片。轻点“保存到相册”时，应用会请求添加照片的权限；如果之前拒绝，可在系统设置中的 FaceMagic 权限中允许添加照片后重试。

图片和模型在设备本地处理，不会由应用上传。请仅处理获得授权的照片并遵守适用法律和模型许可。

为降低大图处理时的内存峰值，融合阶段按条带合成，并在 iOS 单人脸图片融合时尽早释放不再使用的模型。视频逐帧处理并复用模型，输出保留原视频分辨率和音轨；处理期间应用会暂时阻止自动锁屏，请保持应用在前台。实际内存占用、处理速度和模型效果仍取决于媒体尺寸、模型和设备，尚需真机验证。

## 模板人脸

首次打开应用后，可在“文件”App 的“我的 iPhone”（或“我的 iPad”）→“FaceMagic”→“Templates”中直接放入照片，例如 JPEG、PNG 或 HEIC。选择源人脸时轻点“从模板选择”，即可浏览并选择；也可选择“从照片图库选择”。模板目录默认没有照片，仅显示直接放在该目录中的图片。请仅使用有权处理的照片。删除应用也会删除该目录中的照片，请自行保留原件。

## 模型

模型不包含在仓库和应用中。首次打开应用后，在“文件”App 中找到“我的 iPhone”（或“我的 iPad”）→“FaceMagic”→“Models”，将以下模型文件直接放入 `Models` 文件夹，而不是其子文件夹：

- `yoloface_8n.onnx`
- `2dfan4.onnx`
- `arcface_w600k_r50.onnx`
- `inswapper_128_fp16.onnx`
- `gfpgan_1.4.onnx`

返回应用时会自动检查模型，也可轻点“重新检查模型”。模型只需复制一次，重新启动后无需再次选择。此前放在其他文件夹中的模型需自行复制到上述目录；请自行确认模型来源和使用许可。模型缺失或无法加载时应用会显示错误。删除应用也会删除该目录中的文件。

## 引擎验证

需要 CMake、OpenCV 和 ONNX Runtime C++ 库：

```sh
cmake -S engine -B engine/build -DONNXRUNTIME_ROOT=/path/to/onnxruntime
cmake --build engine/build
ctest --test-dir engine/build --output-on-failure
```

引擎错误输入测试不需要模型，也不验证模型推理。移植的代码及其许可证位于 `engine/vendor/QFacefusion`；来源为 FaceswapStudio 的 QFacefusion（提交 `a16bf1a6228d3b68f3548a2ef8c7177bdd98175b`，包含复制时本地 `onnxbase.cpp` 的未提交修改）。

## GitHub Actions

`iOS engine` 工作流构建 iOS 真机 arm64 应用和静态引擎，在模拟器上运行无模型的错误处理测试，并上传 `facemagic-ios-engine` 和 `FaceMagic` 工件。CI 分别缓存 OpenCV 和 ONNX Runtime 下载包，并在每次使用时校验 SHA-256。IPA 未签名，不能直接安装；需要使用有效的 Apple 开发者签名和描述文件重新签名。CI 不包含模型、实际融合效果测试或真机测试。

### 在浏览器中预览

在 GitHub Actions 的 iOS 工作流上传 `FaceMagic-simulator` 工件后，即可下载并解压外层下载包，将其中的 `FaceMagic-simulator.zip` 上传至 [Appetize.io](https://appetize.io/) 在浏览器中运行模拟器。工件在测试前上传，不代表测试已通过；请查看工作流最终结果。该构建不包含模型，因此不能直接测试融合功能。上传应用或照片到第三方服务前，请确认其隐私和使用条款。

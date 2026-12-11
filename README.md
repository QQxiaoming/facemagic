# FaceMagic

FaceMagic 正在开发中，目标是在 iPhone 和 iPad 上本地进行图片、视频和摄像头人脸融合。

当前只有从 FaceswapStudio 的 QFacefusion 移植的 C++ 推理引擎基础代码。**iOS 应用、模型目录选择、视频和摄像头处理及 IPA 尚未实现**，不能用于安装或实际换脸。iOS 平台编译和真机性能尚未验证。

模型不包含在仓库中。未来的应用计划由用户从“文件”中选择模型目录；使用和分发模型前需确认各模型的许可。

## 本地验证引擎

需要 CMake、OpenCV 和 ONNX Runtime C++ 库。以下命令使用本机已安装的依赖：

```sh
cmake -S engine -B engine/build -DONNXRUNTIME_ROOT=/path/to/onnxruntime
cmake --build engine/build
ctest --test-dir engine/build --output-on-failure
```

此测试仅检查错误输入，不验证模型推理或 iOS 构建。移植的代码及其许可证位于 `engine/vendor/QFacefusion`；来源为参考项目中的 QFacefusion（提交 `a16bf1a6228d3b68f3548a2ef8c7177bdd98175b`，包含复制时本地 `onnxbase.cpp` 的未提交修改）。

## GitHub Actions

`iOS engine` 工作流会在推送、拉取请求和手动触发时，尝试编译 iOS 真机 arm64 引擎，并上传 `facemagic-ios-engine` 静态库。它下载并校验 OpenCV 4.10.0 和 ONNX Runtime 1.19.2，不需要模型或 Apple 签名。

此工作流只编译引擎，不会运行 iOS 测试、链接应用或生成 IPA。工作流尚未在 GitHub 上运行验证；完成 iOS 应用后还需添加应用构建、打包和真机验证。

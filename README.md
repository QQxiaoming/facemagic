# FaceMagic

FaceMagic 是开发中的本地人脸融合应用，支持使用源人脸照片处理目标图片或视频。模型和媒体在本地处理；摄像头功能尚未实现，模型推理效果和实际设备性能仍需验证。

## 平台概览

| 平台 | 界面和推理 | 功能与说明 |
| --- | --- | --- |
| [Windows 桌面](#windows-桌面版) | WinUI 3、CPU | Windows 10 2004 及以上 x64；图片和视频融合、预览与保存 |
| [iPhone 和 iPad](#iphone-和-ipad) | UIKit；CPU 或 Core ML | 图片和视频融合、模板、预览、分享与保存到相册 |
| [macOS](#macos) | Mac Catalyst，共用 Apple 应用代码 | CI 构建 arm64 版本；签名、模型和运行说明见下文 |
| [Linux 桌面](#linux-桌面版) | Qt 6 / Kirigami 6、CPU | 图片和视频融合、模板、预览与保存 |
| Android | — | 尚未实现 |

各平台的视频格式、取消行为和输出限制不同，请参阅对应章节。请仅处理获得授权的照片和视频，并遵守适用法律及模型、编解码器和依赖项的许可。

## 待办事项

以下按当前实现和已知限制整理，供后续逐步适配；验证项不代表对应功能尚未实现。

### 跨平台

- [ ] 增加摄像头采集与融合功能。
- [ ] Windows 和 Linux 支持更多视频输入：HDR、镜像或非直角旋转、奇数尺寸和处理中途改变分辨率的视频。
- [ ] Windows 和 Linux 完善音频兼容性：处理不能直接封装到 MP4 的音轨，并支持保留多条音轨；目前只复制第一条音轨。

### Windows

- [ ] 增加源人脸模板目录与浏览选择。
- [ ] 增加硬件加速推理及设备选择；目前仅支持 CPU。
- [ ] 增加视频融合过程中的结果帧预览；目前完成后才能预览结果。
- [ ] 提供可分发的安装包，并处理依赖和许可证。
- [ ] 在 Windows 上验证真实模型图片和视频融合，以及 WIC 的 EXIF 方向和色彩配置处理。

### iPhone 和 iPad

- [ ] 优化长视频的临时存储占用和低内存设备上的处理耗时。

### macOS

- [ ] 改善模型目录的查找和配置体验；当前使用应用文稿目录，实际路径取决于运行环境。
- [ ] 在 Mac 上验证真实模型图片、视频融合及权限行为。

### Linux

- [ ] 增加硬件加速推理及设备选择；目前仅支持 CPU。
- [ ] 完善便于安装和分发的构建产物；目前 CI 压缩包依赖系统运行库。

### Android

- [ ] 实现 Android 应用、模型管理和图片融合。
- [ ] 实现视频融合、预览及结果保存。
- [ ] 配置 Android 构建和测试，并在真机验证。

## 开始使用

1. 根据下方平台说明构建或获取对应应用。
2. 准备[模型文件](#模型)，放入对应平台的模型目录并检查模型状态。
3. 选择源人脸照片，以及目标照片或视频，开始融合。
4. 预览结果并保存或分享；桌面版请在退出前保存需要保留的结果。

## 模型

模型不包含在仓库和应用中，应用不会自动下载模型。请自行确认来源和使用许可，将以下五个文件直接放入模型目录，不要放入子文件夹：

- `yoloface_8n.onnx`
- `2dfan4.onnx`
- `arcface_w600k_r50.onnx`
- `inswapper_128_fp16.onnx`
- `gfpgan_1.4.onnx`

| 平台 | 模型目录 |
| --- | --- |
| Windows | 默认 `%LOCALAPPDATA%\FaceMagic\Models`；也可在应用中选择其他目录 |
| iPhone / iPad | “文件”App →“我的 iPhone”或“我的 iPad”→“FaceMagic”→“Models” |
| macOS | Apple 应用文稿目录下的 `Models`；实际路径取决于应用运行环境 |
| Linux | 应用中显示的模型目录；也可在应用中选择其他目录 |

模型缺失或无法加载时应用会显示错误。放入文件后可在应用中重新检查模型；iPhone 和 iPad 返回应用时也会自动检查。删除 iPhone 或 iPad 应用会删除其目录中的模型和模板，请保留原件。

## 项目结构

- [`ios/`](ios/)：iPhone、iPad 和 Mac Catalyst 应用及测试
- [`windows/`](windows/)：WinUI 应用和原生媒体处理后端
- [`linux/`](linux/)：Qt / Kirigami 应用和媒体处理
- [`engine/`](engine/)：共享 C++ 推理引擎
- [`.github/workflows/`](.github/workflows/)：各平台构建与测试工作流

## Windows 桌面版

[`windows/FaceMagic`](windows/FaceMagic/) 是独立的 WinUI 3 原生应用，支持 Windows 10 2004 及以上版本的 x64 系统。界面可选择源照片、目标照片或视频，预览和保存结果；Windows 版当前使用 CPU 推理，不支持模板浏览或加速设备选择。模型目录见[模型](#模型)。

### 媒体处理与限制

图片由 Windows Imaging Component 解码，按 EXIF 方向显示并将嵌入的色彩配置转换为 sRGB，输出为 PNG；可用输入格式取决于系统安装的编解码器。视频逐帧融合并复制第一条音轨到 MP4；没有检测到人脸的帧保留原画面。如果没有可用的 H.264 编码器，处理器使用 MPEG-4 编码，预览兼容性取决于系统。HDR、镜像变换、非直角旋转和某些音轨编码暂不支持，应用会报告错误。视频进度基于时间戳估算；停止会终止处理进程并删除不完整结果。异常退出后如有残留，可删除 `%TEMP%\FaceMagic` 中不再使用的临时目录。请确保具有足够磁盘空间。

### 开发构建

需要 Visual Studio 2022 C++ 工具、Windows SDK、CMake、Ninja、.NET 8 SDK、OpenCV、FFmpeg 和 ONNX Runtime C++ 库。WinUI 负责界面；原生处理进程使用 Windows Imaging Component 和 FFmpeg。CI 使用 vcpkg 2024.09.23 和 ONNX Runtime 1.21.0；建议本地使用相同版本。准备 ONNX Runtime 目录，使 `include` 包含头文件、`lib` 包含 `onnxruntime.lib` 和 DLL。以下命令在仓库根目录的 x64 开发者 PowerShell 中执行，将路径替换为本机安装位置：

```powershell
$vcpkg = "C:\path\to\vcpkg"
$onnx = "C:\path\to\onnxruntime"
& "$vcpkg\vcpkg.exe" install opencv4:x64-windows 'ffmpeg[avcodec,avformat,swscale]:x64-windows'
cmake -S windows/native -B build-windows-native -G Ninja `
  -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=ON `
  "-DCMAKE_TOOLCHAIN_FILE=$vcpkg\scripts\buildsystems\vcpkg.cmake" `
  "-DONNXRUNTIME_ROOT=$onnx"
cmake --build build-windows-native
$env:PATH = "$onnx\lib;$vcpkg\installed\x64-windows\bin;$env:PATH"
ctest --test-dir build-windows-native --output-on-failure
dotnet publish windows/FaceMagic/FaceMagic.csproj -c Release -r win-x64 `
  -p:Platform=x64 -o build-windows-app
Copy-Item build-windows-native/FaceMagicBackend.exe build-windows-app/
Copy-Item "$onnx\lib\*.dll" build-windows-app/
Copy-Item "$vcpkg\installed\x64-windows\bin\*.dll" build-windows-app/
```

运行 `build-windows-app\FaceMagic.exe`。视频测试还需将包含 `ffmpeg` 和 `ffprobe` 的目录加入 `PATH`。上述步骤用于开发验证，不是经过签名的安装包；分发时需另行处理 FFmpeg、OpenCV、ONNX Runtime 及其依赖的许可证和运行时要求。Windows 工作流构建 WinUI 与原生后端并运行无模型测试，不验证真实模型效果，也不生成分发包。

## iPhone 和 iPad

### 使用

在底部“输入”页面轻点“源人脸”，可从模板或照片图库选择；再选择目标照片或视频。选中视频后，目标媒体卡片会立即静音循环预览；模型就绪后即可开始融合。视频会在设备本地逐帧处理并保留音轨。完成后自动切换到“结果”页面，可预览、分享或保存结果；也可使用底部标签切换页面。图像预览保留原始比例，空白区域以同图的暗色模糊背景填充。iOS 26 及以上使用系统 Liquid Glass 标签栏，并在向下滚动时收起、向上滚动时展开。

Mac Catalyst 版也可从文件系统选择源人脸照片、目标照片或视频；原有的模板和照片图库选择仍可使用。选择视频时会复制到临时目录，处理不会修改原文件，需要足够的空闲空间。

iPad 宽屏输入页采用窄控制台侧栏，纵向铺满工作区；右侧上方选择源人脸和目标媒体，下方仅显示融合结果：照片处理完成后显示结果图，视频处理中显示最新成功融合的画面，无可融合人脸的画面不会更新预览。处理失败或取消时清空预览。结果页面在宽屏上并排显示预览和操作。旋转设备或调整分屏宽度时会自动切换布局；iPhone、较窄窗口和无障碍大字号使用纵向布局。

![FaceMagic iPad 宽屏输入页布局示意](docs/ipad-layout.svg)

### 模型与模板

模型按[模型](#模型)中的路径放置，返回应用时会自动检查，也可轻点“重新检查模型”。模型只需复制一次，重新启动后无需再次选择；此前放在其他文件夹中的模型需自行复制到指定目录。

首次打开应用后，可在“文件”App 的“我的 iPhone”（或“我的 iPad”）→“FaceMagic”→“Templates”中直接放入照片，例如 JPEG、PNG 或 HEIC。选择源人脸时轻点“从模板选择”，即可浏览并选择；也可选择“从照片图库选择”。模板目录默认没有照片，仅显示直接放在该目录中的图片。

Mac Catalyst 版的模板照片放在应用文稿目录下的 `Templates` 文件夹；模板列表会显示实际路径，可在访达中使用“前往文件夹”打开。

### 处理进度与预览

图片融合时显示基于处理阶段的估算进度，并非准确的耗时百分比。视频进度同时显示已完成融合处理的帧数和总帧数；总帧数在视频画面解码完成前显示为未知，编码期间保留融合完成的帧数。未检测到人脸的画面也计入已处理帧数。

目标视频的循环预览仅在应用处于前台、输入页面可见且未进行融合处理时播放；开始处理或离开输入页面会释放预览播放器。提前停止也适用于等待音轨写入和最终封装阶段；应用会先取消媒体任务，等待相关线程和完成回调退出后再清理临时文件。

### 推理与权限

输入页面的“推理设备”可选择 `CPU`（默认，ONNX Runtime CPU）、`ALL`（Core ML 自动选择 CPU、GPU 或神经网络引擎）或 `CPU + GPU`（Core ML 使用 CPU 和 GPU，不使用神经网络引擎）。iOS 15 及以上的 Core ML session 使用 MLProgram 格式。设置会保存，图片和视频均使用所选模式；处理开始后不可更改。Core ML 不保证全部算子使用加速设备，不支持的部分会回退到 CPU，因此速度、内存和画质可能因模型和设备而异；首次加载也可能较慢。如果加速模式无法加载或效果不理想，可切回 CPU。

选择输入照片时，应用会请求相册访问权限；即使拒绝，也可以通过系统照片选择器选择照片。轻点“保存到相册”时，应用会请求添加照片的权限；如果之前拒绝，可在系统设置中的 FaceMagic 权限中允许添加照片后重试。

### 媒体处理与故障排查

为降低大图处理时的内存峰值，融合阶段按条带合成，并在 iOS 单人脸图片融合时尽早释放不再使用的模型。视频提取源人脸特征后释放识别模型，再分三步处理：先快速解码画面并以高质量 JPEG 暂存到应用临时目录（约占进度 10%），再在不打开任何系统音视频读写会话的情况下逐帧融合（约 80%），最后快速编码并合入原音轨（约 10%）。融合期间输入页面会显示最新完成融合的画面；可随时停止，应用会在当前帧处理完成后终止并放弃不完整结果。这样耗时的推理不会使系统解码器或编码器长时间处于打开状态；读取或编码阶段遇到系统媒体中断（`AVFoundationErrorDomain -11847`）时会自动重试。临时画面会带来轻微的二次压缩，并需要额外存储空间（例如 1080p、30fps 视频每秒约需 30 MB），开始前会粗略检查剩余空间，处理结束后自动删除。输出保留原视频分辨率和音轨；处理期间应用会暂时阻止自动锁屏，请保持应用在前台。实际内存占用、处理速度和模型效果仍取决于媒体尺寸、模型和设备，尚需真机验证。

视频按设备物理内存选择模型生命周期：不超过 4 GiB 时，每个推理阶段完成后释放对应模型，下一帧重新加载，以降低同时驻留的模型内存，但可能显著增加耗时，尤其是 Core ML 模式；内存更大的设备保留模型以优先处理速度。两种方式使用相同模型、计算模式和逐帧处理流程，不降低分辨率或跳帧；系统可用内存和 Core ML 缓存仍会影响峰值，不能保证所有视频均能完成。视频不启用不需要的模型级进度监控，图片的推理进度线程也会在推理完成时立即唤醒退出。

应用每次启动时会在允许开始处理前清理上次运行遗留的临时帧目录，以回收强退或系统终止后的存储空间；不会在视频任务运行期间执行这项清理。

如果视频处理失败，错误信息会显示失败阶段、帧数、错误域、错误码和底层原因；融合或编码抛出异常时也会保留已完成帧数和总帧数。`-11847` 表示系统中断了媒体读写（例如切到后台或系统媒体服务重置），不能仅凭这个错误判断是否内存不足。若重试后仍失败，可先用较短的 720p 视频在前台重试；若应用直接退出，需结合设备“设置 → 隐私与安全性 → 分析与改进 → 分析数据”中对应时间的 FaceMagic 崩溃日志或 JetsamEvent 判断，不能仅凭处理百分比认定内存不足。

### 构建

使用 Xcode、CMake、iOS 版 OpenCV framework 和包含 Core ML 的 ONNX Runtime 1.21.0 构建；依赖准备和构建命令见 [iOS 工作流](.github/workflows/ios.yml)。工作流生成的 IPA 未签名，部署到设备需要有效签名和描述文件。

## macOS

macOS 版通过 Mac Catalyst 构建，共用 [`ios/`](ios/) 中的 Apple 应用代码。模型放在应用文稿目录下的 `Models` 中；所需文件见[模型](#模型)。目前 [macOS 工作流](.github/workflows/macos.yml)使用 Xcode 构建 arm64 应用，最低 macOS 部署目标为 13.0。构建所需的 Catalyst OpenCV framework、ONNX Runtime 和具体命令见该工作流。

模型未就绪时界面显示实际路径，可复制路径并在访达中使用“前往文件夹”打开，将模型直接放入后重新检查。未沙盒化的本地构建通常使用 `~/Documents/Models`；沙盒化构建的路径可能不同，以界面显示为准。

CI 生成的 `FaceMagic-macOS` DMG 未签名；分发或运行需自行处理签名和 Gatekeeper 要求。

## Linux 桌面版

### 使用与限制

Linux 版使用 Qt 6、Kirigami 6 和 FFmpeg，支持选择源照片、目标照片或视频、预览并保存结果；处理期间可停止，停止会等待当前帧推理完成。视频输出为 MP4，保留首条音轨和视频帧时间戳；不含人脸的帧保留原画面。使用当前 FFmpeg 安装中的 H.264 软件编码器 `libx264`，不可用时使用 MPEG-4 编码器。只支持 CPU 推理。

桌面工作台在宽窗口左侧显示融合控制台、右侧显示素材和结果，窄窗口改为纵向布局。模型目录和重新检查操作位于融合控制台。

模型和模板目录显示在应用中；首次启动时创建，也可以在应用中选择模型目录。所需模型与上文相同，应用不会下载模型。模板图片可放入显示的模板目录，再通过“从模板选择”打开。图片格式取决于安装的 Qt 图片插件。结果保存在临时目录，**退出前必须手动保存**。

当前不支持 HDR、镜像或非直角旋转的视频、奇数尺寸视频，以及不能直接封装进 MP4 的音轨；遇到这些情况会报错，可先转换媒体。视频处理会解码并重新编码画面，画质和性能因素材、模型和硬件而异。需要自行确认模型、FFmpeg、编码器及其他依赖的许可和分发条件，尤其是启用 GPL 组件时。

### 开发构建

构建依赖 CMake、Qt 6.7 或更高版本（Core、Gui、QML、Quick、Quick Controls、Multimedia 和 Test）、Kirigami 6.14 或更高版本、OpenCV、ONNX Runtime C++ 库、FFmpeg 6.1 或更高版本的开发库及 `pkg-config`。运行测试还需要 `ffmpeg` 和 `ffprobe` 命令。Qt 和 Kirigami 应针对同一 Qt 版本构建；非系统安装还需要将 Kirigami 的 QML 模块目录加入 `QML_IMPORT_PATH`。

```sh
cmake -S linux -B build-linux \
  -DCMAKE_PREFIX_PATH="/path/to/qt;/path/to/kirigami" \
  -DONNXRUNTIME_ROOT=/path/to/onnxruntime
cmake --build build-linux
ctest --test-dir build-linux --output-on-failure
QML_IMPORT_PATH=/path/to/kirigami/qml ./build-linux/facemagic
```

使用系统安装的 Kirigami 时通常不需要设置 `QML_IMPORT_PATH`。可通过 `cmake --install build-linux --prefix /your/install/prefix` 安装程序、桌面入口和图标；运行时仍需能找到 Qt、Kirigami、ONNX Runtime 和其他动态库。可选测试通过 `FACEMAGIC_TEST_MODEL_DIR` 指向模型目录来验证空白图片的无脸错误；同时将 `FACEMAGIC_TEST_FACE_IMAGE` 指向有权使用的单人正脸图片，可测试实际的图片及短视频处理。

## 共享引擎验证

需要 CMake、OpenCV 和 ONNX Runtime C++ 库；iOS 构建需要包含 Core ML 的 ONNX Runtime 1.21.0：

```sh
cmake -S engine -B engine/build -DONNXRUNTIME_ROOT=/path/to/onnxruntime
cmake --build engine/build
ctest --test-dir engine/build --output-on-failure
```

引擎错误输入测试不需要模型，也不验证模型推理。移植的代码及其许可证位于 [`engine/vendor/QFacefusion`](engine/vendor/QFacefusion/)；来源为 FaceswapStudio 的 QFacefusion（提交 `a16bf1a6228d3b68f3548a2ef8c7177bdd98175b`，包含复制时本地 `onnxbase.cpp` 的未提交修改）。

## GitHub Actions

`iOS` 工作流使用 Xcode 26.2 / iOS 26 SDK 构建 iOS 真机 arm64 应用和静态引擎，并上传 `FaceMagic` IPA 工件。`macOS` 工作流使用 Mac Catalyst 构建 macOS 版 `FaceMagic.app`，并上传 `FaceMagic-macOS` 工件。`iOS Tests` 工作流在同一个 job 的 iOS 26.2 模拟器中依次运行引擎 smoke test、人脸处理测试和视频节奏测试。Apple 构建产物未签名，不能绕过平台的签名或 Gatekeeper 限制直接分发；需要有效签名和描述文件。

`Linux` 工作流在 Ubuntu 24.04 x86-64 上构建 Qt 6 / Kirigami 桌面版，运行 CTest 和无显示器启动检查，并上传 `FaceMagic-linux-x86_64` 压缩包。压缩包包含程序、桌面入口、图标和 ONNX Runtime，**不是自包含安装包**：目标系统仍需兼容的 Qt 6、Kirigami 6、OpenCV 和 FFmpeg 等运行库，并须能找到压缩包中的 ONNX Runtime 库。CI 缓存或校验 ONNX Runtime 下载包，不包含模型、真实融合效果测试或真机测试。

`Windows` 工作流在 Windows Server 2022 上构建 WinUI 应用和原生后端，运行无模型的原生测试；不验证真实模型效果，也不生成分发包。

## 在浏览器中预览

模拟器预览构建仍需手动由本地 Xcode 或后续专用工作流产出并上传至 [Appetize.io](https://appetize.io/)；该构建不包含模型，因此不能直接测试融合功能。上传应用或照片到第三方服务前，请确认其隐私和使用条款。

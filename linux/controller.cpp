#include "controller.h"
#include "image_processing.h"
#include "video_processor.h"
#include "qfacefusion_api.h"

#include <QDir>
#include <QColorSpace>
#include <QFile>
#include <QFileInfo>
#include <QImageReader>
#include <QMetaObject>
#include <QSaveFile>
#include <QSettings>
#include <QStandardPaths>
#include <opencv2/imgproc.hpp>

#include <algorithm>
#include <memory>
#include <stdexcept>

namespace {
const QStringList modelNames = {
    QStringLiteral("yoloface_8n.onnx"), QStringLiteral("2dfan4.onnx"),
    QStringLiteral("arcface_w600k_r50.onnx"), QStringLiteral("inswapper_128_fp16.onnx"),
    QStringLiteral("gfpgan_1.4.onnx")
};
}

namespace ImageProcessing {
cv::Mat readImage(const QString &path) {
    QImageReader reader(path);
    reader.setAutoTransform(true);
    QImage image = reader.read();
    if (image.isNull()) {
        throw std::runtime_error(QStringLiteral("无法读取图片 %1：%2")
                                     .arg(path, reader.errorString()).toStdString());
    }
    if (image.colorSpace().isValid()) {
        image.convertToColorSpace(QColorSpace::SRgb);
        if (image.isNull()) {
            throw std::runtime_error(QStringLiteral("无法转换图片色彩空间：%1").arg(path).toStdString());
        }
    }
    image = image.convertToFormat(QImage::Format_RGB888);
    cv::Mat rgb(image.height(), image.width(), CV_8UC3, image.bits(), image.bytesPerLine());
    cv::Mat bgr;
    cv::cvtColor(rgb, bgr, cv::COLOR_RGB2BGR);
    return bgr;
}

QImage makeImage(const cv::Mat &bgr) {
    cv::Mat rgb;
    cv::cvtColor(bgr, rgb, cv::COLOR_BGR2RGB);
    QImage image = QImage(rgb.data, rgb.cols, rgb.rows, rgb.step, QImage::Format_RGB888).copy();
    image.setColorSpace(QColorSpace::SRgb);
    return image;
}
}

namespace {
struct ProcessingResult {
    QImage image;
    QString error;
};
}

ResultProvider::ResultProvider() : QQuickImageProvider(QQuickImageProvider::Image) {}

QImage ResultProvider::requestImage(const QString &, QSize *size, const QSize &) {
    QMutexLocker lock(&mutex_);
    if (size) *size = image_.size();
    if (!image_.isNull()) return image_;
    QImage placeholder(1, 1, QImage::Format_ARGB32_Premultiplied);
    placeholder.fill(Qt::transparent);
    return placeholder;
}

void ResultProvider::setImage(const QImage &image) {
    QMutexLocker lock(&mutex_);
    image_ = image;
}

Controller::Controller(ResultProvider *provider, QObject *parent)
    : QObject(parent), provider_(provider) {
    QSettings settings;
    const QString defaultDirectory =
        QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) + QStringLiteral("/Models");
    templateDirectory_ =
        QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) + QStringLiteral("/Templates");
    modelDirectory_ = settings.value(QStringLiteral("modelDirectory"), defaultDirectory).toString();
    if (!QDir().mkpath(modelDirectory_)) {
        status_ = QStringLiteral("无法创建模型目录：%1").arg(modelDirectory_);
    } else if (!QDir().mkpath(templateDirectory_)) {
        status_ = QStringLiteral("无法创建模板目录：%1").arg(templateDirectory_);
    } else if (!temporary_.isValid()) {
        status_ = QStringLiteral("无法创建临时目录：%1").arg(temporary_.errorString());
    }
}

Controller::~Controller() {
    cancelled_ = true;
    if (worker_) {
        worker_->wait();
        delete worker_;
    }
}

QString Controller::validateModels() const {
    for (const QString &name : modelNames) {
        const QFileInfo file(QDir(modelDirectory_).filePath(name));
        if (!file.isFile() || !file.isReadable()) return QStringLiteral("无法读取模型：%1").arg(name);
    }
    return {};
}

QString Controller::modelStatus() const {
    const QString error = validateModels();
    return error.isEmpty() ? QStringLiteral("模型文件已就绪（尚未验证推理）") : error;
}

void Controller::setModelDirectory(const QString &directory) {
    if (busy_ || directory.isEmpty()) return;
    modelDirectory_ = directory;
    QSettings().setValue(QStringLiteral("modelDirectory"), directory);
    emit modelsChanged();
}

void Controller::selectModelDirectory(const QUrl &url) {
    if (url.isLocalFile()) setModelDirectory(url.toLocalFile());
}

void Controller::refreshModels() { emit modelsChanged(); }

void Controller::clearResult() {
    resultImage_ = {};
    resultUrl_ = QUrl();
    hasResult_ = false;
    resultVideo_ = false;
    provider_->setImage({});
    ++resultRevision_;
    emit resultChanged();
}

void Controller::selectSource(const QUrl &url) {
    if (busy_ || !url.isLocalFile()) return;
    source_ = url;
    clearResult();
    emit inputsChanged();
}

void Controller::selectTarget(const QUrl &url, bool video) {
    if (busy_ || !url.isLocalFile()) return;
    target_ = url;
    targetVideo_ = video;
    clearResult();
    emit inputsChanged();
}

void Controller::setStatus(const QString &status) {
    status_ = status;
    emit statusChanged();
}

void Controller::start() {
    if (busy_) return;
    if (!source_.isLocalFile() || !target_.isLocalFile()) {
        setStatus(QStringLiteral("请选择源人脸照片和目标媒体。"));
        return;
    }
    const QString modelError = validateModels();
    if (!modelError.isEmpty()) {
        setStatus(modelError);
        return;
    }
    if (!temporary_.isValid()) {
        setStatus(QStringLiteral("临时目录不可用：%1").arg(temporary_.errorString()));
        return;
    }

    clearResult();
    cancelled_ = false;
    busy_ = true;
    progress_ = 0;
    emit busyChanged();
    emit progressChanged();
    setStatus(QStringLiteral("正在准备处理…"));

    const QString sourcePath = source_.toLocalFile();
    const QString targetPath = target_.toLocalFile();
    const QString models = modelDirectory_;
    const bool video = targetVideo_;
    const QString outputPath = temporary_.filePath(QStringLiteral("result.mp4"));
    auto result = std::make_shared<ProcessingResult>();
    worker_ = QThread::create([this, sourcePath, targetPath, models, video, outputPath, result] {
        try {
            const cv::Mat source = ImageProcessing::readImage(sourcePath);
            FaceFusion engine(QFile::encodeName(models).toStdString());
            if (video) {
                if (engine.setSource(source) != 0) {
                    throw std::runtime_error("源照片中未检测到人脸。");
                }
                engine.releaseSourceEncoder();
                engine.setReleaseModelsAfterSwap(false);
                processVideo(targetPath, outputPath,
                    [&engine](const cv::Mat &frame, cv::Mat &output) {
                        return engine.runSwap(frame, output) == 0;
                    }, cancelled_,
                    [this](double value, const QString &message) {
                        QMetaObject::invokeMethod(this, [this, value, message] {
                            progress_ = std::clamp(value, 0.0, 1.0);
                            emit progressChanged();
                            setStatus(message);
                        }, Qt::QueuedConnection);
                    },
                    [this](const QImage &frame) {
                        QMetaObject::invokeMethod(this, [this, frame] {
                            provider_->setImage(frame);
                            ++resultRevision_;
                            emit resultChanged();
                        }, Qt::QueuedConnection);
                    });
            } else {
                const cv::Mat target = ImageProcessing::readImage(targetPath);
                cv::Mat output;
                const int code = engine.runSwap(source, target, output, 0, 0, 0, 0,
                    [this](uint64_t value) {
                        QMetaObject::invokeMethod(this, [this, value] {
                            progress_ = std::min(value, uint64_t(99)) / 100.0;
                            emit progressChanged();
                        }, Qt::QueuedConnection);
                    });
                if (code != 0 || output.empty()) {
                    throw std::runtime_error("未能完成人脸融合，请检查两张照片中是否有人脸。");
                }
                result->image = ImageProcessing::makeImage(output);
            }
        } catch (const std::exception &exception) {
            result->error = QString::fromUtf8(exception.what());
        }
    });
    QThread *thread = worker_;
    connect(thread, &QThread::finished, this, [this, thread, video, outputPath, result] {
        worker_ = nullptr;
        thread->deleteLater();
        if (cancelled_) {
            const bool cleanupFailed = video && QFileInfo::exists(outputPath) && !QFile::remove(outputPath);
            clearResult();
            setStatus(cleanupFailed
                          ? QStringLiteral("处理已取消，但无法删除临时视频：%1").arg(outputPath)
                          : QStringLiteral("处理已取消。"));
        } else if (!result->error.isEmpty()) {
            const bool cleanupFailed = video && QFileInfo::exists(outputPath) && !QFile::remove(outputPath);
            clearResult();
            setStatus(QStringLiteral("处理失败：%1%2").arg(
                result->error, cleanupFailed ? QStringLiteral("；无法删除临时视频：%1").arg(outputPath) : QString()));
        } else {
            resultImage_ = result->image;
            resultVideo_ = video;
            resultUrl_ = video ? QUrl::fromLocalFile(outputPath) : QUrl();
            if (!video) provider_->setImage(result->image);
            hasResult_ = true;
            progress_ = 1.0;
            ++resultRevision_;
            emit progressChanged();
            emit resultChanged();
            setStatus(QStringLiteral("处理完成。"));
        }
        busy_ = false;
        emit busyChanged();
    });
    worker_->start();
}

void Controller::cancel() {
    if (!busy_) return;
    cancelled_ = true;
    setStatus(saving_ ? QStringLiteral("正在取消保存…")
                      : QStringLiteral("正在停止，当前帧处理完成后退出…"));
}

bool Controller::saveResult(const QUrl &url) {
    if (busy_) return false;
    if (!hasResult_ || !url.isLocalFile()) {
        setStatus(QStringLiteral("没有可保存的结果，或目标不是本地文件。"));
        return false;
    }
    const QString path = url.toLocalFile();
    const QString existingPath = QFileInfo(path).canonicalFilePath();
    if (!existingPath.isEmpty() &&
        (existingPath == QFileInfo(source_.toLocalFile()).canonicalFilePath() ||
         existingPath == QFileInfo(target_.toLocalFile()).canonicalFilePath())) {
        setStatus(QStringLiteral("不能覆盖输入文件，请选择其他文件名。"));
        return false;
    }
    const bool video = resultVideo_;
    const QString videoPath = resultUrl_.toLocalFile();
    const QImage image = resultImage_;
    auto error = std::make_shared<QString>();
    cancelled_ = false;
    saving_ = true;
    busy_ = true;
    worker_ = QThread::create([this, path, video, videoPath, image, error] {
        QSaveFile destination(path);
        if (!destination.open(QIODevice::WriteOnly)) {
            *error = QStringLiteral("无法保存结果：%1").arg(destination.errorString());
            return;
        }
        if (video) {
            QFile input(videoPath);
            if (!input.open(QIODevice::ReadOnly)) {
                *error = QStringLiteral("无法读取结果视频：%1").arg(input.errorString());
                return;
            }
            QByteArray buffer(1024 * 1024, Qt::Uninitialized);
            while (!cancelled_) {
                const qint64 count = input.read(buffer.data(), buffer.size());
                if (count < 0) {
                    *error = QStringLiteral("无法读取结果视频：%1").arg(input.errorString());
                    return;
                }
                if (count == 0) break;
                if (destination.write(buffer.constData(), count) != count) {
                    *error = QStringLiteral("无法保存视频：%1").arg(destination.errorString());
                    return;
                }
            }
        } else if (!image.save(&destination, "PNG")) {
            *error = QStringLiteral("无法保存图片：%1").arg(path);
            return;
        }
        if (cancelled_) {
            *error = QStringLiteral("保存已取消。");
        } else if (!destination.commit()) {
            *error = QStringLiteral("无法完成保存：%1").arg(destination.errorString());
        }
    });
    QThread *thread = worker_;
    connect(thread, &QThread::finished, this, [this, thread, path, error] {
        worker_ = nullptr;
        thread->deleteLater();
        saving_ = false;
        setStatus(error->isEmpty() ? QStringLiteral("已保存：%1").arg(path) : *error);
        busy_ = false;
        emit busyChanged();
    });
    setStatus(QStringLiteral("正在保存结果…"));
    emit busyChanged();
    worker_->start();
    return true;
}

void Controller::reportMediaError(const QString &message) {
    if (!message.isEmpty()) setStatus(QStringLiteral("视频预览失败：%1").arg(message));
}

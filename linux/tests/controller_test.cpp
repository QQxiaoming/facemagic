#include "controller.h"
#include "image_processing.h"

#include <QColorSpace>
#include <QDir>
#include <QFile>
#include <QProcess>
#include <QSettings>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QtTest>

class ControllerTest : public QObject {
    Q_OBJECT
private slots:
    void validatesInputsAndModels();
    void restartsImmediatelyAfterCompletion();
    void savesResultsAsynchronously();
    void convertsTaggedImagesToSrgb();
    void rejectsPhotosWithoutFaces();
    void processesRealImageAndVideo();
};

void ControllerTest::convertsTaggedImagesToSrgb() {
    QTemporaryDir directory;
    QVERIFY(directory.isValid());
    QImage input(4, 4, QImage::Format_RGB32);
    input.fill(QColor(160, 100, 40));
    input.setColorSpace(QColorSpace::DisplayP3);
    const QImage expected = input.convertedToColorSpace(QColorSpace::SRgb);
    QVERIFY(input.pixelColor(0, 0) != expected.pixelColor(0, 0));
    const QString path = directory.filePath("p3.png");
    QVERIFY(input.save(path));
    const QImage output = ImageProcessing::makeImage(ImageProcessing::readImage(path));
    QCOMPARE(output.colorSpace(), QColorSpace(QColorSpace::SRgb));
    QCOMPARE(output.pixelColor(0, 0), expected.pixelColor(0, 0));
    const QString saved = directory.filePath("output.png");
    QVERIFY(output.save(saved));
    QCOMPARE(QImage(saved).colorSpace(), QColorSpace(QColorSpace::SRgb));

    input.setColorSpace(QColorSpace());
    const QString untagged = directory.filePath("untagged.png");
    QVERIFY(input.save(untagged));
    const QImage plain = ImageProcessing::makeImage(ImageProcessing::readImage(untagged));
    QCOMPARE(plain.pixelColor(0, 0), input.pixelColor(0, 0));
    QCOMPARE(plain.colorSpace(), QColorSpace(QColorSpace::SRgb));
}

void ControllerTest::validatesInputsAndModels() {
    QTemporaryDir directory;
    QVERIFY(directory.isValid());
    QSettings::setDefaultFormat(QSettings::IniFormat);
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, directory.path());
    qputenv("XDG_DATA_HOME", QFile::encodeName(directory.path()));
    ResultProvider provider;
    Controller controller(&provider);
    controller.setModelDirectory(directory.path());
    controller.start();
    QVERIFY(controller.status().contains(QStringLiteral("请选择")));
    controller.selectSource(QUrl::fromLocalFile(directory.filePath("source.png")));
    controller.selectTarget(QUrl::fromLocalFile(directory.filePath("target.png")), false);
    controller.start();
    QVERIFY(controller.status().contains(QStringLiteral("yoloface_8n.onnx")));
    QVERIFY(!controller.busy());
    QVERIFY(!controller.hasResult());
}

void ControllerTest::savesResultsAsynchronously() {
    QTemporaryDir directory;
    QVERIFY(directory.isValid());
    ResultProvider provider;
    Controller controller(&provider);
    controller.hasResult_ = true;
    controller.resultImage_ = QImage(64, 64, QImage::Format_RGB32);
    controller.resultImage_.fill(Qt::red);
    const QString image = directory.filePath("image.png");
    QVERIFY(controller.saveResult(QUrl::fromLocalFile(image)));
    QVERIFY(controller.busy());
    controller.selectSource(QUrl::fromLocalFile(directory.filePath("source.png")));
    QVERIFY(controller.source().isEmpty());
    QVERIFY(!controller.saveResult(QUrl::fromLocalFile(directory.filePath("other.png"))));
    QTRY_VERIFY_WITH_TIMEOUT(!controller.busy(), 10000);
    QVERIFY2(controller.status().startsWith(QStringLiteral("已保存")), qPrintable(controller.status()));
    QCOMPARE(QImage(image), controller.resultImage_);

    const QString sourceVideo = directory.filePath("source.mp4");
    QFile source(sourceVideo);
    QVERIFY(source.open(QIODevice::WriteOnly));
    const QByteArray bytes(2 * 1024 * 1024, 'x');
    QCOMPARE(source.write(bytes), bytes.size());
    source.close();
    controller.resultVideo_ = true;
    controller.resultUrl_ = QUrl::fromLocalFile(sourceVideo);
    const QString savedVideo = directory.filePath("saved.mp4");
    QVERIFY(controller.saveResult(QUrl::fromLocalFile(savedVideo)));
    QVERIFY(controller.busy());
    controller.start();
    QVERIFY(controller.hasResult());
    QTRY_VERIFY_WITH_TIMEOUT(!controller.busy(), 10000);
    QVERIFY2(controller.status().startsWith(QStringLiteral("已保存")), qPrintable(controller.status()));
    QFile saved(savedVideo);
    QVERIFY(saved.open(QIODevice::ReadOnly));
    QCOMPARE(saved.readAll(), bytes);

    QVERIFY(controller.saveResult(QUrl::fromLocalFile(directory.filePath("missing/result.mp4"))));
    QTRY_VERIFY_WITH_TIMEOUT(!controller.busy(), 10000);
    QVERIFY2(controller.status().contains(QStringLiteral("无法保存")), qPrintable(controller.status()));
    QVERIFY(controller.hasResult());

    const QString cancelledPath = directory.filePath("cancelled.mp4");
    QFile existing(cancelledPath);
    QVERIFY(existing.open(QIODevice::WriteOnly));
    QCOMPARE(existing.write("original"), 8);
    existing.close();
    const auto connection = connect(&controller, &Controller::busyChanged, &controller, [&controller] {
        if (controller.busy()) controller.cancel();
    });
    QVERIFY(controller.saveResult(QUrl::fromLocalFile(cancelledPath)));
    QTRY_VERIFY_WITH_TIMEOUT(!controller.busy(), 10000);
    disconnect(connection);
    QVERIFY2(controller.status().contains(QStringLiteral("取消")), qPrintable(controller.status()));
    QVERIFY(existing.open(QIODevice::ReadOnly));
    QCOMPARE(existing.readAll(), QByteArray("original"));
    QVERIFY(controller.hasResult());
}

void ControllerTest::restartsImmediatelyAfterCompletion() {
    QTemporaryDir directory;
    QVERIFY(directory.isValid());
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, directory.path());
    qputenv("XDG_DATA_HOME", QFile::encodeName(directory.path()));
    for (const QString &name : {"yoloface_8n.onnx", "2dfan4.onnx", "arcface_w600k_r50.onnx",
                                "inswapper_128_fp16.onnx", "gfpgan_1.4.onnx"}) {
        QFile model(directory.filePath(name));
        QVERIFY(model.open(QIODevice::WriteOnly));
    }
    ResultProvider provider;
    Controller controller(&provider);
    controller.setModelDirectory(directory.path());
    controller.selectSource(QUrl::fromLocalFile(directory.filePath("missing.png")));
    controller.selectTarget(QUrl::fromLocalFile(directory.filePath("target.png")), false);
    int completed = 0;
    connect(&controller, &Controller::busyChanged, &controller, [&] {
        if (!controller.busy() && ++completed == 1) controller.start();
    });
    controller.start();
    QTRY_COMPARE_WITH_TIMEOUT(completed, 2, 10000);
    QVERIFY(!controller.busy());
    QVERIFY(controller.status().contains(QStringLiteral("无法读取图片")));
}

void ControllerTest::rejectsPhotosWithoutFaces() {
    const QString models = qEnvironmentVariable("FACEMAGIC_TEST_MODEL_DIR");
    if (models.isEmpty()) QSKIP("Set FACEMAGIC_TEST_MODEL_DIR to run real model validation");
    QTemporaryDir directory;
    QVERIFY(directory.isValid());
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, directory.path());
    qputenv("XDG_DATA_HOME", QFile::encodeName(directory.path()));
    ResultProvider provider;
    Controller controller(&provider);
    controller.setModelDirectory(models);
    QVERIFY2(controller.modelStatus().contains(QStringLiteral("就绪")), qPrintable(controller.modelStatus()));
    QImage blank(128, 128, QImage::Format_RGB32);
    blank.fill(Qt::black);
    const QString source = directory.filePath("source.png");
    const QString target = directory.filePath("target.png");
    QVERIFY(blank.save(source));
    QVERIFY(blank.save(target));
    controller.selectSource(QUrl::fromLocalFile(source));
    controller.selectTarget(QUrl::fromLocalFile(target), false);
    controller.start();
    QTRY_VERIFY_WITH_TIMEOUT(!controller.busy(), 120000);
    QVERIFY2(controller.status().contains(QStringLiteral("未能完成人脸融合")), qPrintable(controller.status()));
    QVERIFY(!controller.hasResult());
}

void ControllerTest::processesRealImageAndVideo() {
    const QString models = qEnvironmentVariable("FACEMAGIC_TEST_MODEL_DIR");
    const QString face = qEnvironmentVariable("FACEMAGIC_TEST_FACE_IMAGE");
    if (models.isEmpty() || face.isEmpty()) QSKIP("Set model and face fixture paths for full inference");
    QTemporaryDir directory;
    QVERIFY(directory.isValid());
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, directory.path());
    qputenv("XDG_DATA_HOME", QFile::encodeName(directory.path()));
    ResultProvider provider;
    Controller controller(&provider);
    controller.setModelDirectory(models);
    controller.selectSource(QUrl::fromLocalFile(face));
    controller.selectTarget(QUrl::fromLocalFile(face), false);
    controller.start();
    QTRY_VERIFY_WITH_TIMEOUT(!controller.busy(), 120000);
    QVERIFY2(controller.hasResult(), qPrintable(controller.status()));
    QVERIFY(!controller.resultVideo());
    QVERIFY(!controller.saveResult(QUrl::fromLocalFile(face)));
    const QString image = directory.filePath("result.png");
    QVERIFY2(controller.saveResult(QUrl::fromLocalFile(image)), qPrintable(controller.status()));
    QVERIFY(controller.busy());
    controller.selectTarget(QUrl::fromLocalFile(directory.filePath("other.png")), false);
    QCOMPARE(controller.target(), QUrl::fromLocalFile(face));
    QVERIFY(!controller.saveResult(QUrl::fromLocalFile(directory.filePath("other.png"))));
    QTRY_VERIFY_WITH_TIMEOUT(!controller.busy(), 120000);
    QVERIFY2(controller.status().startsWith(QStringLiteral("已保存")), qPrintable(controller.status()));
    QCOMPARE(QImage(image).size(), QImage(face).size());
    QVERIFY(QImage(image).convertToFormat(QImage::Format_RGB888) !=
            QImage(face).convertToFormat(QImage::Format_RGB888));

    const QString video = directory.filePath("input.mp4");
    QProcess ffmpeg;
    ffmpeg.start("ffmpeg", {"-hide_banner", "-loglevel", "error", "-loop", "1",
                             "-framerate", "1", "-i", face, "-t", "1",
                             "-c:v", "mpeg4", "-y", video});
    QVERIFY(ffmpeg.waitForFinished(30000));
    QCOMPARE(ffmpeg.exitCode(), 0);
    controller.selectTarget(QUrl::fromLocalFile(video), true);
    controller.start();
    QTRY_VERIFY_WITH_TIMEOUT(!controller.busy(), 120000);
    QVERIFY2(controller.hasResult(), qPrintable(controller.status()));
    QVERIFY(controller.resultVideo());
    const QString savedVideo = directory.filePath("result.mp4");
    QVERIFY2(controller.saveResult(QUrl::fromLocalFile(savedVideo)), qPrintable(controller.status()));
    QVERIFY(controller.busy());
    controller.start();
    QVERIFY(controller.hasResult());
    QTRY_VERIFY_WITH_TIMEOUT(!controller.busy(), 120000);
    QVERIFY2(controller.status().startsWith(QStringLiteral("已保存")), qPrintable(controller.status()));
    QVERIFY(QFileInfo(savedVideo).size() > 0);
    QVERIFY(controller.saveResult(QUrl::fromLocalFile(directory.filePath("missing/result.mp4"))));
    QTRY_VERIFY_WITH_TIMEOUT(!controller.busy(), 120000);
    QVERIFY2(controller.status().contains(QStringLiteral("无法保存")), qPrintable(controller.status()));
    QVERIFY(controller.hasResult());
}

QTEST_GUILESS_MAIN(ControllerTest)
#include "controller_test.moc"

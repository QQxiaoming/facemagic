#include "controller.h"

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
    void rejectsPhotosWithoutFaces();
    void processesRealImageAndVideo();
};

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
    QVERIFY(QFileInfo(savedVideo).size() > 0);
}

QTEST_GUILESS_MAIN(ControllerTest)
#include "controller_test.moc"

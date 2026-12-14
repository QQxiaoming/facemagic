#include "video_processor.h"

#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QTemporaryDir>
#include <QtTest>

#include <atomic>
#include <cmath>
#include <stdexcept>

namespace {
QByteArray run(const QString &program, const QStringList &arguments) {
    QProcess process;
    process.start(program, arguments);
    if (!process.waitForStarted() || !process.waitForFinished(30000) ||
        process.exitStatus() != QProcess::NormalExit || process.exitCode() != 0) {
        throw std::runtime_error(QStringLiteral("%1 failed: %2")
                                     .arg(program, QString::fromUtf8(process.readAllStandardError()))
                                     .toStdString());
    }
    return process.readAllStandardOutput();
}

QJsonObject probe(const QString &file, const QStringList &args) {
    QStringList command = {QStringLiteral("-v"), QStringLiteral("error")};
    command += args;
    command += {QStringLiteral("-of"), QStringLiteral("json"), file};
    return QJsonDocument::fromJson(run(QStringLiteral("ffprobe"), command)).object();
}
}

class VideoTest : public QObject {
    Q_OBJECT
private slots:
    void preservesVariableTimestampsAndAudio();
    void preservesMpeg4FallbackTimestamps();
    void preservesColor_data();
    void preservesColor();
    void preservesRotation();
    void preservesFirstAudioTrack();
    void rejectsChangingHdrTransfer();
    void reportsCancellationAndNoFaces();
};

void VideoTest::preservesFirstAudioTrack() {
    QTemporaryDir directory;
    QVERIFY(directory.isValid());
    const QString input = directory.filePath("audio.mp4");
    const QString output = directory.filePath("output.mp4");
    run("ffmpeg", {"-hide_banner", "-loglevel", "error",
                   "-f", "lavfi", "-i", "color=size=64x64:rate=1:duration=1",
                   "-f", "lavfi", "-i", "sine=frequency=440:duration=1",
                   "-f", "lavfi", "-i", "sine=frequency=880:duration=1",
                   "-map", "0:v", "-map", "1:a", "-map", "2:a",
                   "-c:v", "mpeg4", "-c:a", "aac",
                   "-disposition:a:0", "0", "-disposition:a:1", "default", "-y", input});
    std::atomic_bool cancelled{false};
    processVideo(input, output, [](const cv::Mat &frame, cv::Mat &result) {
        result = frame.clone();
        return true;
    }, cancelled, [](double, const QString &) {}, [](const QImage &) {});
    const QByteArray first = run("ffmpeg", {"-hide_banner", "-loglevel", "error",
        "-i", input, "-map", "0:a:0", "-f", "s16le", "-"});
    const QByteArray second = run("ffmpeg", {"-hide_banner", "-loglevel", "error",
        "-i", input, "-map", "0:a:1", "-f", "s16le", "-"});
    const QByteArray actual = run("ffmpeg", {"-hide_banner", "-loglevel", "error",
        "-i", output, "-map", "0:a:0", "-f", "s16le", "-"});
    QVERIFY(!first.isEmpty());
    QVERIFY(first != second);
    QCOMPARE(actual, first);
}

void VideoTest::rejectsChangingHdrTransfer() {
    QTemporaryDir directory;
    QVERIFY(directory.isValid());
    const QString sdr = directory.filePath("sdr.h264");
    const QString hdr = directory.filePath("hdr.h264");
    const QString input = directory.filePath("input.mp4");
    run("ffmpeg", {"-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i",
                   "color=size=64x64:rate=1:duration=2", "-c:v", "libx264",
                   "-x264-params", "keyint=1:transfer=bt709", "-f", "h264", "-y", sdr});
    for (const QString &transfer : {QStringLiteral("smpte2084"), QStringLiteral("arib-std-b67")}) {
        run("ffmpeg", {"-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i",
                       "color=size=64x64:rate=1:duration=2", "-c:v", "libx264",
                       "-x264-params", "keyint=1:transfer=" + transfer, "-f", "h264", "-y", hdr});
        run("ffmpeg", {"-hide_banner", "-loglevel", "error", "-r", "1",
                       "-i", "concat:" + sdr + "|" + hdr, "-c", "copy", "-y", input});
        const QJsonObject metadata = probe(input, {"-select_streams", "v:0", "-show_entries",
                                                   "stream=color_transfer:frame=color_transfer"});
        QCOMPARE(metadata.value("streams").toArray().at(0).toObject()
                     .value("color_transfer").toString(), QStringLiteral("bt709"));
        const QJsonArray frames = metadata.value("frames").toArray();
        QCOMPARE(frames.size(), 4);
        QCOMPARE(frames.at(2).toObject().value("color_transfer").toString(), transfer);
        int processed = 0;
        std::atomic_bool cancelled{false};
        try {
            processVideo(input, directory.filePath("output.mp4"),
                         [&processed](const cv::Mat &frame, cv::Mat &result) {
                             ++processed;
                             result = frame.clone();
                             return true;
                         }, cancelled, [](double, const QString &) {}, [](const QImage &) {});
            QFAIL("Midstream HDR was accepted");
        } catch (const std::runtime_error &error) {
            QVERIFY2(QString::fromUtf8(error.what()).contains(QStringLiteral("HDR")), error.what());
        }
        QCOMPARE(processed, 2);
    }
}

void VideoTest::preservesVariableTimestampsAndAudio() {
    QTemporaryDir directory;
    QVERIFY(directory.isValid());
    const QString input = directory.filePath(QStringLiteral("input.mp4"));
    const QString output = directory.filePath(QStringLiteral("output.mp4"));
    run(QStringLiteral("ffmpeg"), {
        "-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc=size=64x64:rate=5:duration=1",
        "-itsoffset", "0.25", "-f", "lavfi", "-i", "sine=frequency=440:duration=1",
        "-vf", "select=not(eq(n\\,2))", "-fps_mode", "vfr", "-c:v", "mpeg4",
        "-c:a", "aac", "-y", input
    });

    std::atomic_bool cancelled{false};
    int calls = 0;
    processVideo(input, output,
        [&calls](const cv::Mat &frame, cv::Mat &result) {
            ++calls;
            result = frame.clone();
            return true;
        }, cancelled, [](double, const QString &) {}, [](const QImage &) {});
    QCOMPARE(calls, 4);

    const QStringList frameArgs = {"-select_streams", "v:0", "-show_entries",
                                   "frame=best_effort_timestamp_time"};
    const QJsonArray inputFrames = probe(input, frameArgs).value("frames").toArray();
    const QJsonArray outputFrames = probe(output, frameArgs).value("frames").toArray();
    QCOMPARE(outputFrames.size(), inputFrames.size());
    for (qsizetype i = 0; i < inputFrames.size(); ++i) {
        const double before = inputFrames[i].toObject().value("best_effort_timestamp_time").toString().toDouble();
        const double after = outputFrames[i].toObject().value("best_effort_timestamp_time").toString().toDouble();
        QVERIFY2(std::abs(before - after) < 0.001, "Video frame timestamp changed");
    }
    const QStringList audioArgs = {"-select_streams", "a:0", "-show_entries",
                                   "stream=codec_name,start_time,duration"};
    const QJsonArray inputAudio = probe(input, audioArgs).value("streams").toArray();
    const QJsonArray outputAudio = probe(output, audioArgs).value("streams").toArray();
    QCOMPARE(inputAudio.size(), 1);
    QCOMPARE(outputAudio.size(), 1);
    QCOMPARE(outputAudio[0].toObject().value("codec_name"), inputAudio[0].toObject().value("codec_name"));
    for (const QString &field : {QStringLiteral("start_time"), QStringLiteral("duration")}) {
        const double before = inputAudio[0].toObject().value(field).toString().toDouble();
        const double after = outputAudio[0].toObject().value(field).toString().toDouble();
        QVERIFY2(std::abs(before - after) < 0.03, qPrintable(field + " changed"));
    }
}

void VideoTest::preservesMpeg4FallbackTimestamps() {
    QTemporaryDir directory;
    QVERIFY(directory.isValid());
    const QString input = directory.filePath("input.mp4");
    const QString output = directory.filePath("output.mp4");
    run("ffmpeg", {"-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i",
                   "testsrc=size=64x64:rate=5:duration=1", "-vf", "select=not(eq(n\\,2))",
                   "-fps_mode", "vfr", "-c:v", "mpeg4", "-video_track_timescale", "90000",
                   "-y", input});
    std::atomic_bool cancelled{false};
    processVideo(input, output, [](const cv::Mat &frame, cv::Mat &result) {
        result = frame.clone();
        return true;
    }, cancelled, [](double, const QString &) {}, [](const QImage &) {}, "mpeg4");
    const QStringList args = {"-select_streams", "v:0", "-show_entries",
                              "packet=pts_time,duration_time"};
    const QJsonArray before = probe(input, args).value("packets").toArray();
    const QJsonArray after = probe(output, args).value("packets").toArray();
    QCOMPARE(before.size(), 4);
    QCOMPARE(after.size(), before.size());
    for (qsizetype i = 0; i < before.size(); ++i) {
        for (const QString &field : {QStringLiteral("pts_time"), QStringLiteral("duration_time")}) {
            const QJsonValue a = before[i].toObject().value(field);
            const QJsonValue b = after[i].toObject().value(field);
            QVERIFY(!a.isUndefined());
            QVERIFY(!b.isUndefined());
            QVERIFY2(std::abs(a.toString().toDouble() - b.toString().toDouble()) < 0.001,
                     qPrintable(field + " changed"));
        }
    }
}

void VideoTest::preservesColor_data() {
    QTest::addColumn<QString>("range");
    QTest::newRow("bt709-limited") << QStringLiteral("tv");
    QTest::newRow("bt709-full") << QStringLiteral("pc");
}

void VideoTest::preservesColor() {
    QFETCH(QString, range);
    QTemporaryDir directory;
    QVERIFY(directory.isValid());
    const QString imagePath = directory.filePath("input.png");
    const QString input = directory.filePath("input.mp4");
    const QString output = directory.filePath("output.mp4");
    const QString decoded = directory.filePath("decoded.png");
    const QColor expected(245, 35, 185);
    QImage image(64, 64, QImage::Format_RGB32);
    image.fill(expected);
    QVERIFY(image.save(imagePath));
    run("ffmpeg", {"-hide_banner", "-loglevel", "error", "-loop", "1", "-framerate", "1",
                   "-i", imagePath, "-frames:v", "1", "-vf",
                   "scale=in_range=full:out_range=" + range + ":out_color_matrix=bt709",
                   "-c:v", "libx264", "-pix_fmt", "yuv420p", "-color_range", range,
                   "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709",
                   "-y", input});
    bool inputMatches = false;
    bool previewMatches = false;
    const auto matches = [&expected](const QColor &color) {
        return std::abs(color.red() - expected.red()) < 8 &&
               std::abs(color.green() - expected.green()) < 8 &&
               std::abs(color.blue() - expected.blue()) < 8;
    };
    std::atomic_bool cancelled{false};
    processVideo(input, output, [&](const cv::Mat &frame, cv::Mat &result) {
        const cv::Vec3b pixel = frame.at<cv::Vec3b>(32, 32);
        inputMatches = matches(QColor(pixel[2], pixel[1], pixel[0]));
        result = frame.clone();
        return true;
    }, cancelled, [](double, const QString &) {}, [&](const QImage &preview) {
        previewMatches = matches(preview.pixelColor(32, 32));
    });
    QVERIFY(inputMatches);
    QVERIFY(previewMatches);
    const QJsonObject stream = probe(output, {"-select_streams", "v:0", "-show_entries",
                                              "stream=color_space,color_range"})
                                   .value("streams").toArray().at(0).toObject();
    QCOMPARE(stream.value("color_space").toString(), QStringLiteral("bt709"));
    QCOMPARE(stream.value("color_range").toString(), range);
    run("ffmpeg", {"-hide_banner", "-loglevel", "error", "-i", output, "-frames:v", "1", "-y", decoded});
    const QImage outputImage(decoded);
    QVERIFY(!outputImage.isNull());
    QVERIFY2(matches(outputImage.pixelColor(32, 32)),
             qPrintable(outputImage.pixelColor(32, 32).name()));
}

void VideoTest::preservesRotation() {
    QTemporaryDir directory;
    QVERIFY(directory.isValid());
    const QString imagePath = directory.filePath("corners.png");
    const QString unrotated = directory.filePath("unrotated.mp4");
    const QString input = directory.filePath("rotated.mp4");
    const QString reference = directory.filePath("reference.png");
    const QString output = directory.filePath("output.mp4");
    QImage image(96, 64, QImage::Format_RGB32);
    for (int y = 0; y < image.height(); ++y) {
        for (int x = 0; x < image.width(); ++x) {
            image.setPixelColor(x, y, y < 32 ? (x < 48 ? Qt::red : Qt::green)
                                             : (x < 48 ? Qt::blue : Qt::yellow));
        }
    }
    QVERIFY(image.save(imagePath));
    run("ffmpeg", {"-hide_banner", "-loglevel", "error", "-loop", "1", "-i", imagePath,
                   "-t", "1", "-r", "1", "-c:v", "mpeg4", "-y", unrotated});
    run("ffmpeg", {"-hide_banner", "-loglevel", "error", "-display_rotation", "90",
                   "-i", unrotated, "-c", "copy", "-y", input});
    run("ffmpeg", {"-hide_banner", "-loglevel", "error", "-i", input, "-frames:v", "1", "-y", reference});
    const QImage expected(reference);
    QVERIFY(!expected.isNull());
    QCOMPARE(expected.size(), QSize(64, 96));
    bool matches = false;
    std::atomic_bool cancelled{false};
    processVideo(input, output, [&expected, &matches](const cv::Mat &frame, cv::Mat &result) {
        if (frame.cols == expected.width() && frame.rows == expected.height()) {
            const cv::Vec3b pixel = frame.at<cv::Vec3b>(10, 10);
            const QColor expectedPixel = expected.pixelColor(10, 10);
            matches = std::abs(pixel[0] - expectedPixel.blue()) < 20 &&
                      std::abs(pixel[1] - expectedPixel.green()) < 20 &&
                      std::abs(pixel[2] - expectedPixel.red()) < 20;
        }
        result = frame.clone();
        return true;
    }, cancelled, [](double, const QString &) {}, [](const QImage &) {});
    QVERIFY2(matches, "The frame supplied for inference is not correctly rotated");
    run("ffmpeg", {"-hide_banner", "-loglevel", "error", "-i", output, "-frames:v", "1",
                   "-y", directory.filePath("output.png")});
    QCOMPARE(QImage(directory.filePath("output.png")).size(), expected.size());
}

void VideoTest::reportsCancellationAndNoFaces() {
    QTemporaryDir directory;
    QVERIFY(directory.isValid());
    const QString input = directory.filePath(QStringLiteral("input.mp4"));
    run(QStringLiteral("ffmpeg"), {
        "-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", "color=size=64x64:rate=1:duration=1",
        "-c:v", "mpeg4", "-y", input
    });
    std::atomic_bool cancelled{false};
    const auto noFace = [](const cv::Mat &, cv::Mat &) { return false; };
    const auto progress = [](double, const QString &) {};
    const auto preview = [](const QImage &) {};
    QVERIFY_EXCEPTION_THROWN(processVideo(input, directory.filePath("no-face.mp4"), noFace,
                                         cancelled, progress, preview), std::runtime_error);
    cancelled = false;
    int calls = 0;
    try {
        processVideo(input, directory.filePath("cancelled.mp4"),
                     [&](const cv::Mat &frame, cv::Mat &result) {
                         ++calls;
                         result = frame.clone();
                         cancelled = true;
                         return true;
                     }, cancelled, progress, preview);
        QFAIL("Cancellation was ignored");
    } catch (const std::runtime_error &error) {
        QVERIFY2(QString::fromUtf8(error.what()).contains(QStringLiteral("取消")), error.what());
    }
    QCOMPARE(calls, 1);
}

QTEST_GUILESS_MAIN(VideoTest)
#include "video_test.moc"

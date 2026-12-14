#pragma once

#include <QImage>
#include <QMutex>
#include <QObject>
#include <QTemporaryDir>
#include <QThread>
#include <QUrl>
#include <QQuickImageProvider>
#include <atomic>

class ResultProvider : public QQuickImageProvider {
public:
    ResultProvider();
    QImage requestImage(const QString &id, QSize *size, const QSize &requestedSize) override;
    void setImage(const QImage &image);

private:
    QMutex mutex_;
    QImage image_;
};

class Controller : public QObject {
    Q_OBJECT
    Q_PROPERTY(QUrl source READ source NOTIFY inputsChanged)
    Q_PROPERTY(QUrl target READ target NOTIFY inputsChanged)
    Q_PROPERTY(bool targetVideo READ targetVideo NOTIFY inputsChanged)
    Q_PROPERTY(QString modelDirectory READ modelDirectory WRITE setModelDirectory NOTIFY modelsChanged)
    Q_PROPERTY(QString templateDirectory READ templateDirectory CONSTANT)
    Q_PROPERTY(QUrl templateDirectoryUrl READ templateDirectoryUrl CONSTANT)
    Q_PROPERTY(QString modelStatus READ modelStatus NOTIFY modelsChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)
    Q_PROPERTY(double progress READ progress NOTIFY progressChanged)
    Q_PROPERTY(QString status READ status NOTIFY statusChanged)
    Q_PROPERTY(bool hasResult READ hasResult NOTIFY resultChanged)
    Q_PROPERTY(bool resultVideo READ resultVideo NOTIFY resultChanged)
    Q_PROPERTY(QUrl resultUrl READ resultUrl NOTIFY resultChanged)
    Q_PROPERTY(int resultRevision READ resultRevision NOTIFY resultChanged)

public:
    explicit Controller(ResultProvider *provider, QObject *parent = nullptr);
    ~Controller() override;

    QUrl source() const { return source_; }
    QUrl target() const { return target_; }
    bool targetVideo() const { return targetVideo_; }
    QString modelDirectory() const { return modelDirectory_; }
    QString templateDirectory() const { return templateDirectory_; }
    QUrl templateDirectoryUrl() const { return QUrl::fromLocalFile(templateDirectory_); }
    QString modelStatus() const;
    bool busy() const { return busy_; }
    double progress() const { return progress_; }
    QString status() const { return status_; }
    bool hasResult() const { return hasResult_; }
    bool resultVideo() const { return resultVideo_; }
    QUrl resultUrl() const { return resultUrl_; }
    int resultRevision() const { return resultRevision_; }

    void setModelDirectory(const QString &directory);
    Q_INVOKABLE void selectSource(const QUrl &url);
    Q_INVOKABLE void selectTarget(const QUrl &url, bool video);
    Q_INVOKABLE void selectModelDirectory(const QUrl &url);
    Q_INVOKABLE void refreshModels();
    Q_INVOKABLE void start();
    Q_INVOKABLE void cancel();
    Q_INVOKABLE bool saveResult(const QUrl &url);
    Q_INVOKABLE void reportMediaError(const QString &message);

signals:
    void inputsChanged();
    void modelsChanged();
    void busyChanged();
    void progressChanged();
    void statusChanged();
    void resultChanged();

private:
    friend class ControllerTest;
    QString validateModels() const;
    void setStatus(const QString &status);
    void clearResult();

    ResultProvider *provider_;
    QTemporaryDir temporary_;
    QThread *worker_ = nullptr;
    std::atomic_bool cancelled_{false};
    QUrl source_;
    QUrl target_;
    QString modelDirectory_;
    QString templateDirectory_;
    QString status_;
    QUrl resultUrl_;
    QImage resultImage_;
    bool targetVideo_ = false;
    bool busy_ = false;
    bool saving_ = false;
    bool hasResult_ = false;
    bool resultVideo_ = false;
    double progress_ = 0;
    int resultRevision_ = 0;
};

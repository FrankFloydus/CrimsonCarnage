#pragma once

#include "ContentBridge.h"

#include <QWidget>

class QHideEvent;
class QLabel;
class QProgressBar;
class QPushButton;

class AudioPreview final : public QWidget {
public:
    explicit AudioPreview(const WorkspacePaths &paths, QWidget *parent = nullptr);
    ~AudioPreview() override;

    void setSource(QString resourcePath, double cutoffHz = 20000.0, double gainDb = 0.0);
    void play(const QString &resourcePath, double cutoffHz = 20000.0, double gainDb = 0.0);
    void setReverb(const QJsonObject &parameters, bool loop = false);

protected:
    void hideEvent(QHideEvent *event) override;

private:
    void startPlayback();
    void stop();
    bool sendReverb();
    bool sendCommand(const QByteArray &command);
    void readUpdates();
    void updateControls();
    void closeWorker();
    void fail(const QString &message);

    WorkspacePaths paths_;
    QString source_;
    double cutoffHz_ = 20000.0;
    double gainDb_ = 0.0;
    QJsonObject reverbParameters_;
    bool loop_ = false;
    QProcess process_;
    QTimer replyTimeout_;
    std::unique_ptr<QTemporaryDir> session_;
    QByteArray output_;
    int commandId_ = 0;
    bool playbackRequested_ = false;
    bool playAfterClose_ = false;
    bool closingWorker_ = false;
    bool workerError_ = false;
    QPushButton *play_;
    QPushButton *stop_;
    QProgressBar *progress_;
    QLabel *position_;
    QLabel *status_;
};

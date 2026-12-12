#pragma once

#include "ContentBridge.h"

#include <QGroupBox>
#include <QProcess>
#include <QTimer>

#include <functional>
#include <memory>

class QCheckBox;
class QLabel;
class QDoubleSpinBox;
class QProgressBar;
class QPushButton;
class QTemporaryDir;

class WeatherSoundPreview final : public QGroupBox {
public:
    using Draft = std::function<QJsonObject()>;

    WeatherSoundPreview(WorkspacePaths paths, QString recordPath, Draft currentDraft, QWidget *parent = nullptr);
    ~WeatherSoundPreview() override;

    void draftChanged();
    void setRecordPath(const QString &path);

private:
    void start();
    void stop();
    bool send(const QString &action);
    void receive();
    void showFailure(const QString &message);
    void updateTransport();

    const WorkspacePaths paths_;
    QString recordPath_;
    Draft currentDraft_;
    std::unique_ptr<QTemporaryDir> session_;
    QProcess worker_;
    QTimer update_;
    QTimer timeout_;
    QByteArray output_;
    QByteArray errors_;
    int command_ = 0;
    bool running_ = false;
    bool closing_ = false;
    QDoubleSpinBox *wind_;
    QDoubleSpinBox *rain_;
    QDoubleSpinBox *snow_;
    QDoubleSpinBox *dust_;
    QCheckBox *sheltered_;
    QPushButton *play_;
    QPushButton *stop_;
    QProgressBar *meter_;
    QLabel *status_;
};

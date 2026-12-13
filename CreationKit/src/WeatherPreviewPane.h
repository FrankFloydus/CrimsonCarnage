#pragma once

#include "ContentBridge.h"

#include <QJsonArray>
#include <QWidget>

class PreviewViewport;
class QCheckBox;
class QComboBox;
class QLabel;
class QPushButton;
class QTimeEdit;

class WeatherPreviewPane final : public QWidget {
public:
    WeatherPreviewPane(const WorkspacePaths &paths, QWidget *controlsParent, QWidget *parent);
    ~WeatherPreviewPane() override;

    QWidget *controls() const { return controls_; }
    void setWeather(const QJsonObject &data);
    void setEnvironmentDraft(const QJsonObject &data, int minute = -1);
    void setPresetPath(const QString &path);
    void recordSaved(const QString &path, const QJsonObject &data);

protected:
    bool event(QEvent *event) override;
    bool eventFilter(QObject *watched, QEvent *event) override;

private:
    void updatePresentation();
    void start();
    void stop();
    void fail(const QString &message);
    void poll();
    void scheduleUpdate();
    void dispatch();
    void submit(const QString &action, QJsonObject fields = {});
    void updateLiveBaseline();
    void acceptLiveDraft(const QJsonObject &draft);
    bool publishLiveDraft();
    void cancelLiveDraft();
    QString liveNoticePath() const;
    void syncWindow();
    void updateActions();
    QJsonObject environment() const;
    void updateGlobalPreview();
    void updateSolarInfo(const QJsonObject &result);
    void loadCellCatalogue();
    void loadNextLevel(QJsonArray levels);

    WorkspacePaths paths_;
    ContentBridge cellBridge_;
    QJsonObject data_;
    QString path_;
    QString savedPresetRevision_;
    QString savedNoticeRevision_;
    QString liveSession_;
    QString liveRevision_;
    QJsonObject liveDraft_;
    std::unique_ptr<QTemporaryDir> session_;
    QProcess process_;
    QTimer pollTimer_;
    QTimer updateTimer_;
    QTimer timeout_;
    QTimer heartbeat_;
    QByteArray diagnostics_;
    QString inFlight_;
    quintptr previewWindow_ = 0;
    qint64 requestId_ = 0;
    quint64 weatherGeneration_ = 0;
    quint64 requestedWeatherGeneration_ = 0;
    int activeLocation_ = 0;
    int requestedLocation_ = 0;
    bool ready_ = false;
    bool failed_ = false;
    bool stopping_ = false;
    bool expanded_ = true;
    bool rendering_ = false;
    bool catalogueRequested_ = false;
    bool locationDirty_ = false;
    bool weatherDirty_ = true;
    bool configurationPreview_ = false;
    bool environmentDirty_ = false;
    bool visibilityDirty_ = false;
    bool reloadBaseline_ = false;
    bool resetPending_ = false;

    QWidget *controls_ = nullptr;
    PreviewViewport *viewport_ = nullptr;
    QLabel *status_ = nullptr;
    QTimeEdit *clockValue_ = nullptr;
    QLabel *solarInfo_ = nullptr;
    QComboBox *location_ = nullptr;
    QComboBox *weatherSource_ = nullptr;
    QCheckBox *localTime_ = nullptr;
    QCheckBox *gameExposure_ = nullptr;
    QPushButton *reset_ = nullptr;
    QPushButton *retry_ = nullptr;
};

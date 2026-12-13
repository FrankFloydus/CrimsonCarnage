#pragma once

#include "ContentBridge.h"

#include <QJsonArray>
#include <QWidget>

class PreviewEnvironmentPanel;
class PreviewViewport;
class QComboBox;
class QHideEvent;
class QLabel;
class QPushButton;
class QShowEvent;

class MaterialPreviewPane final : public QWidget {
    Q_OBJECT

public:
    enum class Mode { Material, Terrain };

    explicit MaterialPreviewPane(const WorkspacePaths &paths, QWidget *parent = nullptr, Mode mode = Mode::Material);
    ~MaterialPreviewPane() override;

    void setMaterial(const QString &path, const QString &revision, const QJsonArray &fields, const QStringList &thumbnails);
    void setAutoMaterial(const QJsonObject &data);
    void setPreviewModel(const QString &path, const QString &name);

signals:
    void thumbnailsReady(const QJsonObject &thumbnails);

protected:
    void showEvent(QShowEvent *event) override;
    void hideEvent(QHideEvent *event) override;

private:
    void start(bool thumbnailsOnly = false);
    void stop();
    void poll();
    void fail(const QString &message);
    void dispatch();
    void submit(const QString &action, QJsonObject data = {});
    void syncWindow();
    void chooseModel(const QJsonObject &result);

    const WorkspacePaths paths_;
    const Mode mode_;
    std::unique_ptr<QTemporaryDir> session_;
    QProcess process_;
    QTimer pollTimer_;
    QTimer debounce_;
    QTimer timeout_;
    QJsonObject material_;
    QString action_;
    QString model_;
    QString modelName_;
    QString diagnostics_;
    quintptr previewWindow_ = 0;
    qint64 id_ = 0;
    qint64 lightingRevision_ = 0;
    quint64 generation_ = 0;
    quint64 sentGeneration_ = 0;
    bool sentThumbnails_ = false;
    bool ready_ = false;
    bool dirty_ = false;
    bool picking_ = false;
    bool resetPending_ = false;
    bool environmentDirty_ = true;
    bool showingPicker_ = false;
    bool stopped_ = false;
    bool thumbnailOnly_ = false;
    bool rendering_ = false;
    bool requestedRendering_ = false;
    PreviewViewport *viewport_ = nullptr;
    PreviewEnvironmentPanel *environment_ = nullptr;
    QLabel *status_ = nullptr;
    QComboBox *camera_ = nullptr;
    QComboBox *shape_ = nullptr;
    QComboBox *channel_ = nullptr;
    QPushButton *modelButton_ = nullptr;
    QPushButton *reset_ = nullptr;
    QPushButton *retry_ = nullptr;
};

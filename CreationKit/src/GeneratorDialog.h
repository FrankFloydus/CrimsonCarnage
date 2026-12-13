#pragma once

#include "ContentBridge.h"
#include "KitSaveParticipant.h"

#include <QDialog>
#include <QHash>
#include <QJsonArray>

#include <array>
#include <functional>
#include <optional>

class QCheckBox;
class QComboBox;
class QDoubleSpinBox;
class QFormLayout;
class QLabel;
class PreviewEnvironmentPanel;
class PreviewViewport;
class QPushButton;
class QSlider;
class QSpinBox;
class QToolButton;
class QVBoxLayout;

class GeneratorDialog final : public QDialog, public KitSaveParticipant {
public:
    GeneratorDialog(const WorkspacePaths &paths, const QString &kind, QWidget *parent = nullptr,
            const QString &assetPath = {});
    ~GeneratorDialog() override;
    void inspectAsset(const QString &kind, const QString &assetPath, const QString &displayName);
    bool previewFailed() const { return failed_; }
    // A generator preview has no persistent target. Only Save Asset or a
    // collision command explicitly initiated by the user can publish it.
    bool hasUnsavedChanges() const override { return false; }
    bool isSaving() const override;
    void saveChanges(SaveResult done) override;
    void discardChanges() override {}
    void reject() override;
    std::function<void(const QString &path, const QString &beforeRevision, const QString &afterRevision)> assetSaved;

protected:
    bool event(QEvent *event) override;
    bool eventFilter(QObject *watched, QEvent *event) override;

private:
    struct InspectionAsset {
        QString kind;
        QString path;
        QString name;
        bool reload = false;
    };

    bool isInspection() const;
    void buildInspection(QVBoxLayout &layout);
    void updateAssetInfo(const QJsonObject &result);
    void updateCollisionState(const QJsonObject &result);
    void saveCollision(const QString &operation);
    void start();
    void poll();
    void syncPreviewWindow();
    void loadCatalogue(const QJsonArray &catalogue);
    void applyPreset();
    void queuePreview();
    void queueEnvironment();
    void dispatch();
    void submit(const QString &action, const QString &path = {});
    void saveAsset();
    void completePublication(bool ok, const QString &error);
    void updateActions();
    void fail(const QString &message);
    QJsonObject options() const;

    WorkspacePaths paths_;
    QString kind_;
    QString assetPath_;
    QString displayName_;
    QString modelRoot_;
    std::optional<InspectionAsset> pendingAsset_;
    std::optional<InspectionAsset> requestedAsset_;
    std::unique_ptr<QTemporaryDir> job_;
    QProcess process_;
    QTimer pollTimer_;
    QTimer changeTimer_;
    QTimer timeout_;
    QJsonArray catalogue_;
    QByteArray diagnostics_;
    QString runningAction_;
    quintptr previewWindow_ = 0;
    quint64 requestId_ = 0;
    qint64 lightingRevision_ = 0;
    bool ready_ = false;
    bool failed_ = false;
    bool previewDirty_ = false;
    bool channelDirty_ = false;
    bool environmentDirty_ = false;
    bool resetPending_ = false;
    bool canSave_ = false;
    bool dimensionsEditedTogether_ = false;
    bool collisionDisplayDirty_ = false;
    bool collisionSaving_ = false;
    bool collisionEditable_ = false;
    int collisionMeshes_ = 0;
    int managedCollisions_ = 0;
    int authoredCollisions_ = 0;
    int disabledCollisions_ = 0;
    int inheritedCollisions_ = 0;
    QString collisionRevision_;
    ContentBridge collisionBridge_;
    QList<SaveResult> saveResults_;

    PreviewViewport *integratedPreview_ = nullptr;
    QWidget *previewToolbar_ = nullptr;
    std::optional<bool> publishedRendering_;
    QWidget *controls_ = nullptr;
    PreviewEnvironmentPanel *previewSettings_ = nullptr;
    QComboBox *previewChannel_ = nullptr;
    QComboBox *preset_ = nullptr;
    QSpinBox *seed_ = nullptr;
    std::array<QDoubleSpinBox *, 3> dimensions_{};
    QToolButton *dimensionLink_ = nullptr;
    QSpinBox *resolution_ = nullptr;
    QSlider *resolutionSlider_ = nullptr;
    QDoubleSpinBox *textureDensity_ = nullptr;
    QCheckBox *collision_ = nullptr;
    QFormLayout *shape_ = nullptr;
    QFormLayout *detail_ = nullptr;
    QFormLayout *scatter_ = nullptr;
    QToolButton *detailToggle_ = nullptr;
    QToolButton *scatterToggle_ = nullptr;
    QHash<QString, QDoubleSpinBox *> parameters_;
    QLabel *status_ = nullptr;
    QLabel *assetName_ = nullptr;
    QLabel *assetType_ = nullptr;
    QLabel *assetMeshes_ = nullptr;
    QLabel *assetCollisions_ = nullptr;
    QLabel *collisionStatus_ = nullptr;
    QCheckBox *showCollision_ = nullptr;
    QComboBox *collisionShape_ = nullptr;
    QPushButton *generateCollision_ = nullptr;
    QPushButton *removeCollision_ = nullptr;
    QPushButton *restoreCollision_ = nullptr;
    QPushButton *reloadModel_ = nullptr;
    QPushButton *reset_ = nullptr;
    QPushButton *save_ = nullptr;
};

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
class QLineEdit;
class MaterialStackPane;
class PreviewEnvironmentPanel;
class PreviewViewport;
class QPushButton;
class QSlider;
class QSpinBox;
class QTabWidget;
class QToolButton;
class QVBoxLayout;

class GeneratorDialog final : public QDialog, public KitSaveParticipant {
public:
    GeneratorDialog(const WorkspacePaths &paths, const QString &kind, QWidget *parent = nullptr,
            const QString &assetPath = {}, const QString &surface = {});
    ~GeneratorDialog() override;
    void inspectAsset(const QString &kind, const QString &assetPath, const QString &displayName);
    void refreshModel(const QString &model);
    void flushPaint() { readStackPaint(); }
    std::function<void(const QString &)> inspectMask;
    bool previewFailed() const { return failed_; }
    bool hasUnsavedChanges() const override;
    bool isSaving() const override;
    void saveChanges(SaveResult done) override;
    void discardChanges() override;
    void reject() override;
    std::function<void(const QString &path, const QString &beforeRevision, const QString &afterRevision)> assetSaved;
    std::function<void()> materialSlotsChanged;
    QWidget *takeInspector() const;
    MaterialStackPane *materialStack() const { return materialStack_; }
    void publishLayers(SaveResult done);
    void setBaseDraft(const QJsonObject &draft);
    QJsonObject baseDraft_;
    std::function<void(const QString &)> surfaceFocused;
    void listBaseSurfaces(QComboBox &combo) const;
    void focusMaterialSurface(const QString &id);
    QString focusedMaterialSurface() const;
    std::function<void(const QJsonObject &surface, const QString &model, const QString &kind)> openMaterial;
    std::function<void(const QString &path)> assetPublished;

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
    void buildStackPane();
    QJsonObject mountainLayers(bool editing) const;
    QString generatedFilename() const;
    QString generatedPath() const;
    void checkPaintAfterShapeChange();
    void updateAssetInfo(const QJsonObject &result);
    void buildMaterialSlots(QVBoxLayout &layout, QWidget *sidebar);
    void updateMaterialSlots(const QJsonObject &result);
    void updateMaterialActions();
    void changeMaterialSlot(const QString &path);
    void saveMaterialSlots();
    void saveMaterialStack();
    void exportMaterialStack();
    bool stackTabActive() const;
    void readStackPaint();
    void queueStackPreview();
    QJsonObject selectedMaterialSlot() const;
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
    const QString targetSlot_;
    QJsonArray materialSlots_;
    QJsonObject materialDraft_;
    QJsonObject previewGeometry_;
    QString materialRevision_;
    bool materialDraftDirty_ = false;
    bool materialSaving_ = false;
    bool stackPreviewDirty_ = false;
    bool brushDirty_ = false;
    qint64 lastStroke_ = 0;
    bool stackExporting_ = false;
    bool shapeChangePrompt_ = false;
    QTabWidget *inspectorTabs_ = nullptr;
    MaterialStackPane *materialStack_ = nullptr;
    QList<SaveResult> saveResults_;

    PreviewViewport *integratedPreview_ = nullptr;
    QWidget *previewToolbar_ = nullptr;
    std::optional<bool> publishedRendering_;
    QWidget *controls_ = nullptr;
    PreviewEnvironmentPanel *previewSettings_ = nullptr;
    QComboBox *previewChannel_ = nullptr;
    QComboBox *preset_ = nullptr;
    QComboBox *outputFormat_ = nullptr;
    QLineEdit *assetFilename_ = nullptr;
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
    QComboBox *materialSlot_ = nullptr;
    QLabel *materialPath_ = nullptr;
    QLabel *materialStatus_ = nullptr;
    QPushButton *openMaterial_ = nullptr;
    QPushButton *assignMaterial_ = nullptr;
    QPushButton *restoreMaterial_ = nullptr;
    QPushButton *saveMaterials_ = nullptr;
    QPushButton *discardMaterials_ = nullptr;
    QLabel *collisionStatus_ = nullptr;
    QCheckBox *showCollision_ = nullptr;
    QComboBox *collisionShape_ = nullptr;
    QPushButton *generateCollision_ = nullptr;
    QPushButton *removeCollision_ = nullptr;
    QPushButton *restoreCollision_ = nullptr;
    QToolButton *reloadModel_ = nullptr;
    QToolButton *reset_ = nullptr;
    QPushButton *save_ = nullptr;
};

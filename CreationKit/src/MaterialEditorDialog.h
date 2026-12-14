#pragma once

#include "ContentBridge.h"
#include "KitSaveParticipant.h"

#include <QDialog>
#include <QHash>
#include <QImage>
#include <QJsonArray>
#include <QStringList>
#include <QVector>

#include <functional>

class GeneratorDialog;
class ImagePreview;
class MaterialPreviewPane;
class QButtonGroup;
class QCloseEvent;
class QComboBox;
class QFormLayout;
class QLabel;
class QLineEdit;
class QPushButton;
class QSlider;
class QTabWidget;
class QStackedWidget;
class QSplitter;
class QScrollArea;
class QToolButton;
class QTreeWidget;
class QVBoxLayout;
class QWidget;

class MaterialEditorDialog final : public QDialog, public KitSaveParticipant {
    Q_OBJECT
public:
    void offerTexture(const QString &path) {
        if (!textures_.contains(path)) {
            textures_.append(path);
        }
    }

    MaterialEditorDialog(const WorkspacePaths &paths, QStringList textures, const QString &materialPath,
            const QString &albedoPath, QWidget *parent = nullptr);
    void previewOnModel(const QString &path);
    GeneratorDialog *openSurface(const QString &model, const QString &kind, const QString &surface);
    void setTerrainContext(const QJsonObject &context);
    bool hasUnsavedChanges() const override;
    bool isSaving() const override { return saving_ || rebuilding_; }
    void saveChanges(SaveResult done) override;
    void discardChanges() override;

signals:
    void materialSaved(const QString &resourcePath, const QString &before);
    void terrainCellRequested(const QJsonObject &context);
    void terrainPreviewRequested(const QJsonObject &context, const QString &path, const QString &revision,
            const QJsonArray &fields, bool saved);

protected:
    void reject() override;
    void closeEvent(QCloseEvent *event) override;

private:
    struct Field {
        QString key;
        QJsonValue initial;
        std::function<QJsonValue()> get;
        bool texture = false;
    };

    struct MapView {
        QToolButton *button;
        QString label;
        QJsonValue value = QJsonValue::Undefined;
        QImage image;
        QString placeholder;
        bool generated = false;
        bool nativePending = false;
        bool nativePreview = false;
    };

    QWidget *createField(const QJsonObject &definition, Field &field);
    QWidget *createTexturePicker(const QJsonValue &value, const QString &label, const QString &tooltip, Field &field);
    void updateMapThumbnail(const QString &key, const QJsonValue &value);
    void setMapThumbnail(const QString &key, const QImage &image, const QString &placeholder, const QImage &source = {});
    void updateTexturePreview(const QImage &source = {});
    void showTexturePreview();
    void applyNativeThumbnails(const QJsonObject &thumbnails);
    void updateMaterialPreview();
    void previewTerrain(bool saved);
    QJsonArray editedFields(QString *invalidKey = nullptr) const;
    void showRecord(const QJsonObject &response);
    void showSurface(const QJsonObject &data, const QJsonObject &edits = {});
    void selectSurface(const QString &type, const QString &shader);
    void browseShader();
    QJsonObject surfaceDraft() const;
    void refreshOwners();
    void showOwners(const QJsonObject &response);
    void previewSelectedOwner();
    void saveMaterial();
    void completeSave(const QString &error = {});

    void setupStackEditor();
    void saveWorkspace();
    void saveBase(SaveResult done);
    bool baseDirty() const;
    QList<SaveResult> workspaceResults_;
    void editMap(const QString &key);
    void showMapControls();
    void finishMap(bool apply);
    void updateMapLabels();
    QJsonObject maps_, savedMaps_, mapBefore_;
    QString editingMap_;
    QStackedWidget *properties_ = nullptr;
    QScrollArea *generatorControls_ = nullptr;
    QSplitter *studio_ = nullptr;
    ImagePreview *generated_ = nullptr;
    QWidget *stackHeader_ = nullptr;
    QWidget *footer_ = nullptr;
    bool rebuilding_ = false;
    void switchBaseSurface(const QString &id);
    void syncBaseSurface();
    QFormLayout *baseIdentity_ = nullptr;
    QComboBox *baseSurface_ = nullptr;
    void finishBaseSwitch(const QString &id, const QString &path, const QJsonObject &response);
    QString surfaceModel_;
    QString baseId_;
    bool readingBase_ = false;
    QWidget *basePage_ = nullptr;
    QTabWidget *materialPages_ = nullptr;
    GeneratorDialog *procedural_ = nullptr;
    const WorkspacePaths paths_;
    QStringList textures_;
    ContentBridge bridge_;
    ContentBridge usageBridge_;
    QVector<Field> fields_;
    QHash<QString, MapView> mapViews_;
    QString selectedMap_;
    bool materialReady_ = false;
    QString originalName_;
    QString originalFileName_;
    QList<SaveResult> saveResults_;
    QString path_;
    QString revision_;
    QLineEdit *name_ = nullptr;
    QLineEdit *fileName_ = nullptr;
    QVBoxLayout *mapsLayout_ = nullptr;
    QFormLayout *fieldsLayout_ = nullptr;
    QToolButton *surfaceSection_ = nullptr;
    QButtonGroup *mapSelection_ = nullptr;
    QTabWidget *previews_ = nullptr;
    QWidget *texturePage_ = nullptr;
    ImagePreview *texturePreview_ = nullptr;
    QString displayedMap_;
    bool triplanar_ = false;
    qreal uvRotation_ = 0;
    QPointF uvOffset_;
    QLabel *textureName_ = nullptr;
    MaterialPreviewPane *materialPreview_ = nullptr;
    QTimer terrainDelay_;
    QJsonObject terrainContext_;
    QLabel *terrainLabel_ = nullptr;
    QLabel *usageStatus_ = nullptr;
    QTreeWidget *usageTable_ = nullptr;
    QLineEdit *usagePath_ = nullptr;
    QPushButton *refreshUsage_ = nullptr;
    QPushButton *previewOwner_ = nullptr;
    bool readingUsage_ = false;
    bool usageRefreshPending_ = false;
    QComboBox *type_ = nullptr;
    QLabel *shaderPath_ = nullptr;
    QLabel *weatherSupport_ = nullptr;
    QWidget *shaderRow_ = nullptr;
    QPushButton *chooseShader_ = nullptr;
    QComboBox *previewDeposit_ = nullptr;
    QSlider *previewAmount_ = nullptr;
    QString previewModel_;
    QString currentType_;
    QString currentShader_;
    QString originalType_;
    QString originalShader_;
    QHash<QString, QJsonObject> surfaceDrafts_;
    QLabel *status_ = nullptr;
    QPushButton *save_ = nullptr;
    QPushButton *close_ = nullptr;
    bool saving_ = false;
};

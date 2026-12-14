#pragma once

#include "AssetImport.h"
#include "ContentBridge.h"
#include "KitSaveParticipant.h"
#include "GameLaunchController.h"
#include "RecordTableModel.h"

#include <QHash>
#include <QJsonValue>
#include <QMainWindow>
#include <QPointer>
#include <QTimer>
#include <QVariantMap>
#include <QVector>

#include <functional>

class QAction;
class AudioPreview;
class CellView;
class EnvironmentDialog;
class GeneratorDialog;
class ImageInspectorDialog;
class MaterialEditorDialog;
class QCheckBox;
class QCloseEvent;
class QDialog;
class QLabel;
class QLineEdit;
class QPushButton;
class QSplitter;
class QTableView;
class QTreeWidget;
class QTreeWidgetItem;
class RegionDialog;
class RenderWindow;
class TextureLabDialog;
class WarningsWindow;
class WorldspaceDialog;

class MainWindow final : public QMainWindow {
public:
    explicit MainWindow(WorkspacePaths paths);
    void showWorkspace();

protected:
    void closeEvent(QCloseEvent *event) override;
    bool eventFilter(QObject *watched, QEvent *event) override;

private:
    struct WindowPlacement {
        QByteArray geometry;
        QString screen;
        bool open = false;
    };

    using Record = RecordTableModel::Record;

    struct RecordChange {
        QString path;
        QJsonValue before;
        QJsonValue after;
        QString revision;
        QString deletedType = {};
    };

    struct RecordSession {
        QString type;
        QString path;
        QString revision;
        QJsonObject savedDraft;
        std::function<void(const QString &, const QString &)> markSaved;
        std::function<void(const QJsonObject &)> applyDefaults;
        std::function<QJsonObject()> draft;
    };

    void buildUi();
    void readWindowLayout();
    void saveWindowLayout() const;
    void watchWindow(QWidget &window, const QString &key);
    void rememberWindow(QWidget &window, bool open);
    void captureVisibleLayout();
    bool restoreWindowPlacement(QWidget &window, const QString &key) const;
    void restoreOpenWindows();
    void presentToolWindow(QWidget &window);
    void openProject();
    void browseImport(AssetImport::Kind kind);
    void importLocalFiles(AssetImport::Kind kind, const QStringList &files, bool fromLab = false);
    void focusPublishedRecord(const QString &type, const QString &path, const QString &name);
    void showImported(const QJsonArray &records, const QStringList &created);
    void runLabImport();
    void runMaterialBatch(const QStringList &paths, const QString &mode);
    void updateObjectCount();
    struct CategoryView {
        QString filter;
        QString current;
        QStringList selected;
        int scroll = 0;
    };
    QHash<QString, CategoryView> categoryViews_;
    void showRecordMenu(int row, const QPoint &globalPosition);
    void duplicateRecord(const Record &record);
    void inspectRecordUse(const Record &record, bool deleting = false);
    void refresh();
    void updateRecordColumns();
    void refillTable();
    void activateRecord();
    void newRecord();
    void inspectWorldObject(const Record &record);
    void openGenerator(const QString &kind);
    bool closeGeneratorWindows();
    void inspectImage(const Record &record);
    void useTextureReference(const QString &resourcePath);
    void editTextureSet(const QString &materialPath = {}, const QString &albedoPath = {},
            const QString &model = {}, const QString &kind = {}, const QString &surface = {});
    bool closeMaterialEditors();
    QString editedFormsSettingsKey() const;
    void readEditedForms();
    void rememberEdit(const QString &path, const QString &before, const QString &after);
    void showObjectWindow();
    void showTextureLab();
    void showEnvironment(const QString &path = {});
    QJsonArray environments() const;
    QJsonArray regionObjectAssets() const;
    void showWorldspaces(bool onlyIfEmpty = false);
    void showCellView(const QString &preferred = {});
    bool showTerrainCell(const QString &level, int x, int z, double size, const QString &name, const QRectF &frame = {});
    void openTerrainMaterial(const QJsonObject &context);
    void clearTerrainPreview();
    void showWarnings();
    void runProjectCheck(const QString &check);
    void ensureRegionEditor();
    void showRegions();
    void showRenderWindow();
    void editRecord(const QString &type, const QJsonObject &data, const QString &path, const QString &revision);
    void saveRecord(QJsonObject draft, const QString &fileName);
    bool recordDirty() const;
    QList<QPointer<QWidget>> modifiedEditors();
    void buildPlayToolbar();
    void requestPlay(bool current, const QJsonObject &spawn = {}, bool restart = false);
    GameLaunchController game_{this};
    std::optional<GameLaunchController::Request> playAfterSave_;
    void saveAll(bool closeAfter = false);
    void saveNextEditor();
    void finishSaveAll(bool ok, const QString &reason);
    void resetRecord();
    void restoreRecord(bool undo);
    void setBusy(bool busy, const QString &message = {});
    void updateActions();
    void showError(const QJsonObject &response);
    const Record *selectedRecord() const;

    WorkspacePaths paths_;
    ContentBridge bridge_;
    QHash<QString, WindowPlacement> windowLayout_;
    QTimer layoutSave_;
    QVariantMap editedForms_;
    bool restoringLayout_ = true;
    bool closingLayout_ = false;
    bool savingAll_ = false;
    bool saveAgain_ = false;
    bool closeAfterSave_ = false;
    bool recordSaving_ = false;
    KitSaveParticipant::SaveResult recordCompletion_;
    QList<QPointer<QWidget>> saveQueue_;
    QMetaObject::Connection savingEditorDestroyed_;
    QVector<Record> records_;
    QVector<RecordChange> history_;
    qsizetype historyPosition_ = 0;
    bool busy_ = false;
    QPointer<AssetImport::Job> importJob_;
    QStringList pendingLabFiles_;
    QStringList pendingLabExports_;
    bool refreshPending_ = false;
    QString currentType_;
    QString tableType_;
    QString preferredPath_;

    QTreeWidget *objects_;
    QHash<QString, QTreeWidgetItem *> nativeAudioCategories_;
    QTableView *table_;
    RecordTableModel *recordModel_;
    QHash<QString, QAction *> sceneTools_;
    QLineEdit *search_;
    QCheckBox *editedOnly_;
    QSplitter *objectSplitter_;
    QLabel *empty_;
    QLabel *count_;
    QLabel *project_;
    QLabel *objectCount_;
    QLabel *importStatus_;
    QPushButton *cancelImport_;
    QLabel *coordinates_;
    QWidget *objectWindow_;
    QWidget *recordContent_;
    AudioPreview *audioPreview_ = nullptr;
    QPointer<QDialog> recordDialog_;
    QPointer<EnvironmentDialog> environment_;
    QPointer<TextureLabDialog> textureLab_;
    QPointer<ImageInspectorDialog> imageInspector_;
    QHash<QString, QPointer<MaterialEditorDialog>> materialEditors_;
    QPointer<MaterialEditorDialog> terrainEditor_;
    QHash<QString, QPointer<GeneratorDialog>> generatorWindows_;
    QPointer<GeneratorDialog> assetPreview_;
    RecordSession recordSession_;
    CellView *cellView_ = nullptr;
    QPointer<WorldspaceDialog> worldspaces_;
    bool firstWorldRead_ = true;
    RenderWindow *renderer3D_ = nullptr;
    QAction *nativeCells_ = nullptr;
    QString nativeLevel_;
    RegionDialog *worldPreview_ = nullptr;
    RegionDialog *regionsWindow_ = nullptr;
    WarningsWindow *warnings_ = nullptr;
    QAction *openAction_;
    QAction *createWorldAction_;
    QAction *worldspacesAction_;
    QAction *refreshAction_;
    QAction *newAction_;
    QAction *editAction_;
    QAction *importAudioAction_;
    QAction *undoAction_;
    QAction *redoAction_;
    QAction *mountainGeneratorAction_;
};

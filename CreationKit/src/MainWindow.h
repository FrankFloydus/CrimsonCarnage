#pragma once

#include "AssetImport.h"
#include "ContentBridge.h"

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
class QTableWidget;
class QTreeWidget;
class QTreeWidgetItem;
class RegionDialog;
class RenderWindow;
class TextureLabDialog;
class WarningsWindow;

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

    struct Record {
        QString type;
        QString name;
        QString path;
        QJsonObject metadata;
    };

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
    void importLocalFiles(AssetImport::Kind kind, const QStringList &files);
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
    void editTextureSet(const QString &materialPath = {}, const QString &albedoPath = {});
    bool closeMaterialEditors();
    QString editedFormsSettingsKey() const;
    void readEditedForms();
    void rememberEdit(const QString &path, const QString &before, const QString &after);
    void showObjectWindow();
    void showTextureLab();
    void showCellView();
    void showWarnings();
    void runProjectCheck(const QString &check);
    void showRegions();
    void showRenderWindow();
    void editRecord(const QString &type, const QJsonObject &data, const QString &path, const QString &revision);
    void saveRecord(QJsonObject draft, const QString &fileName);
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
    QVector<Record> records_;
    QVector<RecordChange> history_;
    qsizetype historyPosition_ = 0;
    bool busy_ = false;
    bool importCancelled_ = false;
    QByteArray importDiagnostics_;
    QPointer<QProcess> importProcess_;
    QString currentType_;
    QString tableType_;
    QString preferredPath_;

    QTreeWidget *objects_;
    QHash<QString, QTreeWidgetItem *> nativeAudioCategories_;
    QTableWidget *table_;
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
    QPointer<TextureLabDialog> textureLab_;
    QPointer<ImageInspectorDialog> imageInspector_;
    QHash<QString, QPointer<MaterialEditorDialog>> materialEditors_;
    QHash<QString, QPointer<GeneratorDialog>> generatorWindows_;
    QPointer<GeneratorDialog> assetPreview_;
    RecordSession recordSession_;
    CellView *cellView_ = nullptr;
    RenderWindow *renderer3D_ = nullptr;
    RegionDialog *worldPreview_ = nullptr;
    RegionDialog *regionsWindow_ = nullptr;
    WarningsWindow *warnings_ = nullptr;
    QAction *openAction_;
    QAction *refreshAction_;
    QAction *newAction_;
    QAction *editAction_;
    QAction *importAudioAction_;
    QAction *undoAction_;
    QAction *redoAction_;
    QAction *mountainGeneratorAction_;
};

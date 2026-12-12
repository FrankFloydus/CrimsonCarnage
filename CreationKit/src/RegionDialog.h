#pragma once

#include "ContentBridge.h"

#include <QDialog>
#include <QJsonArray>

class QCheckBox;
class QComboBox;
class QDoubleSpinBox;
class QKeyEvent;
class QLabel;
class QLineEdit;
class QListWidget;
class QPushButton;
class QShortcut;
class QSlider;
class QSpinBox;
class QTimeEdit;
class PreviewViewport;

class RegionDialog final : public QDialog {
public:
    enum class Mode { Scene, RegionMap };

    explicit RegionDialog(const WorkspacePaths &paths, QWidget *parent = nullptr, Mode mode = Mode::Scene);
    ~RegionDialog() override;
    void showInRenderWindow();
    void showCellInRenderWindow(const QString &level, int worldX, int worldZ, double size);
    void focusRegion(const QString &id);
    void focusLevel(const QString &path);

    void reject() override;

protected:
    bool event(QEvent *event) override;
    bool eventFilter(QObject *watched, QEvent *event) override;
    void keyPressEvent(QKeyEvent *event) override;

private:
    void buildUi();
    void loadCatalogues();
    void openLevel();
    void receiveLevel(const QJsonObject &response, bool saveOperation);
    void saveRegions();
    bool confirmDiscard();
    void rebuildRegionList(const QString &preferred = {});
    void selectRegion(int index);
    void addRegion();
    void removeRegion();
    void editField(const QString &key, const QJsonValue &value);
    void refreshActions();

    PreviewViewport *previewViewport() const;
    bool previewIsRendering() const;
    void startPreview();
    void stopPreview();
    void failPreview(const QString &message);
    void pollPreview();
    void syncPreviewWindow();
    void releasePreviewInput();
    bool requestPreview(const QString &action, QJsonObject data = {});
    void dispatchOverlay();
    QJsonObject previewEnvironment() const;
    void beginDrawing();
    void readDraft(const QJsonObject &draft);
    void cancelDrawing();

    WorkspacePaths paths_;
    WorkspacePaths storePaths_;
    Mode mode_;
    ContentBridge catalogBridge_;
    ContentBridge storeBridge_;
    QList<QWidget *> regionFields_;
    QJsonArray regions_;
    QString loadedLevel_;
    QString requestedLevel_;
    QString revision_;
    QString drawingId_;
    bool loading_ = true;
    bool contentReady_ = false;
    bool storeReady_ = false;
    bool dirty_ = false;
    bool saving_ = false;
    bool populating_ = false;

    QProcess previewProcess_;
    std::unique_ptr<QTemporaryDir> previewSession_;
    QTimer previewPoll_;
    QTimer previewTimeout_;
    QTimer environmentDelay_;
    QJsonObject pendingFocus_;
    QJsonObject openedCell_;
    QString previewAction_;
    QByteArray diagnostics_;
    quintptr previewWindow_ = 0;
    qint64 requestId_ = 0;
    qint64 draftRevision_ = -1;
    qint64 selectionRevision_ = -1;
    qint64 focusRevision_ = -1;
    bool previewReady_ = false;
    bool closingPreview_ = false;
    bool overlayDirty_ = false;
    bool environmentDirty_ = false;
    bool releasePending_ = false;
    bool previewRendering_ = true;

    QWidget *previewToolbar_ = nullptr;
    PreviewViewport *mapViewport_ = nullptr;
    QComboBox *level_ = nullptr;
    QListWidget *list_ = nullptr;
    QLineEdit *name_ = nullptr;
    QComboBox *climate_ = nullptr;
    QComboBox *weather_ = nullptr;
    QCheckBox *enabled_ = nullptr;
    QComboBox *environmentSource_ = nullptr;
    QWidget *localEnvironment_ = nullptr;
    QCheckBox *sceneTime_ = nullptr;
    QSlider *timeOfDay_ = nullptr;
    QTimeEdit *timeValue_ = nullptr;
    QComboBox *previewWeather_ = nullptr;
    QSpinBox *priority_ = nullptr;
    QDoubleSpinBox *falloff_ = nullptr;
    QDoubleSpinBox *minHeight_ = nullptr;
    QDoubleSpinBox *maxHeight_ = nullptr;
    QLabel *boundary_ = nullptr;
    QLabel *status_ = nullptr;
    QLabel *mapStatus_ = nullptr;
    QPushButton *add_ = nullptr;
    QPushButton *remove_ = nullptr;
    QPushButton *draw_ = nullptr;
    QPushButton *undo_ = nullptr;
    QPushButton *clear_ = nullptr;
    QPushButton *finish_ = nullptr;
    QPushButton *cancel_ = nullptr;
    QPushButton *reset_ = nullptr;
    QPushButton *reload_ = nullptr;
    QPushButton *save_ = nullptr;
    QShortcut *undoShortcut_ = nullptr;
    QShortcut *finishShortcut_ = nullptr;
};

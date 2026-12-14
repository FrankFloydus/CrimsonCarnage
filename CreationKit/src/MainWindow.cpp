#include "MainWindow.h"
#include "NativePlay.h"
#include "PreviewViewport.h"

#include "Appearance.h"
#include "AudioPreview.h"
#include "AudioRecordDialog.h"
#include "CellView.h"
#include "ClimateDialog.h"
#include "EnvironmentDialog.h"
#include "GeneratorDialog.h"
#include "ImageInspectorDialog.h"
#include "ImagePreview.h"
#include "MaterialThumbnails.h"
#include "MaterialEditorDialog.h"
#include "PreviewWeatherToolBar.h"
#include "RegionDialog.h"
#include "RenderWindow.h"
#include "SoundDialog.h"
#include "TextureLabDialog.h"
#include "WeatherDialog.h"
#include "WarningsWindow.h"
#include "WorldspaceDialog.h"

#include <QAbstractSpinBox>
#include <QAction>
#include <QApplication>
#include <QCheckBox>
#include <QClipboard>
#include <QComboBox>
#include <QContextMenuEvent>
#include <QCryptographicHash>
#include <QCloseEvent>
#include <QCursor>
#include <QDir>
#include <QDrag>
#include <QDragEnterEvent>
#include <QDropEvent>
#include <QFile>
#include <QFileDialog>
#include <QFileInfo>
#include <QHeaderView>
#include <QHBoxLayout>
#include <QJsonArray>
#include <QJsonDocument>
#include <QLabel>
#include <QLineEdit>
#include <QLocale>
#include <QMenu>
#include <QMenuBar>
#include <QMessageBox>
#include <QProgressDialog>
#include <QScrollBar>
#include <memory>
#include <QMimeData>
#include <QPushButton>
#include <QScreen>
#include <QSettings>
#include <QSet>
#include <QSignalBlocker>
#include <QSplitter>
#include <QStatusBar>
#include <QStyle>
#include <QPainter>
#include <QStyledItemDelegate>
#include <QTableView>
#include <QToolBar>
#include <QToolButton>
#include <QTreeWidget>
#include <QTreeWidgetItemIterator>
#include <utility>
#include <QVBoxLayout>
#include <QUrl>

#include <algorithm>
#include <optional>

namespace {

constexpr auto climateType = "Climate";
constexpr auto environmentType = "Environment";
constexpr auto weatherType = "Weather";
constexpr auto soundType = "Sound Descriptor";
constexpr auto clipType = "Sound Clip";
constexpr auto vegetationType = "Vegetation";
constexpr auto staticType = "Static";
constexpr auto worldObjectsType = "World Objects";
constexpr auto imageType = "Image";
constexpr auto textureType = "Texture";
constexpr auto materialType = "Material";
constexpr auto sidebarSettingsKey = "object_window/sidebar";
constexpr auto editedOnlySettingsKey = "object_window/edited_only";
constexpr auto presetFolder = "res://addons/dynamic_sky/presets/";
constexpr auto soundFolder = "res://data/audio/descriptors/";
constexpr int objectCategoryRole = Qt::UserRole + 1;

constexpr auto descriptorType = "World Sound Descriptor";
constexpr auto musicType = "Music Type";
constexpr auto reverbType = "Reverb Profile";
constexpr auto acousticType = "Acoustic Space";
constexpr auto weatherLayerType = "Weather Sound Layer";

QString nativeAudioFolder(const QString &type) {
    static const QHash<QString, QString> folders {
        {QString::fromLatin1(descriptorType), QStringLiteral("sound_descriptors")},
        {QString::fromLatin1(musicType), QStringLiteral("music_types")},
        {QString::fromLatin1(reverbType), QStringLiteral("reverb_profiles")},
        {QString::fromLatin1(acousticType), QStringLiteral("acoustic_spaces")},
        {QString::fromLatin1(weatherLayerType), QStringLiteral("weather_layers")}
    };
    const QString folder = folders.value(type);
    return folder.isEmpty() ? QString() : QStringLiteral("res://data/audio/") + folder + u'/';
}

bool isImageRecord(const QString &type) {
    return type == QString::fromLatin1(imageType) || type == QString::fromLatin1(textureType);
}

bool isMaterialRecord(const QString &type) {
    return type == QString::fromLatin1(materialType);
}

bool canDuplicateRecord(const QString &type) {
    return type == QString::fromLatin1(weatherType) || type == QString::fromLatin1(climateType) ||
            type == QString::fromLatin1(soundType) || !nativeAudioFolder(type).isEmpty() || isMaterialRecord(type);
}

std::optional<AssetImport::Kind> importKindForCategory(const QString &type) {
    if (type == QString::fromLatin1(clipType)) {
        return AssetImport::Kind::SoundClip;
    }
    if (type == QString::fromLatin1(imageType)) {
        return AssetImport::Kind::Image;
    }
    if (type == QString::fromLatin1(textureType)) {
        return AssetImport::Kind::Texture;
    }
    return std::nullopt;
}

QString importRecordType(AssetImport::Kind kind) {
    switch (kind) {
        case AssetImport::Kind::SoundClip: return QString::fromLatin1(clipType);
        case AssetImport::Kind::Image: return QString::fromLatin1(imageType);
        case AssetImport::Kind::Texture: return QString::fromLatin1(textureType);
    }
    return {};
}

QString importTitle(AssetImport::Kind kind) {
    switch (kind) {
        case AssetImport::Kind::SoundClip: return MainWindow::tr("Import Sound Clips");
        case AssetImport::Kind::Image: return MainWindow::tr("Import Images");
        case AssetImport::Kind::Texture: return MainWindow::tr("Import Textures");
    }
    return MainWindow::tr("Import Files");
}

bool isWorldObjectRecord(const QString &type) {
    return type == QString::fromLatin1(vegetationType) || type == QString::fromLatin1(staticType);
}

constexpr int previewSide = 28;

QJsonObject thumbnailMetadata(const RecordTableModel::Record &record) {
    if (isImageRecord(record.type)) {
        return {{"albedo", record.path}};
    }
    if (record.metadata.contains("albedo") || record.metadata.contains("albedo_color")) {
        return record.metadata;
    }
    return MaterialThumbnails::instance().lookup(record.path);
}

class PreviewDelegate final : public QStyledItemDelegate {
public:
    using QStyledItemDelegate::QStyledItemDelegate;

    void paint(QPainter *painter, const QStyleOptionViewItem &option, const QModelIndex &index) const override {
        QStyledItemDelegate::paint(painter, option, index);
        const auto *model = static_cast<const RecordTableModel *>(index.model());
        if (!model->previews() || index.column() != RecordTableModel::PreviewColumn) {
            return;
        }
        const auto *record = model->record(index.row());
        if (!record) {
            return;
        }
        const auto icon = MaterialThumbnails::instance().icon(thumbnailMetadata(*record));
        QRect square(0, 0, previewSide, previewSide);
        square.moveCenter(option.rect.center());
        if (icon.isNull()) {
            painter->fillRect(square, option.palette.alternateBase());
            painter->save();
            painter->setPen(option.palette.mid().color());
            painter->drawRect(square.adjusted(0, 0, -1, -1));
            const int y = square.top() + previewSide / 2;
            painter->drawLine(square.left() + 6, y, square.left() + previewSide - 6, y);
            painter->restore();
        } else {
            icon.paint(painter, square);
        }
    }
};

class RecordTable final : public QTableView {
public:
    explicit RecordTable(QWidget *parent) : QTableView(parent), records(new RecordTableModel(this)) {
        setModel(records);
        setItemDelegate(new PreviewDelegate(this));
        auto &service = MaterialThumbnails::instance();
        connect(&service, &MaterialThumbnails::ready, this, [this](const QString &path) {
            if (pendingPreview_.isValid() && pendingPreview_.data(RecordTableModel::PathRole) == path) {
                const QModelIndex index = pendingPreview_;
                pendingPreview_ = QModelIndex{};
                if (isVisible() && currentIndex() == index) {
                    preview(index);
                }
            }
            if (visible_.contains(path)) {
                viewport()->update();
            }
        });
        connect(&service, &MaterialThumbnails::iconReady, this, [this](const QString &albedo) {
            if (visible_.contains(albedo)) {
                viewport()->update();
            }
        });
        connect(&service, &MaterialThumbnails::invalidated, viewport(), qOverload<>(&QWidget::update));
        connect(this, &QTableView::clicked, this, [this](const QModelIndex &index) {
            pendingPreview_ = QModelIndex{};
            if (records->previews() && index.column() == RecordTableModel::PreviewColumn) {
                preview(index);
            }
        });
        horizontalHeader()->setSectionsClickable(true);
        horizontalHeader()->setSectionResizeMode(QHeaderView::Interactive);
        horizontalHeader()->setMinimumSectionSize(45);
        connect(horizontalHeader(), &QHeaderView::sectionResized, this, [this](int column) {
            if (!configuring && column == 0) {
                fitName = false;
            }
        });
    }

    void saveColumns(const QString &category) const {
        if (category.isEmpty()) {
            return;
        }
        QSettings settings;
        settings.beginGroup("recordColumns/v1/" + category);
        settings.setValue("header", horizontalHeader()->saveState());
        settings.setValue("fitName", fitName);
        settings.setValue("count", records->columnCount());
    }

    void restoreColumns(const QString &category) {
        QSettings settings;
        settings.beginGroup("recordColumns/v1/" + category);
        auto *header = horizontalHeader();
        fitName = true;
        if (settings.value("count").toInt() == records->columnCount() && header->restoreState(settings.value("header").toByteArray())) {
            fitName = settings.value("fitName", true).toBool();
        } else {
            header->moveSection(header->visualIndex(0), 0);
            if (records->previews()) {
                header->moveSection(header->visualIndex(RecordTableModel::PreviewColumn), 0);
            }
            header->setSortIndicator(0, Qt::AscendingOrder);
        }
        header->setStretchLastSection(false);
        header->setSectionResizeMode(QHeaderView::Interactive);
        configuring = false;
        fitNameColumn();
    }

    bool configuring = false;
    bool fitName = true;

    void fitNameColumn() {
        if (configuring || !fitName || !records->columnCount()) {
            return;
        }
        configuring = true;
        const int room = viewport()->width() - (horizontalHeader()->length() - columnWidth(0));
        setColumnWidth(0, qMax(170, room));
        configuring = false;
    }

    void resizeEvent(QResizeEvent *event) override {
        QTableView::resizeEvent(event);
        fitNameColumn();
    }

    RecordTableModel *const records;
    QString project;
    std::function<void(int, const QPoint &)> recordMenuRequested;
    std::function<bool(const QStringList &)> canImportFiles;
    std::function<void(const QStringList &)> filesDropped;

protected:
    void paintEvent(QPaintEvent *event) override {
        visible_.clear();
        QStringList paths;
        const int column = RecordTableModel::PreviewColumn;
        if (records->previews() && columnViewportPosition(column) < viewport()->width()
                && columnViewportPosition(column) + columnWidth(column) > 0) {
            for (int row = rowAt(0); row >= 0 && row < records->rowCount()
                    && rowViewportPosition(row) < viewport()->height(); ++row) {
                const auto *item = records->record(row);
                visible_.insert(item->path);
                if (isMaterialRecord(item->type)) {
                    if (!item->metadata.contains("albedo") && !item->metadata.contains("albedo_color")) {
                        paths.append(item->path);
                    }
                    visible_.insert(thumbnailMetadata(*item).value("albedo").toString());
                }
            }
        }
        MaterialThumbnails::instance().setVisiblePaths(this, paths);
        QTableView::paintEvent(event);
    }

    void hideEvent(QHideEvent *event) override {
        visible_.clear();
        MaterialThumbnails::instance().setVisiblePaths(this, {});
        pendingPreview_ = QModelIndex{};
        QTableView::hideEvent(event);
    }

    void contextMenuEvent(QContextMenuEvent *event) override {
        const QPoint point = viewport()->mapFromGlobal(event->globalPos());
        const QModelIndex index = event->reason() == QContextMenuEvent::Keyboard ? currentIndex() : indexAt(point);
        const QPoint global = event->reason() == QContextMenuEvent::Keyboard ?
                viewport()->mapToGlobal(index.isValid() ? visualRect(index).center() : QPoint(8, 8)) : event->globalPos();
        if (recordMenuRequested) {
            recordMenuRequested(index.isValid() ? index.row() : -1, global);
        }
        event->accept();
    }

    void startDrag(Qt::DropActions) override {
        if (selectionModel()->selectedRows().size() > 1) return;
        auto *drag = records->createDrag(this, currentIndex());
        if (!drag) {
            return;
        }
        QPointer<RenderWindow> render = RenderWindow::instance();
        if (render) {
            render->beginObjectDrag(currentIndex().data(RecordTableModel::TypeRole).toString(),
                    currentIndex().data(RecordTableModel::PathRole).toString());
        }
        drag->exec(Qt::CopyAction, Qt::CopyAction);
        if (render) {
            render->endObjectDrag();
        }
    }
    void dragEnterEvent(QDragEnterEvent *event) override { updateFileDrop(event); }
    void dragMoveEvent(QDragMoveEvent *event) override { updateFileDrop(event); }

    void dropEvent(QDropEvent *event) override {
        const QStringList paths = localFiles(event->mimeData());
        if (!event->possibleActions().testFlag(Qt::CopyAction) || !canImportFiles || !canImportFiles(paths) || !filesDropped) {
            event->ignore();
            return;
        }
        event->setDropAction(Qt::CopyAction);
        event->accept();
        filesDropped(paths);
    }

private:
    QSet<QString> visible_;
    QPersistentModelIndex pendingPreview_;

    void preview(const QModelIndex &index) {
        const auto *record = records->record(index.row());
        if (!record) {
            return;
        }
        const auto metadata = thumbnailMetadata(*record);
        if (metadata.isEmpty() && MaterialThumbnails::instance().configured()) {
            pendingPreview_ = index;
            MaterialThumbnails::instance().request(record->path);
            return;
        }
        const QString title = isMaterialRecord(record->type) ? tr("%1 - Albedo").arg(record->name) : record->name;
        ImagePreview::openWindow(this, title, project, metadata.value("albedo").toString(),
                MaterialThumbnails::baseColor(metadata.value("albedo_color").toArray()));
    }

    static QStringList localFiles(const QMimeData *data) {
        QStringList files;
        if (!data || !data->hasUrls() || data->hasFormat(QStringLiteral("application/x-dread-origin-asset"))) {
            return files;
        }
        for (const QUrl &url : data->urls()) {
            if (url.isLocalFile() && url.host().isEmpty()) {
                files.append(url.toLocalFile());
            }
        }
        return files;
    }

    void updateFileDrop(QDropEvent *event) const {
        if (event->possibleActions().testFlag(Qt::CopyAction) && canImportFiles && canImportFiles(localFiles(event->mimeData()))) {
            event->setDropAction(Qt::CopyAction);
            event->accept();
        } else {
            event->ignore();
        }
    }
};

QString revisionFor(const QString &project, const QString &path) {
    if (!path.startsWith(QStringLiteral("res://"))) {
        return {};
    }
    QFile file(QDir(project).filePath(path.mid(6)));
    QCryptographicHash hasher(QCryptographicHash::Sha256);
    return file.open(QIODevice::ReadOnly) && hasher.addData(&file) ? QString::fromLatin1(hasher.result().toHex()) : QString();
}


QPoint visiblePosition(const QWidget &window, const QScreen *screen, const QPoint &desired) {
    if (!screen) {
        return desired;
    }
    const QRect bounds = screen->availableGeometry();
    const QSize size = window.frameSize();
    return {qBound(bounds.left(), desired.x(), qMax(bounds.left(), bounds.x() + bounds.width() - size.width())),
            qBound(bounds.top(), desired.y(), qMax(bounds.top(), bounds.y() + bounds.height() - size.height()))};
}

constexpr auto layoutGroup = "window_layout/v1";
constexpr auto layoutProperty = "dreadKitLayoutKey";

const QString mainLayoutKey = QStringLiteral("main");
const QString objectLayoutKey = QStringLiteral("objects");
const QString cellLayoutKey = QStringLiteral("cells");
const QString render3DLayoutKey = QStringLiteral("render");
const QString regionLayoutKey = QStringLiteral("regions");
const QString textureLayoutKey = QStringLiteral("texture_lab");
const QString warningsLayoutKey = QStringLiteral("warnings");

QScreen *screenUnderCursor() {
    if (QScreen *screen = QGuiApplication::screenAt(QCursor::pos())) {
        return screen;
    }
    return QGuiApplication::primaryScreen();
}

QScreen *screenWithName(const QString &name) {
    for (QScreen *screen : QGuiApplication::screens()) {
        if (screen->name() == name) {
            return screen;
        }
    }
    return nullptr;
}

bool hasVisibleTitleBar(const QWidget &window) {
    const QRect frame = window.frameGeometry();
    const QPoint titleBar = frame.topLeft() + QPoint(qMin(40, frame.width() / 2), 14);
    for (QScreen *screen : QGuiApplication::screens()) {
        if (screen->availableGeometry().contains(titleBar)) {
            return true;
        }
    }
    return false;
}

void centerOnScreen(QWidget &window, QScreen *screen) {
    if (!screen) {
        return;
    }
    const Qt::WindowStates state = window.windowState() & (Qt::WindowMaximized | Qt::WindowFullScreen);
    window.setWindowState(Qt::WindowNoState);
    const QRect bounds = screen->availableGeometry();
    window.setScreen(screen);
    window.resize(window.size().boundedTo(bounds.size()));
    const QPoint desired = bounds.center() - QPoint(window.width() / 2, window.height() / 2);
    window.move(visiblePosition(window, screen, desired));
    window.setWindowState(state);
}

QTreeWidgetItem *category(QTreeWidgetItem *parent, const QString &name, const QString &type) {
    auto *item = new QTreeWidgetItem(parent, {name});
    item->setData(0, Qt::UserRole, type);
    item->setIcon(0, Appearance::recordIcon(type));
    return item;
}


}

MainWindow::MainWindow(WorkspacePaths paths) : paths_(std::move(paths)) {
    MaterialThumbnails::instance().configure(paths_);
    buildUi();
    resize(960, 620);
    setMinimumSize(620, 110);
    setWindowTitle(tr("Dread Creation Kit"));

    layoutSave_.setSingleShot(true);
    layoutSave_.setInterval(250);
    connect(&layoutSave_, &QTimer::timeout, this, &MainWindow::saveWindowLayout);
    connect(qApp, &QCoreApplication::aboutToQuit, this, [this] {
        if (!closingLayout_) {
            captureVisibleLayout();
            saveWindowLayout();
        }
    });
    readWindowLayout();
    restoreWindowPlacement(*renderer3D_, render3DLayoutKey);
    watchWindow(*renderer3D_, render3DLayoutKey);
    restoreState(QSettings().value(QStringLiteral("previewWeather/toolbarLayout")).toByteArray());
    readEditedForms();
    QSettings settings;
    {
        const QSignalBlocker block(editedOnly_);
        editedOnly_->setChecked(settings.value(QString::fromLatin1(editedOnlySettingsKey), false).toBool());
    }
    objectSplitter_->restoreState(settings.value(QString::fromLatin1(sidebarSettingsKey)).toByteArray());
    watchWindow(*this, mainLayoutKey);
    watchWindow(*objectWindow_, objectLayoutKey);
    watchWindow(*warnings_, warningsLayoutKey);
    refresh();
}

void MainWindow::showWorkspace() {
    if (restoreWindowPlacement(*this, mainLayoutKey)) {
        show();
    } else {
        centerOnScreen(*this, screenUnderCursor());
        showMaximized();
    }
    Appearance::applyTitleBarTheme(*this);
    QTimer::singleShot(0, this, &MainWindow::restoreOpenWindows);
}

void MainWindow::readWindowLayout() {
    QSettings settings;
    settings.beginGroup(QString::fromLatin1(layoutGroup));
    for (const QString &key : settings.childGroups()) {
        settings.beginGroup(key);
        windowLayout_.insert(key, {settings.value(QStringLiteral("geometry")).toByteArray(),
                                   settings.value(QStringLiteral("screen")).toString(),
                                   settings.value(QStringLiteral("open"), false).toBool()});
        settings.endGroup();
    }
}

void MainWindow::saveWindowLayout() const {
    QSettings settings;
    static_cast<RecordTable *>(table_)->saveColumns(tableType_);
    settings.setValue(QString::fromLatin1(sidebarSettingsKey), objectSplitter_->saveState());
    settings.setValue(QStringLiteral("previewWeather/toolbarLayout"), saveState());
    settings.beginGroup(QString::fromLatin1(layoutGroup));
    for (auto entry = windowLayout_.cbegin(); entry != windowLayout_.cend(); ++entry) {
        settings.beginGroup(entry.key());
        settings.setValue(QStringLiteral("geometry"), entry->geometry);
        settings.setValue(QStringLiteral("screen"), entry->screen);
        settings.setValue(QStringLiteral("open"), entry->open);
        settings.endGroup();
    }
    settings.sync();
}

void MainWindow::watchWindow(QWidget &window, const QString &key) {
    window.setProperty(layoutProperty, key);
    window.installEventFilter(this);
}

void MainWindow::rememberWindow(QWidget &window, bool open) {
    const QString key = window.property(layoutProperty).toString();
    if (!key.isEmpty()) {
        windowLayout_.insert(key, {window.saveGeometry(), window.screen() ? window.screen()->name() : QString(), open});
    }
}

void MainWindow::captureVisibleLayout() {
    QList<QWidget *> windows{
        this, objectWindow_, cellView_, renderer3D_, regionsWindow_, textureLab_.data(), warnings_
    };
    if (worldPreview_) {
        windows.append(worldPreview_->previewTools());
    }
    for (QWidget *window : windows) {
        if (window && !window->isHidden()) {
            rememberWindow(*window, true);
        }
    }
}

bool MainWindow::restoreWindowPlacement(QWidget &window, const QString &key) const {
    const auto saved = windowLayout_.constFind(key);
    if (saved == windowLayout_.cend() || saved->geometry.isEmpty() || !window.restoreGeometry(saved->geometry)) {
        return false;
    }
    QScreen *savedScreen = saved->screen.isEmpty() ? nullptr : screenWithName(saved->screen);
    if ((!saved->screen.isEmpty() && !savedScreen) || !hasVisibleTitleBar(window)) {
        centerOnScreen(window, savedScreen ? savedScreen : screenUnderCursor());
    }
    return true;
}

void MainWindow::restoreOpenWindows() {
    if (closingLayout_) {
        return;
    }
    if (!windowLayout_.contains(objectLayoutKey) || windowLayout_.value(objectLayoutKey).open) {
        showObjectWindow();
    }
    if (!paths_.project.isEmpty()) {
        if (windowLayout_.value(cellLayoutKey).open) {
            showCellView();
        }
        if (windowLayout_.value(regionLayoutKey).open) {
            showRegions();
        }
        if (windowLayout_.value(textureLayoutKey).open) {
            showTextureLab();
        }
    }
    if (windowLayout_.value(warningsLayoutKey).open) {
        showWarnings();
    }
    restoringLayout_ = false;
    captureVisibleLayout();
}

void MainWindow::presentToolWindow(QWidget &window) {
    if (!window.isVisible()) {
        window.setWindowModality(Qt::NonModal);
        window.show();
        Appearance::applyTitleBarTheme(window);
    }
    if (!restoringLayout_) {
        window.raise();
        window.activateWindow();
    }
}

bool MainWindow::eventFilter(QObject *watched, QEvent *event) {
    if (!restoringLayout_ && !closingLayout_) {
        if (auto *window = qobject_cast<QWidget *>(watched)) {
            switch (event->type()) {
            case QEvent::Hide:
                if (!event->spontaneous() && window->isHidden()) {
                    if (window == renderer3D_) {
                        clearTerrainPreview();
                    }
                    rememberWindow(*window, false);
                    layoutSave_.start();
                }
                break;
            case QEvent::Show:
            case QEvent::Move:
            case QEvent::Resize:
            case QEvent::WindowStateChange:
                if (!window->isHidden()) {
                    rememberWindow(*window, true);
                    layoutSave_.start();
                }
                break;
            default:
                break;
            }
        }
    }
    return QMainWindow::eventFilter(watched, event);
}

void MainWindow::buildUi() {
    auto *file = menuBar()->addMenu(tr("&File"));
    file->setToolTipsVisible(true);
    openAction_ = file->addAction(tr("&Open Project..."), QKeySequence::Open, this, &MainWindow::openProject);
    auto *saveProject = file->addAction(tr("&Save All"), QKeySequence::Save, this, [this] { saveAll(); });
    saveProject->setObjectName(QStringLiteral("projectSaveAll"));
    saveProject->setShortcutContext(Qt::ApplicationShortcut);
    saveProject->setAutoRepeat(false);
    saveProject->setIcon(style()->standardIcon(QStyle::SP_DialogSaveButton));
    saveProject->setToolTip(tr("Save all edited records, materials, environments, terrain, objects and regions (Ctrl+S)."));
    createWorldAction_ = file->addAction(tr("New &Worldspace..."), this, [this] { showWorldspaces(); });
    createWorldAction_->setIcon(Appearance::recordIcon(QStringLiteral("World")));
    createWorldAction_->setToolTip(tr("Create a new world with a terrain grid and a palette of materials."));
    importAudioAction_ = file->addAction(tr("&Import Sound Clips..."), this, [this] { browseImport(AssetImport::Kind::SoundClip); });
    importAudioAction_->setToolTip(tr("Copy WAV, OGG or MP3 files into the game and import them in Godot."));
    file->addSeparator();
    auto *validate = file->addAction(tr("&Validate Loaded Data"), this, [this] { runProjectCheck(QStringLiteral("all")); });
    validate->setToolTip(tr("Check names, locations, dependencies and the Object Window catalogue in the current project."));
    auto *checks = file->addMenu(tr("Project Checks"));
    checks->setToolTipsVisible(true);
    const auto addCheck = [this, checks](const QString &label, const QString &id, const QString &help) {
        auto *action = checks->addAction(label, this, [this, id] { runProjectCheck(id); });
        action->setToolTip(help);
    };
    addCheck(tr("Names and Locations"), QStringLiteral("naming"), tr("Check file names and record folders against the project conventions."));
    addCheck(tr("Missing Dependencies"), QStringLiteral("dependencies"), tr("Check native paths, UIDs, import scripts and glTF links."));
    addCheck(tr("Catalogue Integrity"), QStringLiteral("catalogue"), tr("Verify that Godot can load the published records displayed in the Object Window."));
    file->addSeparator();
    file->addAction(tr("E&xit"), QKeySequence::Quit, this, &QWidget::close);

    auto *editMenu = menuBar()->addMenu(tr("&Edit"));
    undoAction_ = editMenu->addAction(tr("&Undo"), QKeySequence::Undo, this, [this] { restoreRecord(true); });
    redoAction_ = editMenu->addAction(tr("&Redo"), QKeySequence::Redo, this, [this] { restoreRecord(false); });
    editMenu->addSeparator();
    newAction_ = editMenu->addAction(tr("&New Climate..."), QKeySequence::New, this, &MainWindow::newRecord);
    editAction_ = editMenu->addAction(tr("&Edit Record..."), this, &MainWindow::activateRecord);
    editMenu->addSeparator();
    auto *preferences = editMenu->addAction(tr("&Preferences..."), this, [this] { Appearance::showPreferences(this); });
    preferences->setObjectName(QStringLiteral("editPreferences"));
    preferences->setToolTip(tr("Choose Fusion Dark or Windows Light for the entire Creation Kit."));
    auto *viewMenu = menuBar()->addMenu(tr("&View"));
    viewMenu->setToolTipsVisible(true);
    auto *objectAction = viewMenu->addAction(tr("&Object Window"), QKeySequence(QStringLiteral("F2")), this, &MainWindow::showObjectWindow);
    auto *renderAction = viewMenu->addAction(tr("&3D Render Window"), QKeySequence(QStringLiteral("F3")), this, &MainWindow::showRenderWindow);
    auto *cellAction = viewMenu->addAction(tr("&Cell View"), QKeySequence(QStringLiteral("F4")), this, [this] { showCellView(); });
    nativeCells_=viewMenu->addAction(tr("Crimson Cell Preview"));
    nativeCells_->setCheckable(true);
    nativeCells_->setToolTip(tr("Browse native exports in the Render Window. Turn off to edit terrain and objects."));
    connect(nativeCells_,&QAction::toggled,this,[this](bool enabled) {
        if(!enabled) {
            renderer3D_->closeRuntime();
            nativeLevel_.clear();
        } else {
            showCellView();
        }
    });
    auto *warningsAction = viewMenu->addAction(tr("&Warnings"), this, &MainWindow::showWarnings);
    warningsAction->setToolTip(tr("Open the report of project checks and failed project operations."));
    viewMenu->addSeparator();
    refreshAction_ = viewMenu->addAction(tr("&Refresh"), QKeySequence::Refresh, this, &MainWindow::refresh);
    connect(refreshAction_, &QAction::triggered, this, [] { MaterialThumbnails::instance().invalidate(); });
    auto *filterAction = viewMenu->addAction(tr("Focus &Filter"), QKeySequence::Find, this, [this] {
        showObjectWindow();
        search_->setFocus();
    });
    auto *worldMenu = menuBar()->addMenu(tr("&World"));
    worldMenu->setToolTipsVisible(true);
    worldspacesAction_ = worldMenu->addAction(tr("&Worldspaces..."), this, [this] { showWorldspaces(); });
    worldspacesAction_->setIcon(createWorldAction_->icon());
    worldspacesAction_->setToolTip(tr("Browse saved worlds, open a terrain grid in Cell View or create a new world."));
    auto *regions = worldMenu->addAction(tr("&Regions..."), this, &MainWindow::showRegions);
    regions->setToolTip(tr("Draw or paint areas, preview textures and objects, and edit regional weather. Save Regions publishes the result."));
    regions->setIcon(Appearance::recordIcon(QStringLiteral("Regions")));
    validate->setIcon(Appearance::recordIcon(QStringLiteral("Validate")));
    warningsAction->setIcon(Appearance::recordIcon(QStringLiteral("Warnings")));
    warningsAction->setToolTip(tr("Review validation results and project warnings."));

    auto *artMenu = menuBar()->addMenu(tr("&Art"));
    auto *textureLabAction = artMenu->addAction(tr("&Texture Lab..."), this, &MainWindow::showTextureLab);
    textureLabAction->setToolTip(tr("Generate and revise game textures with Codex, then inspect the texture as a tiled surface."));

    auto *tools = menuBar()->addMenu(tr("&Tools"));
    mountainGeneratorAction_ = tools->addAction(tr("&Mountain Generator..."), this, [this] {
        openGenerator(QStringLiteral("mountain"));
    });

    openAction_->setIcon(Appearance::recordIcon(QStringLiteral("Open")));
    newAction_->setIcon(Appearance::recordIcon(QStringLiteral("New")));
    editAction_->setIcon(Appearance::recordIcon(QString::fromLatin1(climateType)));
    undoAction_->setIcon(Appearance::recordIcon(QStringLiteral("Undo")));
    redoAction_->setIcon(Appearance::recordIcon(QStringLiteral("Redo")));
    refreshAction_->setIcon(Appearance::recordIcon(QStringLiteral("Refresh")));
    mountainGeneratorAction_->setIcon(Appearance::recordIcon(QStringLiteral("Mountain")));
    objectAction->setIcon(Appearance::recordIcon(QStringLiteral("Objects")));
    renderAction->setIcon(Appearance::recordIcon(QStringLiteral("Render")));
    cellAction->setIcon(Appearance::recordIcon(QStringLiteral("Cells")));
    objectAction->setToolTip(tr("Open the record browser and editor."));
    renderAction->setToolTip(tr("Show the selected terrain cell. Choose a cell in Cell View first."));
    cellAction->setToolTip(tr("Browse the level's streaming cells and region boundaries for weather and generated terrain."));

    auto *toolsBar = addToolBar(tr("Tools"));
    toolsBar->setObjectName(QStringLiteral("mainToolbar"));
    toolsBar->setMovable(false);
    toolsBar->setIconSize(QSize(16, 16));
    toolsBar->addAction(saveProject);
    // Mirror scene actions without registering their keyboard shortcuts in
    // unrelated windows. The scene keeps ownership of checked/enabled state.
    const auto sceneTool = [this, toolsBar](const QString &key, const QString &icon, const QString &title, bool toggle) {
        auto *action = toolsBar->addAction(Appearance::recordIcon(icon), title);
        action->setObjectName("main_" + key);
        action->setToolTip(title + tr(" — Open a cell in Cell View first."));
        action->setEnabled(false);
        action->setCheckable(toggle);
        sceneTools_.insert(key, action);
    };
    toolsBar->addAction(openAction_);
    toolsBar->addAction(createWorldAction_);
    sceneTool("terrainSaveAction", "SaveTerrain", tr("Save Terrain"), false);
    sceneTool("renderSaveRegions", "SaveRegions", tr("Save Regions"), false);
    toolsBar->addSeparator();
    toolsBar->addAction(undoAction_);
    toolsBar->addAction(redoAction_);
    toolsBar->addAction(refreshAction_);
    toolsBar->addSeparator();
    toolsBar->addAction(objectAction);
    toolsBar->addAction(renderAction);
    toolsBar->addAction(cellAction);
    toolsBar->addSeparator();
    sceneTool("terrainSculpt", "Landscape", tr("Landscape Edit Settings (H)"), true);
    sceneTool("terrainCellBorders", "Grid", tr("Cell Borders (B)"), true);
    toolsBar->addAction(regions);
    sceneTool("renderRegionOverlay", "RegionOverlay", tr("Region Overlay (R)"), true);
    toolsBar->addAction(mountainGeneratorAction_);
    textureLabAction->setIcon(Appearance::recordIcon(QStringLiteral("Texture")));
    toolsBar->addAction(textureLabAction);
    toolsBar->addSeparator();
    toolsBar->addAction(validate);
    toolsBar->addAction(warningsAction);
    buildPlayToolbar();
    addToolBar(Qt::TopToolBarArea, new PreviewWeatherToolBar(this));
    warnings_ = new WarningsWindow(this);
    renderer3D_ = new RenderWindow(this);

    setCentralWidget(new QWidget(this));
    objectWindow_ = new QWidget(this, Qt::Window);
    objectWindow_->setWindowTitle(tr("Object Window"));
    objectWindow_->setMinimumSize(590, 330);
    objectWindow_->resize(800, 475);
    auto *objectLayout = new QVBoxLayout(objectWindow_);
    objectLayout->setContentsMargins(0, 0, 0, 0);
    auto *splitter = new QSplitter(Qt::Horizontal, objectWindow_);
    splitter->setChildrenCollapsible(false);
    objectSplitter_ = splitter;
    objectLayout->addWidget(splitter, 1);
    objectCount_ = new QLabel(objectWindow_);
    objectCount_->setContentsMargins(8, 0, 8, 4);
    auto *objectFooter = new QHBoxLayout;
    objectFooter->setContentsMargins(0, 0, 8, 4);
    objectFooter->addWidget(objectCount_);
    objectFooter->addStretch();
    importStatus_ = new QLabel(objectWindow_);
    importStatus_->setObjectName(QStringLiteral("objectImportStatus"));
    importStatus_->hide();
    objectFooter->addWidget(importStatus_);
    cancelImport_ = new QPushButton(tr("Cancel Import"), objectWindow_);
    cancelImport_->setObjectName(QStringLiteral("objectCancelImport"));
    cancelImport_->setToolTip(tr("Stop the Godot import and keep the selected source files copied into the project."));
    cancelImport_->hide();
    objectFooter->addWidget(cancelImport_);
    objectLayout->addLayout(objectFooter);
    connect(cancelImport_, &QPushButton::clicked, this, [this] {
        if (importJob_) {
            cancelImport_->setEnabled(false);
            importStatus_->setText(tr("Cancelling import…"));
            importJob_->cancel();
        }
    });
    for (QAction *action : {undoAction_, redoAction_, newAction_, refreshAction_, filterAction}) {
        objectWindow_->addAction(action);
    }

    auto *sidebar = new QWidget(splitter);
    sidebar->setMinimumWidth(140);
    auto *sidebarLayout = new QVBoxLayout(sidebar);
    sidebarLayout->setContentsMargins(8, 8, 6, 8);
    sidebarLayout->setSpacing(6);
    objects_ = new QTreeWidget(sidebar);
    objects_->setObjectName(QStringLiteral("objectTree"));
    objects_->setAccessibleName(tr("Object categories"));
    objects_->setHeaderHidden(true);
    objects_->setIndentation(17);
    objects_->setIconSize(QSize(16, 16));
    objects_->setUniformRowHeights(true);
    sidebarLayout->addWidget(objects_, 1);

    auto *audio = new QTreeWidgetItem(objects_, {tr("Audio")});
    audio->setIcon(0, Appearance::recordIcon(QStringLiteral("Audio")));
    const auto nativeCategory = [this, audio](const char *type, const QString &name, const QString &tooltip) {
        const QString id = QString::fromLatin1(type);
        auto *item = category(audio, name, id);
        item->setToolTip(0, tooltip);
        item->setHidden(true);
        nativeAudioCategories_.insert(id, item);
    };
    nativeCategory(acousticType, tr("Acoustic Space"), tr("Local ambience and reverb assignments for an acoustic volume."));
    nativeCategory(musicType, tr("Music Type"), tr("Weighted tracks with a shared priority and transition settings."));
    nativeCategory(reverbType, tr("Reverb Parameters"), tr("Reusable reflection and reverberation settings."));
    category(audio, tr("Sound Clip"), QString::fromLatin1(clipType))->setToolTip(0, tr("Imported audio files used by sound descriptors."));
    nativeCategory(descriptorType, tr("Sound Descriptor"), tr("Mixer routing, relative level, pitch, and distance rules for a source clip or Sound Set."));
    category(audio, tr("Sound Sets"), QString::fromLatin1(soundType))->setToolTip(0, tr("Reusable groups of clips with weighted playback, volume and pitch variation."));
    nativeCategory(weatherLayerType, tr("Weather Sound Layers"), tr("Sounds driven by precipitation, wind, dust, or a continuous weather condition."));

    auto *miscellaneous = new QTreeWidgetItem(objects_, {tr("Miscellaneous")});
    miscellaneous->setIcon(0, Appearance::recordIcon(QStringLiteral("Objects")));
    category(miscellaneous, tr("Image"), QString::fromLatin1(imageType))->setToolTip(0, tr("Project images available as Texture Lab references."));
    category(miscellaneous, tr("Material"), QString::fromLatin1(materialType))->setToolTip(0, tr("Edit surface maps, material types, shaders and weather response."));
    category(miscellaneous, tr("Texture"), QString::fromLatin1(textureType))->setToolTip(0, tr("Texture maps available to game materials."));

    auto *worldData = new QTreeWidgetItem(objects_, {tr("World Data")});
    worldData->setIcon(0, Appearance::recordIcon(QStringLiteral("World")));
    auto *climate = category(worldData, tr("Climate"), QString::fromLatin1(climateType));
    auto *environment = category(worldData, tr("Environment"), QString::fromLatin1(environmentType));
    environment->setToolTip(0, tr("World sky, clock, lighting, atmosphere, effects and default climate."));
    worldMenu->addAction(tr("&Environments..."), this, [this, environment] {
        showObjectWindow();
        objects_->setCurrentItem(environment);
    })->setToolTip(environment->toolTip(0));
    auto *weather = category(worldData, tr("Weather"), QString::fromLatin1(weatherType));
    climate->setToolTip(0, tr("Weather probabilities and temperature rules for a place."));
    weather->setToolTip(0, tr("Reusable sky, lighting, fog, precipitation and wind settings."));
    worldMenu->addAction(tr("&Climate"), this, [this, climate] { showObjectWindow(); objects_->setCurrentItem(climate); });
    worldMenu->addAction(tr("&Weather"), this, [this, weather] { showObjectWindow(); objects_->setCurrentItem(weather); });

    auto *worldObjects = new QTreeWidgetItem(objects_, {tr("World Objects")});
    worldObjects->setData(0, Qt::UserRole, QString::fromLatin1(worldObjectsType));
    worldObjects->setIcon(0, Appearance::recordIcon(QStringLiteral("World Objects")));
    worldObjects->setToolTip(0, tr("Browse published models and vegetation across the world object categories."));
    const auto addVegetation = [worldObjects](const QString &label, const QString &id, const QString &help) {
        auto *item = category(worldObjects, label, QString::fromLatin1(vegetationType));
        item->setData(0, objectCategoryRole, id);
        item->setIcon(0, Appearance::recordIcon(RecordTableModel::vegetationIconKey(id)));
        item->setToolTip(0, help);
    };
    addVegetation(tr("Flora"), QStringLiteral("flora"), tr("Published shrubs, cacti and other plants."));
    addVegetation(tr("Grass"), QStringLiteral("grass"), tr("Published grasses and reeds."));
    category(worldObjects, tr("Static"), QString::fromLatin1(staticType))->setToolTip(0, tr("Published world meshes and scenes. Open a row to inspect the model with its authored materials."));
    addVegetation(tr("Tree"), QStringLiteral("tree"), tr("Published trees and palms."));
    worldData->setExpanded(true);

    auto *content = new QWidget(splitter);
    recordContent_ = content;
    auto *contentLayout = new QVBoxLayout(content);
    contentLayout->setContentsMargins(6, 8, 8, 8);
    contentLayout->setSpacing(6);
    auto *filterRow = new QHBoxLayout;
    filterRow->setContentsMargins(0, 0, 0, 0);
    search_ = new QLineEdit(content);
    search_->setObjectName(QStringLiteral("recordSearch"));
    search_->setAccessibleName(tr("Filter records"));
    search_->setPlaceholderText(tr("Filter records"));
    search_->setToolTip(tr("Find records by name, visible details, or resource path."));
    search_->setClearButtonEnabled(true);
    search_->setMinimumWidth(140);
    filterRow->addWidget(search_, 1);
    editedOnly_ = new QCheckBox(tr("Show Edited Forms Only"), content);
    editedOnly_->setObjectName(QStringLiteral("showEditedFormsOnly"));
    editedOnly_->setToolTip(tr("Show records created or modified in this Creation Kit."));
    filterRow->addWidget(editedOnly_);
    contentLayout->addLayout(filterRow);

    auto *recordTable = new RecordTable(content);
    table_ = recordTable;
    recordTable->project = paths_.project;
    recordModel_ = recordTable->records;
    recordTable->recordMenuRequested = [this](int row, const QPoint &point) { showRecordMenu(row, point); };
    recordTable->canImportFiles = [this](const QStringList &files) {
        const auto kind = importKindForCategory(currentType_);
        return !busy_ && !importJob_ && !recordDialog_ && !paths_.project.isEmpty() && kind &&
                std::any_of(files.cbegin(), files.cend(), [kind](const QString &file) {
                    return AssetImport::acceptsFile(file, *kind);
                });
    };
    recordTable->filesDropped = [this](const QStringList &files) {
        if (const auto kind = importKindForCategory(currentType_)) {
            QTimer::singleShot(0, this, [this, kind = *kind, files] { importLocalFiles(kind, files); });
        }
    };
    table_->setObjectName(QStringLiteral("recordTable"));
    table_->setAccessibleName(tr("Record table"));
    table_->setSelectionBehavior(QAbstractItemView::SelectRows);
    table_->setSelectionMode(QAbstractItemView::SingleSelection);
    table_->setEditTriggers(QAbstractItemView::NoEditTriggers);
    table_->setDragDropMode(QAbstractItemView::DragDrop);
    table_->setDefaultDropAction(Qt::CopyAction);
    table_->setDropIndicatorShown(false);
    table_->setShowGrid(false);
    table_->setAlternatingRowColors(true);
    table_->setIconSize(QSize(16, 16));
    table_->verticalHeader()->hide();
    table_->verticalHeader()->setDefaultSectionSize(qMax(18, table_->fontMetrics().height() + 4));
    table_->horizontalHeader()->setFixedHeight(table_->fontMetrics().height() + 4);
    table_->horizontalHeader()->setDefaultAlignment(Qt::AlignLeft | Qt::AlignVCenter);
    table_->setSortingEnabled(true);
    table_->sortByColumn(0, Qt::AscendingOrder);
    contentLayout->addWidget(table_, 1);
    audioPreview_ = new AudioPreview(paths_, recordContent_);
    audioPreview_->hide();
    contentLayout->addWidget(audioPreview_);

    empty_ = new QLabel(content);
    empty_->setWordWrap(true);
    empty_->setContextMenuPolicy(Qt::CustomContextMenu);
    connect(empty_, &QLabel::customContextMenuRequested, this, [this](const QPoint &position) {
        showRecordMenu(-1, empty_->mapToGlobal(position));
    });
    contentLayout->addWidget(empty_);
    splitter->addWidget(sidebar);
    splitter->addWidget(content);
    splitter->setStretchFactor(1, 1);
    splitter->setSizes({156, 644});

    project_ = new QLabel(this);
    count_ = new QLabel(this);
    coordinates_ = new QLabel(tr("Cell —"), this);
    coordinates_->setToolTip(tr("The last streaming cell located from the Cell View."));
    statusBar()->addPermanentWidget(coordinates_);
    statusBar()->addPermanentWidget(project_);
    statusBar()->addPermanentWidget(count_);

    connect(objects_, &QTreeWidget::currentItemChanged, this, [this](QTreeWidgetItem *current, QTreeWidgetItem *previous) {
        if (!current) return;
        auto key = [](QTreeWidgetItem *item) {
            return item->data(0, Qt::UserRole).toString() + "|" + item->data(0, objectCategoryRole).toString()
                    + "|" + item->text(0);
        };
        if (previous) {
            CategoryView view{search_->text(), table_->currentIndex().data(RecordTableModel::PathRole).toString(),
                    {}, table_->verticalScrollBar()->value()};
            for (const auto &index : table_->selectionModel()->selectedRows())
                view.selected.append(index.data(RecordTableModel::PathRole).toString());
            categoryViews_.insert(key(previous), view);
        }
        const auto view = categoryViews_.value(key(current));
        const QSignalBlocker block(search_);
        search_->setText(preferredPath_.isEmpty() ? view.filter : QString());
        currentType_ = current->data(0, Qt::UserRole).toString();
        const bool restoring = preferredPath_.isEmpty();
        if (restoring) preferredPath_ = view.current;
        refillTable();
        if (restoring) {
            preferredPath_.clear();
            QItemSelection selection;
            for (const auto &path : view.selected) {
                const auto index = recordModel_->findPath(path);
                if (index.isValid()) selection.select(index, index);
            }
            if (!selection.isEmpty()) table_->selectionModel()->select(selection, QItemSelectionModel::ClearAndSelect | QItemSelectionModel::Rows);
            table_->verticalScrollBar()->setValue(view.scroll);
        }
    });
    connect(table_->selectionModel(), &QItemSelectionModel::selectionChanged, this, &MainWindow::updateObjectCount);
    connect(search_, &QLineEdit::textChanged, this, &MainWindow::refillTable);
    connect(editedOnly_, &QCheckBox::toggled, this, [this](bool checked) {
        QSettings().setValue(QString::fromLatin1(editedOnlySettingsKey), checked);
        refillTable();
    });
    connect(objectSplitter_, &QSplitter::splitterMoved, this, [this] {
        if (!restoringLayout_ && !closingLayout_) {
            layoutSave_.start();
        }
    });
    connect(table_->selectionModel(), &QItemSelectionModel::selectionChanged, this, &MainWindow::updateActions);
    connect(table_, &QTableView::doubleClicked, this, [this](const QModelIndex &index) {
        if (!recordModel_->previews() || index.column() != RecordTableModel::PreviewColumn) {
            activateRecord();
        }
    });
    objects_->setCurrentItem(climate);
}

void MainWindow::openProject() {
    if (savingAll_ || importJob_ || !pendingLabFiles_.isEmpty() || !pendingLabExports_.isEmpty()) {
        return;
    }
    if (worldspaces_ && worldspaces_->publishing()) {
        presentToolWindow(*worldspaces_);
        return;
    }
    if (recordDialog_) {
        recordDialog_->activateWindow();
        return;
    }
    if (game_.active() || playAfterSave_) {
        statusBar()->showMessage(tr("Stop the game before changing project."), 5500);
        return;
    }
    const QString project = QFileDialog::getExistingDirectory(this, tr("Open Godot Project"), paths_.project);
    if (project.isEmpty()) {
        return;
    }
    if (!QFileInfo::exists(QDir(project).filePath(QStringLiteral("project.godot")))) {
        QMessageBox::warning(this, tr("Open Project"), tr("The selected directory has no project.godot file."));
        return;
    }
    if ((environment_ && !environment_->close()) ||
            (worldPreview_ && !worldPreview_->allowClose()) || (regionsWindow_ && !regionsWindow_->close()) ||
            !closeMaterialEditors() || !closeGeneratorWindows() || (textureLab_ && !textureLab_->close())) {
        return;
    }
    delete worldPreview_;
    delete assetPreview_.data();
    if (imageInspector_) {
        imageInspector_->close();
    }
    if (cellView_) {
        cellView_->close();
    }
    renderer3D_->clear();
    nativeLevel_.clear();
    renderer3D_->hide();
    coordinates_->clear();
    if (worldspaces_) {
        worldspaces_->close();
    }
    firstWorldRead_ = true;
    game_.clearHistory();
    game_.changed();
    paths_.project = project;
    static_cast<RecordTable *>(table_)->project = project;
    MaterialThumbnails::instance().configure(paths_);
    warnings_->resetForProject();
    PreviewWeatherState::instance()->setWeatherCatalogue({});
    readEditedForms();
    delete audioPreview_;
    audioPreview_ = new AudioPreview(paths_, recordContent_);
    audioPreview_->hide();
    auto *layout = qobject_cast<QVBoxLayout *>(recordContent_->layout());
    layout->insertWidget(2, audioPreview_);
    records_.clear();
    history_.clear();
    historyPosition_ = 0;
    preferredPath_.clear();
    categoryViews_.clear();
    refillTable();
    refresh();
}

void MainWindow::updateObjectCount() {
    const auto selected = table_->selectionModel()->selectedRows().size();
    objectCount_->setText(selected > 1 ? tr("%1 selected / %2").arg(selected).arg(recordModel_->rowCount()) : count_->text());
}

void MainWindow::runMaterialBatch(const QStringList &paths, const QString &mode) {
    if (busy_ || paths.isEmpty()) return;
    const bool atlas = mode == "atlas";
    QJsonObject recipe;
    QString detail;
    if (mode == "recipe") {
        QFile file(QFileDialog::getOpenFileName(objectWindow_, tr("Apply Material Recipe"),
                QDir(paths_.project).filePath("data/creation_kit/material_recipes"), tr("Material Recipe (*.json)")));
        if (file.fileName().isEmpty()) return;
        if (file.open(QIODevice::ReadOnly) && file.size() <= 16 * 1024 * 1024)
            recipe = QJsonDocument::fromJson(file.readAll()).object();
        if (recipe.value("stack").toObject().value("layers").toArray().isEmpty()) {
            QMessageBox::warning(objectWindow_, tr("Materials"), tr("Choose a recipe with layers."));
            return;
        }
        detail = tr("Replace existing layers, including paint, with %1. Any map settings in the recipe replace the linked generators.")
                .arg(QFileInfo(file).completeBaseName());
    } else if (atlas) {
        detail = tr("Create single-material variants. The originals stay intact. Existing painted stacks are not copied.");
    } else if (mode == "generate") {
        detail = tr("Generate normal, roughness and ambient occlusion from albedo. Keep original maps and existing generator settings.");
    } else if (mode == "regenerate") {
        detail = tr("Regenerate configured maps from the saved albedo and rebuild published layers.");
    } else {
        detail = tr("Rebuild each model's published layers using its saved materials.");
    }
    if (!atlas) detail += tr("\nShared base changes affect all users. Files save individually. Stopping keeps completed saves.");
    if (QMessageBox::question(objectWindow_, tr("Materials"), tr("Process %1 model(s)?\n\n%2").arg(paths.size()).arg(detail),
            QMessageBox::Yes | QMessageBox::Cancel, QMessageBox::Cancel) != QMessageBox::Yes) return;
    struct Batch {
        int index = 0;
        int skipped = 0;
        QJsonArray completed;
        QStringList errors;
        QHash<QString, QString> revisions;
        std::function<void()> next;
    };
    auto state = std::make_shared<Batch>();
    for (const auto &path : paths) state->revisions[path] = revisionFor(paths_.project, path);
    auto *progress = new QProgressDialog(tr("Preparing materials..."), tr("Stop after current model"), 0, paths.size(), objectWindow_);
    progress->setWindowModality(Qt::ApplicationModal);
    progress->setWindowTitle(tr("Materials"));
    progress->setAutoClose(false);
    progress->setAutoReset(false);
    progress->setMinimumDuration(0);
    setBusy(true, tr("Processing materials..."));
    state->next = [this, paths, mode, atlas, recipe, progress, weak = std::weak_ptr<Batch>(state)] {
        const auto batch = weak.lock();
        if (!batch) return;
        if (progress->wasCanceled() || batch->index == paths.size()) {
            progress->deleteLater();
            setBusy(false);
            refresh();
            const auto summary = tr("%1 processed, %2 skipped, %3 failed.").arg(batch->index - batch->skipped - batch->errors.size())
                    .arg(batch->skipped).arg(batch->errors.size());
            if (!batch->errors.isEmpty()) {
                QMessageBox report(QMessageBox::Warning, tr("Materials"), summary, QMessageBox::Ok, objectWindow_);
                report.setDetailedText(batch->errors.join("\n"));
                report.exec();
            } else statusBar()->showMessage(summary, 12000);
            return;
        }
        const auto path = paths.at(batch->index);
        progress->setLabelText(tr("Processing %1 of %2\n%3").arg(batch->index + 1).arg(paths.size()).arg(QFileInfo(path).fileName()));
        progress->setValue(batch->index);
        bridge_.submit(paths_, {{"action", atlas ? "foliage_atlas" : "material_batch_item"}, {"mode", mode},
                {"recipe", recipe}, {"path", path}, {"revision", batch->revisions.value(path)}, {"completed", batch->completed}},
                [this, path, batch, atlas](const QJsonObject &result) {
            for (const auto &item : result.value("changes").toArray()) {
                const auto edit = item.toObject();
                const auto resource = edit.value("path").toString();
                rememberEdit(resource, edit.value("before").toString(), edit.value("after").toString());
                if (edit.value("base").toBool()) {
                    batch->completed.append(resource);
                    MaterialThumbnails::instance().invalidate(resource);
                    if (worldPreview_) worldPreview_->regionMaterialSaved(resource);
                }
            }
            if (!result.value("ok").toBool()) {
                batch->errors.append(path + " - " + result.value("error").toString());
            } else if (result.value("skipped").toBool() || (atlas && !result.value("created").toBool())) {
                ++batch->skipped;
            } else if (atlas) {
                preferredPath_ = result.value("path").toString();
            } else if (assetPreview_) assetPreview_->refreshModel(path);
            ++batch->index;
            batch->next();
        });
    };
    state->next();
}

void MainWindow::showRecordMenu(int row, const QPoint &globalPosition) {
    if (busy_) {
        return;
    }
    QMenu menu(table_);
    menu.setToolTipsVisible(true);
    if (newAction_->isEnabled()) {
        menu.addAction(newAction_);
    }
    if (const auto kind = importKindForCategory(currentType_); kind && !importJob_ && !recordDialog_ && !paths_.project.isEmpty()) {
        auto *action = menu.addAction(importTitle(*kind) + QStringLiteral("..."), this, [this, kind] { browseImport(*kind); });
        action->setToolTip(tr("Choose local files to import into the selected category."));
    }
    if (row >= 0 && row < recordModel_->rowCount()) {
        auto *selection = table_->selectionModel();
        if (!selection->isRowSelected(row)) table_->setCurrentIndex(recordModel_->index(row, 0));
        else selection->setCurrentIndex(recordModel_->index(row, 0), QItemSelectionModel::NoUpdate);
        const Record *record = selectedRecord();
        if (record && isWorldObjectRecord(record->type)) {
            QStringList paths;
            bool vegetation = true;
            for (const auto &index : selection->selectedRows()) {
                const auto *item = recordModel_->record(index.row());
                if (!item || !isWorldObjectRecord(item->type)) continue;
                paths.append(item->path);
                vegetation &= item->type == QString::fromLatin1(vegetationType);
            }
            if (paths.isEmpty()) paths.append(record->path);
            if (paths.size() > 1) menu.clear();
            else menu.addAction(Appearance::recordIcon("Material"), tr("Edit Material..."), this,
                    [this, model = record->path, vegetation] {
                const auto existing = materialEditors_.value("surface:" + model);
                if (existing) {
                    presentToolWindow(*existing);
                    return;
                }
                setBusy(true, tr("Reading model surfaces..."));
                bridge_.submit(paths_, {{"action", "model_material_slots_read"}, {"path", model}},
                        [this, model, vegetation](const QJsonObject &result) {
                    setBusy(false);
                    if (!result.value("ok").toBool()) {
                        showError(result);
                        return;
                    }
                    QJsonObject best;
                    int score = 0;
                    for (const auto &value : result.value("slots").toArray()) {
                        const auto row = value.toObject();
                        const int rank = (row.value("stack_editable").toBool() ? 2 : 0) +
                                (row.value("material_path").toString().isEmpty() ? 0 : 1);
                        if (rank > score) { best = row; score = rank; }
                    }
                    if (best.isEmpty()) {
                        QMessageBox::information(objectWindow_, tr("Material Editor"),
                                tr("Assign a material in the model's Material Slots first."));
                        return;
                    }
                    editTextureSet(best.value("material_path").toString(), {}, model,
                            vegetation ? "vegetation" : "model", best.value("stack_editable").toBool()
                                    ? best.value("id").toString() : QString());
                });
            });
            auto *materials = menu.addMenu(Appearance::recordIcon("Material"),
                    paths.size() == 1 ? tr("Materials") : tr("Materials (%1 models)").arg(paths.size()));
            auto command = [this, materials, paths](const QString &title, const QString &mode, const QString &icon) {
                materials->addAction(Appearance::recordIcon(icon), title, this, [this, paths, mode] { runMaterialBatch(paths, mode); });
            };
            if (vegetation) command(tr("Create Single Material Variant..."), "atlas", "Plant");
            command(tr("Generate from Albedo..."), "generate", "Image");
            command(tr("Apply Recipe..."), "recipe", "Open");
            command(tr("Regenerate Maps..."), "regenerate", "Refresh");
            command(tr("Rebuild Materials..."), "rebuild", "RegionOverlay");
            if (paths.size() > 1) {
                menu.exec(globalPosition);
                return;
            }
        }
        if (record) {
            if (!menu.isEmpty()) {
                menu.addSeparator();
            }
            if (record->type == QString::fromLatin1(clipType)) {
                menu.addAction(tr("Play"), this, [this, path = record->path] { audioPreview_->play(path); });
            } else if (isImageRecord(record->type)) {
                if (editAction_->isEnabled()) {
                    menu.addAction(tr("Open Preview"), this, &MainWindow::activateRecord);
                }
                if (record->metadata.value(QStringLiteral("image")).toBool()) {
                    menu.addAction(tr("Use As Reference"), this, [this, path = record->path] { useTextureReference(path); });
                }
            } else if (editAction_->isEnabled()) {
                menu.addAction(editAction_);
            }
            if (!recordDialog_ && canDuplicateRecord(record->type)) {
                menu.addAction(tr("Duplicate"), this, [this, original = *record] { duplicateRecord(original); });
            }
            if (record->type == QString::fromLatin1(textureType) && record->metadata.value(QStringLiteral("map")).toBool()) {
                menu.addAction(tr("Create Material..."), this, [this, path = record->path] { editTextureSet({}, path); });
            }
            menu.addAction(tr("Use Info…"), this, [this, entry = *record] { inspectRecordUse(entry); });
            if (!recordDialog_ && canDuplicateRecord(record->type)) {
                menu.addAction(tr("Delete…"), this, [this, entry = *record] { inspectRecordUse(entry, true); });
            }
            menu.addAction(tr("Copy Resource Path"), this, [path = record->path] { QApplication::clipboard()->setText(path); });
        }
    }
    if (!menu.isEmpty()) {
        menu.addSeparator();
    }
    menu.addAction(refreshAction_);
    menu.exec(globalPosition);
}

void MainWindow::browseImport(AssetImport::Kind kind) {
    if (busy_ || recordDialog_ || paths_.project.isEmpty()) {
        return;
    }
    const QStringList files = QFileDialog::getOpenFileNames(objectWindow_, importTitle(kind), {}, AssetImport::filters(kind));
    importLocalFiles(kind, files);
}

void MainWindow::importLocalFiles(AssetImport::Kind kind, const QStringList &files, bool fromLab) {
    if (busy_ || importJob_ || (recordDialog_ && !fromLab) || paths_.project.isEmpty() || files.isEmpty()) {
        return;
    }
    const QString title = importTitle(kind);
    if (!QFileInfo(paths_.godot).isExecutable()) {
        QMessageBox::warning(objectWindow_, title, tr("The project engine executable could not be opened."));
        return;
    }
    const QString type = importRecordType(kind);
    QStringList catalogue;
    for (const Record &record : std::as_const(records_)) {
        if (record.type == type) {
            catalogue.append(record.path);
        }
    }
    importJob_ = new AssetImport::Job(paths_, this);
    importJob_->progress = [this](const QString &status) { importStatus_->setText(status); };
    importJob_->finished = [this, title, fromLab](const QJsonArray &rows, const QStringList &created,
                                                   const QStringList &problems, bool cancelled) {
        importJob_->deleteLater();
        importJob_.clear();
        cancelImport_->hide();
        if (!cancelled && !rows.isEmpty()) {
            QStringList updated = created;
            if (fromLab) {
                for (const auto &row : rows) {
                    updated.append(row.toObject().value("path").toString());
                }
            }
            showImported(rows, updated);
        }
        importStatus_->setText(cancelled ? tr("Import cancelled") :
                rows.isEmpty() ? tr("No files imported") : tr("Imported %n file(s)", nullptr, rows.size()));
        QTimer::singleShot(5500, this, [this] {
            if (!importJob_) {
                importStatus_->hide();
            }
        });
        updateActions();
        if (!problems.isEmpty()) {
            QMessageBox::warning(objectWindow_, title, problems.join(u'\n'));
        }
        runLabImport();
    };
    if (!fromLab && !objectWindow_->isVisible()) {
        showObjectWindow();
    }
    importStatus_->show();
    cancelImport_->setEnabled(true);
    cancelImport_->show();
    updateActions();
    importJob_->start(kind, type, files, catalogue);
}

void MainWindow::runLabImport() {
    if (busy_ || importJob_ || closingLayout_) {
        return;
    }
    if (!pendingLabFiles_.isEmpty()) {
        const auto files = std::exchange(pendingLabFiles_, QStringList{});
        importLocalFiles(AssetImport::Kind::Texture, files, true);
    } else if (refreshPending_) {
        refresh();
    }
}

void MainWindow::showImported(const QJsonArray &rows, const QStringList &created) {
    // All import paths use native validation. Replace by identity so an
    // existing selection never creates a second row during an async import.
    for (const auto &value : rows) {
        const QJsonObject row = value.toObject();
        Record incoming{row.value("type").toString(), row.value("name").toString(),
                        row.value("path").toString(), row.value("metadata").toObject()};
        if (created.contains(incoming.path)) {
            rememberEdit(incoming.path, {}, row.value("revision").toString());
        }
        if (incoming.type == QString::fromLatin1(textureType) && incoming.metadata.value("map").toBool()) {
            for (const auto &editor : std::as_const(materialEditors_)) {
                if (editor) {
                    editor->offerTexture(incoming.path);
                }
            }
        }
        auto existing = std::find_if(records_.begin(), records_.end(), [&](const Record &record) {
            return record.type == incoming.type && record.path == incoming.path;
        });
        if (existing == records_.end()) {
            records_.append(incoming);
        } else {
            *existing = incoming;
        }
    }
    const auto first = rows.first().toObject();
    focusPublishedRecord(first.value("type").toString(), first.value("path").toString(), first.value("name").toString());
    refillTable();
}

void MainWindow::focusPublishedRecord(const QString &type, const QString &path, const QString &name) {
    const QString filter = search_->text().trimmed();
    if (!name.contains(filter, Qt::CaseInsensitive) && !path.contains(filter, Qt::CaseInsensitive)) {
        const QSignalBlocker block(search_);
        search_->clear();
    }
    if (editedOnly_->isChecked() && !editedForms_.contains(path)) {
        editedOnly_->setChecked(false);
    }
    preferredPath_ = path;
    for (QTreeWidgetItemIterator it(objects_); *it; ++it) {
        if ((*it)->data(0, Qt::UserRole).toString() == type) {
            const QSignalBlocker block(objects_);
            objects_->setCurrentItem(*it);
            currentType_ = type;
            break;
        }
    }
}

void MainWindow::duplicateRecord(const Record &record) {
    if (busy_ || recordDialog_ || !canDuplicateRecord(record.type)) {
        return;
    }
    setBusy(true, tr("Duplicating %1…").arg(record.name));
    bridge_.submit(paths_, {{QStringLiteral("action"), QStringLiteral("duplicate")},
            {QStringLiteral("source"), record.path}, {QStringLiteral("type"), record.type}},
            [this](const QJsonObject &response) {
        setBusy(false);
        if (!response.value(QStringLiteral("ok")).toBool()) {
            showError(response);
            return;
        }
        const QString path = response.value(QStringLiteral("path")).toString();
        const QString revision = response.value(QStringLiteral("revision")).toString();
        const QString snapshot = response.value(QStringLiteral("snapshot")).toString();
        rememberEdit(path, {}, revision);
        if (!snapshot.isEmpty() && !revision.isEmpty()) {
            history_.resize(historyPosition_);
            history_.append({path, QJsonValue(QJsonValue::Null), snapshot, revision});
            ++historyPosition_;
        }
        table_->clearSelection();
        table_->setCurrentIndex({});
        preferredPath_ = path;
        refresh();
    });
}
void MainWindow::inspectRecordUse(const Record &record, bool deleting) {
    if (busy_ || paths_.project.isEmpty() || (deleting && recordDialog_)) {
        return;
    }
    setBusy(true, tr("Checking references to %1…").arg(record.name));
    bridge_.submit(paths_, {{QStringLiteral("action"), QStringLiteral("use_info")}, {QStringLiteral("path"), record.path}},
            [this, record, deleting](const QJsonObject &response) {
        setBusy(false);
        if (!response.value(QStringLiteral("ok")).toBool()) {
            showError(response);
            return;
        }
        QStringList owners;
        const QJsonArray rows = response.value(QStringLiteral("owners")).toArray();
        for (const QJsonValue &owner : rows) {
            owners.append(owner.toString());
        }
        if (!deleting || !owners.isEmpty() || !response.value(QStringLiteral("deletable")).toBool()) {
            const QString summary = owners.isEmpty() ? tr("No saved references found.") : tr("%n saved reference(s) found.", nullptr, owners.size());
            QMessageBox info(QMessageBox::Information, tr("Use Info"), record.name + QStringLiteral("\n") + summary, QMessageBox::Ok, objectWindow_);
            if (!owners.isEmpty()) {
                info.setDetailedText(owners.join(u'\n'));
            } else if (deleting) {
                info.setInformativeText(tr("This record is protected."));
            }
            info.exec();
            return;
        }

        if (QMessageBox::question(objectWindow_, tr("Delete Record"),
                    tr("Delete %1 from the project? You can undo this deletion in the current Kit session.").arg(record.name),
                    QMessageBox::Yes | QMessageBox::Cancel, QMessageBox::Cancel) != QMessageBox::Yes) {
            return;
        }
        const QString revision = response.value(QStringLiteral("revision")).toString();
        setBusy(true, tr("Deleting %1…").arg(record.name));
        bridge_.submit(paths_, {{QStringLiteral("action"), QStringLiteral("delete")}, {QStringLiteral("type"), record.type},
                {QStringLiteral("path"), record.path}, {QStringLiteral("revision"), revision}},
                [this, record, revision](const QJsonObject &deleted) {
            setBusy(false);
            if (!deleted.value(QStringLiteral("ok")).toBool()) {
                showError(deleted);
                return;
            }
            const QString snapshot = deleted.value(QStringLiteral("snapshot")).toString();
            history_.resize(historyPosition_);
            history_.append({record.path, snapshot, QJsonValue(QJsonValue::Null), {}, record.type});
            ++historyPosition_;
            rememberEdit(record.path, revision, {});
            preferredPath_.clear();
            if (deleted.contains(QStringLiteral("live_warning"))) {
                QMessageBox::information(this, tr("Live Weather"), deleted.value(QStringLiteral("live_warning")).toString());
            }
            refresh();
        });
    });
}

bool MainWindow::recordDirty() const {
    if (!recordDialog_ || !recordSession_.draft) {
        return false;
    }
    auto draft = recordSession_.draft();
    if (!recordSession_.path.isEmpty()) {
        draft.remove(QStringLiteral("file_name"));
    }
    return draft != recordSession_.savedDraft;
}

QList<QPointer<QWidget>> MainWindow::modifiedEditors() {
    // Ctrl+S doesn't change focus. Commit the active editor's typed value even
    // when the spin box uses setKeyboardTracking(false).
    for (auto *w = QApplication::focusWidget(); w; w = w->parentWidget()) {
        if (auto *number = qobject_cast<QAbstractSpinBox *>(w)) {
            number->interpretText();
            break;
        }
        if (auto *combo = qobject_cast<QComboBox *>(w); combo && combo->isEditable()) {
            // Region object and texture pickers resolve typed labels on focus
            // loss. Use their existing validation and keep keyboard focus.
            if (combo->currentText() != combo->itemText(combo->currentIndex())) {
                const QPointer<QComboBox> picker = combo;
                combo->clearFocus();
                if (picker && picker->isVisible() && picker->isEnabled()) {
                    picker->setFocus(Qt::ShortcutFocusReason);
                }
            }
            break;
        }
    }
    if (worldPreview_) {
        worldPreview_->syncSaveState();
    }
    QList<QPointer<QWidget>> editors;
    if (recordDialog_ && (recordSaving_ || recordDirty())) {
        editors.append(recordDialog_.data());
    }
    const auto collect = [&editors](QWidget *widget) {
        auto *editor = dynamic_cast<KitSaveParticipant *>(widget);
        if (editor && (editor->isSaving() || editor->hasUnsavedChanges())) {
            editors.append(widget);
        }
    };
    // Include hidden editors. R can create an entire region draft without
    // ever opening its window. Publish shared resources before world data.
    for (auto *widget : findChildren<QWidget *>()) {
        if (widget != worldPreview_ && widget != regionsWindow_ && !widget->property("savedByMaterialEditor").toBool()) {
            collect(widget);
        }
    }
    collect(worldPreview_);
    collect(regionsWindow_); // Regeneration reads the newly baked terrain.
    return editors;
}

void MainWindow::buildPlayToolbar() {
    auto *bar = addToolBar(tr("Play"));
    bar->setObjectName("gamePlayToolbar");
    bar->setToolButtonStyle(Qt::ToolButtonTextOnly);
    auto command = [this, bar](QString label, QString tip, QKeySequence key, auto run) {
        auto *action = bar->addAction(label);
        action->setToolTip(tip + " (" + key.toString() + ")");
        action->setShortcut(key);
        action->setShortcutContext(Qt::ApplicationShortcut);
        action->setAutoRepeat(false);
        connect(action, &QAction::triggered, this, run);
        return action;
    };
    auto *main = command(tr("Play Game"), tr("Start the project's main scene"), Qt::Key_F5,
                         [this] { requestPlay(false); });
    auto *world = command(tr("Play Current World"), tr("Start the world loaded in the Render Window"), Qt::Key_F6,
                          [this] { requestPlay(true); });
    auto *native = command(tr("Native Play"), tr("Play the last native export in the Kit"), Qt::Key_F7,
                          [this] {
                              renderer3D_->closeRuntime();
                              openNativePlay(this, paths_.project, !nativeLevel_.isEmpty() ? nativeLevel_ :
                                  (worldPreview_ ? worldPreview_->playLevel() : QString{}));
                          });
    native->setIcon(Appearance::recordIcon("Play"));
    auto *restart = command(tr("Restart"), tr("Repeat the last launch including its position and environment"),
                            QKeySequence(Qt::CTRL | Qt::Key_F5), [this] { requestPlay(false, {}, true); });
    auto *stop = command(tr("Stop"), tr("Stop the game started by this Kit while a Kit window has focus"), Qt::Key_F8,
                         [this] { game_.stop(); });
    game_.changed = [this, main, world, native, restart, stop] {
        native->setEnabled(!game_.active());
        main->setEnabled(!game_.active());
        world->setEnabled(!game_.active());
        restart->setEnabled(game_.last().has_value());
        stop->setEnabled(game_.active());
    };
    game_.changed();
    game_.error = [this](const QString &message) {
        warnings_->recordIssue(tr("Play Game"), {}, message);
        QMessageBox::warning(this, tr("Play Game"), message);
    };
    game_.status = [this](const QString &message) { statusBar()->showMessage(message, 6000); };

    auto *button = new QToolButton(bar);
    button->setText(tr("Play Settings"));
    button->setToolTip(tr("Configure saving and the starting conditions for new game sessions."));
    auto *menu = new QMenu(button);
    menu->setToolTipsVisible(true);
    button->setMenu(menu);
    button->setPopupMode(QToolButton::InstantPopup);
    bar->addWidget(button);
    auto option = [menu](QString name, QString label, QString tip, bool initial = false) {
        auto *a = menu->addAction(label);
        a->setCheckable(true);
        a->setToolTip(tip);
        a->setChecked(QSettings().value(name, initial).toBool());
        connect(a, &QAction::toggled, menu, [name](bool enabled) { QSettings().setValue(name, enabled); });
    };
    option("play/time", tr("Use Preview Time"), tr("Start at the preview hour instead of the scene hour."), true);
    option("play/weather", tr("Use Preview Weather"), tr("Start with World or the selected weather preset."), true);
    option("play/lockTime", tr("Lock Time"), tr("Hold the starting hour during play."));
    option("play/lockWeather", tr("Lock Weather"), tr("Hold the starting weather even across region boundaries."));
    menu->addSeparator();
    option("play/save", tr("Always Save Before Play"), tr("Run Save All without asking before starting a game."));
}

void MainWindow::requestPlay(bool current, const QJsonObject &spawn, bool restart) {
    if (findChild<QWidget *>("nativePlay") || savingAll_ || (game_.active() && !restart) || (restart && !game_.last())) {
        return;
    }
    const QSettings settings;
    GameLaunchController::Request request{paths_, {}, {}, spawn};
    if (restart) {
        request = *game_.last();
    } else {
        if (current) {
            request.scene = worldPreview_ ? worldPreview_->playLevel() : QString{};
            if (request.scene.isEmpty() || (!spawn.isEmpty() && spawn.value("scene") != request.scene)) {
                game_.error(tr("Load a saved world in the Render Window first."));
                return;
            }
        }
        const auto *global = PreviewWeatherState::instance();
        const auto local = spawn.isEmpty() ? QJsonObject{} : worldPreview_->playEnvironment();
        if (settings.value("play/time", true).toBool() && !local.value("time_default").toBool()) {
            request.environment.insert("time", local.value("time_minutes").toInt(global->timeMinutes()) / 60.0);
        }
        if (settings.value("play/weather", true).toBool()) {
            request.environment.insert("weather", local.value("weather").toString(global->worldWeatherPath()));
        }
        request.environment.insert("lock_time", settings.value("play/lockTime", false).toBool());
        request.environment.insert("lock_weather", settings.value("play/lockWeather", false).toBool());
    }
    QStringList pending;
    for (const auto &widget : modifiedEditors()) {
        auto *editor = dynamic_cast<KitSaveParticipant *>(widget.data());
        if (editor ? editor->isSaving() : recordSaving_) {
            game_.error(tr("Wait for the current save to finish before playing."));
            return;
        }
        if (widget == worldPreview_) {
            pending << worldPreview_->pendingTargets();
        } else {
            pending << (widget == regionsWindow_ ? tr("Regions") : widget->windowTitle().remove("[*]"));
        }
    }
    if (!pending.isEmpty()) {
        bool save = settings.value("play/save", false).toBool();
        if (!save) {
            QMessageBox box(QMessageBox::Question, tr("Unsaved Changes"),
                    tr("Pending changes\n%1\n\nPlay Saved uses only published data and keeps your drafts.").arg(pending.join('\n')),
                    QMessageBox::Cancel, QApplication::activeWindow());
            auto *publish = box.addButton(tr("Save && Play"), QMessageBox::AcceptRole);
            auto *saved = box.addButton(tr("Play Saved"), QMessageBox::ActionRole);
            box.setDefaultButton(QMessageBox::Cancel);
            box.exec();
            save = box.clickedButton() == publish;
            if (!save && box.clickedButton() != saved) {
                return;
            }
        }
        if (save) {
            playAfterSave_ = request;
            saveAll();
            return;
        }
    }
    game_.play(request);
}

void MainWindow::saveAll(bool closeAfter) {
    if (savingAll_) {
        saveAgain_ = true;
        closeAfterSave_ |= closeAfter;
        return;
    }
    saveQueue_ = modifiedEditors();
    savingAll_ = true;
    closeAfterSave_ = closeAfter;
    updateActions();
    saveNextEditor();
}

void MainWindow::saveNextEditor() {
    if (saveQueue_.isEmpty()) {
        finishSaveAll(true, {});
        return;
    }
    const auto widget = saveQueue_.first();
    if (!widget) {
        finishSaveAll(false, tr("An editor closed before it could be saved."));
        return;
    }
    const bool record = widget == recordDialog_;
    if (record && busy_ && !recordSaving_) {
        // The record shares the main catalogue bridge. Never submit two jobs.
        QTimer::singleShot(50, this, &MainWindow::saveNextEditor);
        return;
    }
    saveQueue_.removeFirst();
    const QString title = widget->windowTitle().remove(QStringLiteral("[*]"));
    statusBar()->showMessage(tr("Saving %1…").arg(title));
    savingEditorDestroyed_ = connect(widget, &QObject::destroyed, this, [this] {
        finishSaveAll(false, tr("The editor closed before confirming its save."));
    });
    const auto done = [this, widget, title](bool ok, const QString &error) {
        if (!widget) {
            return;
        }
        disconnect(savingEditorDestroyed_);
        // A bridge can complete synchronously on validation failure. Leave the
        // editor's callback before closing windows or entering the next editor.
        QTimer::singleShot(0, this, [this, widget, title, ok, error] {
            if (!ok) {
                if (widget && widget != worldPreview_) {
                    presentToolWindow(*widget);
                }
                finishSaveAll(false, error.isEmpty() ? QString{} : tr("%1\n%2").arg(title, error));
                return;
            }
            saveNextEditor();
        });
    };
    if (record) {
        recordCompletion_ = done;
        if (!recordSaving_) {
            // Reuse each record dialog's validation. Invalid fields already
            // receive focus and a specific message in its accept() override.
            if (recordDirty()) {
                recordDialog_->accept();
            }
            if (recordCompletion_ && !recordSaving_) {
                auto result = std::exchange(recordCompletion_, {});
                result(!recordDirty(), {});
            }
        }
    } else if (auto *editor = dynamic_cast<KitSaveParticipant *>(widget.data())) {
        editor->saveChanges(done);
    } else {
        done(false, tr("The active editor changed during Save All."));
    }
}

void MainWindow::finishSaveAll(bool ok, const QString &reason) {
    const bool closing = std::exchange(closeAfterSave_, false);
    auto launch = std::exchange(playAfterSave_, std::nullopt);
    const bool again = std::exchange(saveAgain_, false);
    savingAll_ = false;
    saveQueue_.clear();
    updateActions();
    if (!ok) {
        statusBar()->showMessage(tr("Save All stopped. Check the remaining edits."), 8000);
        if (!reason.isEmpty()) {
            QMessageBox::warning(QApplication::activeWindow(), tr("Save All stopped"), reason);
        }
        return;
    }
    if (again) {
        playAfterSave_ = launch;
        saveAll(closing);
        return;
    }
    if (!modifiedEditors().isEmpty()) {
        statusBar()->showMessage(tr("New edits remain open. Press Ctrl+S to save them."), 8000);
        return;
    }
    statusBar()->showMessage(tr("All changes saved."), 5500);
    if (launch && !closing) {
        game_.play(*launch);
    }
    if (closing) {
        QTimer::singleShot(0, this, &QWidget::close);
    }
}

void MainWindow::closeEvent(QCloseEvent *event) {
    if (worldspaces_ && worldspaces_->publishing()) {
        presentToolWindow(*worldspaces_);
        event->ignore();
        return;
    }
    if (importJob_ || !pendingLabFiles_.isEmpty()) {
        statusBar()->showMessage(tr("Finish or cancel the import before closing the Creation Kit."), 5500);
        event->ignore();
        return;
    }
    if (savingAll_) {
        closeAfterSave_ = true;
        event->ignore();
        return;
    }
    const auto editors = modifiedEditors();
    if (!editors.isEmpty()) {
        QStringList names;
        bool writing = false;
        bool dirty = false;
        for (const auto &widget : editors) {
            auto *editor = dynamic_cast<KitSaveParticipant *>(widget.data());
            writing |= editor ? editor->isSaving() : recordSaving_;
            dirty |= editor ? editor->hasUnsavedChanges() : recordDirty();
            names << widget->windowTitle().remove(QStringLiteral("[*]"));
        }
        const auto buttons = QMessageBox::Save | QMessageBox::Cancel;
        const auto choice = !dirty ? QMessageBox::Save : QMessageBox::question(this, tr("Unsaved Changes"),
                tr("Save all changes before closing the Creation Kit?\n\n%1").arg(names.join(u'\n')),
                writing ? buttons : buttons | QMessageBox::Discard, QMessageBox::Save);
        if (choice != QMessageBox::Discard) {
            event->ignore();
            if (choice == QMessageBox::Save) {
                saveAll(true);
            }
            return;
        }
    }
    captureVisibleLayout();
    layoutSave_.stop();
    closingLayout_ = true;
    // Texture Lab exports are explicit and a running conversation can veto
    // shutdown. Do not discard any project draft until that choice is final.
    if (textureLab_ && !textureLab_->close()) {
        closingLayout_ = false;
        event->ignore();
        return;
    }
    for (const auto &widget : editors) {
        if (auto *editor = dynamic_cast<KitSaveParticipant *>(widget.data())) {
            editor->discardChanges();
        }
    }
    if ((environment_ && !environment_->close()) || (recordDialog_ && !recordDialog_->close()) ||
            !closeMaterialEditors() || !closeGeneratorWindows()) {
        closingLayout_ = false;
        event->ignore();
        return;
    }
    if (cellView_) {
        cellView_->close();
    }
    delete regionsWindow_;
    delete worldPreview_;
    delete assetPreview_.data();
    if (imageInspector_) {
        imageInspector_->close();
    }
    if (worldspaces_) {
        worldspaces_->close();
    }
    renderer3D_->close();
    warnings_->close();
    objectWindow_->close();
    QMainWindow::closeEvent(event);
    if (event->isAccepted()) {
        saveWindowLayout();
    } else {
        closingLayout_ = false;
    }
}

void MainWindow::showWarnings() {
    if (!warnings_->isVisible()) {
        restoreWindowPlacement(*warnings_, warningsLayoutKey);
    }
    presentToolWindow(*warnings_);
}

void MainWindow::runProjectCheck(const QString &check) {
    if (paths_.project.isEmpty() || busy_) {
        statusBar()->showMessage(paths_.project.isEmpty() ? tr("Open a project before running checks.") :
                tr("Finish the current project operation before running checks."), 4500);
        return;
    }
    showWarnings();
    warnings_->run(paths_, check);
}

void MainWindow::showObjectWindow() {
    if (!objectWindow_->isVisible() && !restoreWindowPlacement(*objectWindow_, objectLayoutKey)) {
        const QPoint desired = frameGeometry().topLeft() + QPoint(16, 105);
        objectWindow_->move(visiblePosition(*objectWindow_, screen(), desired));
    }
    presentToolWindow(*objectWindow_);
}

QJsonArray MainWindow::environments() const {
    QJsonArray profiles;
    for (const Record &record : std::as_const(records_)) {
        if (record.type == QString::fromLatin1(environmentType)) {
            profiles.append(QJsonObject{{QStringLiteral("name"), record.name}, {QStringLiteral("path"), record.path}});
        }
    }
    return profiles;
}

void MainWindow::showEnvironment(const QString &path) {
    if (environment_) {
        if (environment_->property("profilePath").toString() == path || !environment_->close()) {
            presentToolWindow(*environment_);
            return;
        }
    }
    auto *editor = new EnvironmentDialog(paths_, path, objectWindow_);
    environment_ = editor;
    editor->setAttribute(Qt::WA_DeleteOnClose);
    editor->setProperty("profilePath", path);
    editor->canAssign = [this](const QString &level) {
        return !worldPreview_ || worldPreview_->suspendForAssignment(level);
    };
    editor->assignmentFinished = [this](const QString &level) {
        if (worldPreview_) {
            worldPreview_->resumeAfterAssignment(level);
        }
    };
    editor->published = [this, editor](const QString &published) {
        editor->setProperty("profilePath", published);
        rememberEdit(published, {}, revisionFor(paths_.project, published));
        if (currentType_ == QString::fromLatin1(environmentType)) {
            preferredPath_ = published;
        }
        refresh();
    };
    presentToolWindow(*editor);
}

void MainWindow::showTextureLab() {
    if (paths_.project.isEmpty()) {
        QMessageBox::information(this, tr("Texture Lab"), tr("Open a Godot project before authoring textures."));
        return;
    }
    if (!textureLab_) {
        textureLab_ = new TextureLabDialog(paths_.project, this);
        textureLab_->setAttribute(Qt::WA_DeleteOnClose);
        restoreWindowPlacement(*textureLab_, textureLayoutKey);
        watchWindow(*textureLab_, textureLayoutKey);
        connect(textureLab_, &TextureLabDialog::textureSaved, this, [this](const QString &filePath) {
            const auto root = QFileInfo(paths_.project).canonicalFilePath();
            const auto saved = QFileInfo(filePath).canonicalFilePath();
            if (root.isEmpty() || saved.isEmpty()) return;
            const auto relative = QDir(root).relativeFilePath(saved);
            if (QDir::isAbsolutePath(relative) || relative.startsWith(u'.') || relative.contains(QStringLiteral("/."))) return;
            if (relative.startsWith(QStringLiteral("textures/"))) {
                if (!pendingLabFiles_.contains(filePath)) {
                    pendingLabFiles_.append(filePath);
                }
                runLabImport();
            } else {
                // Preserve a custom export path. The existing refresh tells the
                // open editor about it without copying it into textures/imported.
                const auto resource = QStringLiteral("res://") + relative;
                if (!pendingLabExports_.contains(resource)) pendingLabExports_.append(resource);
                refresh();
            }
        });
    }
    presentToolWindow(*textureLab_);
}

void MainWindow::showRenderWindow() {
    if(renderer3D_->hasRuntime()) {
        presentToolWindow(*renderer3D_);
        return;
    }
    if (worldPreview_ && renderer3D_->hasSource()) {
        worldPreview_->showInRenderWindow();
    } else {
        showCellView();
    }
}

QJsonArray MainWindow::regionObjectAssets() const {
    // Match Object Window paths and exclude intermediate meshes such as trunk shadows.
    QJsonArray assets;
    for (const auto &record : records_) {
        if (isWorldObjectRecord(record.type)) {
            assets.append(QJsonObject{{"path", record.path}, {"name", record.name},
                                      {"type", record.metadata.value("resource_type")}});
        }
    }
    return assets;
}

void MainWindow::ensureRegionEditor() {
    if (paths_.project.isEmpty()) {
        return;
    }
    if (!regionsWindow_) {
        regionsWindow_ = new RegionDialog(paths_, this, RegionDialog::Mode::RegionMap);
        regionsWindow_->saveAllRequested = [this] { saveAll(); };
        regionsWindow_->setObjectAssets(regionObjectAssets());
        regionsWindow_->linkRegionScene(worldPreview_);
        regionsWindow_->openTextureSet = [this](const QString &path) {
            if (!path.isEmpty()) {
                editTextureSet(path);
            }
        };
        regionsWindow_->terrainSaved = [this] {
            if (cellView_) {
                cellView_->refreshTerrain();
            }
        };
        regionsWindow_->setWindowFlag(Qt::Window, true);
        regionsWindow_->setWindowTitle(tr("Regions[*]"));
        regionsWindow_->setAttribute(Qt::WA_DeleteOnClose);
        restoreWindowPlacement(*regionsWindow_, regionLayoutKey);
        watchWindow(*regionsWindow_, regionLayoutKey);
        connect(regionsWindow_, &QObject::destroyed, this, [this] { regionsWindow_ = nullptr; });
    }
}

void MainWindow::showRegions() {
    ensureRegionEditor();
    if (regionsWindow_) {
        presentToolWindow(*regionsWindow_);
    }
}

void MainWindow::showWorldspaces(bool onlyIfEmpty) {
    if (worldspaces_) {
        presentToolWindow(*worldspaces_);
        return;
    }
    if (paths_.project.isEmpty() || busy_) {
        statusBar()->showMessage(tr("Wait for the project catalogue to load before creating a world."), 4500);
        return;
    }
    auto paths = paths_;
    paths.bridge = QFileInfo(paths_.bridge).absolutePath() + QStringLiteral("/region_store.gd");
    setBusy(true, tr("Reading worldspaces…"));
    bridge_.submit(paths, {{QStringLiteral("action"), QStringLiteral("cell_catalog")}}, [this, onlyIfEmpty](const QJsonObject &response) {
        setBusy(false, tr("Project loaded"));
        if (!response.value(QStringLiteral("ok")).toBool()) {
            showError(response);
            return;
        }
        const auto levels = response.value(QStringLiteral("levels")).toArray();
        if (closingLayout_ || (onlyIfEmpty && !levels.isEmpty())) {
            return;
        }
        QJsonArray materials;
        for (const auto &record : std::as_const(records_)) {
            if (record.type == QString::fromLatin1(materialType) && record.metadata.value("terrain_compatible").toBool(true)) {
                materials.append(QJsonObject{{QStringLiteral("name"), record.name}, {QStringLiteral("path"), record.path}});
            }
        }
        worldspaces_ = new WorldspaceDialog(paths_, levels, materials, this);
        worldspaces_->setEnvironments(environments());
        worldspaces_->setAttribute(Qt::WA_DeleteOnClose);
        worldspaces_->canAssign = [this](const QString &level) {
            return !worldPreview_ || worldPreview_->suspendForAssignment(level);
        };
        worldspaces_->assignmentFinished = [this](const QString &level) {
            if (worldPreview_) {
                worldPreview_->resumeAfterAssignment(level);
            }
        };
        worldspaces_->environmentSaved = [this](const QString &path) {
            rememberEdit(path, {}, revisionFor(paths_.project, path));
            refresh();
        };
        worldspaces_->openWorld = [this](const QString &level) { showCellView(level); };
        presentToolWindow(*worldspaces_);
    });
}

void MainWindow::showCellView(const QString &preferred) {
    if (paths_.project.isEmpty()) {
        return;
    }
    if (!cellView_) {
        cellView_ = new CellView(paths_, this, preferred);
        cellView_->createWorld = [this] { showWorldspaces(); };
        cellView_->setAttribute(Qt::WA_DeleteOnClose);
        restoreWindowPlacement(*cellView_, cellLayoutKey);
        watchWindow(*cellView_, cellLayoutKey);
        connect(cellView_, &QObject::destroyed, this, [this] { cellView_ = nullptr; });
        cellView_->locateCell = [this](const QString &level, int x, int z, double size, const QString &name, const QRectF &frame) {
            showTerrainCell(level, x, z, size, name, frame);
        };
        cellView_->openMaterial = [this](const QJsonObject &context) { openTerrainMaterial(context); };
        cellView_->locateRegion = [this](const QString &level, const QString &id) {
            showRegions();
            if (regionsWindow_) {
                regionsWindow_->focusLevel(level);
                regionsWindow_->focusRegion(id);
            }
        };
    } else if (!preferred.isEmpty()) {
        cellView_->reloadWorlds(preferred);
    }
    presentToolWindow(*cellView_);
}

bool MainWindow::showTerrainCell(const QString &level, int x, int z, double size, const QString &name, const QRectF &frame) {
    if(nativeCells_->isChecked()) {
        if(findChild<QWidget *>("nativePlay") || game_.active()) {
            statusBar()->showMessage(tr("Stop play before browsing native cells."),4500);
            return false;
        }
        if(worldPreview_ && (worldPreview_->hasUnsavedChanges() || worldPreview_->isSaving())) {
            statusBar()->showMessage(tr("Finish editing the world before browsing the saved export."),4500);
            return false;
        }
        const auto path=QCoreApplication::applicationDirPath()+"/"+QFileInfo(level).completeBaseName()+".dworld";
        if(!QFileInfo::exists(path)) {
            QMessageBox::information(this,tr("Crimson Cell Preview"),tr("Missing native export: %1").arg(path));
            return false;
        }
        renderer3D_->closeRuntime();
        auto *page=new QWidget(renderer3D_->viewport()->parentWidget());
        auto *layout=new QVBoxLayout(page);
        layout->setContentsMargins(0,0,0,0);
        auto *status=new QLabel(page);
        auto *view=createNativeView(page,paths_.project,level,status,frame.isValid()?frame.center().x():x,
                                   frame.isValid()?frame.center().y():z,size);
        if(!view) {delete page;return false;}
        layout->addWidget(view,1);
        layout->addWidget(status);
        nativeLevel_=level;
        renderer3D_->presentRuntime(page);
        view->setFocus();
        return true;
    }
    if (!worldPreview_) {
        worldPreview_ = new RegionDialog(paths_, this, RegionDialog::Mode::Scene);
        worldPreview_->playRequested = [this](const QJsonObject &spawn) { requestPlay(true, spawn); };
        worldPreview_->playShortcut = [this](int key) {
            if (key == 8) {
                game_.stop();
            } else {
                requestPlay(key == 6, {}, key == 105);
            }
        };
        worldPreview_->saveAllRequested = [this] { saveAll(); };
        if (regionsWindow_) {
            regionsWindow_->linkRegionScene(worldPreview_);
        }
        worldPreview_->terrainSaved = [this] {
            if (cellView_) {
                cellView_->refreshTerrain();
            }
        };
        worldPreview_->regionsRequested = [this](const QString &level, bool automatic) {
            showRegions();
            if (regionsWindow_) {
                regionsWindow_->focusLevel(level, automatic);
            }
        };
        worldPreview_->regionOverlayRequested = [this](const QString &level) {
            ensureRegionEditor();
            if (regionsWindow_) {
                regionsWindow_->toggleRegionOverlay(level);
            }
        };
        for (auto it = sceneTools_.cbegin(); it != sceneTools_.cend(); ++it) {
            QAction *tool = it.value();
            QAction *source = worldPreview_->findChild<QAction *>(it.key());
            if (!source) {
                continue;
            }
            const auto update = [tool, source] {
                tool->setEnabled(source->isEnabled());
                tool->setChecked(source->isChecked());
                tool->setToolTip(tool->text() + "\n" + source->toolTip());
            };
            connect(source, &QAction::changed, tool, update);
            connect(tool, &QAction::triggered, source, &QAction::trigger);
            connect(source, &QObject::destroyed, tool, [tool] {
                tool->setChecked(false);
                tool->setEnabled(false);
                tool->setToolTip(tool->text() + tr(" — Open a cell in Cell View first."));
            });
            update();
        }
        connect(worldPreview_, &QObject::destroyed, this, [this] { worldPreview_ = nullptr; });
        for (auto *tool : worldPreview_->previewTools()) {
            const auto key = QStringLiteral("render_") + tool->objectName();
            restoreWindowPlacement(*tool, key);
            watchWindow(*tool, key);
        }
    }
    if (!worldPreview_->showCellInRenderWindow(level, x, z, size, frame)) {
        return false;
    }
    clearTerrainPreview();
    const QString position = tr("X %1 m  |  Z %2 m").arg(x).arg(z);
    coordinates_->setText(name.isEmpty() ? position : tr("%1  |  %2").arg(name, position));
    return true;
}

void MainWindow::openTerrainMaterial(const QJsonObject &context) {
    const auto path = context.value(QStringLiteral("path")).toString();
    const bool editable = context.value(QStringLiteral("editable")).toBool();
    if (editable && busy_ && !materialEditors_.value(path)) {
        statusBar()->showMessage(tr("Wait for the project operation to finish before opening a terrain material."), 4500);
        return;
    }
    if (!showTerrainCell(context.value(QStringLiteral("level")).toString(), context.value(QStringLiteral("center_x")).toInt(),
                         context.value(QStringLiteral("center_z")).toInt(), context.value(QStringLiteral("cell_size")).toDouble(),
                         context.value(QStringLiteral("target")).toString()) || !editable || path.isEmpty()) {
        return;
    }
    if (!materialEditors_.value(path)) {
        editTextureSet(path);
    }
    terrainEditor_ = materialEditors_.value(path);
    if (terrainEditor_) {
        terrainEditor_->setTerrainContext(context);
        presentToolWindow(*terrainEditor_);
    }
}

void MainWindow::clearTerrainPreview() {
    if (terrainEditor_) {
        terrainEditor_->setTerrainContext({});
        terrainEditor_.clear();
        if (worldPreview_) {
            worldPreview_->clearTerrainMaterial();
        }
    }
}

void MainWindow::refresh() {
    if (busy_ || importJob_) {
        refreshPending_ = true;
        return;
    }
    refreshPending_ = false;
    if (preferredPath_.isEmpty()) {
        if (const Record *selection = selectedRecord()) {
            preferredPath_ = selection->path;
        }
    }
    project_->setText(paths_.project.isEmpty() ? tr("No project") : QDir(paths_.project).dirName());
    project_->setToolTip(QDir::toNativeSeparators(paths_.project));
    setBusy(true, tr("Reading project records…"));
    QJsonObject request{{QStringLiteral("action"), QStringLiteral("catalog")}};
    if (!pendingLabExports_.isEmpty()) {
        request.insert(QStringLiteral("saved_images"), QJsonArray::fromStringList(std::exchange(pendingLabExports_, QStringList{})));
    }
    bridge_.submit(paths_, request, [this](const QJsonObject &response) {
        if (!response.value(QStringLiteral("ok")).toBool()) {
            setBusy(false);
            showError(response);
            return;
        }
        records_.clear();
        const QJsonArray audioTypes = response.value(QStringLiteral("audio_types")).toArray();
        for (auto item = nativeAudioCategories_.cbegin(); item != nativeAudioCategories_.cend(); ++item) {
            item.value()->setHidden(!audioTypes.contains(QJsonValue(item.key())));
        }
        const QJsonArray rows = response.value(QStringLiteral("records")).toArray();
        records_.reserve(rows.size());
        for (const QJsonValue &value : rows) {
            const QJsonObject row = value.toObject();
            records_.append({
                row.value(QStringLiteral("type")).toString(),
                row.value(QStringLiteral("name")).toString(),
                row.value(QStringLiteral("path")).toString(),
                row.value(QStringLiteral("metadata")).toObject()
            });
        }
        QJsonArray weather;
        QJsonArray surfaces;
        for (const auto &record : std::as_const(records_)) {
            if (record.type == QString::fromLatin1(weatherType)) {
                weather.append(QJsonObject{{QStringLiteral("id"), record.path}, {QStringLiteral("name"), record.name}});
            } else if (record.type == QString::fromLatin1(materialType) && record.metadata.value("terrain_compatible").toBool(true)) {
                QJsonObject surface{{"path", record.path}, {"name", record.name}};
                for (const auto &key : {QStringLiteral("albedo"), QStringLiteral("albedo_color")}) {
                    if (record.metadata.contains(key)) {
                        surface.insert(key, record.metadata.value(key));
                    }
                }
                surfaces.append(surface);
            }
        }
        if (worldspaces_) {
            worldspaces_->setTextureSets(surfaces);
            worldspaces_->setEnvironments(environments());
        }
        if (regionsWindow_) {
            regionsWindow_->setTextureSets(surfaces);
            regionsWindow_->setObjectAssets(regionObjectAssets());
        }
        PreviewWeatherState::instance()->setWeatherCatalogue(weather);
        refillTable();
        setBusy(false, tr("Project loaded"));
        if (firstWorldRead_) {
            firstWorldRead_ = false;
            showWorldspaces(true);
        }
    });
}

void MainWindow::restoreRecord(bool undo) {
    if (busy_ || recordDialog_ || (undo && historyPosition_ == 0) || (!undo && historyPosition_ == history_.size())) {
        return;
    }

    const qsizetype index = undo ? historyPosition_ - 1 : historyPosition_;
    const RecordChange &change = history_.at(index);
    setBusy(true, undo ? tr("Undoing record change…") : tr("Redoing record change…"));
    QJsonObject request{
        {QStringLiteral("path"), change.path},
        {QStringLiteral("revision"), change.revision}
    };
    if (!undo && !change.deletedType.isEmpty()) {
        request.insert(QStringLiteral("action"), QStringLiteral("delete"));
        request.insert(QStringLiteral("type"), change.deletedType);
    } else {
        request.insert(QStringLiteral("action"), QStringLiteral("restore"));
        request.insert(QStringLiteral("snapshot"), undo ? change.before : change.after);
    }
    bridge_.submit(paths_, request, [this, undo, index](const QJsonObject &response) {
        setBusy(false);
        if (!response.value(QStringLiteral("ok")).toBool()) {
            showError(response);
            return;
        }
        if (response.contains(QStringLiteral("live_warning"))) {
            QMessageBox::information(this, tr("Live Weather"), response.value(QStringLiteral("live_warning")).toString());
        }
        RecordChange &change = history_[index];
        const QString updated = response.value(QStringLiteral("revision")).toString();
        rememberEdit(change.path, change.revision, updated);
        if (change.path.startsWith(QString::fromLatin1(presetFolder))) {
            PreviewWeatherState::instance()->weatherPublished(change.path);
        }
        change.revision = updated;
        historyPosition_ += undo ? -1 : 1;
        preferredPath_ = change.revision.isEmpty() ? QString() : change.path;
        table_->setCurrentIndex({});
        refresh();
    });
}

void MainWindow::updateRecordColumns() {
    if (tableType_ == currentType_) {
        return;
    }
    auto *recordTable = static_cast<RecordTable *>(table_);
    recordTable->saveColumns(tableType_);
    recordTable->configuring = true;
    tableType_ = currentType_;
    using Column = RecordTableModel::Column;
    QVector<Column> columns {{tr("Name"), tr("The record's display name."), 0}};
    if (currentType_ == QString::fromLatin1(environmentType)) {
        columns.append({tr("Default Climate"), tr("Global climate used outside regional overrides."), 190});
        columns.append({tr("Starting Weather"), tr("Weather at world startup."), 170});
        columns.append({tr("Worlds"), tr("Number of worldspaces using this environment."), 78, true});
    } else if (currentType_ == QString::fromLatin1(climateType)) {
        columns.append({tr("Schedule"), tr("How often this climate chooses a weather profile, or Manual when automatic weather is disabled."), 130});
        columns.append({tr("Forecast"), tr("Whether the monthly forecast or the seasonal configuration supplies temperature and eligible weather."), 88});
        columns.append({tr("Presets"), tr("Distinct nonzero weather choices configured in this climate's tables."), 70, true});
    } else if (currentType_ == QString::fromLatin1(weatherType)) {
        columns[0].width = 148;
        columns.append({tr("Modules"), tr("Weather modules assigned to this preset."), 0});
        columns.append({tr("Temp. Offset"), tr("Temperature change in Celsius when the active climate uses relative temperature."), 95, true});
        columns.append({tr("Thunder"), tr("Whether this weather assigns its own thunder sound or uses the sky rig's default."), 82});
    } else if (currentType_ == QString::fromLatin1(soundType)) {
        columns.append({tr("Playback"), tr("How this sound set selects the next clip."), 165});
        columns.append({tr("Clips"), tr("The number of entries in the sound set."), 72, true});
    } else if (currentType_ == QString::fromLatin1(clipType)) {
        columns.append({tr("Format"), tr("The format of the imported audio file."), 72});
        columns.append({tr("Duration"), tr("Playback length of the clip in seconds."), 82, true});
        columns.append({tr("Source"), tr("Known source of the imported file. Hover for the original path when available."), 110});
    } else if (currentType_ == QString::fromLatin1(descriptorType)) {
        columns.append({tr("Bus"), tr("Mixer bus used for this sound."), 84});
        columns.append({tr("Playback"), tr("Whether the source repeats until stopped."), 95});
        columns.append({tr("Gain"), tr("Playback gain in decibels relative to the source."), 82, true});
    } else if (currentType_ == QString::fromLatin1(musicType)) {
        columns.append({tr("Tracks"), tr("The number of entries in the weighted track list."), 70, true});
        columns.append({tr("Priority"), tr("Lower numbers take precedence over other music types."), 78, true});
        columns.append({tr("Fade"), tr("Transition duration in seconds."), 78});
    } else if (currentType_ == QString::fromLatin1(reverbType)) {
        columns.append({tr("Room Size"), tr("Relative size of the reverberating space."), 90, true});
        columns.append({tr("Predelay"), tr("Time before early reflections, in milliseconds."), 90, true});
        columns.append({tr("Wet Mix"), tr("Gain of the reverberant signal."), 85, true});
    } else if (currentType_ == QString::fromLatin1(acousticType)) {
        columns.append({tr("Reverb"), tr("Reverb profile applied inside this space."), 155});
        columns.append({tr("Ambience"), tr("Sound descriptor that provides the space's ambient audio."), 155});
    } else if (isWorldObjectRecord(currentType_) || currentType_ == QString::fromLatin1(worldObjectsType)) {
        columns.append({tr("Family"), tr("Botanical family used by the vegetation generator."), 150});
        columns.append({tr("Kind"), tr("Whether this variation represents a plant or tree."), 78});
    } else if (isImageRecord(currentType_) || isMaterialRecord(currentType_)) {
        columns.append({tr("Preview"), tr("Click a thumbnail for a larger preview. Double-click the name to edit the resource."), 72});
        columns.append({tr("Resource Type"), tr("The native Godot resource type."), 150});
        columns.append({tr("Format"), tr("The file format of the project asset."), 80});
    } else if (currentType_ == QString::fromLatin1(weatherLayerType)) {
        columns.append({tr("Driver"), tr("Weather condition controlling this sound layer."), 75});
        columns.append({tr("Sound"), tr("Sound descriptor used for this layer."), 125});
        columns.append({tr("Covered Gain"), tr("Gain in decibels in covered areas."), 103, true});
    }
    const bool previews = isImageRecord(currentType_) || isMaterialRecord(currentType_);
    table_->setSelectionMode(isWorldObjectRecord(currentType_) || currentType_ == QString::fromLatin1(worldObjectsType)
            ? QAbstractItemView::ExtendedSelection : QAbstractItemView::SingleSelection);
    recordModel_->setColumns(columns, previews);
    table_->verticalHeader()->setDefaultSectionSize(qMax(previews ? previewSide + 4 : 18, table_->fontMetrics().height() + 4));
    auto *header = table_->horizontalHeader();
    for (int index = 0; index < recordModel_->columnCount(); ++index) {
        const Column &column = columns.at(index);
        header->setSectionResizeMode(index, QHeaderView::Interactive);
        table_->setColumnWidth(index, column.width > 0 ? column.width : 240);
    }
    recordTable->restoreColumns(tableType_);
}

void MainWindow::refillTable() {
    const QString filter = search_->text().trimmed();
    const auto *category = objects_->currentItem();
    const QString objectCategory = category ? category->data(0, objectCategoryRole).toString() : QString();
    const bool allWorldObjects = currentType_ == QString::fromLatin1(worldObjectsType);
    const QString wanted = preferredPath_.isEmpty() ? table_->currentIndex().data(RecordTableModel::PathRole).toString() : preferredPath_;
    const QSignalBlocker blockSelection(table_->selectionModel());
    QStringList kept;
    if (preferredPath_.isEmpty() && table_->selectionMode() == QAbstractItemView::ExtendedSelection) {
        for (const auto &index : table_->selectionModel()->selectedRows()) kept.append(index.data(RecordTableModel::PathRole).toString());
    }
    updateRecordColumns();
    QVector<int> matching;
    matching.reserve(records_.size());
    const bool editedOnly = editedOnly_->isChecked();
    for (int index = 0; index < records_.size(); ++index) {
        const Record &record = records_.at(index);
        const bool sameCategory = allWorldObjects ? isWorldObjectRecord(record.type) : record.type == currentType_;
        if (sameCategory &&
                (objectCategory.isEmpty() || record.metadata.value(QStringLiteral("object_category")).toString() == objectCategory) &&
                (!editedOnly || editedForms_.contains(record.path) || record.metadata.value(QStringLiteral("edited")).toBool()) &&
                RecordTableModel::matches(record, filter)) {
            matching.append(index);
        }
    }
    const auto *header = table_->horizontalHeader();
    recordModel_->setRecords(records_, std::move(matching), header->sortIndicatorSection(), header->sortIndicatorOrder());
    if (!wanted.isEmpty()) {
        const QModelIndex target = recordModel_->findPath(wanted);
        if (target.isValid()) {
            table_->setCurrentIndex(target);
            table_->scrollTo(target);
            preferredPath_.clear();
        }
    }
    if (kept.size() > 1) {
        QItemSelection selection;
        for (const auto &path : kept) {
            const auto idx = recordModel_->findPath(path);
            if (idx.isValid()) selection.select(idx, idx);
        }
        table_->selectionModel()->select(selection, QItemSelectionModel::ClearAndSelect | QItemSelectionModel::Rows);
    }
    const int count = recordModel_->rowCount();
    count_->setText(count == 1 ? tr("1 record") : tr("%1 records").arg(count));
    updateObjectCount();
    empty_->setVisible(count == 0);
    if (currentType_.isEmpty()) {
        empty_->setText(tr("Choose an object category."));
    } else {
        const bool filtering = !filter.isEmpty() || editedOnly_->isChecked();
        empty_->setText(filtering ? tr("No records match the filter.") : tr("No records in this category."));
    }
    updateActions();
}

const MainWindow::Record *MainWindow::selectedRecord() const {
    return recordModel_->record(table_->currentIndex().row());
}

void MainWindow::activateRecord() {
    const Record *current = selectedRecord();
    if (busy_ || !current || current->type == QString::fromLatin1(clipType)) {
        return;
    }
    const Record record = *current;
    if (record.type == QString::fromLatin1(environmentType)) {
        showEnvironment(record.path);
        return;
    }
    if (isWorldObjectRecord(record.type)) {
        inspectWorldObject(record);
        return;
    }
    if (isImageRecord(record.type)) {
        inspectImage(record);
        return;
    }
    if (isMaterialRecord(record.type)) {
        editTextureSet(record.path);
        return;
    }
    if (recordDialog_) {
        presentToolWindow(*recordDialog_);
        return;
    }
    setBusy(true, tr("Opening %1…").arg(record.name));
    bridge_.submit(paths_, {{QStringLiteral("action"), QStringLiteral("read")}, {QStringLiteral("path"), record.path}},
        [this, record](const QJsonObject &response) {
            setBusy(false);
            if (!response.value(QStringLiteral("ok")).toBool()) {
                showError(response);
                return;
            }
            editRecord(record.type, response.value(QStringLiteral("data")).toObject(), record.path,
                       response.value(QStringLiteral("revision")).toString());
        });
}

void MainWindow::newRecord() {
    if (busy_) {
        return;
    }
    if (currentType_ == QString::fromLatin1(environmentType)) {
        showEnvironment();
        return;
    }
    if (currentType_ == QString::fromLatin1(materialType)) {
        editTextureSet();
        return;
    }
    if (recordDialog_) {
        return;
    }
    if (currentType_ == QString::fromLatin1(climateType)) {
        editRecord(currentType_, {}, {}, {});
    } else if (currentType_ == QString::fromLatin1(weatherType) || currentType_ == QString::fromLatin1(soundType) ||
               !nativeAudioFolder(currentType_).isEmpty()) {
        const QString type = currentType_;
        const QString action = type == QString::fromLatin1(soundType) ? QStringLiteral("new_sound") :
                type == QString::fromLatin1(weatherType) ? QStringLiteral("new_weather") : QStringLiteral("defaults");
        setBusy(true, tr("Preparing a record…"));
        bridge_.submit(paths_, {{QStringLiteral("action"), action}, {QStringLiteral("type"), type}},
            [this, type](const QJsonObject &response) {
                setBusy(false);
                if (!response.value(QStringLiteral("ok")).toBool()) {
                    showError(response);
                    return;
                }
                editRecord(type, response.value(QStringLiteral("data")).toObject(), {}, {});
            });
    }
}

void MainWindow::inspectWorldObject(const Record &record) {
    const QString kind = record.type == QString::fromLatin1(vegetationType) ?
            QStringLiteral("vegetation") : QStringLiteral("model");
    if (assetPreview_ && assetPreview_->previewFailed()) {
        if (!assetPreview_->close()) {
            return;
        }
        delete assetPreview_.data();
    }
    if (!assetPreview_) {
        assetPreview_ = new GeneratorDialog(paths_, kind, objectWindow_, record.path);
        assetPreview_->openMaterial = [this](const QJsonObject &row, const QString &model, const QString &kind) {
            editTextureSet(row.value("material_path").toString(), {}, model, kind,
                    row.value("stack_editable").toBool() ? row.value("id").toString() : QString{});
        };
        assetPreview_->setAttribute(Qt::WA_DeleteOnClose);
        assetPreview_->assetSaved = [this](const QString &path, const QString &before, const QString &after) {
            rememberEdit(path, before, after);
            if (editedOnly_->isChecked()) {
                refillTable();
            }
        };
    }
    assetPreview_->inspectAsset(kind, record.path, record.name);
    presentToolWindow(*assetPreview_);
}

void MainWindow::openGenerator(const QString &kind) {
    if (busy_ || paths_.project.isEmpty()) {
        return;
    }
    auto *dialog = generatorWindows_.value(kind).data();
    if (!dialog) {
        dialog = new GeneratorDialog(paths_, kind, this);
        dialog->setAttribute(Qt::WA_DeleteOnClose);
        generatorWindows_.insert(kind, dialog);
        dialog->assetPublished = [this, kind](const QString &path) {
            if (kind == QStringLiteral("mountain")) {
                focusPublishedRecord(QString::fromLatin1(staticType), path, QFileInfo(path).completeBaseName());
            }
            // Refresh the model and its generated material through the native catalogue.
            refresh();
        };
        connect(dialog, &QDialog::finished, this, [this, kind] { generatorWindows_.remove(kind); });
    }
    presentToolWindow(*dialog);
}

bool MainWindow::closeGeneratorWindows() {
    if (assetPreview_ && !assetPreview_->close()) {
        return false;
    }
    const auto windows = generatorWindows_.values();
    for (const auto &window : windows) {
        if (window && !window->close()) {
            return false;
        }
    }
    return true;
}

void MainWindow::inspectImage(const Record &record) {
    if (imageInspector_) {
        imageInspector_->close();
    }
    auto *dialog = new ImageInspectorDialog(paths_, record.path, record.name, objectWindow_);
    imageInspector_ = dialog;
    dialog->setAttribute(Qt::WA_DeleteOnClose);
    connect(dialog, &ImageInspectorDialog::useAsReferenceRequested, this, &MainWindow::useTextureReference);
    presentToolWindow(*dialog);
}

void MainWindow::useTextureReference(const QString &resourcePath) {
    if (!resourcePath.startsWith(QStringLiteral("res://"))) {
        return;
    }
    const QDir root(paths_.project);
    const QFileInfo file(root.filePath(resourcePath.mid(6)));
    if (!file.isFile()) {
        return;
    }
    showTextureLab();
    if (textureLab_) {
        textureLab_->attachReference(file.absoluteFilePath());
    }
}

void MainWindow::editTextureSet(const QString &materialPath, const QString &albedoPath,
        const QString &model, const QString &kind, const QString &surface) {
    if (busy_ || paths_.project.isEmpty()) {
        return;
    }
    if (materialPath.startsWith("res://materials/generated/mesh_layers/")) {
        setBusy(true, tr("Opening layered material…"));
        bridge_.submit(paths_, {{"action", "layer_material_context"}, {"path", materialPath}},
                [this](const QJsonObject &result) {
            setBusy(false);
            if (!result.value("ok").toBool()) {
                showError(result);
                return;
            }
            const auto model = result.value("model").toString();
            for (const auto &record : std::as_const(records_)) {
                if (record.path == model && isWorldObjectRecord(record.type)) {
                    const auto kind = record.type == QString::fromLatin1(vegetationType) ? QStringLiteral("vegetation") : QStringLiteral("model");
                    editTextureSet(result.value("base").toString(), {}, model, kind, result.value("slot").toString());
                    return;
                }
            }
            QMessageBox::information(this, tr("Material Editor"), tr("The preview model is missing from the Object Window.\n%1").arg(model));
        });
        return;
    }
    const QString key = !surface.isEmpty() ? QStringLiteral("surface:") + model :
            materialPath.isEmpty() ? QStringLiteral("draft:") + albedoPath : materialPath;
    if (auto *existing = materialEditors_.value(key).data()) {
        if (!surface.isEmpty()) existing->openSurface(model, kind, surface);
        else if (!model.isEmpty()) existing->previewOnModel(model);
        presentToolWindow(*existing);
        return;
    }
    QStringList textures;
    for (const Record &record : std::as_const(records_)) {
        if (record.type == QString::fromLatin1(textureType) && record.metadata.value(QStringLiteral("map")).toBool()) {
            textures.append(record.path);
        }
    }

    auto *dialog = new MaterialEditorDialog(paths_, textures, materialPath, albedoPath, objectWindow_);
    materialEditors_.insert(key, dialog);
    if (!surface.isEmpty()) {
        auto *page = dialog->openSurface(model, kind, surface);
        page->inspectMask = [this](const QString &path) {
            inspectImage({QString::fromLatin1(textureType), QFileInfo(path).completeBaseName(), path, {}});
        };
        page->assetSaved = [this](const QString &path, const QString &before, const QString &after) {
            rememberEdit(path, before, after);
            if (assetPreview_) assetPreview_->refreshModel(path);
        };
        page->assetPublished = [this](const QString &path) {
            if (!path.isEmpty()) MaterialThumbnails::instance().invalidate(path);
            refresh();
        };
    } else if (!model.isEmpty()) {
        dialog->previewOnModel(model);
    }
    dialog->setAttribute(Qt::WA_DeleteOnClose);
    connect(dialog, &MaterialEditorDialog::terrainCellRequested, this, &MainWindow::openTerrainMaterial);
    connect(dialog, &MaterialEditorDialog::terrainPreviewRequested, this,
            [this, dialog](const QJsonObject &context, const QString &path, const QString &revision,
                           const QJsonArray &fields, bool saved) {
        if (dialog == terrainEditor_ && worldPreview_) {
            worldPreview_->previewTerrainMaterial(context, path, revision, fields, saved);
        }
    });
    connect(dialog, &QDialog::finished, this, [this, dialog] {
        if (dialog == terrainEditor_) {
            clearTerrainPreview();
        }
        for (auto editor = materialEditors_.begin(); editor != materialEditors_.end(); ++editor) {
            if (editor.value().data() == dialog) {
                materialEditors_.erase(editor);
                break;
            }
        }
        updateActions();
    });
    connect(dialog, &MaterialEditorDialog::materialSaved, this,
            [this, dialog, key](const QString &path, const QString &before) {
        if (key.startsWith("draft:") && materialEditors_.value(key) == dialog) {
            materialEditors_.remove(key);
            materialEditors_.insert(path, dialog);
        }
        rememberEdit(path, before, revisionFor(paths_.project, path));
        MaterialThumbnails::instance().invalidate(path);
        if (worldPreview_) {
            worldPreview_->regionMaterialSaved(path);
        }
        table_->setCurrentIndex({});
        preferredPath_ = path;
        refresh();
    });
    const QPoint preferred = objectWindow_->frameGeometry().topRight() + QPoint(-140, 0);
    dialog->move(visiblePosition(*dialog, objectWindow_->screen(), preferred));
    presentToolWindow(*dialog);
    updateActions();
}

bool MainWindow::closeMaterialEditors() {
    const auto editors = materialEditors_.values();
    for (const auto &editor : editors) {
        if (editor && !editor->close()) {
            return false;
        }
    }
    return true;
}

QString MainWindow::editedFormsSettingsKey() const {
    const QFileInfo project(paths_.project);
    QString canonical = project.canonicalFilePath();
    if (canonical.isEmpty()) {
        canonical = project.absoluteFilePath();
    }
#ifdef Q_OS_WIN
    canonical = canonical.toCaseFolded();
#endif
    return QStringLiteral("edited_forms/v1/") + QString::fromLatin1(QCryptographicHash::hash(canonical.toUtf8(), QCryptographicHash::Sha256).toHex());
}

void MainWindow::readEditedForms() {
    editedForms_ = QSettings().value(editedFormsSettingsKey()).toMap();
}

void MainWindow::rememberEdit(const QString &path, const QString &before, const QString &after) {
    if (paths_.project.isEmpty() || path.isEmpty() || before == after) {
        return;
    }
    const QString baseline = editedForms_.value(path, before).toString();
    if (after.isEmpty() || after == baseline) {
        editedForms_.remove(path);
    } else {
        editedForms_.insert(path, baseline);
    }
    QSettings().setValue(editedFormsSettingsKey(), editedForms_);
}

void MainWindow::editRecord(const QString &type, const QJsonObject &data, const QString &path, const QString &revision) {
    if (recordDialog_) {
        return;
    }
    const auto bindSession = [this, &type, &path, &revision](auto *dialog, auto draftData) {
        recordDialog_ = dialog;
        auto savedDraft = (dialog->*draftData)();
        if (!path.isEmpty()) {
            savedDraft.remove(QStringLiteral("file_name"));
        }
        recordSession_ = {type, path, revision, savedDraft,
                          [dialog](const QString &savedPath, const QString &name) { dialog->recordSaved(savedPath, name); },
                          [dialog](const QJsonObject &defaults) { dialog->applyDefaults(defaults); },
                          [dialog, draftData] { return (dialog->*draftData)(); }};
        dialog->saveRequested = [this, dialog, draftData] { saveRecord((dialog->*draftData)(), dialog->fileName()); };
        dialog->resetRequested = [this] { resetRecord(); };
    };
    if (type == QString::fromLatin1(weatherType) || type == QString::fromLatin1(soundType)) {
        QMap<QString, QString> sounds;
        for (const Record &record : std::as_const(records_)) {
            if (record.type == QString::fromLatin1(clipType) || (type == QString::fromLatin1(weatherType) && record.type == QString::fromLatin1(soundType))) {
                sounds.insert(record.path, record.name);
            }
        }
        if (type == QString::fromLatin1(weatherType)) {
            auto *dialog = new WeatherDialog(data, path.isEmpty(), objectWindow_, sounds);
            dialog->setPreviewWorkspace(paths_);
            dialog->setAtmospherePreview(paths_, path);
            bindSession(dialog, &WeatherDialog::weatherData);
        } else {
            auto *dialog = new SoundDialog(data, sounds, path.isEmpty(), objectWindow_);
            dialog->setProjectPath(paths_.project);
            dialog->setPreviewWorkspace(paths_);
            bindSession(dialog, &SoundDialog::soundData);
        }
    } else if (!nativeAudioFolder(type).isEmpty()) {
        AudioRecordDialog::Catalogues catalogues;
        for (const Record &record : std::as_const(records_)) {
            if (record.type == QString::fromLatin1(clipType) || record.type == QString::fromLatin1(soundType) ||
                record.type == QString::fromLatin1(descriptorType) || record.type == QString::fromLatin1(reverbType)) {
                catalogues[record.type].insert(record.path, record.name);
            }
        }
        auto *dialog = new AudioRecordDialog(type, data, std::move(catalogues), paths_, path.isEmpty(), objectWindow_);
        bindSession(dialog, &AudioRecordDialog::audioData);
    } else {
        QMap<QString, QString> weather;
        for (const Record &record : std::as_const(records_)) {
            if (record.type == QString::fromLatin1(weatherType)) {
                weather.insert(record.path, record.name);
            }
        }
        auto *dialog = new ClimateDialog(data, weather, path.isEmpty(), objectWindow_);
        bindSession(dialog, &ClimateDialog::climateData);
    }
    recordDialog_->setAttribute(Qt::WA_DeleteOnClose);
    connect(recordDialog_, &QObject::destroyed, this, [this] {
        recordDialog_.clear();
        recordSession_ = {};
        updateActions();
    });
    const QPoint desired = objectWindow_->frameGeometry().topRight() + QPoint(-140, 0);
    recordDialog_->move(visiblePosition(*recordDialog_, objectWindow_->screen(), desired));
    presentToolWindow(*recordDialog_);
    updateActions();
}

void MainWindow::saveRecord(QJsonObject draft, const QString &filename) {
    if (busy_ || !recordDialog_) {
        return;
    }
    draft.remove(QStringLiteral("file_name"));
    if (!recordSession_.path.isEmpty() && draft == recordSession_.savedDraft) {
        statusBar()->showMessage(tr("No changes to save."), 5500);
        return;
    }
    const QString &type = recordSession_.type;
    QString folder = nativeAudioFolder(type);
    if (folder.isEmpty()) {
        folder = QString::fromLatin1(type == QString::fromLatin1(soundType) ? soundFolder : presetFolder);
    }
    const QString destination = recordSession_.path.isEmpty() ? folder + filename + QStringLiteral(".tres") : recordSession_.path;
    const QPointer<QDialog> dialog = recordDialog_;
    const QString previousRevision = recordSession_.revision;
    recordSaving_ = true;
    dialog->setEnabled(false);
    setBusy(true, tr("Saving %1…").arg(draft.value(QStringLiteral("name")).toString()));
    bridge_.submit(paths_, {
        {QStringLiteral("action"), QStringLiteral("save")}, {QStringLiteral("path"), destination},
        {QStringLiteral("revision"), recordSession_.revision}, {QStringLiteral("data"), draft}, {QStringLiteral("type"), type}
    }, [this, dialog, draft, destination, previousRevision](const QJsonObject &response) {
        recordSaving_ = false;
        if (dialog) {
            dialog->setEnabled(true);
        }
        auto done = std::exchange(recordCompletion_, {});
        setBusy(false);
        if (!response.value(QStringLiteral("ok")).toBool()) {
            if (done) {
                done(false, response.value("error").toString(tr("The record could not be saved.")));
            } else {
                showError(response);
            }
            return;
        }
        const QJsonObject history = response.value(QStringLiteral("history")).toObject();
        const QString savedRevision = response.value(QStringLiteral("revision")).toString(history.value(QStringLiteral("revision")).toString());
        const QString name = response.value(QStringLiteral("data")).toObject().value(QStringLiteral("name")).toString(draft.value(QStringLiteral("name")).toString());
        rememberEdit(destination, previousRevision, savedRevision);
        if (destination.startsWith(QString::fromLatin1(presetFolder))) {
            PreviewWeatherState::instance()->weatherPublished(destination);
        }
        if (dialog && recordDialog_ == dialog) {
            recordSession_.path = destination;
            recordSession_.revision = savedRevision;
            recordSession_.savedDraft = draft;
            recordSession_.markSaved(destination, name);
        }
        if (history.contains(QStringLiteral("before")) && history.value(QStringLiteral("after")).isString() &&
            history.value(QStringLiteral("before")) != history.value(QStringLiteral("after")) && !savedRevision.isEmpty()) {
            history_.resize(historyPosition_);
            history_.append({destination, history.value(QStringLiteral("before")),
                            history.value(QStringLiteral("after")), savedRevision});
            ++historyPosition_;
        }
        const QString filter = search_->text().trimmed();
        if (!draft.value(QStringLiteral("name")).toString().contains(filter, Qt::CaseInsensitive) &&
            !destination.contains(filter, Qt::CaseInsensitive)) {
            search_->clear();
        }
        table_->clearSelection();
        table_->setCurrentIndex({});
        preferredPath_ = destination;
        refresh();
        if (response.contains(QStringLiteral("live_warning"))) {
            QWidget *parent = dialog ? static_cast<QWidget *>(dialog.data()) : this;
            QMessageBox::information(parent, tr("Live Weather"), response.value(QStringLiteral("live_warning")).toString());
        }
        if (done) {
            done(true, {});
        }
    });
}

void MainWindow::resetRecord() {
    if (busy_ || !recordDialog_) {
        return;
    }
    const QPointer<QDialog> dialog = recordDialog_;
    setBusy(true, tr("Reading record defaults…"));
    bridge_.submit(paths_, {{QStringLiteral("action"), QStringLiteral("defaults")},
                            {QStringLiteral("path"), recordSession_.path}, {QStringLiteral("type"), recordSession_.type}},
                   [this, dialog](const QJsonObject &response) {
        setBusy(false);
        if (!dialog || recordDialog_ != dialog) {
            return;
        }
        if (!response.value(QStringLiteral("ok")).toBool()) {
            showError(response);
            return;
        }
        QJsonObject editable = response.value(QStringLiteral("data")).toObject();
        editable.remove(QStringLiteral("name"));
        editable.remove(QStringLiteral("file_name"));
        recordSession_.applyDefaults(editable);
        statusBar()->showMessage(tr("Defaults applied to the open draft."), 5500);
    });
}

void MainWindow::setBusy(bool busy, const QString &message) {
    busy_ = busy;
    if (!busy_ && !importJob_ && (refreshPending_ || !pendingLabFiles_.isEmpty())) {
        QTimer::singleShot(0, this, &MainWindow::runLabImport);
    }
    statusBar()->showMessage(message, busy ? 0 : 5500);
    updateActions();
}

void MainWindow::updateActions() {
    const bool projectOpen = !paths_.project.isEmpty();
    const bool usable = !busy_ && projectOpen;
    const bool weather = currentType_ == QString::fromLatin1(weatherType);
    const bool climate = currentType_ == QString::fromLatin1(climateType);
    const bool sound = currentType_ == QString::fromLatin1(soundType);
    const auto nativeAudio = nativeAudioCategories_.value(currentType_);
    const bool textureSet = currentType_ == QString::fromLatin1(materialType);
    const bool environment = currentType_ == QString::fromLatin1(environmentType);
    const bool create = usable && (environment || textureSet || (!recordDialog_ &&
            (weather || climate || sound || (nativeAudio && !nativeAudio->isHidden()))));
    const Record *record = selectedRecord();
    const bool edit = usable && record && record->type != QString::fromLatin1(clipType) &&
        (!isImageRecord(record->type) || record->metadata.value(QStringLiteral("image")).toBool() || record->metadata.value(QStringLiteral("map")).toBool());
    openAction_->setEnabled(!savingAll_ && !busy_ && !recordDialog_ && !importJob_ && pendingLabFiles_.isEmpty() && pendingLabExports_.isEmpty());
    createWorldAction_->setEnabled(usable);
    worldspacesAction_->setEnabled(usable);
    importAudioAction_->setEnabled(usable && !recordDialog_ && !importJob_);
    refreshAction_->setEnabled(usable);
    newAction_->setEnabled(create);
    editAction_->setEnabled(edit);
    undoAction_->setEnabled(usable && !recordDialog_ && historyPosition_ > 0);
    redoAction_->setEnabled(usable && !recordDialog_ && historyPosition_ < history_.size());
    mountainGeneratorAction_->setEnabled(usable);
    newAction_->setText(environment ? tr("&New Environment...") : textureSet ? tr("&New Material...") : nativeAudio ? tr("&New %1...").arg(currentType_) :
                        weather ? tr("&New Weather...") : sound ? tr("&New Sound Set...") : tr("&New Climate..."));
    table_->setEnabled(!busy_);
    const bool clips = currentType_ == QString::fromLatin1(clipType);
    table_->setDragEnabled(usable && recordModel_->rowCount() > 0);
    const bool acceptsImport = usable && !importJob_ && !recordDialog_ && importKindForCategory(currentType_).has_value();
    table_->setAcceptDrops(acceptsImport);
    table_->viewport()->setAcceptDrops(acceptsImport);
    audioPreview_->setSource(record && (clips || sound) ? record->path : QString());
    audioPreview_->setVisible(record && (clips || sound));
}

void MainWindow::showError(const QJsonObject &response) {
    warnings_->recordIssue(tr("Project Operation"), response.value(QStringLiteral("path")).toString(),
            response.value(QStringLiteral("error")).toString());
    QWidget *parent = recordDialog_ ? static_cast<QWidget *>(recordDialog_.data()) : this;
    QMessageBox::warning(parent, tr("Project Operation"),
                         response.value(QStringLiteral("error")).toString(tr("The project operation failed.")));
}

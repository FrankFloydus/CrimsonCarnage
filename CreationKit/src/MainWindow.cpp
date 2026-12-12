#include "MainWindow.h"

#include "Appearance.h"
#include "AudioPreview.h"
#include "AudioRecordDialog.h"
#include "CellView.h"
#include "ClimateDialog.h"
#include "GeneratorDialog.h"
#include "ImageInspectorDialog.h"
#include "MaterialEditorDialog.h"
#include "PreviewWeatherToolBar.h"
#include "RegionDialog.h"
#include "RenderWindow.h"
#include "SoundDialog.h"
#include "TextureLabDialog.h"
#include "WeatherDialog.h"
#include "WarningsWindow.h"

#include <QAction>
#include <QApplication>
#include <QCheckBox>
#include <QClipboard>
#include <QContextMenuEvent>
#include <QCryptographicHash>
#include <QCloseEvent>
#include <QCursor>
#include <QDir>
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
#include <QMimeData>
#include <QPushButton>
#include <QScreen>
#include <QSettings>
#include <QSignalBlocker>
#include <QSplitter>
#include <QStatusBar>
#include <QTableWidget>
#include <QToolBar>
#include <QTreeWidget>
#include <QVBoxLayout>
#include <QUrl>

#include <algorithm>
#include <optional>

namespace {

constexpr auto climateType = "Climate";
constexpr auto weatherType = "Weather";
constexpr auto soundType = "Sound Descriptor";
constexpr auto clipType = "Sound Clip";
constexpr auto vegetationType = "Vegetation";
constexpr auto staticType = "Static";
constexpr auto worldObjectsType = "World Objects";
constexpr auto imageType = "Image";
constexpr auto textureType = "Texture";
constexpr auto textureSetType = "Texture Set";
constexpr auto materialType = "Material";
constexpr auto sidebarSettingsKey = "object_window/sidebar";
constexpr auto editedOnlySettingsKey = "object_window/edited_only";
constexpr auto presetFolder = "res://addons/dynamic_sky/presets/";
constexpr auto soundFolder = "res://data/audio/descriptors/";
constexpr int resourcePathRole = Qt::UserRole + 1;
constexpr int resourceTypeRole = Qt::UserRole + 2;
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

struct MetadataValue {
    QString text;
    QJsonValue sortNumber;
    QString tooltip = {};
};

class MetadataItem final : public QTableWidgetItem {
public:
    explicit MetadataItem(const MetadataValue &value) : QTableWidgetItem(value.text), sortNumber_(value.sortNumber) {
        setToolTip(value.tooltip.isEmpty() ? value.text : value.tooltip);
        if (sortNumber_.isDouble()) {
            setTextAlignment(Qt::AlignRight | Qt::AlignVCenter);
        }
    }

    bool operator<(const QTableWidgetItem &other) const override {
        const auto *item = dynamic_cast<const MetadataItem *>(&other);
        if (item && (sortNumber_.isDouble() || item->sortNumber_.isDouble())) {
            return sortNumber_.toDouble(-1.0e12) < item->sortNumber_.toDouble(-1.0e12);
        }
        return QTableWidgetItem::operator<(other);
    }

private:
    QJsonValue sortNumber_;
};

bool isImageRecord(const QString &type) {
    return type == QString::fromLatin1(imageType) || type == QString::fromLatin1(textureType);
}

bool isMaterialRecord(const QString &type) {
    return type == QString::fromLatin1(textureSetType) || type == QString::fromLatin1(materialType);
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

QVector<MetadataValue> metadataValues(const QString &type, const QJsonObject &metadata, const QString &path) {
    const QString empty = QStringLiteral("—");
    const auto text = [](const char *name) { return QCoreApplication::translate("ObjectWindow", name); };
    const auto choice = [&](const char *key, const QStringList &labels) {
        return labels.value(metadata.value(QString::fromLatin1(key)).toInt(-1), empty);
    };
    const auto number = [&](const char *key, const QString &unit, int decimals) {
        const QJsonValue value = metadata.value(QString::fromLatin1(key));
        return MetadataValue {value.isDouble() ? QLocale::c().toString(value.toDouble(), 'f', decimals) + unit : empty, value};
    };
    const auto reference = [&](const char *key) {
        const QString value = metadata.value(QString::fromLatin1(key)).toString();
        return MetadataValue {value.isEmpty() ? empty : value, {}};
    };

    if (type == QString::fromLatin1(climateType)) {
        QString schedule = choice("schedule", {text("Real Seconds"), text("Simulated Hour"), text("Simulated Day")});
        if (metadata.value(QStringLiteral("automatic_weather_enabled")) == QJsonValue(false)) {
            schedule = text("Manual");
        }
        const QJsonValue forecast = metadata.value(QStringLiteral("monthly_forecast_enabled"));
        return {{schedule, {}}, {forecast.isBool() ? (forecast.toBool() ? text("Monthly") : text("Seasonal")) : empty, {}},
                number("weather_count", {}, 0)};
    }
    if (type == QString::fromLatin1(weatherType)) {
        const QJsonValue modules = metadata.value(QStringLiteral("modules"));
        QStringList names;
        for (const QJsonValue &module : modules.toArray()) {
            names.append(module.toString());
        }
        const QJsonValue thunder = metadata.value(QStringLiteral("thunder"));
        return {{modules.isArray() ? (names.isEmpty() ? text("None") : names.join(QStringLiteral(", "))) : empty, {}},
                number("temperature_offset", QStringLiteral(" °C"), 1),
                {thunder.isBool() ? (thunder.toBool() ? text("Assigned") : text("Rig default")) : empty, {}}};
    }
    if (type == QString::fromLatin1(soundType)) {
        return {{choice("playback_mode", {text("Random, avoid repeats"), text("Random"), text("Sequential")}), {}}, number("clip_count", {}, 0)};
    }
    if (type == QString::fromLatin1(clipType)) {
        const QString format = metadata.value(QStringLiteral("format")).toString(QFileInfo(path).suffix().toUpper());
        const QString source = metadata.value(QStringLiteral("source")).toString(empty);
        const QString sourcePath = metadata.value(QStringLiteral("source_path")).toString();
        return {{format, {}}, number("duration_seconds", QStringLiteral(" s"), 1), {source, {}, sourcePath}};
    }
    if (type == QString::fromLatin1(descriptorType)) {
        return {reference("bus"), {metadata.value(QStringLiteral("loop")).toBool() ? text("Loop") : text("One shot"), {}},
                number("gain_db", QStringLiteral(" dB"), 1)};
    }
    if (type == QString::fromLatin1(musicType)) {
        return {number("track_count", {}, 0), number("priority", {}, 0), number("fade_seconds", QStringLiteral(" s"), 1)};
    }
    if (type == QString::fromLatin1(reverbType)) {
        return {number("room_size", {}, 2), number("predelay_msec", QStringLiteral(" ms"), 0), number("wet", {}, 2)};
    }
    if (type == QString::fromLatin1(acousticType)) {
        return {reference("reverb"), reference("ambience")};
    }
    if (isWorldObjectRecord(type)) {
        return {reference("family"), reference("asset_kind")};
    }
    if (isImageRecord(type) || isMaterialRecord(type)) {
        return {reference("resource_type"), reference("format")};
    }
    if (type == QString::fromLatin1(weatherLayerType)) {
        return {{choice("driver", {text("Always"), text("Wind"), text("Rain"), text("Snow"), text("Dust")}), {}},
                reference("sound"), number("covered_gain_db", QStringLiteral(" dB"), 1)};
    }
    return {};
}

class RecordTable final : public QTableWidget {
public:
    explicit RecordTable(QWidget *parent) : QTableWidget(0, 1, parent) {}

    std::function<void(int, const QPoint &)> recordMenuRequested;
    std::function<bool(const QStringList &)> canImportFiles;
    std::function<void(const QStringList &)> filesDropped;

protected:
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

    void startDrag(Qt::DropActions) override { QTableWidget::startDrag(Qt::CopyAction); }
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

    QMimeData *mimeData(const QList<QTableWidgetItem *> &items) const override {
        auto *data = new QMimeData;
        if (!items.isEmpty()) {
            const QTableWidgetItem *name = item(items.constFirst()->row(), 0);
            if (name) {
                const QString path = name->data(resourcePathRole).toString();
                data->setText(path);
                data->setData(QStringLiteral("application/x-dread-resource-paths"), path.toUtf8());
                const QJsonObject asset{{QStringLiteral("type"), name->data(resourceTypeRole).toString()},
                    {QStringLiteral("path"), path}, {QStringLiteral("name"), name->text()}};
                data->setData(QStringLiteral("application/x-dread-origin-asset"), QJsonDocument(asset).toJson(QJsonDocument::Compact));
            }
        }
        return data;
    }

private:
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

QString vegetationIconKey(const QString &categoryId) {
    if (categoryId == QStringLiteral("flora")) {
        return QStringLiteral("Flora");
    }
    if (categoryId == QStringLiteral("grass")) {
        return QStringLiteral("Grass");
    }
    if (categoryId == QStringLiteral("tree")) {
        return QStringLiteral("Tree");
    }
    return QStringLiteral("Plant");
}

}

MainWindow::MainWindow(WorkspacePaths paths) : paths_(std::move(paths)) {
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
    const QList<QWidget *> windows{
        this, objectWindow_, cellView_, renderer3D_, regionsWindow_, textureLab_.data(), warnings_
    };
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
    auto *viewMenu = menuBar()->addMenu(tr("&View"));
    viewMenu->setToolTipsVisible(true);
    auto *objectAction = viewMenu->addAction(tr("&Object Window"), QKeySequence(QStringLiteral("F2")), this, &MainWindow::showObjectWindow);
    auto *renderAction = viewMenu->addAction(tr("&3D Render Window"), QKeySequence(QStringLiteral("F3")), this, &MainWindow::showRenderWindow);
    auto *cellAction = viewMenu->addAction(tr("&Cell View"), QKeySequence(QStringLiteral("F4")), this, &MainWindow::showCellView);
    auto *warningsAction = viewMenu->addAction(tr("&Warnings"), this, &MainWindow::showWarnings);
    warningsAction->setToolTip(tr("Open the report of project checks and failed project operations."));
    viewMenu->addSeparator();
    refreshAction_ = viewMenu->addAction(tr("&Refresh"), QKeySequence::Refresh, this, &MainWindow::refresh);
    auto *filterAction = viewMenu->addAction(tr("Focus &Filter"), QKeySequence::Find, this, [this] {
        showObjectWindow();
        search_->setFocus();
    });
    auto *worldMenu = menuBar()->addMenu(tr("&World"));
    worldMenu->addAction(tr("&Regions..."), this, &MainWindow::showRegions);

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
    cellAction->setToolTip(tr("Browse the level's authored streaming cells and climate boundaries."));

    auto *toolsBar = addToolBar(tr("Tools"));
    toolsBar->setObjectName(QStringLiteral("mainToolbar"));
    toolsBar->setMovable(false);
    toolsBar->setIconSize(QSize(16, 16));
    toolsBar->addAction(openAction_);
    toolsBar->addSeparator();
    toolsBar->addAction(undoAction_);
    toolsBar->addAction(redoAction_);
    toolsBar->addAction(refreshAction_);
    toolsBar->addSeparator();
    toolsBar->addAction(objectAction);
    toolsBar->addAction(renderAction);
    toolsBar->addAction(cellAction);
    toolsBar->addSeparator();
    toolsBar->addAction(mountainGeneratorAction_);
    addToolBar(Qt::TopToolBarArea, new PreviewWeatherToolBar(this));
    warnings_ = new WarningsWindow(this);
    renderer3D_ = new RenderWindow(this);

    setCentralWidget(new QWidget(this));
    objectWindow_ = new QWidget(this, Qt::Window);
    objectWindow_->setWindowTitle(tr("Object Window"));
    objectWindow_->setWindowIcon(objectAction->icon());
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
        if (importProcess_ && importProcess_->state() != QProcess::NotRunning) {
            importCancelled_ = true;
            cancelImport_->setEnabled(false);
            importStatus_->setText(tr("Cancelling import…"));
            importProcess_->kill();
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
    category(miscellaneous, tr("Material"), QString::fromLatin1(materialType))->setToolTip(0, tr("Shader-based resources and their assigned maps."));
    category(miscellaneous, tr("Texture"), QString::fromLatin1(textureType))->setToolTip(0, tr("Texture maps available to game materials."));
    category(miscellaneous, tr("Texture Set"), QString::fromLatin1(textureSetType))->setToolTip(0, tr("Editable sets of material maps and surface settings."));

    auto *worldData = new QTreeWidgetItem(objects_, {tr("World Data")});
    worldData->setIcon(0, Appearance::recordIcon(QStringLiteral("World")));
    auto *climate = category(worldData, tr("Climate"), QString::fromLatin1(climateType));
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
        item->setIcon(0, Appearance::recordIcon(vegetationIconKey(id)));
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
    recordTable->recordMenuRequested = [this](int row, const QPoint &point) { showRecordMenu(row, point); };
    recordTable->canImportFiles = [this](const QStringList &files) {
        const auto kind = importKindForCategory(currentType_);
        return !busy_ && !recordDialog_ && !paths_.project.isEmpty() && kind &&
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
    table_->setHorizontalHeaderLabels({tr("Name")});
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
    table_->sortItems(0, Qt::AscendingOrder);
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

    connect(objects_, &QTreeWidget::currentItemChanged, this, [this](QTreeWidgetItem *current) {
        if (current) {
            currentType_ = current->data(0, Qt::UserRole).toString();
            refillTable();
        }
    });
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
    connect(table_, &QTableWidget::itemSelectionChanged, this, &MainWindow::updateActions);
    connect(table_, &QTableWidget::cellDoubleClicked, this, &MainWindow::activateRecord);
    objects_->setCurrentItem(climate);
}

void MainWindow::openProject() {
    if (recordDialog_) {
        recordDialog_->activateWindow();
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
    if ((regionsWindow_ && !regionsWindow_->close()) || !closeMaterialEditors() || !closeGeneratorWindows()) {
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
    if (textureLab_) {
        textureLab_->close();
    }
    renderer3D_->clear();
    renderer3D_->hide();
    coordinates_->clear();
    paths_.project = project;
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
    refillTable();
    refresh();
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
    if (const auto kind = importKindForCategory(currentType_); kind && !recordDialog_ && !paths_.project.isEmpty()) {
        auto *action = menu.addAction(importTitle(*kind) + QStringLiteral("..."), this, [this, kind] { browseImport(*kind); });
        action->setToolTip(tr("Choose local files to import into the selected category."));
    }
    if (row >= 0 && row < table_->rowCount()) {
        table_->setCurrentCell(row, 0);
        const Record *record = selectedRecord();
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
                menu.addAction(tr("Create Texture Set..."), this, [this, path = record->path] { editTextureSet({}, path); });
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

void MainWindow::importLocalFiles(AssetImport::Kind kind, const QStringList &files) {
    if (busy_ || recordDialog_ || paths_.project.isEmpty() || files.isEmpty()) {
        return;
    }
    const QString title = importTitle(kind);
    if (!QFileInfo(paths_.godot).isExecutable()) {
        QMessageBox::warning(objectWindow_, title, tr("The project's Godot executable could not be opened."));
        return;
    }

    const AssetImport::Result staged = AssetImport::stage(paths_, files, kind);
    if (staged.importedPaths.isEmpty()) {
        if (!staged.problems.isEmpty()) {
            QMessageBox::warning(objectWindow_, title, staged.problems.join(u'\n'));
        }
        return;
    }

    auto *process = new QProcess(this);
    importProcess_ = process;
    importCancelled_ = false;
    importDiagnostics_.clear();
    process->setWorkingDirectory(paths_.project);
    process->setProcessChannelMode(QProcess::MergedChannels);
    const auto finishImport = [this, process, kind, title, staged](const QStringList &ready, const QStringList &importProblems) {
        if (importProcess_ != process) {
            return;
        }
        importProcess_.clear();
        process->deleteLater();
        cancelImport_->hide();
        const QStringList problems = staged.problems + importProblems;
        for (const QString &path : ready) {
            if (staged.createdPaths.contains(path)) {
                rememberEdit(path, {}, revisionFor(paths_.project, path));
            }
        }
        importStatus_->setText(importCancelled_ ? tr("Import cancelled") :
                ready.isEmpty() ? tr("No files imported") : tr("Imported %n file(s)", nullptr, ready.size()));
        QTimer::singleShot(5500, this, [this] {
            if (!importProcess_) {
                importStatus_->hide();
            }
        });
        setBusy(false);
        if (!problems.isEmpty()) {
            QMessageBox::warning(objectWindow_, title, problems.join(u'\n'));
        }

        if (!ready.isEmpty() && importKindForCategory(currentType_) == kind) {
            table_->clearSelection();
            table_->setCurrentItem(nullptr);
            preferredPath_ = ready.first();
        }
        refresh();
    };
    connect(process, &QProcess::readyReadStandardOutput, this, [this, process] {
        importDiagnostics_ = (importDiagnostics_ + process->readAllStandardOutput()).right(2500);
    });
    connect(process, &QProcess::finished, this, [this, process, finishImport, kind, paths = staged.importedPaths](int code,
            QProcess::ExitStatus exit) {
        if (importCancelled_) {
            finishImport({}, {});
            return;
        }
        if (code != 0 || exit != QProcess::NormalExit) {
            const QString log = QString::fromUtf8(importDiagnostics_ + process->readAllStandardOutput()).trimmed();
            const QString message = tr("Godot did not finish importing the files. Copied files are available for the next project import.");
            finishImport({}, {log.isEmpty() ? message : message + u'\n' + log.right(1700)});
            return;
        }

        cancelImport_->setEnabled(false);
        importStatus_->setText(tr("Checking imported files…"));
        bridge_.submit(paths_, {{QStringLiteral("action"), QStringLiteral("validate_imports")},
                {QStringLiteral("type"), importRecordType(kind)}, {QStringLiteral("paths"), QJsonArray::fromStringList(paths)}},
                [finishImport](const QJsonObject &response) {
            if (!response.value(QStringLiteral("ok")).toBool()) {
                finishImport({}, {response.value(QStringLiteral("error")).toString(MainWindow::tr("Could not verify the imported files."))});
                return;
            }
            QStringList ready;
            for (const QJsonValue &path : response.value(QStringLiteral("ready")).toArray()) {
                ready.append(path.toString());
            }
            QStringList problems;
            for (const QJsonValue &problem : response.value(QStringLiteral("problems")).toArray()) {
                problems.append(problem.toString());
            }
            finishImport(ready, problems);
        });
    });
    connect(process, &QProcess::errorOccurred, this, [process, finishImport](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart) {
            finishImport({}, {MainWindow::tr("Godot could not start the import. %1").arg(process->errorString())});
        }
    });

    if (!objectWindow_->isVisible()) {
        showObjectWindow();
    }
    const QString status = tr("Importing %n file(s) in Godot…", nullptr, staged.importedPaths.size());
    importStatus_->setText(status);
    importStatus_->show();
    cancelImport_->setEnabled(true);
    cancelImport_->show();
    setBusy(true, status);
    process->start(paths_.godot, {QStringLiteral("--headless"), QStringLiteral("--path"), paths_.project, QStringLiteral("--import")});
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
        table_->setCurrentItem(nullptr);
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

void MainWindow::closeEvent(QCloseEvent *event) {
    if (importProcess_) {
        statusBar()->showMessage(tr("Finish or cancel the import before closing the Creation Kit."), 5500);
        event->ignore();
        return;
    }
    captureVisibleLayout();
    layoutSave_.stop();
    closingLayout_ = true;
    if ((recordDialog_ && !recordDialog_->close()) || (regionsWindow_ && !regionsWindow_->close()) ||
            !closeMaterialEditors() || !closeGeneratorWindows()) {
        closingLayout_ = false;
        event->ignore();
        return;
    }
    if (cellView_) {
        cellView_->close();
    }
    if (textureLab_) {
        textureLab_->close();
    }
    delete worldPreview_;
    delete assetPreview_.data();
    if (imageInspector_) {
        imageInspector_->close();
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
            const QString relative = QDir(paths_.project).relativeFilePath(filePath);
            if (!QDir::isAbsolutePath(relative) && !relative.startsWith(QStringLiteral("../"))) {
                const QString path = QStringLiteral("res://") + relative;
                rememberEdit(path, {}, revisionFor(paths_.project, path));
            }
            refresh();
        });
    }
    presentToolWindow(*textureLab_);
}

void MainWindow::showRenderWindow() {
    if (renderer3D_->hasSource()) {
        presentToolWindow(*renderer3D_);
    } else {
        showCellView();
    }
}

void MainWindow::showRegions() {
    if (paths_.project.isEmpty()) {
        return;
    }
    if (!regionsWindow_) {
        regionsWindow_ = new RegionDialog(paths_, this, RegionDialog::Mode::RegionMap);
        regionsWindow_->setWindowFlag(Qt::Window, true);
        regionsWindow_->setWindowTitle(tr("Regions"));
        regionsWindow_->setAttribute(Qt::WA_DeleteOnClose);
        restoreWindowPlacement(*regionsWindow_, regionLayoutKey);
        watchWindow(*regionsWindow_, regionLayoutKey);
        connect(regionsWindow_, &QObject::destroyed, this, [this] { regionsWindow_ = nullptr; });
    }
    presentToolWindow(*regionsWindow_);
}

void MainWindow::showCellView() {
    if (paths_.project.isEmpty()) {
        return;
    }
    if (!cellView_) {
        cellView_ = new CellView(paths_, this);
        cellView_->setAttribute(Qt::WA_DeleteOnClose);
        restoreWindowPlacement(*cellView_, cellLayoutKey);
        watchWindow(*cellView_, cellLayoutKey);
        connect(cellView_, &QObject::destroyed, this, [this] { cellView_ = nullptr; });
        cellView_->locateCell = [this](const QString &level, int x, int z, double size, const QString &name) {
            if (!worldPreview_) {
                worldPreview_ = new RegionDialog(paths_, this, RegionDialog::Mode::Scene);
                connect(worldPreview_, &QObject::destroyed, this, [this] { worldPreview_ = nullptr; });
            }
            worldPreview_->showCellInRenderWindow(level, x, z, size);
            const QString position = tr("X %1 m  |  Z %2 m").arg(x).arg(z);
            coordinates_->setText(name.isEmpty() ? position : tr("%1  |  %2").arg(name, position));
        };
        cellView_->locateRegion = [this](const QString &level, const QString &id) {
            showRegions();
            if (regionsWindow_) {
                regionsWindow_->focusLevel(level);
                regionsWindow_->focusRegion(id);
            }
        };
    }
    presentToolWindow(*cellView_);
}

void MainWindow::refresh() {
    if (busy_) {
        return;
    }
    if (const Record *selection = selectedRecord()) {
        preferredPath_ = selection->path;
    }
    project_->setText(paths_.project.isEmpty() ? tr("No project") : QDir(paths_.project).dirName());
    project_->setToolTip(QDir::toNativeSeparators(paths_.project));
    setBusy(true, tr("Reading project records…"));
    bridge_.submit(paths_, {{QStringLiteral("action"), QStringLiteral("catalog")}}, [this](const QJsonObject &response) {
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
        for (const auto &record : records_) {
            if (record.type == QString::fromLatin1(weatherType)) {
                weather.append(QJsonObject{{QStringLiteral("id"), record.path}, {QStringLiteral("name"), record.name}});
            }
        }
        PreviewWeatherState::instance()->setWeatherCatalogue(weather);
        refillTable();
        setBusy(false, tr("Project loaded"));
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
        change.revision = updated;
        historyPosition_ += undo ? -1 : 1;
        preferredPath_ = change.revision.isEmpty() ? QString() : change.path;
        table_->setCurrentItem(nullptr);
        refresh();
    });
}

void MainWindow::updateRecordColumns() {
    if (tableType_ == currentType_) {
        return;
    }
    tableType_ = currentType_;
    struct Column {
        QString label;
        QString tooltip;
        int width;
    };
    QVector<Column> columns {{tr("Name"), tr("The record's display name."), 0}};
    if (currentType_ == QString::fromLatin1(climateType)) {
        columns.append({tr("Schedule"), tr("How often this climate chooses a weather profile, or Manual when automatic weather is disabled."), 130});
        columns.append({tr("Forecast"), tr("Whether the monthly forecast or the seasonal configuration supplies temperature and eligible weather."), 88});
        columns.append({tr("Presets"), tr("Distinct nonzero weather choices configured in this climate's tables."), 70});
    } else if (currentType_ == QString::fromLatin1(weatherType)) {
        columns[0].width = 148;
        columns.append({tr("Modules"), tr("Weather modules assigned to this preset."), 0});
        columns.append({tr("Temp. Offset"), tr("Temperature change in Celsius when the active climate uses relative temperature."), 95});
        columns.append({tr("Thunder"), tr("Whether this weather assigns its own thunder sound or uses the sky rig's default."), 82});
    } else if (currentType_ == QString::fromLatin1(soundType)) {
        columns.append({tr("Playback"), tr("How this sound set selects the next clip."), 165});
        columns.append({tr("Clips"), tr("The number of entries in the sound set."), 72});
    } else if (currentType_ == QString::fromLatin1(clipType)) {
        columns.append({tr("Format"), tr("The format of the imported audio file."), 72});
        columns.append({tr("Duration"), tr("Playback length of the clip in seconds."), 82});
        columns.append({tr("Source"), tr("Known source of the imported file. Hover for the original path when available."), 110});
    } else if (currentType_ == QString::fromLatin1(descriptorType)) {
        columns.append({tr("Bus"), tr("Mixer bus used for this sound."), 84});
        columns.append({tr("Playback"), tr("Whether the source repeats until stopped."), 95});
        columns.append({tr("Gain"), tr("Playback gain in decibels relative to the source."), 82});
    } else if (currentType_ == QString::fromLatin1(musicType)) {
        columns.append({tr("Tracks"), tr("The number of entries in the weighted track list."), 70});
        columns.append({tr("Priority"), tr("Lower numbers take precedence over other music types."), 78});
        columns.append({tr("Fade"), tr("Transition duration in seconds."), 78});
    } else if (currentType_ == QString::fromLatin1(reverbType)) {
        columns.append({tr("Room Size"), tr("Relative size of the reverberating space."), 90});
        columns.append({tr("Predelay"), tr("Time before early reflections, in milliseconds."), 90});
        columns.append({tr("Wet Mix"), tr("Gain of the reverberant signal."), 85});
    } else if (currentType_ == QString::fromLatin1(acousticType)) {
        columns.append({tr("Reverb"), tr("Reverb profile applied inside this space."), 155});
        columns.append({tr("Ambience"), tr("Sound descriptor that provides the space's ambient audio."), 155});
    } else if (isWorldObjectRecord(currentType_) || currentType_ == QString::fromLatin1(worldObjectsType)) {
        columns.append({tr("Family"), tr("Botanical family used by the vegetation generator."), 150});
        columns.append({tr("Kind"), tr("Whether this variation represents a plant or tree."), 78});
    } else if (isImageRecord(currentType_) || isMaterialRecord(currentType_)) {
        columns.append({tr("Resource Type"), tr("The native Godot resource type."), 150});
        columns.append({tr("Format"), tr("The file format of the project asset."), 80});
    } else if (currentType_ == QString::fromLatin1(weatherLayerType)) {
        columns.append({tr("Driver"), tr("Weather condition controlling this sound layer."), 75});
        columns.append({tr("Sound"), tr("Sound descriptor used for this layer."), 125});
        columns.append({tr("Covered Gain"), tr("Gain in decibels in covered areas."), 103});
    }
    table_->setColumnCount(static_cast<int>(columns.size()));
    auto *header = table_->horizontalHeader();
    for (int index = 0; index < table_->columnCount(); ++index) {
        const Column &column = columns.at(index);
        auto *item = new QTableWidgetItem(column.label);
        item->setToolTip(column.tooltip);
        table_->setHorizontalHeaderItem(index, item);
        if (column.width > 0) {
            header->setSectionResizeMode(index, QHeaderView::Interactive);
            table_->setColumnWidth(index, column.width);
        } else {
            header->setSectionResizeMode(index, QHeaderView::Stretch);
        }
    }
    header->setSortIndicator(0, Qt::AscendingOrder);
}

void MainWindow::refillTable() {
    const QString filter = search_->text().trimmed();
    const auto *category = objects_->currentItem();
    const QString objectCategory = category ? category->data(0, objectCategoryRole).toString() : QString();
    const bool allWorldObjects = currentType_ == QString::fromLatin1(worldObjectsType);
    const QTableWidgetItem *selected = table_->item(table_->currentRow(), 0);
    const QString wanted = preferredPath_.isEmpty() && selected ? selected->data(resourcePathRole).toString() : preferredPath_;
    const QSignalBlocker block(table_);
    table_->setSortingEnabled(false);
    table_->setRowCount(0);
    updateRecordColumns();
    for (qsizetype index = 0; index < records_.size(); ++index) {
        const Record &record = records_.at(index);
        const bool sameCategory = allWorldObjects ? isWorldObjectRecord(record.type) : record.type == currentType_;
        if (!sameCategory ||
            (!objectCategory.isEmpty() && record.metadata.value(QStringLiteral("object_category")).toString() != objectCategory) ||
            (editedOnly_->isChecked() && !editedForms_.contains(record.path) &&
             !record.metadata.value(QStringLiteral("edited")).toBool())) {
            continue;
        }
        const auto metadata = metadataValues(record.type, record.metadata, record.path);
        if (!record.name.contains(filter, Qt::CaseInsensitive) && !record.path.contains(filter, Qt::CaseInsensitive) &&
            std::none_of(metadata.cbegin(), metadata.cend(), [&filter](const MetadataValue &value) { return value.text.contains(filter, Qt::CaseInsensitive); })) {
            continue;
        }

        const int row = table_->rowCount();
        table_->insertRow(row);
        const QString icon = record.type == QString::fromLatin1(vegetationType)
                ? vegetationIconKey(record.metadata.value(QStringLiteral("object_category")).toString()) : record.type;
        auto *name = new QTableWidgetItem(Appearance::recordIcon(icon), record.name);
        name->setData(Qt::UserRole, QVariant::fromValue(index));
        name->setData(resourcePathRole, record.path);
        name->setData(resourceTypeRole, record.type);
        name->setToolTip(record.path);
        table_->setItem(row, 0, name);
        for (int column = 1; column < table_->columnCount(); ++column) {
            table_->setItem(row, column, new MetadataItem(metadata.at(column - 1)));
        }
    }
    table_->setSortingEnabled(true);
    if (!wanted.isEmpty()) {
        for (int row = 0; row < table_->rowCount(); ++row) {
            if (table_->item(row, 0)->data(resourcePathRole).toString() == wanted) {
                table_->setCurrentCell(row, 0);
                table_->scrollToItem(table_->item(row, 0));
                preferredPath_.clear();
                break;
            }
        }
    }
    const int count = table_->rowCount();
    count_->setText(count == 1 ? tr("1 record") : tr("%1 records").arg(count));
    objectCount_->setText(count_->text());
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
    const auto *item = table_->item(table_->currentRow(), 0);
    if (!item) {
        return nullptr;
    }
    const qsizetype index = item->data(Qt::UserRole).value<qsizetype>();
    return index >= 0 && index < records_.size() ? &records_.at(index) : nullptr;
}

void MainWindow::activateRecord() {
    const Record *current = selectedRecord();
    if (busy_ || !current || current->type == QString::fromLatin1(clipType)) {
        return;
    }
    const Record record = *current;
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
    if (currentType_ == QString::fromLatin1(textureSetType)) {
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

void MainWindow::editTextureSet(const QString &materialPath, const QString &albedoPath) {
    if (busy_ || paths_.project.isEmpty()) {
        return;
    }
    const QString key = materialPath.isEmpty() ? QStringLiteral("draft:") + albedoPath : materialPath;
    if (auto *existing = materialEditors_.value(key).data()) {
        presentToolWindow(*existing);
        return;
    }
    QStringList textures;
    for (const Record &record : records_) {
        if (record.type == QString::fromLatin1(textureType) && record.metadata.value(QStringLiteral("map")).toBool()) {
            textures.append(record.path);
        }
    }

    auto *dialog = new MaterialEditorDialog(paths_, textures, materialPath, albedoPath, objectWindow_);
    materialEditors_.insert(key, dialog);
    dialog->setAttribute(Qt::WA_DeleteOnClose);
    connect(dialog, &QDialog::finished, this, [this, dialog] {
        for (auto editor = materialEditors_.begin(); editor != materialEditors_.end(); ++editor) {
            if (editor.value().data() == dialog) {
                materialEditors_.erase(editor);
                break;
            }
        }
        updateActions();
    });
    connect(dialog, &MaterialEditorDialog::materialSaved, this,
            [this, dialog, key, previousPath = materialPath,
                    previousRevision = revisionFor(paths_.project, materialPath)](const QString &path) mutable {
        if (previousPath.isEmpty()) {
            materialEditors_.remove(key);
            materialEditors_.insert(path, dialog);
        }
        const QString revised = revisionFor(paths_.project, path);
        rememberEdit(path, path == previousPath ? previousRevision : QString(), revised);
        previousPath = path;
        previousRevision = revised;
        table_->setCurrentItem(nullptr);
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
        QJsonObject savedDraft;
        if (!path.isEmpty()) {
            savedDraft = (dialog->*draftData)();
            savedDraft.remove(QStringLiteral("file_name"));
        }
        recordSession_ = {type, path, revision, savedDraft,
                          [dialog](const QString &savedPath, const QString &name) { dialog->recordSaved(savedPath, name); },
                          [dialog](const QJsonObject &defaults) { dialog->applyDefaults(defaults); }};
        dialog->saveRequested = [this, dialog, draftData] { saveRecord((dialog->*draftData)(), dialog->fileName()); };
        dialog->resetRequested = [this] { resetRecord(); };
    };
    if (type == QString::fromLatin1(weatherType) || type == QString::fromLatin1(soundType)) {
        QMap<QString, QString> sounds;
        for (const Record &record : records_) {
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
        for (const Record &record : records_) {
            if (record.type == QString::fromLatin1(clipType) || record.type == QString::fromLatin1(soundType) ||
                record.type == QString::fromLatin1(descriptorType) || record.type == QString::fromLatin1(reverbType)) {
                catalogues[record.type].insert(record.path, record.name);
            }
        }
        auto *dialog = new AudioRecordDialog(type, data, std::move(catalogues), paths_, path.isEmpty(), objectWindow_);
        bindSession(dialog, &AudioRecordDialog::audioData);
    } else {
        QMap<QString, QString> weather;
        for (const Record &record : records_) {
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
    setBusy(true, tr("Saving %1…").arg(draft.value(QStringLiteral("name")).toString()));
    bridge_.submit(paths_, {
        {QStringLiteral("action"), QStringLiteral("save")}, {QStringLiteral("path"), destination},
        {QStringLiteral("revision"), recordSession_.revision}, {QStringLiteral("data"), draft}, {QStringLiteral("type"), type}
    }, [this, dialog, draft, destination, previousRevision](const QJsonObject &response) {
        setBusy(false);
        if (!response.value(QStringLiteral("ok")).toBool()) {
            showError(response);
            return;
        }
        const QJsonObject history = response.value(QStringLiteral("history")).toObject();
        const QString savedRevision = response.value(QStringLiteral("revision")).toString(history.value(QStringLiteral("revision")).toString());
        const QString name = response.value(QStringLiteral("data")).toObject().value(QStringLiteral("name")).toString(draft.value(QStringLiteral("name")).toString());
        rememberEdit(destination, previousRevision, savedRevision);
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
        table_->setCurrentItem(nullptr);
        preferredPath_ = destination;
        refresh();
        if (response.contains(QStringLiteral("live_warning"))) {
            QWidget *parent = dialog ? static_cast<QWidget *>(dialog.data()) : this;
            QMessageBox::information(parent, tr("Live Weather"), response.value(QStringLiteral("live_warning")).toString());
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
    const bool textureSet = currentType_ == QString::fromLatin1(textureSetType);
    const bool create = usable && (textureSet || (!recordDialog_ &&
            (weather || climate || sound || (nativeAudio && !nativeAudio->isHidden()))));
    const Record *record = selectedRecord();
    const bool edit = usable && record && record->type != QString::fromLatin1(clipType) &&
        (!isImageRecord(record->type) || record->metadata.value(QStringLiteral("image")).toBool() || record->metadata.value(QStringLiteral("map")).toBool());
    openAction_->setEnabled(!busy_ && !recordDialog_);
    importAudioAction_->setEnabled(usable && !recordDialog_);
    refreshAction_->setEnabled(usable);
    newAction_->setEnabled(create);
    editAction_->setEnabled(edit);
    undoAction_->setEnabled(usable && !recordDialog_ && historyPosition_ > 0);
    redoAction_->setEnabled(usable && !recordDialog_ && historyPosition_ < history_.size());
    mountainGeneratorAction_->setEnabled(usable);
    newAction_->setText(textureSet ? tr("&New Texture Set...") : nativeAudio ? tr("&New %1...").arg(currentType_) :
                        weather ? tr("&New Weather...") : sound ? tr("&New Sound Set...") : tr("&New Climate..."));
    table_->setEnabled(!busy_);
    const bool clips = currentType_ == QString::fromLatin1(clipType);
    table_->setDragEnabled(usable && table_->rowCount() > 0);
    const bool acceptsImport = usable && !recordDialog_ && importKindForCategory(currentType_).has_value();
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

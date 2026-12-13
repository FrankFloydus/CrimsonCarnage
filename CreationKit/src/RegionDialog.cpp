#include "RegionDialog.h"
#include "RegionMap.h"
#include "RegionBrushSession.h"
#include "RegionTextureEditor.h"
#include "RegionObjectEditor.h"

#include "Appearance.h"
#include "AssetReferenceDrop.h"
#include "AuthoringNumberBox.h"
#include "AuthoringSlider.h"
#include "AuthoringTree.h"
#include "TerrainTextureThumbnail.h"
#include "LandscapeToolOptions.h"
#include "TerrainLayerPanel.h"
#include "WorldObjectPanel.h"

#include <QAction>
#include <QActionGroup>
#include <QSettings>
#include <QSet>
#include <QCheckBox>
#include <QCloseEvent>
#include <QColorDialog>
#include <QComboBox>
#include <QDialogButtonBox>
#include <QDir>
#include <QDoubleSpinBox>
#include <QEvent>
#include <QFile>
#include <QFileInfo>
#include <QFormLayout>
#include <QGridLayout>
#include <QGroupBox>
#include <QHBoxLayout>
#include <QHeaderView>
#include <QJsonDocument>
#include <QKeyEvent>
#include <QKeySequence>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QMenu>
#include <QMenuBar>
#include <QMessageBox>
#include <QPainter>
#include <QPushButton>
#include <QSaveFile>
#include <QScrollArea>
#include <QScrollBar>
#include <QScopedValueRollback>
#include <QShortcut>
#include <QSignalBlocker>
#include <QSlider>
#include <QSpinBox>
#include <QSplitter>
#include <QTemporaryDir>
#include <QTabBar>
#include <QTimeEdit>
#include <QToolButton>
#include <QTreeWidget>
#include <QUuid>
#include <QVBoxLayout>

#include <algorithm>
#include <limits>
#include <utility>

#ifdef Q_OS_WIN
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#endif

#include "PreviewViewport.h"
#include "PreviewWeatherState.h"
#include "RenderWindow.h"

namespace {

constexpr int catalogueReferenceRole = Qt::UserRole + 1;
// Region order affects priority ties. Ignore disabled surfaces and changes to
// labels, overlay colours or climate when deciding whether to rasterize.
bool sameLandscape(const QJsonArray &left, const QJsonArray &right) {
    auto next = [](const QJsonArray &records, qsizetype &index) {
        while (index < records.size()) {
            const auto row = records.at(index++).toObject();
            if (row.value("enabled").toBool(true) &&
                    (row.value("terrain_enabled").toBool() || row.value("objects_enabled").toBool())) {
                return row;
            }
        }
        return QJsonObject{};
    };
    qsizetype a = 0, b = 0;
    for (;;) {
        const auto first = next(left, a);
        const auto second = next(right, b);
        if (first.isEmpty() || second.isEmpty()) {
            return first.isEmpty() && second.isEmpty();
        }
        if (first == second) {
            continue;
        }
        for (const auto key : {"id", "points", "areas", "priority", "falloff", "seed",
                               "terrain_enabled", "textures", "objects_enabled", "objects"}) {
            if (first.value(key) != second.value(key)) {
                return false;
            }
        }
    }
}

QColor regionColor(const QJsonObject &record) {
    const QColor color(record.value(QStringLiteral("color")).toString());
    return color.isValid() ? color : RegionMap::defaultColor(record.value(QStringLiteral("id")).toString());
}

QIcon regionSwatch(const QJsonObject &record) {
    QPixmap swatch(18, 14);
    swatch.fill(regionColor(record));
    return QIcon(swatch);
}
const char *const sceneNavigationHelp = QT_TRANSLATE_NOOP("RegionDialog",
        "Middle drag orbits, Shift+middle drag pans, right drag looks around, and WASD and Q/E fly. Scroll to move closer or farther. Esc returns focus to the controls.");

class PreviewStatus final : public QLabel {
public:
    explicit PreviewStatus(QWidget *parent) : QLabel(parent) {
        setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Fixed);
        setFixedHeight(fontMetrics().height() + 4);
        setTextFormat(Qt::PlainText);
    }

protected:
    void paintEvent(QPaintEvent *) override {
        QPainter painter(this);
        const QString line = text().replace(u'\n', u' ');
        QRect area = contentsRect();
        if (property("regionsUnsaved").toBool()) {
            const auto label = tr("Unsaved regions");
            const auto width = fontMetrics().horizontalAdvance(label) + 16;
            const auto badge = area.adjusted(0, 0, width - area.width(), 0);
            painter.save();
            painter.fillRect(badge, QColor(255, 205, 114));
            painter.setPen(QColor(56, 38, 0));
            painter.drawText(badge, Qt::AlignCenter, label);
            painter.restore();
            area.setLeft(area.left() + width + 6);
        }
        PreviewWeatherState::paintWorldStatus(painter, area, fontMetrics(), line, property("worldWeather").toString());
    }

    bool event(QEvent *event) override {
        if (event->type() == QEvent::ToolTip) {
            setToolTip(text());
        }
        return QLabel::event(event);
    }
};

void installRecordDrop(QComboBox *picker, const QString &type) {
    AssetReferenceDrop::install(picker, [picker, type](const AssetReferenceDrop::Asset &asset) {
        const int index = picker->findData(asset.path);
        return asset.type == type && index >= 0 && picker->itemData(index, catalogueReferenceRole).toBool();
    }, [picker](const AssetReferenceDrop::Asset &asset) { picker->setCurrentIndex(picker->findData(asset.path)); });
}

QJsonObject readJson(const QString &path) {
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        return {};
    }
    return QJsonDocument::fromJson(file.readAll()).object();
}

void selectPath(QComboBox *combo, const QString &path) {
    const int index = combo->findData(path);
    if (index >= 0) {
        combo->setCurrentIndex(index);
    } else {
        combo->addItem(path, path);
        combo->setCurrentIndex(combo->count() - 1);
    }
}

QPushButton *button(const QString &label, const QString &tip, QWidget *parent, QHBoxLayout *row) {
    auto *control = new QPushButton(label, parent);
    control->setToolTip(tip);
    control->setAutoDefault(false);
    row->addWidget(control);
    return control;
}

// A single authored area can contain several polygons for islands, holes
// or outlines joined by Merge Areas. Painting keeps that grouping. The
// runtime keeps the flat polygon list and the Kit stores their group sizes.
QList<QJsonArray> areaGroups(const QJsonObject &region) {
    const auto extra = region.value("areas").toArray();
    const auto counts = region.value("area_groups").toArray();
    QList<QJsonArray> result;
    for (int i = 0; i <= extra.size();) {
        const int count = counts.at(result.size()).toInt(1);
        QJsonArray group;
        const int end = i + qBound(1, count, int(extra.size()) + 1 - i);
        while (i < end) {
            group.append(i == 0 ? region.value("points") : extra.at(i - 1));
            ++i;
        }
        result.append(group);
    }
    return result;
}

void storeAreaGroups(QJsonObject &region, const QList<QJsonArray> &groups) {
    QJsonArray flat, counts;
    for (const auto &group : groups) {
        counts.append(group.size());
        for (const auto &outline : group) {
            flat.append(outline);
        }
    }
    if (flat.size() == counts.size()) {
        region.remove("area_groups");
    } else {
        region.insert("area_groups", counts);
    }
    region.insert("points", flat.takeAt(0));
    region.insert("areas", flat);
}

QString areaId(const QString &region, int index) {
    return region + u'/' + QString::number(index);
}

QDoubleSpinBox *metres(QWidget *parent, double minimum) {
    auto *field = new AuthoringNumberBox(parent);
    field->setDecimals(2);
    field->setRange(minimum, 1000000.0);
    field->setSingleStep(1.0);
    field->setSuffix(QStringLiteral(" m"));
    field->setKeyboardTracking(false);
    return field;
}

}

RegionDialog::RegionDialog(const WorkspacePaths &paths, QWidget *parent, Mode mode) :
        QDialog(parent), paths_(paths), storePaths_(paths), mode_(mode) {
    storePaths_.bridge = QFileInfo(paths_.bridge).dir().filePath(QStringLiteral("region_store.gd"));
    setObjectName(QStringLiteral("regionDialog"));
    const bool regionEditor = mode_ == Mode::RegionMap;
    setWindowTitle(regionEditor ? tr("Regions[*]") : tr("World Preview Controls"));
    if (regionEditor) {
        setWindowFlag(Qt::WindowMinMaxButtonsHint);
    }
    resize(regionEditor ? QSize(1160, 735) : QSize(395, 130));
    setMinimumWidth(regionEditor ? 795 : 330);
    buildUi();
    Appearance::applyTitleBarTheme(*this);
    if (regionEditor) {
        refreshActions();
        QTimer::singleShot(0, this, &RegionDialog::loadCatalogues);
        return;
    }
    regionDraftDelay_.setSingleShot(true);
    connect(&regionDraftDelay_, &QTimer::timeout, this, &RegionDialog::dispatchOverlay);
    previewPoll_.setInterval(75);
    connect(&previewPoll_, &QTimer::timeout, this, &RegionDialog::pollPreview);
    previewTimeout_.setSingleShot(true);
    previewTimeout_.setInterval(60000);
    connect(&previewTimeout_, &QTimer::timeout, this, [this] {
        failPreview(tr("Godot did not respond for one minute."));
    });
    environmentDelay_.setSingleShot(true);
    environmentDelay_.setInterval(110);
    connect(&environmentDelay_, &QTimer::timeout, this, &RegionDialog::dispatchOverlay);
    connect(&previewProcess_, &QProcess::readyReadStandardError, this, [this] {
        diagnostics_ = (diagnostics_ + previewProcess_.readAllStandardError()).right(2500);
    });
    connect(&previewProcess_, &QProcess::readyReadStandardOutput, this, [this] {
        previewProcess_.readAllStandardOutput();
    });
    connect(&previewProcess_, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart) {
            failPreview(tr("Could not start Godot: %1").arg(previewProcess_.errorString()));
        }
    });
    connect(&previewProcess_, &QProcess::finished, this, [this](int exitCode) {
        if (!closingPreview_) {
            failPreview(tr("Godot preview exited (code %1).").arg(exitCode));
        }
    });
    if (auto *render = RenderWindow::instance()) {
        render->installEventFilter(this);
        connect(render, &RenderWindow::presentationChanged, this, [this] {
            syncPreviewWindow();
            dispatchOverlay();
        });
    }
    refreshActions();
    QTimer::singleShot(0, this, &RegionDialog::loadCatalogues);
}

RegionDialog::~RegionDialog() {
    if (matchingScene()) {
        regionPeer_->mapStatus_->setProperty("regionsUnsaved", false);
        regionPeer_->mapStatus_->update();
    }
    stopPreview();
    if (mode_ == Mode::Scene) {
        if (auto *render = RenderWindow::instance()) {
            render->release(this);
            render->setStatusWidget(nullptr);
            delete mapStatus_;
            qDeleteAll(previewTools_);
        }
    }
}

void RegionDialog::buildUi() {
    const bool regionEditor = mode_ == Mode::RegionMap;
    auto *layout = new QVBoxLayout(this);
    auto *splitter = regionEditor ? new QSplitter(Qt::Horizontal, this) : nullptr;
    QWidget *panelParent = splitter ? static_cast<QWidget *>(splitter) : this;
    auto *controlPanel = new QWidget(panelParent);
    if (splitter) {
        splitter->setHandleWidth(9);
        previewToolbar_ = new QWidget(panelParent);
        previewToolbar_->setObjectName(QStringLiteral("regionPreviewToolbar"));
        splitter->setChildrenCollapsible(false);
        splitter->addWidget(controlPanel);
        splitter->addWidget(previewToolbar_);
        layout->addWidget(splitter, 1);
    } else {
        const auto tool = [this](const QString &title, const QString &name) {
            auto *window = new QWidget(RenderWindow::instance(), Qt::Tool);
            window->setObjectName(name);
            window->setWindowTitle(title);
            window->setWindowModality(Qt::NonModal);
            previewTools_.append(window);
            return window;
        };
        landscapeWindow_ = tool(tr("Landscape Edit Settings"), QStringLiteral("landscapeToolsWindow"));
        layerWindow_ = tool(tr("Terrain Materials and Edit Layers"), QStringLiteral("terrainLayersWindow"));
        auto *layerLayout = new QVBoxLayout(layerWindow_);
        layerLayout->setContentsMargins(0, 0, 0, 0);
        layerPanel_ = new TerrainLayerPanel(layerWindow_);
        layerPanel_->setProjectPath(paths_.project);
        layerLayout->addWidget(layerPanel_);
        layerWindow_->resize(510, 610);
        connect(layerPanel_, &TerrainLayerPanel::commandRequested, this, [this](QJsonObject request) {
            if (!previewReady_ || saving_) {
                return;
            }
            request.insert(QStringLiteral("action"), QStringLiteral("sculpt"));
            pendingCommands_.enqueue(request);
            dispatchOverlay();
            refreshActions();
        });
        connect(layerPanel_, &TerrainLayerPanel::regionsRequested, this, [this] {
            if (regionsRequested && previewReady_) {
                regionsRequested(loadedLevel_, true);
            }
        });
        buildSculptControls(landscapeWindow_, new QVBoxLayout(landscapeWindow_));
        landscapeWindow_->installEventFilter(this);
        buildPropControls(tool(tr("Props"), QStringLiteral("propsWindow")));
        previewToolbar_ = tool(tr("Preview Environment"), QStringLiteral("previewEnvironmentWindow"));
        layout->addWidget(controlPanel, 1);
    }
    controlPanel->setObjectName(QStringLiteral("regionControls"));
    controlPanel->setMinimumWidth(regionEditor ? 351 : 284);
    auto *controlLayout = new QVBoxLayout(controlPanel);
    controlLayout->setContentsMargins(0, 0, 0, 0);
    auto *levelRow = new QHBoxLayout;
    auto *levelControls = controlPanel;
    level_ = new QComboBox(levelControls);
    level_->setObjectName(QStringLiteral("regionLevel"));
    level_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    const QString levelHelp = regionEditor ? tr("Choose a worldspace to edit its regions, terrain textures and objects.") :
            tr("Choose a level to preview in the Godot renderer.");
    level_->setToolTip(levelHelp);
    auto *levelLabel = new QLabel(regionEditor ? tr("World") : tr("Level"), levelControls);
    levelLabel->setBuddy(level_);
    levelLabel->setToolTip(levelHelp);
    levelRow->addWidget(levelLabel);
    levelRow->addWidget(level_, 1);
    reload_ = new QPushButton(tr("Reload"), levelControls);
    reload_->setAutoDefault(false);
    reload_->setToolTip(regionEditor ? tr("Read the regions again from the saved level data.") : tr("Reload the saved level in the preview."));
    levelRow->addWidget(reload_);
    controlLayout->addLayout(levelRow);

    auto *map = previewToolbar_;
    auto *mapLayout = new QVBoxLayout(map);
    auto *viewToolbar = regionEditor ? buildRegionControls(controlLayout, mapLayout) : new QHBoxLayout;
    if (regionEditor) {
        mapLayout->setContentsMargins(0, 0, 0, 0);
    }

    localEnvironment_ = new QWidget(map);
    auto *environment = localEnvironment_;
    auto *environmentLayout = new QVBoxLayout(environment);
    environmentLayout->setContentsMargins(0, 0, 0, 0);
    auto *timeRow = new QHBoxLayout;
    environmentLayout->addLayout(timeRow);
    sceneTime_ = new QCheckBox(tr("Level Time"), environment);
    sceneTime_->setToolTip(tr("Preview the level’s configured time of day. Clear this to preview a different time."));
    sceneTime_->setChecked(true);
    timeRow->addWidget(sceneTime_);
    timeOfDay_ = new QSlider(Qt::Horizontal, environment);
    timeOfDay_->setObjectName(QStringLiteral("regionTime"));
    timeOfDay_->setAccessibleName(tr("Preview time"));
    timeOfDay_->setRange(0, 1439);
    timeOfDay_->setPageStep(60);
    timeOfDay_->setValue(720);
    timeOfDay_->setToolTip(tr("Local preview time from 00:00 to 23:59, adjustable in one-minute steps. This setting is not saved."));
    timeOfDay_->setMinimumWidth(75);
    timeOfDay_->setMaximumWidth(190);
    timeRow->addWidget(timeOfDay_, 1);
    timeValue_ = new QTimeEdit(QTime(12, 0), environment);
    timeValue_->setObjectName(QStringLiteral("regionTimeText"));
    timeValue_->setAccessibleName(tr("Preview time"));
    timeValue_->setDisplayFormat(QStringLiteral("HH:mm"));
    timeValue_->setTimeRange(QTime(0, 0), QTime(23, 59));
    timeValue_->setKeyboardTracking(false);
    timeValue_->setFixedWidth(qMax(80, timeValue_->sizeHint().width()));
    timeValue_->setToolTip(timeOfDay_->toolTip());
    timeRow->addWidget(timeValue_);
    previewWeather_ = new QComboBox(environment);
    previewWeather_->setObjectName(QStringLiteral("regionPreviewWeather"));
    previewWeather_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    previewWeather_->setMinimumContentsLength(14);
    previewWeather_->addItem(tr("World"), QString{});
    previewWeather_->setToolTip(tr("World follows the weather at the camera. A named preset overrides all regions for this preview."));
    installRecordDrop(previewWeather_, QStringLiteral("Weather"));
    auto *weatherLabel = new QLabel(tr("Weather"), environment);
    weatherLabel->setBuddy(previewWeather_);
    weatherLabel->setToolTip(previewWeather_->toolTip());
    auto *weatherRow = new QHBoxLayout;
    weatherRow->addWidget(weatherLabel);
    weatherRow->addWidget(previewWeather_, 1);
    environmentLayout->addLayout(weatherRow);
    environment->setVisible(!regionEditor);
    environment->setEnabled(false);

    environmentSource_ = new QComboBox(map);
    environmentSource_->setObjectName(QStringLiteral("worldPreviewEnvironmentSource"));
    environmentSource_->setAccessibleName(tr("Preview environment source"));
    environmentSource_->addItem(tr("Follow Global"), true);
    environmentSource_->addItem(tr("Local Override"), false);
    environmentSource_->setToolTip(tr("Follow the main Preview Weather toolbar, or set independent weather and time for this view. This does not edit the level."));
    environmentSource_->setVisible(!regionEditor);
    viewToolbar->addWidget(environmentSource_);
    if (!regionEditor) {
        reset_ = button(tr("Reset View"), tr("Return to the initial scene perspective."), controlPanel, levelRow);
        reset_->setObjectName(QStringLiteral("renderResetView"));
        mapLayout->addLayout(viewToolbar);
    }
    mapLayout->addWidget(environment);
    if (splitter) {
        regionMap_ = new RegionMap(map);
        regionMap_->setObjectName(QStringLiteral("regionMapViewport"));
        regionMap_->setMinimumSize(360, 235);
        mapLayout->addWidget(regionMap_, 1);
        splitter->setStretchFactor(1, 1);
        splitter->setSizes({438, 694});
    }
    mapStatus_ = regionEditor ? new QLabel(tr("Loading terrain…"), map) : new PreviewStatus(this);
    mapStatus_->setObjectName(QStringLiteral("regionMapStatus"));
    mapStatus_->setWordWrap(regionEditor);
    mapStatus_->setToolTip(regionEditor ?
            tr("Scroll to zoom. Middle or right drag to pan. Click to place vertices. Double-click, right-click, Enter or Finish closes the polygon. Backspace removes a vertex. Esc cancels the draft.") :
            tr(sceneNavigationHelp));
    if (regionEditor) {
        auto *mapFooter = new QHBoxLayout;
        mapStatus_->setWordWrap(false);
        mapStatus_->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
        mapFooter->addWidget(mapStatus_, 1);
        radiusControls_->setMaximumWidth(260);
        mapFooter->addWidget(radiusControls_, 1);
        mapLayout->addLayout(mapFooter);
        regionMap_->installEventFilter(this);
    } else {
        mapLayout->addStretch();
        map->resize(340, map->sizeHint().height());
        mapStatus_->setText(tr("Loading levels and presets…"));
        RenderWindow::instance()->setStatusWidget(mapStatus_);
        buildRenderMenus();
    }

    auto *bottom = new QHBoxLayout;
    if (regionEditor) {
        status_ = new QLabel(tr("Loading levels and presets…"), controlPanel);
        status_->setObjectName(QStringLiteral("regionStatus"));
        status_->setWordWrap(true);
        controlLayout->addWidget(status_);
        regionMap_->setToolTip(mapStatus_->toolTip());
        regionMap_->statusChanged = [this](const QString &text) {
            mapStatus_->setText(text);
            mapStatus_->setToolTip(text);
        };
        regionMap_->draftChanged = [this] { refreshActions(); };
        regionMap_->picked = [this](const QString &id) {
            if (loading_ || hasPendingStroke() || id.isEmpty()) {
                return;
            }
            selectArea(id);
            if (selectedAreaId() == id && mapPaint_->isEnabled()) {
                mapPaint_->setChecked(true);
            }
        };
        regionMap_->painted = [this](const QJsonArray &stroke, double radius, bool erase) {
            const int row = list_->currentRow();
            if (!mapPaint_->isChecked() || !brushSession_ || row < 0 || !enabled_->isChecked() || loading_) {
                regionMap_->clearBrushPreview();
                return;
            }
            const auto region = regions_.at(row).toObject();
            const auto group = areaGroups(region).at(area_->currentIndex());
            const int others = 1 + region.value("areas").toArray().size() - group.size();
            brushSession_->paint(group, selectedPart_, stroke, radius, erase, maxAreas_ - others);
            refreshActions();
        };
        regionMap_->brushCommand = [this](const QString &command) { regionCommand(command); };
        regionMap_->selected = [this](const QString &id) {
            if (!loading_ && !regionMap_->isDrawing() && !hasPendingStroke()) {
                selectArea(id);
            }
        };
        regionMap_->finished = [this](const QJsonArray &points) {
            applyBoundary(points, false, true);
            mapStatus_->setText(tr("Boundary applied to the draft."));
        };
    } else {
        status_ = mapStatus_;
    }
    if (regionEditor) {
        save_ = button(tr("Save Regions"), tr("Save regions and generate textures and objects from saved heights (Ctrl+S). Manual paint and props stay intact."), controlPanel, bottom);
        save_->setObjectName(QStringLiteral("regionSave"));
        connect(save_, &QPushButton::clicked, this, &RegionDialog::saveRegions);
        auto *saveRegionsShortcut = new QShortcut(QKeySequence::Save, this);
        connect(saveRegionsShortcut, &QShortcut::activated, this, &RegionDialog::saveRegions);
        unsaved_ = new QLabel(controlPanel);
        unsaved_->setObjectName(QStringLiteral("regionUnsaved"));
        unsaved_->setStyleSheet(QStringLiteral("QLabel { background: #ffcd72; color: #382600; padding: 3px 7px; border-radius: 3px; font-weight: bold; }"));
        unsaved_->setToolTip(tr("The region draft is only in memory. Save Regions (Ctrl+S) writes it and generates textures and objects."));
        bottom->addWidget(unsaved_);
    }
    bottom->addStretch();
    auto *close = button(tr("Close"), tr("Close this window."), controlPanel, bottom);
    controlLayout->addLayout(bottom);

    connect(close, &QPushButton::clicked, this, &RegionDialog::reject);
    connect(reload_, &QPushButton::clicked, this, &RegionDialog::openLevel);
    connect(level_, &QComboBox::currentIndexChanged, this, &RegionDialog::openLevel);
    if (regionMap_) {
        connect(undo_, &QToolButton::clicked, regionMap_, &RegionMap::undoPoint);
        connect(clear_, &QToolButton::clicked, regionMap_, &RegionMap::clearDraft);
        connect(finish_, &QToolButton::clicked, regionMap_, &RegionMap::finishDraft);
        connect(cancel_, &QToolButton::clicked, this, &RegionDialog::cancelDrawing);
        connect(fitMap_, &QToolButton::clicked, regionMap_, &RegionMap::fitMap);
        connect(redoPoint_, &QToolButton::clicked, regionMap_, &RegionMap::redoPoint);
    } else {
        connect(reset_, &QPushButton::clicked, this, [this] { requestPreview(QStringLiteral("reset_camera")); });
    }
    const auto queueEnvironment = [this] {
        environmentDirty_ = true;
        environmentDelay_.start();
    };
    connect(environmentSource_, &QComboBox::currentIndexChanged, this, [this, queueEnvironment] {
        localEnvironment_->setEnabled(mode_ == Mode::Scene && !environmentSource_->currentData().toBool());
        refreshActions();
        queueEnvironment();
    });
    connect(PreviewWeatherState::instance(), &PreviewWeatherState::changed, this, [this, queueEnvironment] {
        if (mode_ == Mode::Scene && environmentSource_->currentData().toBool()) {
            queueEnvironment();
        }
    });
    connect(PreviewWeatherState::instance(), &PreviewWeatherState::worldChanged, this, [this, queueEnvironment] {
        if (mode_ == Mode::Scene) {
            queueEnvironment();
        }
    });
    connect(sceneTime_, &QCheckBox::toggled, this, [this, queueEnvironment] {
        refreshActions();
        queueEnvironment();
    });
    connect(timeOfDay_, &QSlider::valueChanged, this, [this, queueEnvironment](int minutes) {
        const QSignalBlocker blocker(timeValue_);
        timeValue_->setTime(QTime(minutes / 60, minutes % 60));
        queueEnvironment();
    });
    connect(timeValue_, &QTimeEdit::timeChanged, timeOfDay_, [this](const QTime &time) {
        timeOfDay_->setValue(time.hour() * 60 + time.minute());
    });
    connect(previewWeather_, &QComboBox::currentIndexChanged, this, queueEnvironment);
}

QHBoxLayout *RegionDialog::buildRegionControls(QVBoxLayout *sidebar, QVBoxLayout *map) {
    auto *panel = sidebar->parentWidget();
    auto *tools = map->parentWidget();
    auto *listRow = new QHBoxLayout;
    regionFilter_ = new QLineEdit(panel);
    regionFilter_->setObjectName(QStringLiteral("regionFilter"));
    regionFilter_->setPlaceholderText(tr("Find a region… (Ctrl+F)"));
    regionFilter_->setAccessibleName(tr("Find a region"));
    regionFilter_->setToolTip(tr("Filter regions by name. Press Ctrl+F to search. Select any area on the map to reveal its region."));
    regionFilter_->setClearButtonEnabled(true);
    listRow->addWidget(regionFilter_, 1);
    regionCount_ = new QLabel(panel);
    regionCount_->setToolTip(tr("Visible regions and total regions in this worldspace."));
    listRow->addWidget(regionCount_);
    auto *find = new QShortcut(QKeySequence::Find, this);
    connect(find, &QShortcut::activated, this, [this] {
        regionFilter_->setFocus();
        regionFilter_->selectAll();
    });
    list_ = new QListWidget(panel);
    list_->setObjectName(QStringLiteral("regionList"));
    list_->setAccessibleName(tr("Regions"));
    list_->setToolTip(tr("Select a region to edit its areas, textures, objects and weather. Each area uses the same settings."));
    list_->setUniformItemSizes(true);
    list_->setMinimumHeight(64);
    list_->setMaximumHeight(98);
    list_->setAlternatingRowColors(true);
    list_->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    add_ = new QPushButton(tr("New Region"), panel);
    add_->setObjectName(QStringLiteral("regionAdd"));
    add_->setToolTip(tr("Create a named region with one empty area and no generation or weather rules."));
    remove_ = new QPushButton(tr("Remove"), panel);
    remove_->setToolTip(tr("Remove the selected region, all its areas and rules from the draft. Save Regions applies the change."));
    for (auto *button : {add_, remove_}) {
        button->setAutoDefault(false);
        listRow->addWidget(button);
    }
    sidebar->addLayout(listRow);
    sidebar->addWidget(list_);
    connect(regionFilter_, &QLineEdit::textChanged, this, &RegionDialog::filterRegions);
    connect(list_, &QListWidget::currentRowChanged, this, &RegionDialog::selectRegion);
    connect(add_, &QPushButton::clicked, this, &RegionDialog::addRegion);
    connect(remove_, &QPushButton::clicked, this, &RegionDialog::removeRegion);

    regionTabs_ = new QTabBar(panel);
    regionTabs_->setObjectName(QStringLiteral("regionTabs"));
    regionTabs_->setExpanding(true);
    regionTabs_->setUsesScrollButtons(true);
    regionTabs_->addTab(tr("General"));
    regionTabs_->addTab(tr("Landscape Textures"));
    regionTabs_->addTab(tr("Objects"));
    regionTabs_->addTab(tr("Climate / Weather"));
    regionTabs_->setTabToolTip(0, tr("Set the name, map color, priority and transition shared by all areas of this region."));
    regionTabs_->setTabToolTip(1, tr("Preview rule changes on the open 3D terrain. Save once to publish the rules and full-resolution textures."));
    regionTabs_->setTabToolTip(2, tr("Distribute trees, plants and statics inside the selected region. Hand-placed props stay separate."));
    regionTabs_->setTabToolTip(3, tr("Optionally apply climate and weather within the same areas."));
    sidebar->addWidget(regionTabs_);

    auto *scroll = new QScrollArea(panel);
    scroll->setFrameShape(QFrame::NoFrame);
    scroll->setWidgetResizable(true);
    regionPages_ = new QWidget(scroll);
    auto *pages = new QVBoxLayout(regionPages_);
    pages->setContentsMargins(0, 0, 5, 0);
    pages->setSizeConstraint(QLayout::SetMinAndMaxSize);
    scroll->setWidget(regionPages_);
    sidebar->addWidget(scroll, 1);
    auto *general = new QWidget(regionPages_);
    textureEditor_ = new RegionTextureEditor(regionPages_);
    textureEditor_->setProjectPath(paths_.project);
    objectEditor_ = new RegionObjectEditor(regionPages_);
    objectEditor_->changed = [this](const QString &field, const QJsonValue &value) { editObjectRules(field, value); };
    // Update throughout a drag, recording just the first pre-drag value
    // for Ctrl+Z. Both tabs control the same seed.
    auto ruleSliders = objectEditor_->findChildren<QSlider *>();
    if (auto *seed = textureEditor_->findChild<QSlider *>("regionSeed_slider")) {
        ruleSliders.append(seed);
    }
    for (auto *slider : ruleSliders) {
        connect(slider, &QSlider::sliderPressed, this, [this] {
            ruleSliderActive_ = true;
            ruleSliderRecorded_ = false;
        });
        connect(slider, &QSlider::sliderReleased, this, [this] { ruleSliderActive_ = false; });
    }
    auto *weather = new QWidget(regionPages_);
    pages->addWidget(general);
    pages->addWidget(textureEditor_);
    pages->addWidget(objectEditor_);
    pages->addWidget(weather);
    pages->addStretch();
    const auto showPage = [this, general, weather, scroll](int index) {
        general->setVisible(index == 0);
        textureEditor_->setVisible(index == 1);
        objectEditor_->setVisible(index == 2);
        weather->setVisible(index == 3);
        scroll->verticalScrollBar()->setValue(0);
    };
    connect(regionTabs_, &QTabBar::currentChanged, this, showPage);
    showPage(0);
    textureEditor_->openTextureSet = [this](const QString &path) {
        if (openTextureSet) {
            openTextureSet(path);
        }
    };
    textureEditor_->changed = [this](const QString &field, const QJsonValue &value) {
        if (field == "seed") {
            editObjectRules(field, value);
        } else {
            editField(field, value);
        }
    };

    auto *fields = new QFormLayout(general);
    fields->setContentsMargins(0, 0, 0, 0);
    fields->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    const auto field = [&fields](const QString &label, QWidget *control, const QString &help) {
        control->setToolTip(help);
        fields->addRow(label, control);
        fields->labelForField(control)->setToolTip(help);
    };
    const auto number = [&fields, &field](const QString &label, const QString &id, auto *box, const QString &tip,
                                          const AuthoringSliderRange &range) {
        box->setObjectName(id);
        box->setAccessibleName(label);
        box->setToolTip(tip);
        field(label, authoringSlider(box, fields->parentWidget(), range), tip);
    };
    name_ = new QLineEdit(general);
    name_->setObjectName(QStringLiteral("regionName"));
    name_->setMaxLength(128);
    field(tr("Region Name"), name_, tr("Display name for this region in the list and on its polygons."));
    regionColor_ = new QPushButton(general);
    regionColor_->setObjectName(QStringLiteral("regionColor"));
    regionColor_->setAutoDefault(false);
    field(tr("Map Color"), regionColor_, tr("Choose a shared color for the map and 3D overlay. The color does not tint the generated terrain."));
    connect(regionColor_, &QPushButton::clicked, this, [this] {
        const int row = list_->currentRow();
        if (row >= 0) {
            const auto color = QColorDialog::getColor(regionColor(regions_.at(row).toObject()), this, tr("Region Color"));
            if (color.isValid()) {
                editField("color", color.name());
                updateRegionColor();
            }
        }
    });
    enabled_ = new QCheckBox(tr("Enable this region"), general);
    enabled_->setObjectName(QStringLiteral("regionEnabled"));
    enabled_->setToolTip(tr("Use this region for weather, textures and object generation. Clear to keep all its areas and rules inactive."));
    fields->addRow(QString{}, enabled_);
    priority_ = new QSpinBox(general);
    priority_->setRange(std::numeric_limits<int>::min(), std::numeric_limits<int>::max());
    priority_->setKeyboardTracking(false);
    number(tr("Priority"), "regionPriority", priority_, tr("Higher values take precedence where regions overlap. Zero is the default priority."), {-50, 50, 1, 96});
    falloff_ = metres(general, 0);
    number(tr("Transition (m)"), "regionFalloff", falloff_,
           tr("Fade distance outside each boundary in metres. Zero gives a hard edge. Ctrl+wheel adjusts it while painting. Hold F to choose a preset."), {0, 1000, 0.1, 96});
    auto *presets = new QHBoxLayout;
    presets->setSpacing(3);
    const auto preset = [this, presets, general](const QString &title, int distance) {
        auto *choice = new QToolButton(general);
        choice->setText(title);
        choice->setToolTip(distance ? tr("Fade the region over %1 metres outside the boundary.").arg(distance) :
                                       tr("Switch immediately at the boundary, with no transition."));
        presets->addWidget(choice);
        connect(choice, &QToolButton::clicked, this, [this, distance] { falloff_->setValue(distance); });
    };
    preset(tr("Hard 0"), 0);
    preset(tr("Soft 10"), 10);
    preset(tr("Wide 30"), 30);
    preset(tr("Broad 100"), 100);
    presets->addStretch();
    fields->addRow(QString{}, presets);
    connect(name_, &QLineEdit::textEdited, this, [this](const QString &value) { editField("name", value); });
    connect(enabled_, &QCheckBox::toggled, this, [this](bool value) { editField("enabled", value); });
    connect(priority_, &QSpinBox::valueChanged, this, [this](int value) { editField("priority", value); });
    connect(falloff_, &QDoubleSpinBox::valueChanged, this, [this](double value) { editField("falloff", value); });

    auto *climateLayout = new QVBoxLayout(weather);
    climateLayout->setContentsMargins(0, 0, 0, 0);
    climateEnabled_ = new QCheckBox(tr("Enable Climate / Weather"), weather);
    climateEnabled_->setObjectName(QStringLiteral("regionClimateEnabled"));
    climateEnabled_->setToolTip(tr("Use this region for weather. With this off the region has no effect on the world climate."));
    climateLayout->addWidget(climateEnabled_);
    auto *weatherFields = new QWidget(weather);
    climateLayout->addWidget(weatherFields);
    weatherFields->setEnabled(false);
    fields = new QFormLayout(weatherFields);
    fields->setContentsMargins(0, 0, 0, 0);
    fields->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    const auto picker = [weatherFields, &field](const QString &type, const QString &label, const QString &tip) {
        auto *box = new QComboBox(weatherFields);
        box->setObjectName("region" + type);
        box->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
        box->setMinimumContentsLength(8);
        box->addItem(RegionDialog::tr("None"), QString{});
        field(label, box, tip);
        installRecordDrop(box, type);
        return box;
    };
    climate_ = picker("Climate", tr("Climate"), tr("Choose or drop a Climate for seasonal weather. None uses the Weather record alone."));
    weather_ = picker("Weather", tr("Weather"), tr("Choose or drop the fallback Weather. None leaves the selected Climate in control."));
    minHeight_ = metres(weatherFields, -1000000);
    maxHeight_ = metres(weatherFields, -1000000);
    number(tr("Min Height"), "regionMinHeight", minHeight_, tr("Lowest world elevation in metres with full weather influence."), {-500, 3000, 1, 96});
    number(tr("Max Height"), "regionMaxHeight", maxHeight_, tr("Highest world elevation in metres with full weather influence."), {-500, 3000, 1, 96});
    connect(climateEnabled_, &QCheckBox::toggled, weatherFields, &QWidget::setEnabled);
    connect(climateEnabled_, &QCheckBox::toggled, this, [this](bool on) { editField("climate_enabled", on); });
    connect(climate_, &QComboBox::currentIndexChanged, this, [this] { editField("climate", climate_->currentData().toString()); });
    connect(weather_, &QComboBox::currentIndexChanged, this, [this] { editField("weather", weather_->currentData().toString()); });
    connect(minHeight_, &QDoubleSpinBox::valueChanged, this, [this](double value) { editField("min_height", value); });
    connect(maxHeight_, &QDoubleSpinBox::valueChanged, this, [this](double value) { editField("max_height", value); });

    auto *areas = new QHBoxLayout;
    areas->setSpacing(2);
    auto tool = [tools, areas](const char *name, const QString &icon, const QString &title, const QString &tip,
                              bool toggle = false) {
        auto *control = new QToolButton(tools);
        control->setObjectName(QString::fromLatin1(name));
        control->setText(title);
        control->setAccessibleName(title);
        control->setToolTip(title + QStringLiteral("\n") + tip);
        control->setIcon(Appearance::recordIcon(icon));
        control->setIconSize(QSize(19, 19));
        control->setAutoRaise(true);
        control->setCheckable(toggle);
        areas->addWidget(control);
        return control;
    };
    auto separator = [tools, areas] {
        auto *line = new QFrame(tools);
        line->setFrameShape(QFrame::VLine);
        line->setFrameShadow(QFrame::Sunken);
        line->setFixedHeight(18);
        areas->addSpacing(2);
        areas->addWidget(line);
        areas->addSpacing(2);
    };
    area_ = new QComboBox(tools);
    area_->setObjectName(QStringLiteral("regionArea"));
    area_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    area_->setMinimumContentsLength(4);
    area_->setMinimumWidth(60);
    area_->setMaximumWidth(185);
    area_->setAccessibleName(tr("Selected area"));
    area_->setToolTip(tr("Choose an area. All areas in this region share its color, transition, textures, objects and weather."));
    areas->addWidget(area_, 1);
    addArea_ = tool("regionAddArea", "AreaAdd", tr("Add Area"), tr("Create an empty area. Draw or paint it before saving."));
    mergeAreas_ = tool("regionMergeAreas", "AreaMerge", tr("Merge Areas"), tr("Combine this area with others in the same region. Separate islands keep their outlines."));
    connect(mergeAreas_, &QToolButton::clicked, this, &RegionDialog::chooseMergeAreas);
    removeArea_ = tool("regionRemoveArea", "AreaRemove", tr("Remove Area"), tr("Remove this area and all its painted parts. Undo restores it."));
    map->addLayout(areas);
    connect(area_, &QComboBox::currentIndexChanged, this, [this] {
        selectedPart_ = 0;
        updateRegionMap();
        refreshActions();
    });
    connect(addArea_, &QToolButton::clicked, this, [this] {
        auto groups = areaGroups(regions_.at(list_->currentRow()).toObject());
        groups.append(QJsonArray{QJsonArray{}});
        editAreas(groups, groups.size() - 1);
    });
    connect(removeArea_, &QToolButton::clicked, this, [this] {
        auto groups = areaGroups(regions_.at(list_->currentRow()).toObject());
        groups.removeAt(area_->currentIndex());
        if (groups.isEmpty()) {
            groups.append(QJsonArray{QJsonArray{}});
        }
        editAreas(groups, qMin(area_->currentIndex(), int(groups.size() - 1)));
    });

    separator();
    draw_ = tool("regionDraw", "BoundaryDraw", tr("Draw Boundary"), tr("Click to place vertices. Press Enter to close the outline."));
    contours_ = new QMenu(draw_);
    contours_->setObjectName("regionContours");
    draw_->setPopupMode(QToolButton::MenuButtonPopup);
    connect(contours_, &QMenu::aboutToShow, this, [this] {
        contours_->clear();
        if (list_->currentRow() < 0 || area_->currentIndex() < 0) {
            return;
        }
        const auto group = areaGroups(regions_.at(list_->currentRow()).toObject()).at(area_->currentIndex());
        for (int i = 0; i < group.size(); ++i) {
            auto *part = contours_->addAction(tr("Contour %1 · %2 vertices").arg(i + 1).arg(group.at(i).toArray().size()));
            part->setCheckable(true);
            part->setChecked(i == selectedPart_);
            connect(part, &QAction::triggered, this, [this, i] {
                selectContour(area_->currentData().toInt() + i);
                beginDrawing();
            });
        }
    });
    mapPaint_ = tool("regionPaintMap", "RegionBrush", tr("Paint Map"),
            tr("Click or drag to extend the selected area. Hold Shift to erase from it. Ctrl+right-click picks an area. Shift+wheel adjusts radius, Ctrl+wheel adjusts transition."), true);
    finish_ = tool("regionFinish", "BoundaryFinish", tr("Finish"), tr("Apply the boundary to the draft (Enter)."));
    finish_->setToolButtonStyle(Qt::ToolButtonTextBesideIcon);
    cancel_ = tool("regionCancel", "BoundaryCancel", tr("Cancel"), tr("Leave the boundary unchanged (Esc)."));
    clear_ = tool("regionClear", "BoundaryClear", tr("Clear"), tr("Remove the draft vertices and start a new outline. Undo restores them."));
    undo_ = tool("regionUndoPoint", "Undo", tr("Undo Point"), tr("Undo the last vertex edit (Ctrl+Z or Backspace)."));
    redoPoint_ = tool("regionRedoPoint", "Redo", tr("Redo Point"), tr("Redo a vertex edit (Ctrl+Y)."));
    undoBoundary_ = tool("regionUndo", "Undo", tr("Undo"), tr("Undo a boundary, stroke or object rule in this region (Ctrl+Z)."));
    redoBoundary_ = tool("regionRedo", "Redo", tr("Redo"), tr("Redo a boundary, stroke or object rule in this region (Ctrl+Y)."));
    fitMap_ = tool("renderResetView", "MapFit", tr("Fit Map"), tr("Fit the terrain in the map (Home)."));
    areas->addStretch();
    separator();
    showRegions3D_ = tool("regionShow3D", "RegionOverlay", tr("3D"),
            tr("Toggle the region overlay in an open cell (R). Set opacity and borders in Edit → Preferences."), true);
    showRegions3D_->setAccessibleName(tr("3D Region Overlay"));
    showRegions3D_->setToolButtonStyle(Qt::ToolButtonTextBesideIcon);
    regionColors_ = tool("regionColors", "RegionColors", tr("Colors"), tr("Show the colored region overlay while painting in 3D."), true);
    regionColors_->setChecked(true);
    paintRegions3D_ = tool("regionPaint3D", "RegionBrush", tr("Paint in 3D"),
            tr("Open a cell, then Ctrl+right-click a region in 3D. Left adds, Shift+left erases. Hold F for transition presets."), true);
    connect(draw_, &QToolButton::clicked, this, &RegionDialog::beginDrawing);
    connect(undoBoundary_, &QToolButton::clicked, this, [this] { regionCommand("undo"); });
    connect(redoBoundary_, &QToolButton::clicked, this, [this] { regionCommand("redo"); });
    undoBoundary_->setShortcut(QKeySequence::Undo);
    redoBoundary_->setShortcut(QKeySequence(Qt::CTRL | Qt::Key_Y));
    undo_->setShortcut(QKeySequence::Undo);
    redoPoint_->setShortcut(QKeySequence(Qt::CTRL | Qt::Key_Y));
    auto *cancelDraft = new QShortcut(QKeySequence(Qt::Key_Escape), this);
    cancelDraft->setAutoRepeat(false);
    connect(cancelDraft, &QShortcut::activated, this, [this] {
        if (regionMap_->brushDragging()) {
            regionMap_->cancelBrushStroke();
        } else if (mapPaint_->isChecked()) {
            mapPaint_->setChecked(false);
        } else {
            cancelDrawing();
        }
    });
    undoShortcut_ = new QShortcut(QKeySequence(Qt::Key_Backspace), tools);
    undoShortcut_->setAutoRepeat(false);
    connect(undoShortcut_, &QShortcut::activated, undo_, &QToolButton::click);
    finishShortcut_ = new QShortcut(tools);
    finishShortcut_->setKeys({QKeySequence(Qt::Key_Return), QKeySequence(Qt::Key_Enter)});
    finishShortcut_->setAutoRepeat(false);
    connect(finishShortcut_, &QShortcut::activated, finish_, &QToolButton::click);
    regionRadius_ = metres(tools, 0.1);
    regionRadius_->setObjectName(QStringLiteral("regionRadius"));
    regionRadius_->setMaximum(128);
    regionRadius_->setValue(10);
    regionRadius_->setAccessibleName(tr("Region brush radius"));
    regionRadius_->setToolTip(tr("Boundary brush radius in metres. Shift+wheel adjusts radius, Ctrl+wheel adjusts transition. Hold F to choose a transition preset."));
    radiusControls_ = new QWidget(tools);
    auto *brush = new QHBoxLayout(radiusControls_);
    brush->setContentsMargins(0, 0, 0, 0);
    auto *radius = new QLabel(tr("Radius"), radiusControls_);
    radius->setBuddy(regionRadius_);
    radius->setToolTip(regionRadius_->toolTip());
    brush->addWidget(radius);
    brush->addWidget(authoringSlider(regionRadius_, radiusControls_, {0.1, 128, 0.1, 72, AuthoringSliderRange::Scale::Logarithmic}), 1);
    connect(mapPaint_, &QToolButton::toggled, this, [this](bool on) {
        if (on) {
            paintRegions3D_->setChecked(false);
            startMapBrush();
            regionMap_->setFocus(Qt::ShortcutFocusReason);
        }
        regionMap_->setBrush(on, regionRadius_->value());
        updateMapHint();
        refreshActions();
    });
    Appearance::watchRegionOverlay(this, [this] { syncRegionOverlay(); });
    connect(showRegions3D_, &QToolButton::toggled, this, [this](bool visible) {
        if (!visible) {
            const QSignalBlocker block(paintRegions3D_);
            paintRegions3D_->setChecked(false);
        }
        syncRegionOverlay();
        refreshActions();
    });
    connect(paintRegions3D_, &QToolButton::toggled, this, [this](bool paint) {
        if (paint) {
            mapPaint_->setChecked(false);
            const QSignalBlocker block(showRegions3D_);
            showRegions3D_->setChecked(true);
        }
        syncRegionOverlay();
        refreshActions();
    });
    connect(regionColors_, &QToolButton::toggled, this, [this] { syncRegionOverlay(); });
    connect(regionRadius_, &QDoubleSpinBox::valueChanged, this, [this](double radius) {
        regionMap_->setBrush(mapPaint_->isChecked(), radius);
        syncRegionOverlay();
    });
    return areas;
}

void RegionDialog::buildRenderMenus() {
    auto *render = RenderWindow::instance();
    const auto menu = [this, render](const QString &title) {
        auto *result = new QMenu(title, this);
        result->setToolTipsVisible(true);
        render->menuBar()->addMenu(result);
        return result;
    };
    const auto bind = [this, render](QAction *action, const QKeySequence &key) {
        action->setShortcut(key);
        action->setAutoRepeat(false);
        render->addAction(action);
        for (auto *tool : previewTools_) {
            tool->addAction(action);
        }
    };
    const auto command = [this, &bind](QMenu *menu, QPushButton *button, const QString &name, const QKeySequence &key = {}) {
        auto *action = new QAction(button->text(), this);
        action->setObjectName(name);
        action->setToolTip(button->toolTip());
        connect(action, &QAction::triggered, this, [this, button] {
            if (regionPainting() && (button == terrainUndo_ || button == terrainRedo_)) {
                regionPeer_->regionCommand(button == terrainUndo_ ? QStringLiteral("undo") : QStringLiteral("redo"));
            } else {
                button->click();
            }
        });
        if (menu) {
            menu->addAction(action);
        }
        if (!key.isEmpty()) {
            bind(action, key);
        }
        return action;
    };
    auto *file = menu(tr("&File"));
    saveAction_ = command(file, terrainSave_, QStringLiteral("terrainSaveAction"), QKeySequence::Save);
    command(file, worldObjects_->findChild<QPushButton *>(QStringLiteral("propSave")), QStringLiteral("propSaveAction"));
    saveRegionsAction_ = file->addAction(tr("Save Regions"), this, [this] {
        if (regionPeer_ && regionPeer_->matchingScene()) {
            regionPeer_->saveRegions();
        }
    });
    saveRegionsAction_->setObjectName("renderSaveRegions");
    bind(saveRegionsAction_, {});
    saveRegionsAction_->setToolTip(tr("Save regions and generate their textures and objects from saved terrain heights."));
    reloadAction_ = command(file, reload_, QStringLiteral("terrainReloadAction"));
    auto *edit = menu(tr("&Edit"));
    undoAction_ = command(edit, terrainUndo_, QStringLiteral("terrainUndoAction"), QKeySequence::Undo);
    redoAction_ = command(edit, terrainRedo_, QStringLiteral("terrainRedoAction"), QKeySequence(Qt::CTRL | Qt::Key_Y));
    edit->addSeparator();
    command(edit, worldObjects_->findChild<QPushButton *>(QStringLiteral("propDuplicate")),
            QStringLiteral("propDuplicateAction"), QKeySequence(Qt::CTRL | Qt::Key_D));
    command(edit, worldObjects_->findChild<QPushButton *>(QStringLiteral("propSnap")),
            QStringLiteral("propSnapAction"), QKeySequence(Qt::Key_F));
    auto *view = menu(tr("&View"));
    for (auto *tool : previewTools_) {
        if (tool == landscapeWindow_) {
            landscapeAction_ = view->addAction(tool->windowTitle());
            landscapeAction_->setObjectName(QStringLiteral("terrainSculpt"));
            landscapeAction_->setCheckable(true);
            landscapeAction_->setToolTip(tr("Toggle landscape editing. Close the settings to resume selecting props."));
            bind(landscapeAction_, QKeySequence(Qt::Key_H));
            connect(landscapeAction_, &QAction::triggered, this, &RegionDialog::setLandscapeActive);
            continue;
        }
        auto *open = view->addAction(tool->windowTitle(), this, [tool] {
            if (tool->isMinimized()) {
                tool->showNormal();
            } else {
                tool->show();
            }
            Appearance::applyTitleBarTheme(*tool);
            tool->raise();
            tool->activateWindow();
        });
        open->setToolTip(tr("Open %1 in a separate window.").arg(tool->windowTitle()));
    }
    regionsAction_ = view->addAction(tr("Regions…"), this, [this] {
        if (regionsRequested && previewReady_) {
            regionsRequested(loadedLevel_, false);
        }
    });
    regionsAction_->setObjectName(QStringLiteral("renderRegions"));
    regionsAction_->setToolTip(tr("Edit areas, textures, objects, climate and weather for this level."));
    regionOverlayAction_ = view->addAction(tr("Region Overlay"));
    regionOverlayAction_->setObjectName("renderRegionOverlay");
    regionOverlayAction_->setToolTip(tr("Show region areas in 3D without opening the Regions window. Ctrl+right-click an area to paint it. Esc exits painting."));
    regionOverlayAction_->setCheckable(true);
    regionOverlayAction_->setShortcut(QKeySequence(Qt::Key_R));
    regionOverlayAction_->setShortcutContext(Qt::WidgetWithChildrenShortcut);
    regionOverlayAction_->setAutoRepeat(false);
    render->addAction(regionOverlayAction_);
    connect(regionOverlayAction_, &QAction::triggered, this, [this] {
        if (previewReady_ && regionOverlayRequested) {
            regionOverlayRequested(loadedLevel_);
        }
    });
    view->addSeparator();
    cellBordersAction_ = view->addAction(tr("Cell Borders"));
    cellBordersAction_->setObjectName(QStringLiteral("terrainCellBorders"));
    cellBordersAction_->setToolTip(tr("Show terrain cell boundaries in the 3D Render Window. This setting does not change the saved world."));
    cellBordersAction_->setCheckable(true);
    cellBordersAction_->setChecked(QSettings().value(QStringLiteral("terrain/cellBorders"), false).toBool());
    // Keep B local to the render window. The other tool windows accept text input.
    cellBordersAction_->setShortcut(QKeySequence(Qt::Key_B));
    cellBordersAction_->setShortcutContext(Qt::WidgetWithChildrenShortcut);
    cellBordersAction_->setAutoRepeat(false);
    render->addAction(cellBordersAction_);
    connect(cellBordersAction_, &QAction::toggled, this, [this](bool enabled) {
        QSettings().setValue(QStringLiteral("terrain/cellBorders"), enabled);
        dispatchOverlay();
    });
    auto *brushOverlay = view->addMenu(tr("Brush Overlay"));
    brushOverlay->setObjectName(QStringLiteral("terrainBrushOverlay"));
    brushOverlay->setToolTipsVisible(true);
    auto *overlayModes = new QActionGroup(brushOverlay);
    const auto choice = QSettings().value(QStringLiteral("terrain/brushOverlay"), QStringLiteral("compact")).toString();
    const auto addMode = [this, brushOverlay, overlayModes, &choice](const QString &key, const QString &label, const QString &tip) {
        auto *action = brushOverlay->addAction(label);
        action->setObjectName(QStringLiteral("brushOverlay_") + key);
        action->setCheckable(true);
        action->setToolTip(tip);
        overlayModes->addAction(action);
        if (key == choice || (key == QStringLiteral("compact") && !overlayModes->checkedAction())) {
            brushOverlayMode_ = key;
            action->setChecked(true);
        }
        connect(action, &QAction::triggered, this, [this, key] {
            brushOverlayMode_ = key;
            QSettings().setValue(QStringLiteral("terrain/brushOverlay"), key);
            if (previewSession_) {
                overlayModePending_ = true;
                dispatchOverlay();
            }
        });
    };
    addMode(QStringLiteral("compact"), tr("Compact"), tr("Show the active tool and strength next to the brush, with a texture thumbnail in Paint. This is the default."));
    addMode(QStringLiteral("full"), tr("Full"), tr("Also show the brush radius in metres and the name of the selected material."));
    addMode(QStringLiteral("minimal"), tr("Minimal"), tr("Show a brief readout only when switching tools or adjusting the brush."));
    addMode(QStringLiteral("off"), tr("Off"), tr("Hide brush labels, values and previews. Show Edit Radius controls the brush outline separately."));
    view->addSeparator();
    resetAction_ = command(view, reset_, QStringLiteral("resetViewAction"));
    command(nullptr, propFocus_, QStringLiteral("propFocusAction"), QKeySequence(Qt::SHIFT | Qt::Key_F));
    command(nullptr, propShowAll_, QStringLiteral("propShowAllAction"), QKeySequence(Qt::ALT | Qt::Key_1));
    auto *cycle = new QAction(this);
    bind(cycle, QKeySequence(Qt::Key_1));
    connect(cycle, &QAction::triggered, this, [this] { queuePropCommand(QStringLiteral("cycle")); });
    // The native child handles the same keys while it has keyboard focus.
    // ShortcutOverride below keeps digits local to text and transform fields.
    for (int index = 0; index < 3; ++index) {
        auto *action = new QAction(this);
        bind(action, QKeySequence(Qt::Key_2 + index));
        connect(action, &QAction::triggered, this, [this, index] { worldObjects_->activateGizmo(index); });
    }
    const auto brushKey = [this, &bind](QKeySequence key, QDoubleSpinBox *field, double step) {
        auto *action = new QAction(this);
        bind(action, key);
        connect(action, &QAction::triggered, this, [this, field, step] {
            if (landscapeAction_->isChecked() && !saving_ && !regionPainting()) {
                const double increment = field == radius_ ? qMax(0.01, field->value() * 0.05) : 1.0;
                field->setValue(field->value() + step * increment);
            }
        });
    };
    brushKey(QKeySequence(Qt::Key_BracketLeft), radius_, -1.0);
    brushKey(QKeySequence(Qt::Key_BracketRight), radius_, 1.0);
    brushKey(QKeySequence(Qt::SHIFT | Qt::Key_BracketLeft), brushFalloff_, -5.0);
    brushKey(QKeySequence(Qt::SHIFT | Qt::Key_BracketRight), brushFalloff_, 5.0);
    brushKey(QKeySequence(Qt::CTRL | Qt::Key_BracketLeft), strength_, -0.05);
    brushKey(QKeySequence(Qt::CTRL | Qt::Key_BracketRight), strength_, 0.05);
    brushKey(QKeySequence(Qt::CTRL | Qt::SHIFT | Qt::Key_BracketLeft), brushFalloff_, -5.0);
    brushKey(QKeySequence(Qt::CTRL | Qt::SHIFT | Qt::Key_BracketRight), brushFalloff_, 5.0);
    auto *release = new QAction(this);
    release->setShortcut(QKeySequence(Qt::Key_Escape));
    release->setAutoRepeat(false);
    render->addAction(release);
    connect(release, &QAction::triggered, this, &RegionDialog::releasePreviewInput);
    for (auto *tool : previewTools_) {
        for (auto *field : tool->findChildren<QLineEdit *>()) {
            field->installEventFilter(this);
        }
        for (auto *field : tool->findChildren<QAbstractSpinBox *>()) {
            field->installEventFilter(this);
        }
    }
}

void RegionDialog::buildPropControls(QWidget *parent) {
    auto *layout = new QVBoxLayout(parent);
    propFilter_ = new QLineEdit(parent);
    propFilter_->setObjectName(QStringLiteral("propFilter"));
    propFilter_->setPlaceholderText(tr("Find a prop, hidden or locked…"));
    propFilter_->setClearButtonEnabled(true);
    propFilter_->setToolTip(tr("Filter by name, visibility or picking status. Clear the field to see all props."));
    layout->addWidget(propFilter_);
    propPicker_ = new QTreeWidget(parent);
    propPicker_->setObjectName(QStringLiteral("propPicker"));
    propPicker_->setRootIsDecorated(false);
    propPicker_->setAlternatingRowColors(true);
    propPicker_->setUniformRowHeights(true);
    propPicker_->setSelectionMode(QAbstractItemView::ExtendedSelection);
    propPicker_->setHeaderLabels({tr("Prop"), tr("Visibility"), tr("Picking")});
    AuthoringTree::configure(propPicker_, {232, 105, 107});
    propPicker_->setToolTip(tr("Ctrl-click here or in the 3D view to add or remove a reference. Handles affect the group around the last selected reference. Double-click to focus."));
    layout->addWidget(propPicker_, 1);
    auto *visibility = new QWidget(parent);
    auto *actions = new QGridLayout(visibility);
    actions->setContentsMargins(0, 0, 0, 0);
    layout->addWidget(authoringSection(visibility, "propVisibilityTools", tr("Focus, Visibility and Picking"),
            tr("Reveal, hide, isolate or lock props for this preview only.")));
    layout->addWidget(visibility);
    const auto button = [this, visibility, actions](const QString &name, const QString &text, const QString &tip,
                                                const QString &command, int row, int column) {
        auto *control = new QPushButton(text, visibility);
        control->setObjectName(name);
        control->setAutoDefault(false);
        control->setToolTip(tip);
        connect(control, &QPushButton::clicked, this, [this, command] { queuePropCommand(command); });
        actions->addWidget(control, row, column);
        return control;
    };
    propFocus_ = button(QStringLiteral("propFocus"), tr("Focus"), tr("Reveal and frame the selected prop (Shift+F)."), QStringLiteral("focus"), 0, 0);
    propHide_ = button(QStringLiteral("propHide"), tr("Hide"), tr("Hide this prop in the preview. Press 1 to cycle visible, ghost and hidden states."), QStringLiteral("hide"), 0, 1);
    propIsolate_ = button(QStringLiteral("propIsolate"), tr("Isolate"), tr("Show only this prop, hiding other placements including locked props."), QStringLiteral("isolate"), 0, 2);
    propShowAll_ = button(QStringLiteral("propShowAll"), tr("Show All"), tr("Restore all hidden and ghosted props in this preview (Alt+1)."), QStringLiteral("show_all"), 1, 0);
    propLock_ = button(QStringLiteral("propLock"), tr("Lock"), tr("Toggle viewport picking for this prop. Locked entries can still be selected here."), QStringLiteral("lock"), 1, 1);
    propUnlockAll_ = button(QStringLiteral("propUnlockAll"), tr("Unlock All"), tr("Allow picking of all props in the viewport. Hidden props stay hidden."), QStringLiteral("unlock_all"), 1, 2);
    propHint_ = new QLabel(parent);
    propHint_->setWordWrap(true);
    layout->addWidget(propHint_);
    worldObjects_ = new WorldObjectPanel(parent, [this](const QJsonObject &request) {
        if (!previewReady_ || saving_ || !worldObjects_->isEnabled()) {
            return;
        }
        pendingCommands_.enqueue(request);
        dispatchOverlay();
        refreshActions();
    });
    // Cursor samples are replaceable. The final drop travels through the same
    // serialized, undoable command queue as a click in the native viewport.
    propDragDelay_.setSingleShot(true);
    propDragDelay_.setInterval(16);
    connect(&propDragDelay_, &QTimer::timeout, this, [this] {
        if (!previewReady_ || !previewSession_) {
            return;
        }
        QSaveFile file(previewSession_->filePath(QStringLiteral("prop_drag.json")));
        const auto bytes = QJsonDocument(propDragSample_).toJson(QJsonDocument::Compact);
        if (!file.open(QIODevice::WriteOnly) || file.write(bytes) != bytes.size() || !file.commit()) {
            mapStatus_->setText(tr("Could not update the placement preview."));
        }
    });
    if (auto *render = RenderWindow::instance()) {
        connect(render, &RenderWindow::objectDrag, this, [this, render](const QString &asset, QPointF uv, bool dropped) {
            if (!previewReady_ || !previewSession_ || !render->activeFor(this)) {
                return;
            }
            if (asset.isEmpty()) {
                propDragSample_ = {};
                propDragDelay_.start(0);
                return;
            }
            if (!worldObjects_->isEnabled() || worldObjects_->isHidden() || worldObjects_->hasPendingFields()) {
                if (dropped) {
                    mapStatus_->setText(worldObjects_->hasPendingFields() ? tr("Apply or reset the transform before placing another object.") :
                            tr("Finish editing and turn off Landscape Editing (H) or region painting before dropping a model."));
                }
                return;
            }
            auto data = worldObjects_->placementOptions();
            data.insert(QStringLiteral("asset"), asset);
            data.insert(QStringLiteral("u"), uv.x());
            data.insert(QStringLiteral("v"), uv.y());
            if (!dropped) {
                propDragSample_ = data;
                if (!propDragDelay_.isActive()) {
                    propDragDelay_.start(16);
                }
                return;
            }
            data.insert(QStringLiteral("action"), QStringLiteral("props"));
            data.insert(QStringLiteral("command"), QStringLiteral("drop"));
            pendingCommands_.enqueue(data);
            dispatchOverlay();
            refreshActions();
        });
    }
    auto *placementScroll = authoringScrollArea(worldObjects_);
    placementScroll->setMinimumHeight(155);
    layout->addWidget(placementScroll, 2);
    connect(propFilter_, &QLineEdit::textChanged, this, [this] { refreshPropActions(); });
    connect(propPicker_, &QTreeWidget::itemSelectionChanged, this, [this] {
        refreshPropActions();
        queuePropCommand(QStringLiteral("select"));
    });
    connect(propPicker_, &QTreeWidget::itemActivated, propFocus_, &QPushButton::click);
    parent->setMinimumWidth(440);
    parent->resize(480, 710);
}

void RegionDialog::applyPropState(qint64 sequence, const QJsonObject &state) {
    if (sequence <= propSequence_ || !state.value(QStringLiteral("items")).isArray() ||
            previewAction_ == QStringLiteral("props") || !pendingCommands_.isEmpty()) {
        return;
    }
    propSequence_ = sequence;
    propDragging_ = state.value(QStringLiteral("gizmo_dragging")).toBool();
    worldObjects_->apply(state);
    const auto items = state.value(QStringLiteral("items")).toArray();
    const QString selected = state.value(QStringLiteral("selected")).toString();
    const QSignalBlocker block(propPicker_);
    if (items != propItems_) {
        propItems_ = items;
        propPicker_->clear();
        int originalIndex = 0;
        for (const auto &value : items) {
            const auto prop = value.toObject();
            const auto visibility = prop.value(QStringLiteral("hidden")).toBool() ? tr("Hidden") :
                    prop.value(QStringLiteral("ghost")).toBool() ? tr("Ghost") : tr("Visible");
            auto *item = new AuthoringTree::Item(propPicker_, {prop.value(QStringLiteral("name")).toString(), visibility,
                    prop.value(QStringLiteral("locked")).toBool() ? tr("Locked") : tr("Pickable")});
            item->setData(0, Qt::UserRole, prop.value(QStringLiteral("id")).toString());
            item->setData(0, AuthoringTree::orderRole, originalIndex++);
            item->setToolTip(0, item->text(0));
        }
        AuthoringTree::applySort(propPicker_);
    }
    QSet<QString> selection;
    for (const auto &id : state.value(QStringLiteral("selection")).toArray()) {
        selection.insert(id.toString());
    }
    QTreeWidgetItem *current = nullptr;
    for (int i = 0; i < propPicker_->topLevelItemCount(); ++i) {
        auto *item = propPicker_->topLevelItem(i);
        const auto id = item->data(0, Qt::UserRole).toString();
        item->setSelected(id == selected || selection.contains(id));
        if (id == selected) {
            current = item;
        }
    }
    propPicker_->setCurrentItem(current, 0, QItemSelectionModel::NoUpdate);
    refreshPropActions();
    if (current && !current->isHidden()) {
        propPicker_->scrollToItem(current);
    }
}

void RegionDialog::refreshPropActions() {
    const bool landscape = landscapeAction_->isChecked() || sculptState_.value(QStringLiteral("enabled")).toBool();
    const bool ready = previewReady_ && !regionPainting() && !landscape && !saving_ && !propDragging_ && propSequence_ >= 0 &&
                       sculptCommand_ != QStringLiteral("brush") && pendingBrush_.isEmpty();
    const auto search = propFilter_->text().trimmed();
    bool anyHidden = false;
    bool anyLocked = false;
    const QSignalBlocker block(propPicker_);
    for (int i = 0; i < propPicker_->topLevelItemCount(); ++i) {
        auto *item = propPicker_->topLevelItem(i);
        const auto prop = propItems_.at(item->data(0, AuthoringTree::orderRole).toInt()).toObject();
        anyHidden |= prop.value(QStringLiteral("hidden")).toBool() || prop.value(QStringLiteral("ghost")).toBool();
        anyLocked |= prop.value(QStringLiteral("locked")).toBool();
        item->setHidden(!search.isEmpty() && !item->text(0).contains(search, Qt::CaseInsensitive) &&
                        !item->text(1).contains(search, Qt::CaseInsensitive) && !item->text(2).contains(search, Qt::CaseInsensitive));
    }
    auto *selected = propPicker_->currentItem();
    if (!selected || !selected->isSelected()) {
        selected = propPicker_->selectedItems().value(0);
    }
    const bool valid = ready && selected && !selected->isHidden();
    const auto prop = valid ? propItems_.at(selected->data(0, AuthoringTree::orderRole).toInt()).toObject() : QJsonObject{};
    propPicker_->setEnabled(ready);
    worldObjects_->setEnabled(ready);
    propFocus_->setEnabled(valid);
    propHide_->setEnabled(valid && !prop.value(QStringLiteral("hidden")).toBool());
    propIsolate_->setEnabled(valid && propItems_.size() > 1);
    propShowAll_->setEnabled(ready && anyHidden);
    propLock_->setEnabled(valid);
    propLock_->setText(prop.value(QStringLiteral("locked")).toBool() ? tr("Unlock") : tr("Lock"));
    propUnlockAll_->setEnabled(ready && anyLocked);
    propHint_->setText(regionPainting() ? tr("Press Esc to exit region painting and select props.") :
                       landscape ? tr("Turn off Landscape Editing (H) to select props.") :
                       ready && propItems_.isEmpty() ? tr("Choose a base object to place the first prop.") :
                       valid && prop.value(QStringLiteral("locked")).toBool() ? tr("Unlock this prop to use the viewport handles.") :
                       QString{});
    propHint_->setVisible(!propHint_->text().isEmpty());
}

void RegionDialog::queuePropCommand(const QString &command) {
    auto *selected = propPicker_->currentItem();
    const auto members = propPicker_->selectedItems();
    if (!selected || !selected->isSelected()) {
        selected = members.value(0);
    }
    const auto id = selected ? selected->data(0, Qt::UserRole).toString() : QString{};
    if (!propPicker_->isEnabled() || (id.isEmpty() && command != QStringLiteral("show_all") &&
            command != QStringLiteral("unlock_all") && command != QStringLiteral("select"))) {
        return;
    }
    QJsonObject request{{QStringLiteral("action"), QStringLiteral("props")},
                        {QStringLiteral("command"), command}, {QStringLiteral("prop_id"), id}};
    if (command == QStringLiteral("select")) {
        QJsonArray ids;
        for (auto *member : members) {
            ids.append(member->data(0, Qt::UserRole).toString());
        }
        request.insert(QStringLiteral("selection"), ids);
    }
    pendingCommands_.enqueue(request);
    dispatchOverlay();
}

void RegionDialog::buildSculptControls(QWidget *parent, QVBoxLayout *layout) {
    auto *scroll = new QScrollArea(parent);
    scroll->setFrameShape(QFrame::NoFrame);
    scroll->setWidgetResizable(true);
    auto *contents = new QWidget(scroll);
    auto *fields = new QVBoxLayout(contents);
    fields->setSizeConstraint(QLayout::SetMinAndMaxSize);
    fields->setContentsMargins(0, 0, 0, 0);
    scroll->setWidget(contents);
    layout->addWidget(scroll, 1);
    auto *height = new QGroupBox(tr("Brush"), contents);
    auto *heightFields = new QFormLayout(height);
    heightOptions_ = new LandscapeToolOptions(false, contents);
    connect(heightOptions_, &LandscapeToolOptions::changed, this, &RegionDialog::queueBrush);
    heightFields->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    const auto number = [this](QFormLayout *fields, const QString &name, const QString &text, const QString &tip,
                              const AuthoringSliderRange &range, double initial, int digits) {
        auto *box = new AuthoringNumberBox(fields->parentWidget());
        box->setObjectName(name);
        box->setKeyboardTracking(false);
        box->setDecimals(digits);
        box->setRange(range.minimum, range.maximum);
        box->setSingleStep(range.step);
        box->setValue(initial);
        box->setAccessibleName(text);
        box->setToolTip(tip);
        auto *label = new QLabel(text, fields->parentWidget());
        label->setBuddy(box);
        label->setToolTip(tip);
        auto sizing = range;
        sizing.inputWidth = qMax(range.inputWidth, box->sizeHint().width());
        fields->addRow(label, authoringSlider(box, fields->parentWidget(), sizing));
        connect(box, &QDoubleSpinBox::valueChanged, this, &RegionDialog::queueBrush);
        return box;
    };
    radius_ = number(heightFields, QStringLiteral("landscapeRadius"), tr("Edit Radius (m)"),
                     tr("Brush radius in metres. Starts at 8 m. The logarithmic slider gives more room to small brushes. Use Shift+wheel or Ctrl+Shift+left drag."),
                     {0.1, 128.0, 0.01, 72, AuthoringSliderRange::Scale::Logarithmic}, 8.0, 2);
    brushFalloff_ = number(heightFields, QStringLiteral("landscapeFalloff"), tr("Edit Falloff (%)"),
                     tr("Portion of the radius that fades toward the edge. Starts at 50%. Ctrl+Alt+right drag vertically adjusts it."),
                     {0, 100, 1, 72}, 50, 0);
    strength_ = number(heightFields, QStringLiteral("landscapeStrength"), tr("Strength"),
                       tr("Paint strength per stroke or continuous sculpt intensity. Starts at 0.3. Zero leaves the terrain unchanged. Use Ctrl+wheel to adjust."),
                       {0.0, 1.0, 0.01, 72}, 0.3, 2);
    showRadius_ = new QCheckBox(tr("Show Edit Radius"), height);
    showRadius_->setChecked(true);
    showRadius_->setToolTip(tr("Draw the current brush outline over the terrain. Enabled by default."));
    heightFields->addRow(QString{}, showRadius_);
    connect(showRadius_, &QCheckBox::toggled, this, &RegionDialog::queueBrush);
    fields->addWidget(height);

    landscapeModes_ = new QTabBar(contents);
    landscapeModes_->setObjectName("landscapeModes");
    landscapeModes_->addTab(tr("Sculpt"));
    landscapeModes_->addTab(tr("Paint"));
    landscapeModes_->setToolTip(tr("Choose the left-drag tool. Tap Tab in 3D to switch. Hold Tab while dragging to use the other mode temporarily."));
    fields->addWidget(landscapeModes_);
    fields->addWidget(heightOptions_);
    auto *texture = new QWidget(contents);
    auto *textureLayout = new QVBoxLayout(texture);
    textureLayout->setContentsMargins(0, 0, 0, 0);
    paintOptions_ = new LandscapeToolOptions(true, texture);
    textureLayout->addWidget(paintOptions_);
    connect(paintOptions_, &LandscapeToolOptions::changed, this, [this] {
        updateTexturePreview();
        queueBrush();
    });
    texture->hide();
    connect(landscapeModes_, &QTabBar::currentChanged, this, [this, texture](int index) {
        heightOptions_->setVisible(index == 0);
        texture->setVisible(index == 1);
        queueBrush();
    });
    auto *choice = new QHBoxLayout;
    textureLayout->addLayout(choice, 1);
    targets_ = new QListWidget(texture);
    targets_->setObjectName(QStringLiteral("landscapeTargets"));
    targets_->setAccessibleName(tr("Terrain textures"));
    targets_->setToolTip(tr("Select a material for Paint. Tap Tab to switch modes or hold Tab during a left drag. Base restores the underlying ground. None disables painting."));
    targets_->setMinimumHeight(124);
    targets_->setAlternatingRowColors(true);
    targets_->setSpacing(2);
    choice->addWidget(targets_, 1);
    auto *preview = new QVBoxLayout;
    preview->addWidget(new QLabel(tr("Selected Texture"), texture));
    texturePreview_ = new TerrainTextureThumbnail(texture);
    texturePreview_->setProjectPath(paths_.project);
    texturePreview_->setObjectName(QStringLiteral("landscapeThumbnail"));
    preview->addWidget(texturePreview_);
    preview->addStretch();
    choice->addLayout(preview);
    auto *textureFields = new QFormLayout;
    textureFields->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    textureLayout->addLayout(textureFields);
    opacity_ = number(textureFields, QStringLiteral("landscapeOpacity"), tr("Max Opacity (%)"),
                      tr("Limit the weight added by painting. Stronger existing coverage is preserved. Erasing and restoring base ignore this limit."),
                      {0, 100, 1, 72}, 100, 0);
    connect(targets_, &QListWidget::currentRowChanged, this, [this] {
        updateTexturePreview();
        queueBrush();
    });
    fields->addWidget(texture, 1);
    fields->setAlignment(Qt::AlignTop);
    auto *manage = new QPushButton(tr("Materials and Edit Layers…"), parent);
    manage->setToolTip(tr("Manage this partition’s material palette and edit layers, or open regional texture rules."));
    connect(manage, &QPushButton::clicked, this, [this] {
        layerWindow_->showNormal();
        Appearance::applyTitleBarTheme(*layerWindow_);
        layerWindow_->raise();
        layerWindow_->activateWindow();
    });
    layout->addWidget(manage);
    auto *help = new QLabel(tr("Tab switches modes. Hold V for tools and materials. Right-drag navigates."), parent);
    help->setToolTip(tr("Hold Tab while dragging for the other mode. Ctrl+right-click samples a texture. Shift+wheel changes radius, Ctrl+wheel changes strength. Esc cancels."));
    help->setWordWrap(true);
    layout->addWidget(help);
    auto *row = new QHBoxLayout;
    layout->addLayout(row);
    const auto button = [this, parent, row](const QString &text, const QString &tip, const QString &command) {
        auto *control = new QPushButton(text, parent);
        control->setAutoDefault(false);
        control->setToolTip(tip);
        connect(control, &QPushButton::clicked, this, [this, command] { sendSculptCommand(command); });
        row->addWidget(control);
        return control;
    };
    terrainUndo_ = button(tr("Undo"), tr("Undo the latest terrain or prop edit (Ctrl+Z)."), QStringLiteral("undo"));
    terrainRedo_ = button(tr("Redo"), tr("Reapply the last undone edit (Ctrl+Y)."), QStringLiteral("redo"));
    clearSelection_ = button(tr("Clear Selection"), tr("Remove the active edit mask. Undo restores it."), QStringLiteral("clear_selection"));
    row->addStretch();
    terrainDiscard_ = button(tr("Discard"), tr("Restore the last published terrain and clear terrain stroke history."), QStringLiteral("discard"));
    terrainSave_ = button(tr("Save Terrain"), tr("Bake changed terrain cells, collision and distant terrain (Ctrl+S). Keep the view and undo history open."), QStringLiteral("save"));
    auto *off = new QPushButton(tr("Close Landscape Editing (H)"), parent);
    off->setToolTip(tr("Return to navigation and prop selection. Keep the terrain draft and history in this session (H)."));
    connect(off, &QPushButton::clicked, parent, &QWidget::close);
    layout->addWidget(off, 0, Qt::AlignHCenter);
    parent->setMinimumSize(456, 365);
    parent->resize(480, 665);
}

void RegionDialog::setLandscapeActive(bool enabled) {
    landscapeAction_->setChecked(enabled);
    landscapeWindow_->setVisible(enabled);
    if (enabled) {
        Appearance::applyTitleBarTheme(*landscapeWindow_);
        landscapeWindow_->raise();
        landscapeWindow_->activateWindow();
        landscapeModes_->setFocus(Qt::ShortcutFocusReason);
    }
    queueBrush();
}

void RegionDialog::queueBrush() {
    if (!landscapeAction_ || !previewReady_ || populating_) {
        return;
    }
    const auto *selected = targets_->currentItem();
    pendingBrush_ = {{QStringLiteral("command"), QStringLiteral("brush")},
                     {QStringLiteral("enabled"), landscapeAction_->isChecked()},
                     {QStringLiteral("radius"), radius_->value()},
                     {QStringLiteral("strength"), strength_->value()},
                     {QStringLiteral("falloff"), brushFalloff_->value() / 100.0},
                     {QStringLiteral("show_radius"), showRadius_->isChecked()},
                     {QStringLiteral("height_tool"), heightOptions_->tool()},
                     {QStringLiteral("height_settings"), heightOptions_->settings()},
                     {QStringLiteral("paint_tool"), paintOptions_->tool()},
                     {QStringLiteral("paint_settings"), paintOptions_->settings()},
                     {QStringLiteral("paint_latched"), (landscapeModes_->currentIndex() == 1)},
                     {QStringLiteral("target"), selected ? selected->data(Qt::UserRole).toString() : QString{}},
                     {QStringLiteral("opacity"), opacity_->value() / 100.0}};
    refreshActions();
    dispatchOverlay();
}

void RegionDialog::readLandscapeState() {
    const auto update = readJson(previewSession_->filePath(QStringLiteral("landscape.json")));
    const auto sequence = update.value(QStringLiteral("sequence")).toInteger(-1);
    if (sequence > landscapeSequence_) {
        const auto state = update.value(QStringLiteral("state")).toObject();
        const auto targets = state.value(QStringLiteral("targets")).toArray();
        const auto key = state.value(QStringLiteral("target")).toString();
        const QSignalBlocker block(targets_);
        if (targets != targetsData_ || targets_->count() == 0) {
            targetsData_ = targets;
            targets_->clear();
            targets_->addItem(tr("None (paint disabled)"));
            for (const auto &value : targets) {
                const auto row = value.toObject();
                const auto id = row.value(QStringLiteral("key")).toString();
                const auto texture = row.value(QStringLiteral("texture")).toString();
                auto label = tr("%1  ·  %2").arg(row.value(QStringLiteral("name")).toString(), id);
                if (!texture.isEmpty()) {
                    label += u'\n' + QFileInfo(texture).fileName();
                }
                auto *item = new QListWidgetItem(label, targets_);
                item->setData(Qt::UserRole, id);
                item->setData(Qt::UserRole + 1, texture);
                item->setData(Qt::UserRole + 2, row.value("material").toString());
                item->setData(Qt::UserRole + 3, row.value("name").toString());
                item->setToolTip(item->text());
            }
        }
        // Hotkeys and sampling are native viewport operations. Reflect them
        // without echoing a second brush request back into the worker.
        const QScopedValueRollback<bool> receiving(populating_, true);
        int selected = 0;
        for (int i = 1; i < targets_->count(); ++i) {
            if (targets_->item(i)->data(Qt::UserRole).toString() == key) {
                selected = i;
                break;
            }
        }
        targets_->setCurrentRow(selected);
        const bool changedTool = state.value("height_tool").toString() != heightOptions_->tool() ||
                                 state.value("paint_tool").toString() != paintOptions_->tool();
        heightOptions_->setTool(state.value(QStringLiteral("height_tool")).toString());
        paintOptions_->setTool(state.value(QStringLiteral("paint_tool")).toString());
        temporaryBrush_ = state.value(QStringLiteral("paint_temporary")).toBool();
        auto panelState = state;
        panelState.insert("catalog", materialCatalog_);
        layerPanel_->setState(panelState);
        updateTexturePreview();
        landscapeModes_->setCurrentIndex(state.value(QStringLiteral("paint_latched")).toBool(landscapeModes_->currentIndex() == 1) ? 1 : 0);
        radius_->setValue(state.value(QStringLiteral("radius")).toDouble(radius_->value()));
        strength_->setValue(state.value(QStringLiteral("strength")).toDouble(strength_->value()));
        brushFalloff_->setValue(state.value(QStringLiteral("falloff")).toDouble(brushFalloff_->value() / 100.0) * 100.0);
        landscapeSequence_ = sequence;
        // A radial choice can select a tool the worker has never used.
        // Transfer its Qt defaults once, without echoing Tab or wheel events.
        if (changedTool && landscapeAction_->isChecked() && pendingBrush_.isEmpty() && !saving_) {
            QTimer::singleShot(0, this, &RegionDialog::queueBrush);
        }
        if (!saving_ && sculptState_.value(QStringLiteral("enabled")).toBool()) {
            updateTerrainStatus();
        }
    }
    if (!saving_) {
        const auto toggles = readJson(previewSession_->filePath(QStringLiteral("landscape_toggle.json")));
        const auto applyToggle = [&toggles](const QString &key, qint64 &seen, QAction *action) {
            const auto count = toggles.value(key).toInteger();
            if (count > seen) {
                const bool changed = (count - seen) % 2 != 0;
                seen = count;
                if (changed) {
                    action->trigger();
                }
            }
        };
        applyToggle(QStringLiteral("sequence"), landscapeToggle_, landscapeAction_);
        applyToggle(QStringLiteral("borders"), cellBordersToggle_, cellBordersAction_);
        const auto request = readJson(previewSession_->filePath(QStringLiteral("region_open.json")));
        const auto open = request.value("sequence").toInteger();
        if (open > regionOpenSequence_) {
            const bool odd = (open - regionOpenSequence_) % 2;
            regionOpenSequence_ = open;
            if (request.value("command") == "toggle") {
                if (odd) {
                    regionOverlayAction_->trigger();
                }
            } else if (regionsRequested) {
                regionsRequested(loadedLevel_, true);
            }
        }
    }
}

void RegionDialog::updateTexturePreview() {
    auto *item = targets_->currentItem();
    auto path = item ? item->data(Qt::UserRole + 1).toString() : QString{};
    const bool paint = targets_->currentRow() > 0;
    const bool base = paint && item->data(Qt::UserRole).toString() == QStringLiteral("base");
    paintOptions_->setBaseTarget(base);
    opacity_->parentWidget()->setEnabled(paint && !base && paintOptions_->tool() == QStringLiteral("paint"));
    const QString title = paint ? item->data(Qt::UserRole + 3).toString() : QString{};
    const QString material = paint ? item->data(Qt::UserRole + 2).toString() : QString{};
    if (!material.isEmpty() && path.isEmpty()) {
        texturePreview_->setMaterial(title, material);
    } else {
        texturePreview_->setTexture(title, path, {}, paint ? tr("No albedo map") : tr("None"));
    }
}

void RegionDialog::sendSculptCommand(const QString &command) {
    if (!previewReady_ || saving_) {
        return;
    }
    if (command != QStringLiteral("save")) {
        pendingCommands_.enqueue({{QStringLiteral("action"), QStringLiteral("sculpt")}, {QStringLiteral("command"), command}});
        dispatchOverlay();
        refreshActions();
        return;
    }
    // Focus-out can submit a brush setting during the mouse press on Save.
    // Latch the user's intent until the worker has answered that request.
    saving_ = true;
    mapStatus_->setText(tr("Preparing terrain bake…"));
    refreshActions();
    dispatchOverlay();
}

void RegionDialog::readSculptState() {
    if (!previewSession_ || mode_ != Mode::Scene) {
        return;
    }
    const QJsonObject update = readJson(previewSession_->filePath(QStringLiteral("sculpt.json")));
    applySculptState(update.value(QStringLiteral("sequence")).toInteger(-1), update.value(QStringLiteral("state")).toObject());
    const qint64 shortcut = readJson(previewSession_->filePath(QStringLiteral("save_shortcut.json"))).value(QStringLiteral("sequence")).toInteger();
    if (shortcut > saveShortcut_) {
        saveShortcut_ = shortcut;
        if (terrainSave_->isEnabled()) {
            sendSculptCommand(QStringLiteral("save"));
        }
    }
}

bool RegionDialog::historyChangePending() const {
    return sculptCommand_ == QStringLiteral("layers") || sculptCommand_ == QStringLiteral("palette") ||
           sculptCommand_ == QStringLiteral("undo") || sculptCommand_ == QStringLiteral("redo") ||
           sculptCommand_ == QStringLiteral("discard") || sculptCommand_ == QStringLiteral("clear_selection") ||
           std::any_of(pendingCommands_.cbegin(), pendingCommands_.cend(), [](const QJsonObject &request) {
               return request.value(QStringLiteral("action")) == QStringLiteral("sculpt");
           });
}

void RegionDialog::readHistoryShortcuts() {
    if (saving_) {
        return;
    }
    const auto update = readJson(previewSession_->filePath(QStringLiteral("history_shortcut.json")));
    const qint64 end = update.value(QStringLiteral("sequence")).toInteger();
    if (end <= historyShortcut_) {
        return;
    }
    const auto commands = update.value(QStringLiteral("commands")).toArray();
    const qint64 first = end - commands.size();
    for (qint64 i = qMax(historyShortcut_, first); i < end; ++i) {
        const auto command = commands.at(i - first).toString();
        if (command == QStringLiteral("undo") || command == QStringLiteral("redo")) {
            sendSculptCommand(command);
        }
    }
    historyShortcut_ = end;
}

void RegionDialog::applySculptState(qint64 sequence, const QJsonObject &state) {
    if (sequence <= sculptSequence_) {
        return;
    }
    if (state.value(QStringLiteral("baking")).toBool()) {
        sculptSequence_ = sequence;
        mapStatus_->setText(tr("Baking terrain — %1 of %2 cells").arg(state.value(QStringLiteral("completed")).toInt())
                                                                  .arg(state.value(QStringLiteral("total")).toInt()));
        return;
    }
    if (!state.value(QStringLiteral("dirty")).isBool()) {
        return;
    }
    sculptSequence_ = sequence;
    sculptState_ = state;
    updateTerrainStatus();
    refreshActions();
}

void RegionDialog::updateTerrainStatus() {
    const auto &state = sculptState_;
    const bool dirty = state.value(QStringLiteral("dirty")).toBool();
    QString summary = dirty ? tr("Unsaved terrain changes · %1 cell(s)").arg(state.value(QStringLiteral("dirty_cells")).toInt()) :
                              tr("Terrain up to date");
    if (state.value(QStringLiteral("enabled")).toBool()) {
        const bool painting = (landscapeModes_->currentIndex() == 1) != temporaryBrush_;
        const QString tool = painting ? (targets_->currentRow() > 0 ? paintOptions_->toolLabel() : tr("No material")) : heightOptions_->toolLabel();
        summary += tr(" · Left %1 / Right Navigate").arg(tool);
        summary += tr(" | Radius %1 m | Strength %2").arg(radius_->cleanText(), strength_->cleanText());
        summary += tr(" · Landscape editing · Esc to cancel · %1 ms/sample")
                .arg(state.value(QStringLiteral("sample_ms")).toDouble(), 0, 'f', 2);
    }
    if (state.value(QStringLiteral("baked_cells")).toInt() > 0) {
        summary += tr(" · Last bake %1 cell(s) in %2 ms").arg(state.value(QStringLiteral("baked_cells")).toInt())
                                                      .arg(state.value(QStringLiteral("bake_ms")).toDouble(), 0, 'f', 1);
    }
    mapStatus_->setText(state.value(QStringLiteral("error")).toString().isEmpty() ? summary :
                         state.value(QStringLiteral("error")).toString());
}

void RegionDialog::finishTerrainSave(const QJsonObject &response) {
    saving_ = false;
    if (regionPeer_) {
        regionPeer_->refreshActions();
    }
    const auto closing = closeAfterSave_;
    closeAfterSave_.clear();
    if (!response.value(QStringLiteral("ok")).toBool() || response.value(QStringLiteral("dirty")).toBool(true)) {
        QString reason = response.value(QStringLiteral("error")).toString();
        if (reason.isEmpty()) {
            reason = tr("The renderer did not confirm the terrain save. Check the terrain and try again.");
        }
        mapStatus_->setText(reason);
        QMessageBox::warning(RenderWindow::instance(), tr("Terrain not saved"), reason);
        return;
    }
    if (terrainSaved) {
        terrainSaved();
    }
    // A stroke after the bake can already have a higher sequence than the reply.
    if (closing && !sculptState_.value(QStringLiteral("dirty")).toBool(true)) {
        QTimer::singleShot(0, this, [closing] {
            if (closing) {
                closing->close();
            }
        });
    }
}

bool RegionDialog::suspendForAssignment(const QString &level) {
    if (mode_ != Mode::Scene || level != loadedLevel_ || !previewSession_) {
        return true;
    }
    if (!allowClose()) {
        return false;
    }
    stopPreview();
    suspendedForAssignment_ = level;
    return true;
}

void RegionDialog::resumeAfterAssignment(const QString &level) {
    if (level.isEmpty() || level != suspendedForAssignment_) {
        return;
    }
    suspendedForAssignment_.clear();
    if (level == requestedLevel_ && level == loadedLevel_ && !previewSession_ && !openedCell_.isEmpty()) {
        openLevel();
    }
}

bool RegionDialog::allowClose(QWidget *closingWindow) {
    readSculptState();
    if (saving_) {
        if (closingWindow) {
            closeAfterSave_ = closingWindow;
        }
        mapStatus_->setText(tr("Waiting for the terrain bake to finish…"));
        return false;
    }
    if (historyChangePending()) {
        mapStatus_->setText(tr("Wait for the terrain command to finish before closing."));
        return false;
    }
    if (previewAction_ == QStringLiteral("props") || !pendingCommands_.isEmpty()) {
        mapStatus_->setText(tr("Wait for the pending edit to finish before closing."));
        return false;
    }
    if (previewReady_ && previewSession_ && worldObjects_) {
        const auto props = readJson(previewSession_->filePath(QStringLiteral("props.json")));
        applyPropState(props.value(QStringLiteral("sequence")).toInteger(-1), props.value(QStringLiteral("state")).toObject());
    }
    if (propDragging_) {
        releasePreviewInput();
        mapStatus_->setText(tr("Finish the object transform or press Esc before closing."));
        return false;
    }
    if (worldObjects_ && worldObjects_->dirty() &&
            QMessageBox::question(RenderWindow::instance(), tr("Unsaved World Objects"),
                    tr("Discard unsaved object placements and transforms? Choose Cancel to return to the Props window and save them."),
                    QMessageBox::Discard | QMessageBox::Cancel, QMessageBox::Cancel) != QMessageBox::Discard) {
        return false;
    }
    if (!sculptState_.value(QStringLiteral("dirty")).toBool()) {
        return true;
    }
    const auto answer = QMessageBox::question(RenderWindow::instance(), tr("Unsaved Terrain"),
            tr("Save the terrain changes before leaving this session?"),
            QMessageBox::Save | QMessageBox::Discard | QMessageBox::Cancel, QMessageBox::Save);
    if (answer == QMessageBox::Save) {
        closeAfterSave_ = closingWindow;
        sendSculptCommand(QStringLiteral("save"));
    }
    return answer == QMessageBox::Discard;
}

void RegionDialog::previewTerrainMaterial(const QJsonObject &context, const QString &path, const QString &revision,
                                          const QJsonArray &fields, bool saved) {
    if (mode_ != Mode::Scene || requestedLevel_ != context.value(QStringLiteral("level")).toString()) {
        return;
    }
    pendingMaterial_ = {{QStringLiteral("action"), QStringLiteral("terrain_material")},
                        {QStringLiteral("context"), context}, {QStringLiteral("path"), path},
                        {QStringLiteral("revision"), revision}, {QStringLiteral("fields"), fields},
                        {QStringLiteral("saved"), saved}};
    if (saved) {
        savedMaterial_ = std::exchange(pendingMaterial_, {});
    }
    dispatchOverlay();
}

void RegionDialog::clearTerrainMaterial() {
    pendingMaterial_ = {{QStringLiteral("action"), QStringLiteral("terrain_restore")}};
    dispatchOverlay();
}

void RegionDialog::loadCatalogues() {
    catalogBridge_.submit(paths_, {{QStringLiteral("action"), QStringLiteral("catalog")}}, [this](const QJsonObject &response) {
        if (!response.value(QStringLiteral("ok")).toBool()) {
            status_->setText(response.value(QStringLiteral("error")).toString());
            return;
        }
        for (const QJsonValue &value : response.value(QStringLiteral("records")).toArray()) {
            const QJsonObject record = value.toObject();
            const QString type = record.value(QStringLiteral("type")).toString();
            if (layerPanel_ && type == QStringLiteral("Texture Set")) {
                materialCatalog_.append(QJsonObject{{"path", record.value("path")}, {"name", record.value("name")}});
            }
            const auto addRecord = [&record](QComboBox *picker) {
                if (picker) {
                    picker->addItem(record.value("name").toString(), record.value("path").toString());
                    picker->setItemData(picker->count() - 1, true, catalogueReferenceRole);
                }
            };
            if (type == QStringLiteral("Climate")) {
                addRecord(climate_);
            } else if (type == QStringLiteral("Weather")) {
                addRecord(weather_);
                addRecord(previewWeather_);
            }
        }
        contentReady_ = true;
        if (storeReady_) {
            openLevel();
        }
    });
    loadLevels();
}

void RegionDialog::loadLevels() {
    storeReady_ = false;
    loading_ = true;
    const auto catalog = mode_ == Mode::Scene ? QStringLiteral("cell_catalog") : QStringLiteral("catalog");
    storeBridge_.submit(storePaths_, {{QStringLiteral("action"), catalog}}, [this](const QJsonObject &response) {
        if (!response.value(QStringLiteral("ok")).toBool()) {
            loading_ = false;
            status_->setText(response.value(QStringLiteral("error")).toString());
            refreshActions();
            return;
        }
        const QSignalBlocker block(level_);
        level_->clear();
        for (const QJsonValue &value : response.value(QStringLiteral("levels")).toArray()) {
            const QJsonObject level = value.toObject();
            level_->addItem(level.value(QStringLiteral("name")).toString(), level.value(QStringLiteral("path")).toString());
            level_->setItemData(level_->count() - 1, level.value(QStringLiteral("path")).toString(), Qt::ToolTipRole);
        }
        storeReady_ = true;
        if (level_->count() == 0) {
            loading_ = false;
            refreshActions();
            status_->setText(tr("Create a worldspace before opening a level."));
            if (mapStatus_ != status_) {
                mapStatus_->clear();
            }
            return;
        }
        const int requested = level_->findData(requestedLevel_);
        if (requested >= 0) {
            level_->setCurrentIndex(requested);
        }
        if (contentReady_) {
            openLevel();
        }
    });
}

void RegionDialog::openLevel() {
    const QString level = level_->currentData().toString();
    if (!contentReady_ || !storeReady_ || level.isEmpty()) {
        return;
    }
    if (mode_ == Mode::Scene) {
        if (openedCell_.isEmpty() || level != requestedLevel_) {
            loading_ = false;
            status_->setText(tr("The requested level is unavailable in Cell View."));
            refreshActions();
            return;
        }
        if (previewSession_ && !allowClose()) {
            return;
        }
        loadedLevel_ = level;
        loading_ = false;
        startPreview();
        return;
    }
    if (matchingScene()) {
        regionPeer_->readRegionStrokes();
    }
    if (!confirmDiscard()) {
        loading_ = false;
        requestedLevel_ = loadedLevel_;
        pendingFocus_ = {};
        pendingRegionToggle_ = false;
        refreshActions();
        const QSignalBlocker block(level_);
        selectPath(level_, loadedLevel_);
        return;
    }
    disableRegionOverlay();
    syncRegionDraft(true);
    loading_ = true;
    refreshActions();
    status_->setText(tr("Reading regions…"));
    storeBridge_.submit(storePaths_, {
        {QStringLiteral("action"), QStringLiteral("read")},
        {QStringLiteral("object_catalogue"), !objectCatalogueProvided_},
        {QStringLiteral("level"), level}
    }, [this](const QJsonObject &response) { receiveLevel(response, false); });
}

void RegionDialog::setRegionStatus(const QString &message) {
    status_->setText(message);
    if (!isVisible() && matchingScene()) {
        regionPeer_->mapStatus_->setText(message);
    }
}

void RegionDialog::receiveLevel(const QJsonObject &response, bool saveOperation) {
    loading_ = false;
    saving_ = false;
    if (!response.value("ok").toBool() || !response.value("unified_regions").isArray()) {
        pendingRegionToggle_ = false;
        if (!saveOperation) {
            syncRegionDraft();
        }
        setRegionStatus(response.value("error").toString(tr("No editable regions were returned. Reload this worldspace.")));
        if (!loadedLevel_.isEmpty()) {
            const QSignalBlocker block(level_);
            selectPath(level_, loadedLevel_);
        }
        refreshActions();
        return;
    }
    const QString level = response.value("level").toString();
    const bool sameLevel = level == loadedLevel_;
    if (matchingScene()) {
        if (saveOperation && response.value("generated").toBool()) {
            regionPeer_->resetRegionDraftQueue();
        } else {
            syncRegionDraft(true);
        }
    }
    QString previous = sameLevel ? boundaryKey() : QString{};
    const int previousArea = sameLevel ? area_->currentIndex() : 0;
    const int previousPart = sameLevel ? selectedPart_ : 0;
    const bool focus = pendingFocus_.value("level").toString() == level;
    if (focus) {
        previous = pendingFocus_.value("region").toString();
    }
    pendingFocus_ = {};
    regionMap_->cancelDraft();
    mapReady_ = regionMap_->setGrid(response.value("grid").toObject(), !sameLevel || !mapReady_);
    updateMapHint();
    setTextureSets(response.value("texture_sets").toArray());
    if (!objectCatalogueProvided_ && response.contains("object_assets")) {
        objectEditor_->setAssets(response.value("object_assets").toArray());
    }
    maxRegions_ = response.value("max_regions").toInt(128);
    maxAreas_ = response.value("max_areas").toInt(128);
    regions_ = response.value("unified_regions").toArray();
    savedRegions_ = regions_;
    const auto paths = response.value("generated_paths").toObject();
    const auto objects = response.value("generated_object_paths").toObject();
    hasGenerated_ = !paths.isEmpty() || !objects.isEmpty();
    if (!saveOperation) {
        mapPaint_->setChecked(false);
        boundaryHistory_.clear();
    }
    loadedLevel_ = level;
    revision_ = response.value("revision").toString();
    const bool wroteRegions = saveOperation && dirty_;
    dirty_ = false;
    landscapeDirty_ = false;
    rebuildRegionList(previous);
    if (previous == boundaryKey() && previousArea >= 0 && previousArea < area_->count()) {
        const int count = area_->itemData(previousArea, Qt::UserRole + 1).toInt();
        selectContour(area_->itemData(previousArea).toInt() + qMin(previousPart, count - 1));
    }
    if (focus && mapReady_) {
        regionMap_->focusRegion(selectedAreaId());
    }
    if (std::exchange(pendingRegionToggle_, false) && requestedLevel_ == level && matchingScene()) {
        showRegions3D_->setChecked(true);
    }
    if (saveOperation) {
        if (wroteRegions) {
            PreviewWeatherState::instance()->regionsPublished(loadedLevel_);
        }
        if (response.value("generated").toBool()) {
            setRegionStatus(response.value("stats").toString(tr("Landscape textures generated.")));
            if (matchingScene()) {
                regionPeer_->pendingGenerated_ = {{"level", loadedLevel_}, {"generated_paths", paths},
                        {"generated_object_paths", objects}};
                regionPeer_->dispatchOverlay();
            }
        } else {
            setRegionStatus(tr("Regions saved."));
        }
        if (terrainSaved) {
            terrainSaved();
        }
    } else {
        setRegionStatus(regions_.isEmpty() ? tr("Choose New Region to draw your first area.") :
                regions_.size() == 1 ? tr("1 region loaded.") : tr("%1 regions loaded.").arg(regions_.size()));
    }
}

void RegionDialog::setObjectAssets(const QJsonArray &assets) {
    if (objectEditor_) {
        objectCatalogueProvided_ = true;
        objectEditor_->setAssets(assets);
    }
}

void RegionDialog::setTextureSets(const QJsonArray &materials) {
    if (textureEditor_) {
        textureEditor_->setTextureSets(materials);
        objectEditor_->setTextureSets(materials);
    }
}

void RegionDialog::saveRegions() {
    if (matchingScene()) {
        regionPeer_->readRegionStrokes();
    }
    if (hasPendingStroke()) {
        saveAfterStroke_ = true;
        setRegionStatus(tr("Waiting for the map brush before saving…"));
        return;
    }
    if (regionMap_->isDrawing()) {
        regionMap_->finishDraft();
    }
    if (!save_->isEnabled() || regionMap_->isDrawing()) {
        return;
    }
    if (matchingScene() && regionPeer_->saving_) {
        setRegionStatus(tr("Wait for Save Terrain to finish before generating regions."));
        return;
    }
    for (int i = 0; i < regions_.size(); ++i) {
        const auto region = regions_.at(i).toObject();
        const auto name = region.value("name").toString().trimmed();
        const auto report = [this, i, name](int tab, const QString &message) {
            revealRegion(i);
            regionTabs_->setCurrentIndex(tab);
            setRegionStatus(tr("%1 · %2").arg(name.isEmpty() ? tr("Unnamed Region") : name, message));
        };
        if (name.isEmpty()) {
            report(0, tr("Enter a name before saving."));
            return;
        }
        const auto groups = areaGroups(region);
        for (int j = 0; j < groups.size(); ++j) {
            const auto &group = groups.at(j);
            if (std::any_of(group.begin(), group.end(), [](const QJsonValue &part) { return part.toArray().size() < 3; })) {
                report(0, tr("Draw, paint or remove area %1. Each region needs at least one area.").arg(j + 1));
                area_->setCurrentIndex(j);
                return;
            }
        }
        const auto textures = region.value("textures").toArray();
        if (region.value("terrain_enabled").toBool() && textures.isEmpty()) {
            report(1, tr("Add a parent texture or disable Landscape Textures."));
            return;
        }
        for (int j = 0; j < textures.size(); ++j) {
            const auto row = textures.at(j).toObject();
            if (row.value("material").toString().isEmpty() ||
                    row.value("slope_min").toDouble() > row.value("slope_max").toDouble() ||
                    row.value("height_min").toDouble() > row.value("height_max").toDouble()) {
                report(1, tr("Choose a Texture Set and check the slope and height ranges of rule %1.").arg(j + 1));
                textureEditor_->selectRule(j);
                return;
            }
        }
        const auto objects = region.value("objects").toArray();
        if (region.value("objects_enabled").toBool() && objects.isEmpty()) {
            report(2, tr("Add an object or turn off object generation."));
            return;
        }
        for (int j = 0; j < objects.size(); ++j) {
            const auto rule = objects.at(j).toObject();
            if (rule.value("asset").toString().isEmpty() ||
                    rule.value("slope_min").toDouble() > rule.value("slope_max").toDouble(90) ||
                    rule.value("height_min").toDouble(-1000000) > rule.value("height_max").toDouble(1000000)) {
                report(2, tr("Choose a model and check the slope and height ranges of object %1.").arg(j + 1));
                objectEditor_->selectRule(j);
                return;
            }
        }
        if (region.value("climate_enabled").toBool() &&
                ((region.value("climate").toString().isEmpty() && region.value("weather").toString().isEmpty()) ||
                 region.value("min_height").toDouble() >= region.value("max_height").toDouble())) {
            report(3, tr("Choose a climate or weather and check its height range."));
            return;
        }
    }
    paintRegions3D_->setChecked(false);
    loading_ = true;
    saving_ = true;
    refreshActions();
    setRegionStatus(tr("Saving regions and generating textures and objects…"));
    storeBridge_.submit(storePaths_, {
        {"action", "region_publish"}, {"level", loadedLevel_},
        {"revision", revision_}, {"unified_regions", regions_}
    }, [this](const QJsonObject &response) { receiveLevel(response, true); });
}

bool RegionDialog::confirmDiscard() {
    if (hasPendingStroke()) {
        setRegionStatus(tr("Finishing the brush stroke. Wait before closing or switching worlds."));
        return false;
    }
    if (!dirty_ && (!regionMap_ || !regionMap_->draftModified())) {
        return true;
    }
    const auto answer = QMessageBox::question(isVisible() ? this : static_cast<QWidget *>(RenderWindow::instance()),
            tr("Unsaved Regions"), tr("Discard unsaved region edits in %1? Unsaved boundaries, paint, rules and climate changes will be lost.").arg(loadedLevel_.section('/', -1)),
            QMessageBox::Discard | QMessageBox::Cancel, QMessageBox::Cancel);
    return answer == QMessageBox::Discard;
}

void RegionDialog::closeEvent(QCloseEvent *event) {
    // QDialog only routes a visible window through reject(). An editor opened by
    // the R shortcut can own an unsaved draft without ever having been shown.
    if (!regionMap_ || isVisible()) {
        QDialog::closeEvent(event);
        return;
    }
    if (matchingScene()) {
        regionPeer_->readRegionStrokes();
    }
    if (saving_ || !confirmDiscard()) {
        event->ignore();
        return;
    }
    disableRegionOverlay();
    syncRegionDraft(true);
    event->accept();
}

void RegionDialog::reject() {
    if (mode_ == Mode::Scene ? !allowClose(this) : saving_) {
        return;
    }
    if (matchingScene()) {
        regionPeer_->readRegionStrokes();
    }
    if (confirmDiscard()) {
        disableRegionOverlay();
        syncRegionDraft(true);
        stopPreview();
        if (mode_ == Mode::Scene) {
            if (auto *render = RenderWindow::instance()) {
                render->release(this);
            }
        }
        QDialog::reject();
    }
}

void RegionDialog::rebuildRegionList(const QString &preferred) {
    int index = -1;
    {
        const QSignalBlocker block(list_);
        list_->clear();
        for (const QJsonValue &value : std::as_const(regions_)) {
            const QJsonObject region = value.toObject();
            const QString name = region.value(QStringLiteral("name")).toString();
            new QListWidgetItem(regionSwatch(region), name.isEmpty() ? tr("(Unnamed Region)") : name, list_);
            if (region.value(QStringLiteral("id")).toString() == preferred) {
                index = list_->count() - 1;
            }
        }
        list_->setCurrentRow(index >= 0 ? index : (list_->count() ? 0 : -1));
        const QSignalBlocker search(regionFilter_);
        if (index < 0 || !list_->currentItem()->text().contains(regionFilter_->text().trimmed(), Qt::CaseInsensitive)) {
            regionFilter_->clear();
        }
        filterRegions();
    }
    selectRegion(list_->currentRow());
}

void RegionDialog::filterRegions() {
    // Keep source rows stable. The map, brush and history address the original records.
    const QString text = regionFilter_->text().trimmed();
    int first = -1;
    int visible = 0;
    for (int i = 0; i < list_->count(); ++i) {
        const bool match = list_->item(i)->text().contains(text, Qt::CaseInsensitive);
        list_->setRowHidden(i, !match);
        if (match) {
            if (first < 0) {
                first = i;
            }
            ++visible;
        }
    }
    regionCount_->setVisible(!text.isEmpty());
    regionCount_->setText(tr("%1 / %2").arg(visible).arg(list_->count()));
    if (list_->currentRow() < 0 || list_->isRowHidden(list_->currentRow())) {
        list_->setCurrentRow(first);
    }
}

void RegionDialog::revealRegion(int row) {
    if (list_->isRowHidden(row)) {
        const QSignalBlocker block(list_);
        regionFilter_->clear();
    }
    list_->setCurrentRow(row);
    list_->scrollToItem(list_->currentItem());
}

void RegionDialog::selectRegion(int index) {
    const QScopedValueRollback update(populating_, true);
    const QJsonObject region = index < 0 ? QJsonObject{} : regions_.at(index).toObject();
    name_->setText(region.value(QStringLiteral("name")).toString());
    textureEditor_->setRegion(region);
    objectEditor_->setRegion(region);
    climateEnabled_->setChecked(region.value("climate_enabled").toBool());
    selectPath(climate_, region.value(QStringLiteral("climate")).toString());
    selectPath(weather_, region.value(QStringLiteral("weather")).toString());
    priority_->setValue(region.value(QStringLiteral("priority")).toInt());
    falloff_->setValue(region.value(QStringLiteral("falloff")).toDouble());
    minHeight_->setValue(region.value(QStringLiteral("min_height")).toDouble());
    maxHeight_->setValue(region.value(QStringLiteral("max_height")).toDouble());
    enabled_->setChecked(index >= 0 && region.value("enabled").toBool(true));
    rebuildAreas(0);
    updateRegionColor();
    if (paintRegions3D_ && (index < 0 || !region.value("enabled").toBool(true))) {
        mapPaint_->setChecked(false);
        const QSignalBlocker block(paintRegions3D_);
        paintRegions3D_->setChecked(false);
    }
    updateRegionMap();
    refreshActions();
}

void RegionDialog::addRegion() {
    const QString id = QUuid::createUuid().toString(QUuid::WithoutBraces);
    QJsonObject record{
        {QStringLiteral("id"), id},
        {QStringLiteral("color"), RegionMap::defaultColor(id).name()},
        {QStringLiteral("name"), tr("Region %1").arg(regions_.size() + 1)},
        {QStringLiteral("priority"), 0},
        {QStringLiteral("falloff"), 30.0},
        {QStringLiteral("points"), QJsonArray()}
    };
    record.insert("areas", QJsonArray{});
    record.insert("textures", QJsonArray{});
    record.insert("objects", QJsonArray{});
    record.insert("objects_enabled", false);
    record.insert("seed", 0);
    record.insert("terrain_enabled", false);
    record.insert("climate_enabled", false);
    record.insert("climate", QString());
    record.insert("weather", QString());
    record.insert("min_height", -1000.0);
    record.insert("max_height", 1000.0);
    record.insert("enabled", true);
    regions_.append(record);
    updateRegionDirty();
    rebuildRegionList(id);
    regionTabs_->setCurrentIndex(0);
    setRegionStatus(tr("Draw or paint the first area. Textures, objects and weather are optional."));
    name_->setFocus(Qt::OtherFocusReason);
    name_->selectAll();
}

void RegionDialog::removeRegion() {
    const int index = list_->currentRow();
    if (index < 0) {
        return;
    }
    boundaryHistory_.remove(boundaryKey());
    regions_.removeAt(index);
    updateRegionDirty();
    const int next = qMin(index, static_cast<int>(regions_.size()) - 1);
    rebuildRegionList(next < 0 ? QString{} : regions_.at(next).toObject().value(QStringLiteral("id")).toString());
}

// Exchange just the fields owned by this change. Boundary and object edits
// share a history without rolling back unrelated climate or texture edits.
static QJsonObject exchangeFields(QJsonObject &region, const QJsonObject &fields) {
    QJsonObject before;
    for (auto it = fields.begin(); it != fields.end(); ++it) {
        before.insert(it.key(), region.contains(it.key()) ? region.value(it.key()) : QJsonValue::Null);
        region.insert(it.key(), it.value().isNull() ? QJsonValue(QJsonValue::Undefined) : QJsonValue(it.value()));
    }
    return before;
}

void RegionDialog::editObjectRules(const QString &key, const QJsonValue &value) {
    const int row = list_->currentRow();
    if (loading_ || populating_ || row < 0 || row >= regions_.size()) {
        return;
    }
    auto region = regions_.at(row).toObject();
    const auto fields = key == "object_rules" ? value.toObject() : QJsonObject{{key, value}};
    const auto before = exchangeFields(region, fields);
    if (before == fields) {
        return;
    }
    auto &history = boundaryHistory_[boundaryKey()];
    if (!ruleSliderActive_ || !ruleSliderRecorded_) {
        history.undo.append(AreaState{{}, 0, 0, before});
        ruleSliderRecorded_ = ruleSliderActive_;
    }
    history.redo.clear();
    regions_.replace(row, region);
    if (key == "seed") {
        textureEditor_->setRegion(region);
        objectEditor_->setRegion(region);
    }
    updateRegionDirty();
    refreshActions();
}

void RegionDialog::editField(const QString &key, const QJsonValue &value) {
    const int index = list_->currentRow();
    if (populating_ || index < 0) {
        return;
    }
    QJsonObject region = regions_.at(index).toObject();
    if (region.value(key) == value) {
        return;
    }
    region.insert(key, value);
    regions_.replace(index, region);
    if (key == "textures") {
        objectEditor_->setRegion(region);
    }
    if (key == QStringLiteral("name")) {
        list_->item(index)->setText(value.toString().isEmpty() ? tr("(Unnamed Region)") : value.toString());
        if (!value.toString().contains(regionFilter_->text().trimmed(), Qt::CaseInsensitive)) {
            regionFilter_->clear();
        }
    } else if (key == QStringLiteral("enabled") && !value.toBool() && paintRegions3D_) {
        mapPaint_->setChecked(false);
        const QSignalBlocker block(paintRegions3D_);
        paintRegions3D_->setChecked(false);
    }
    updateRegionDirty();
    if (key == "name" || key == "color" || key == "priority" || key == "falloff" || key == "enabled") {
        updateRegionMap();
    }
    refreshActions();
}

void RegionDialog::refreshActions() {
    const bool drawing = regionMap_ && regionMap_->isDrawing();
    const bool open = !loading_ && !loadedLevel_.isEmpty();
    const bool selected = regionMap_ && open && list_->currentRow() >= 0;
    const bool map = regionMap_ ? mapReady_ && open : previewReady_ && previewAction_.isEmpty();
    if (regionMap_) {
        const bool applying = hasPendingStroke();
        const bool unlocked = !applying && !drawing;
        regionMap_->setEnabled(map);
        const bool linked = map && matchingScene();
        showRegions3D_->setEnabled(linked && !drawing);
        regionColors_->setEnabled(linked && showRegions3D_->isChecked());
        paintRegions3D_->setEnabled(linked && selected && unlocked && !regionPeer_->saving_ && enabled_->isChecked());
        mapPaint_->setEnabled(map && selected && unlocked && enabled_->isChecked());
        const bool usingBrush = paintRegions3D_->isChecked() || mapPaint_->isChecked();
        radiusControls_->setVisible(usingBrush);
        radiusControls_->setEnabled(selected && !drawing);
        const auto history = boundaryHistory_.constFind(boundaryKey());
        undoBoundary_->setEnabled(selected && unlocked && history != boundaryHistory_.cend() && !history->undo.isEmpty());
        redoBoundary_->setEnabled(selected && unlocked && history != boundaryHistory_.cend() && !history->redo.isEmpty());
        if (linked && regionPeer_->regionPainting()) {
            regionPeer_->undoAction_->setEnabled(undoBoundary_->isEnabled());
            regionPeer_->redoAction_->setEnabled(redoBoundary_->isEnabled());
        }
        const bool editable = selected && unlocked;
        regionTabs_->setEnabled(open && !drawing);
        regionPages_->setEnabled(selected && !drawing);
        enabled_->setEnabled(!applying);
        list_->setEnabled(open && unlocked);
        regionFilter_->setEnabled(open && unlocked);
        add_->setEnabled(open && unlocked && regions_.size() < maxRegions_);
        remove_->setEnabled(editable);
        area_->setEnabled(editable);
        const auto region = selected ? regions_.at(list_->currentRow()).toObject() : QJsonObject{};
        addArea_->setEnabled(editable && 1 + region.value("areas").toArray().size() < maxAreas_);
        const bool outline = selected && area_->currentData(Qt::UserRole + 2).toInt() >= 3;
        auto *menu = outline && area_->currentData(Qt::UserRole + 1).toInt() > 1 ? contours_ : nullptr;
        if (draw_->menu() != menu) {
            draw_->setMenu(menu);
        }
        mergeAreas_->setVisible(!drawing);
        mergeAreas_->setEnabled(editable && !saving_ && outline && populatedAreas_ > 1);
        removeArea_->setEnabled(editable && (area_->count() > 1 || outline));
        draw_->setEnabled(editable && map);
        const QString label = outline ? tr("Edit Boundary") : tr("Draw Boundary");
        if (draw_->text() != label || draw_->property("outline").isNull()) {
            draw_->setProperty("outline", outline);
            draw_->setText(label);
            draw_->setAccessibleName(label);
            draw_->setIcon(Appearance::recordIcon(outline ? "BoundaryEdit" : "BoundaryDraw"));
            draw_->setToolTip(label + (outline ?
                    tr("\nDrag individual vertices. Hold Alt to bypass snapping at the world edge. Finish applies the edit.") :
                    tr("\nClick to place vertices. Press Enter or Finish to close the polygon.")));
        }
        for (auto *field : {draw_, mapPaint_, undoBoundary_, redoBoundary_}) {
            field->setVisible(!drawing);
        }
        for (auto *field : {undo_, redoPoint_, clear_, finish_, cancel_}) {
            field->setVisible(drawing);
            field->setEnabled(map && drawing);
        }
        undo_->setEnabled(drawing && regionMap_->canUndoPoint());
        redoPoint_->setEnabled(drawing && regionMap_->canRedoPoint());
        updateRegionIndicator();
        save_->setEnabled(open && !drawing && (dirty_ || applying || hasGenerated_ || !regions_.isEmpty()));
        undoShortcut_->setEnabled(map && drawing);
        finishShortcut_->setEnabled(map && drawing);
        if (matchingScene()) {
            regionPeer_->saveRegionsAction_->setEnabled(save_->isEnabled());
            regionPeer_->regionOverlayAction_->setEnabled(!saving_ && !drawing);
            regionPeer_->regionOverlayAction_->setChecked(showRegions3D_->isChecked());
        }
    }
    const bool switchable = !loading_ && !drawing && !hasPendingStroke() && level_->count() > 0;
    level_->setEnabled(switchable);
    reload_->setEnabled(!saving_ && switchable);
    if (landscapeAction_) {
        const bool painting = regionPainting();
        const bool available = previewReady_ && !saving_ && !painting;
        regionsAction_->setEnabled(previewReady_);
        const bool sameLevel = regionPeer_ && regionPeer_->loadedLevel_ == loadedLevel_;
        saveRegionsAction_->setEnabled(previewReady_ && sameLevel && regionPeer_->save_->isEnabled());
        regionOverlayAction_->setEnabled(previewReady_ && (!regionPeer_ || (!regionPeer_->saving_ && !regionPeer_->regionMap_->isDrawing())));
        regionOverlayAction_->setChecked(previewReady_ && regionOverlay_.value("visible").toBool());
        landscapeAction_->setEnabled(available);
        landscapeWindow_->setEnabled(available);
        layerWindow_->setEnabled(available && !sculptState_.value("active").toBool());
        clearSelection_->setEnabled(available && sculptState_.value(QStringLiteral("has_selection")).toBool());
        terrainUndo_->setEnabled(available && sculptState_.value(QStringLiteral("can_undo")).toBool());
        terrainRedo_->setEnabled(available && sculptState_.value(QStringLiteral("can_redo")).toBool());
        const bool dirty = sculptState_.value(QStringLiteral("dirty")).toBool();
        terrainSave_->setEnabled(previewReady_ && !saving_ && !historyChangePending() && dirty);
        terrainDiscard_->setEnabled(terrainSave_->isEnabled());
        if (painting != saveAction_->shortcut().isEmpty()) {
            saveAction_->setShortcut(painting ? QKeySequence{} : QKeySequence(QKeySequence::Save));
            saveRegionsAction_->setShortcut(painting ? QKeySequence(QKeySequence::Save) : QKeySequence{});
        }
        saveAction_->setEnabled(!painting && terrainSave_->isEnabled());
        undoAction_->setEnabled(painting ? regionPeer_->undoBoundary_->isEnabled() : terrainUndo_->isEnabled());
        redoAction_->setEnabled(painting ? regionPeer_->redoBoundary_->isEnabled() : terrainRedo_->isEnabled());
        undoAction_->setToolTip(painting ? regionPeer_->undoBoundary_->toolTip() : terrainUndo_->toolTip());
        redoAction_->setToolTip(painting ? regionPeer_->redoBoundary_->toolTip() : terrainRedo_->toolTip());
        reloadAction_->setEnabled(reload_->isEnabled());
        resetAction_->setEnabled(map);
        refreshPropActions();
    }
    if (regionMap_) {
        fitMap_->setEnabled(map);
    } else {
        reset_->setEnabled(map);
    }
    environmentSource_->setEnabled(mode_ == Mode::Scene);
    sceneTime_->setEnabled(previewReady_);
    const bool manualTime = previewReady_ && !sceneTime_->isChecked();
    timeOfDay_->setEnabled(manualTime);
    timeValue_->setEnabled(manualTime);
    previewWeather_->setEnabled(previewReady_);
}

bool RegionDialog::eventFilter(QObject *watched, QEvent *event) {
    if (watched == regionMap_ && event->type() == QEvent::Resize) {
        const auto width = regionMap_->width();
        if (mapReady_) {
            updateMapHint();
        }
        showRegions3D_->setToolButtonStyle(width >= 440 ? Qt::ToolButtonTextBesideIcon : Qt::ToolButtonIconOnly);
        draw_->setToolButtonStyle(width >= 530 ? Qt::ToolButtonTextBesideIcon : Qt::ToolButtonIconOnly);
        mapPaint_->setToolButtonStyle(width >= 620 ? Qt::ToolButtonTextBesideIcon : Qt::ToolButtonIconOnly);
        paintRegions3D_->setToolButtonStyle(width >= 720 ? Qt::ToolButtonTextBesideIcon : Qt::ToolButtonIconOnly);
    }
    if (event->type() == QEvent::ShortcutOverride &&
            (qobject_cast<QLineEdit *>(watched) || qobject_cast<QAbstractSpinBox *>(watched))) {
        const auto *key = static_cast<QKeyEvent *>(event);
        if (!key->text().isEmpty() && key->text().front().isPrint() && !(key->modifiers() & (Qt::ControlModifier | Qt::AltModifier))) {
            event->accept();
            return true;
        }
    }
    if (watched == landscapeWindow_ && event->type() == QEvent::Close && landscapeAction_ && landscapeAction_->isChecked()) {
        landscapeAction_->setChecked(false);
        queueBrush();
    }
    if (watched == RenderWindow::instance() && event->type() == QEvent::Close && RenderWindow::instance()->activeFor(this)) {
        if (!allowClose(RenderWindow::instance())) {
            event->ignore();
            return true;
        }
        stopPreview();
        for (auto *tool : previewTools_) {
            tool->hide();
        }
    }
    return QDialog::eventFilter(watched, event);
}

void RegionDialog::keyPressEvent(QKeyEvent *event) {
    if (event->key() == Qt::Key_Escape && previewReady_) {
        releasePreviewInput();
        event->accept();
        return;
    }
    QDialog::keyPressEvent(event);
}

PreviewViewport *RegionDialog::previewViewport() const {
    const auto *render = RenderWindow::instance();
    return render ? render->viewport() : nullptr;
}

bool RegionDialog::previewIsRendering() const {
    const auto *render = RenderWindow::instance();
    return render && render->renderingFor(this);
}

void RegionDialog::showInRenderWindow() {
    auto *render = RenderWindow::instance();
    if (!render || mode_ != Mode::Scene || openedCell_.isEmpty()) {
        return;
    }
    const QString levelName = level_->currentData().toString() == requestedLevel_ ? level_->currentText() : QString{};
    render->presentNative(this, levelName.isEmpty() ? tr("Terrain Cell") : levelName);
    if (!loading_ && !loadedLevel_.isEmpty() && !previewSession_) {
        startPreview();
    } else {
        syncPreviewWindow();
        dispatchOverlay();
    }
}

void RegionDialog::startPreview() {
    if (mode_ != Mode::Scene) {
        return;
    }
    stopPreview();
    if (!previewIsRendering() || openedCell_.isEmpty()) {
        refreshActions();
        return;
    }
#ifndef Q_OS_WIN
    failPreview(tr("The embedded Godot preview requires Windows."));
#else
    const QString script = QFileInfo(paths_.bridge).dir().filePath(QStringLiteral("region_preview.gd"));
    if (!QFileInfo(script).isFile()) {
        failPreview(tr("The Godot preview bridge could not be found."));
        return;
    }
    previewSession_ = std::make_unique<QTemporaryDir>();
    if (!previewSession_->isValid()) {
        failPreview(tr("A temporary preview session could not be created."));
        return;
    }
    if (mode_ == Mode::Scene) {
        QSaveFile settings(previewSession_->filePath(QStringLiteral("preview_environment.json")));
        QJsonObject initial = previewEnvironment();
        initial.insert(QStringLiteral("cell"), openedCell_);
        initial.insert(QStringLiteral("brush_overlay"), brushOverlayMode_);
        previewCellBorders_ = cellBordersAction_->isChecked();
        initial.insert(QStringLiteral("cell_borders"), previewCellBorders_);
        const QByteArray payload = QJsonDocument(initial).toJson(QJsonDocument::Compact);
        if (!settings.open(QIODevice::WriteOnly) || settings.write(payload) != payload.size() || !settings.commit()) {
            failPreview(tr("Could not prepare the preview environment."));
            return;
        }
        pendingFocus_ = {};
    }
    auto *viewport = previewViewport();
    const QRect bounds = viewport->screenBounds();
    const QSize size = bounds.size().expandedTo(QSize(64, 64));
    const QPoint launchPosition = bounds.topLeft() -
            QPoint(GetSystemMetrics(SM_XVIRTUALSCREEN), GetSystemMetrics(SM_YVIRTUALSCREEN));
    previewProcess_.setWorkingDirectory(paths_.project);
    previewProcess_.setProgram(paths_.godot);
    PreviewViewport::keepStartupHidden(previewProcess_);
    previewProcess_.setArguments({
        QStringLiteral("--path"), paths_.project,
        QStringLiteral("--rendering-method"), QStringLiteral("forward_plus"),
        QStringLiteral("--wid"), QString::number(static_cast<quintptr>(viewport->winId())),
        QStringLiteral("--position"), QStringLiteral("%1,%2").arg(launchPosition.x()).arg(launchPosition.y()),
        QStringLiteral("--resolution"), QStringLiteral("%1x%2").arg(size.width()).arg(size.height()),
        QStringLiteral("--script"), script,
        QStringLiteral("--"), previewSession_->path(), loadedLevel_,
        QStringLiteral("scene")
    });
    diagnostics_.clear();
    closingPreview_ = false;
    mapStatus_->setText(tr("Opening terrain cell…"));
    previewTimeout_.start();
    previewPoll_.start();
    previewProcess_.start();
#endif
}

void RegionDialog::stopPreview() {
    suspendedForAssignment_.clear();
    propDragDelay_.stop();
    propDragSample_ = {};
    if (mapStatus_) {
        mapStatus_->setProperty("regionsUnsaved", false);
        mapStatus_->setProperty("worldWeather", QString{});
    }
    if (mode_ != Mode::Scene) {
        return;
    }
    previewPoll_.stop();
    readRegionStrokes();
    regionOverlay_ = {};
    pendingGenerated_ = {};
    resetRegionDraftQueue();
    updatedTextureSets_.clear();
    regionPending_ = false;
    regionSequence_ = 0;
    regionPickSequence_ = -1;
    regionOpenSequence_ = 0;
    ++regionRevision_;
    previewTimeout_.stop();
    previewAction_.clear();
    if (landscapeAction_ && RenderWindow::instance()) {
        saving_ = false;
        closeAfterSave_.clear();
        sculptCommand_.clear();
        saveShortcut_ = 0;
        historyShortcut_ = 0;
        propSequence_ = -1;
        propDragging_ = false;
        landscapeSequence_ = -1;
        landscapeToggle_ = 0;
        cellBordersToggle_ = 0;
        sculptSequence_ = -1;
        sculptState_ = {};
        pendingBrush_ = {};
        pendingCommands_.clear();
        landscapeAction_->setChecked(false);
        landscapeWindow_->hide();
        layerPanel_->setState({});
        temporaryBrush_ = false;
        overlayModePending_ = false;
        const QSignalBlocker block(targets_);
        const QSignalBlocker preventSelection(propPicker_);
        targets_->clear();
        targetsData_ = {};
        propPicker_->clear();
        propItems_ = {};
        worldObjects_->apply({});
    }
    closingPreview_ = true;
    previewReady_ = false;
    if (regionPeer_) {
        regionPeer_->disableRegionOverlay();
        regionPeer_->refreshActions();
    }
    if (auto *render = RenderWindow::instance()) {
        // Detach before the worker exits and Windows can reuse its handle.
        render->syncNativeWindow(this, 0, false);
    }
    previewWindow_ = 0;
    previewRendering_ = true;
    requestId_ = 0;
    focusRevision_ = -1;
    releasePending_ = false;
    if (previewProcess_.state() != QProcess::NotRunning) {
        previewProcess_.kill();
        previewProcess_.waitForFinished(1000);
    }
    previewSession_.reset();
    if (RenderWindow::instance()) {
        refreshActions();
    }
}

void RegionDialog::failPreview(const QString &message) {
    stopPreview();
    const QString diagnostics = QString::fromUtf8(diagnostics_).trimmed();
    mapStatus_->setText(diagnostics.isEmpty() ? message : message + QStringLiteral("\n") + diagnostics.right(350));
    if (status_ != mapStatus_) {
        status_->setText(message);
    }
}

void RegionDialog::syncPreviewWindow() {
    if (!previewWindow_) {
        return;
    }
    if (auto *render = RenderWindow::instance()) {
        render->syncNativeWindow(this, previewWindow_);
    }
}

void RegionDialog::releasePreviewInput() {
    const auto *viewport = previewViewport();
    if (!previewReady_ || !previewIsRendering() || !viewport || !viewport->nativeVisible()) {
        return;
    }
#ifdef Q_OS_WIN
    const HWND nativePreview = reinterpret_cast<HWND>(previewWindow_);
    PostMessageW(nativePreview, WM_CANCELMODE, 0, 0);
    const HWND foreground = GetForegroundWindow();
    auto *controls = RenderWindow::instance();
    if (!controls->isActiveWindow() && foreground == nativePreview) {
        controls->activateWindow();
    }
#endif
    RenderWindow::instance()->setFocus(Qt::ShortcutFocusReason);
    releasePending_ = true;
    dispatchOverlay();
}

void RegionDialog::pollPreview() {
    if (!previewReady_) {
        const QJsonObject ready = readJson(previewSession_->filePath(QStringLiteral("ready.json")));
        if (ready.isEmpty()) {
            return;
        }
        if (!ready.value(QStringLiteral("ok")).toBool()) {
            failPreview(ready.value(QStringLiteral("error")).toString(tr("Godot could not prepare the preview.")));
            return;
        }
        bool validHandle = false;
        previewWindow_ = static_cast<quintptr>(ready.value(QStringLiteral("window")).toString().toULongLong(&validHandle));
        if (!validHandle || !previewWindow_) {
            failPreview(tr("Godot did not provide an embeddable preview window."));
            return;
        }
#ifdef Q_OS_WIN
        DWORD previewPid = 0;
        GetWindowThreadProcessId(reinterpret_cast<HWND>(previewWindow_), &previewPid);
        if (previewPid != previewProcess_.processId()) {
            failPreview(tr("Godot returned a preview window from a different process."));
            return;
        }
#endif
        syncPreviewWindow();
        previewReady_ = true;
        if (regionPeer_) {
            regionPeer_->refreshActions();
            regionPeer_->syncRegionDraft();
        }
        previewTimeout_.stop();
        if (sceneTime_->isChecked()) {
            timeOfDay_->setValue(ready.value(QStringLiteral("time_minutes")).toInt(720));
        }
        mapStatus_->setText(tr(sceneNavigationHelp));
        environmentDirty_ = true;
        refreshActions();
        readLandscapeState();
        dispatchOverlay();
        return;
    }
    syncPreviewWindow();
    readRegionStrokes();
    readRegionDraftStatus();
    readSculptState();
    if (mode_ == Mode::Scene) {
        readLandscapeState();
        readHistoryShortcuts();
        const auto props = readJson(previewSession_->filePath(QStringLiteral("props.json")));
        applyPropState(props.value(QStringLiteral("sequence")).toInteger(-1), props.value(QStringLiteral("state")).toObject());
    }
    PreviewWeatherState::readWorldStatus(mapStatus_, previewSession_->path());
    const QJsonObject focus = readJson(previewSession_->filePath(QStringLiteral("focus.json")));
    const qint64 focusRevision = focus.value(QStringLiteral("revision")).toInteger(-1);
    if (focusRevision > focusRevision_) {
        focusRevision_ = focusRevision;
        releasePreviewInput();
    }
    if (!previewAction_.isEmpty()) {
        const QJsonObject response = readJson(previewSession_->filePath(QStringLiteral("response.json")));
        if (response.value(QStringLiteral("id")).toInteger(-1) == requestId_) {
            previewTimeout_.stop();
            const QString completed = std::move(previewAction_);
            previewAction_.clear();
            const bool terrainSave = sculptCommand_ == QStringLiteral("save");
            const bool brush = sculptCommand_ == QStringLiteral("brush");
            sculptCommand_.clear();
            if (completed == QStringLiteral("sculpt")) {
                // The reply and progress snapshot travel through separate files.
                // Use the newest state even if the final snapshot was missed.
                applySculptState(response.value(QStringLiteral("sculpt_sequence")).toInteger(-1), response);
                if (brush && pendingBrush_.isEmpty()) {
                    const bool enabled = sculptState_.value(QStringLiteral("enabled")).toBool();
                    landscapeAction_->setChecked(enabled);
                    landscapeWindow_->setVisible(enabled);
                }
            } else if (completed == QStringLiteral("props")) {
                applyPropState(response.value(QStringLiteral("prop_sequence")).toInteger(-1), response);
            }
            if (terrainSave) {
                finishTerrainSave(response);
            } else if (!response.value(QStringLiteral("ok")).toBool()) {
                mapStatus_->setText(response.value(QStringLiteral("error")).toString(tr("The preview action failed.")));
                if (completed == QStringLiteral("region_draft") && sentDraftId_ == requestId_) {
                    sentDraftId_ = -1;
                    sentDraftRecords_ = {};
                }
                const bool currentDraft = completed == QStringLiteral("region_draft") && draftRequestId_ == requestId_;
                if (currentDraft) {
                    draftRequestId_ = -1;
                }
                if ((completed == QStringLiteral("region_generated") || currentDraft ||
                        (completed == QStringLiteral("region_overlay") && !regionPending_)) && regionPeer_) {
                    regionPeer_->status_->setText(mapStatus_->text());
                }
            } else if (completed == QStringLiteral("terrain_material")) {
                const QString key = response.value(QStringLiteral("target")).toString();
                mapStatus_->setText(response.value(QStringLiteral("saved")).toBool() ? tr("Reloaded saved material · %1").arg(key) :
                        response.value(QStringLiteral("original")).toBool() ? tr("Terrain material · %1").arg(key) :
                        tr("Material draft · %1 · Applies to all visible cells using this target.").arg(key));
            } else if (completed == QStringLiteral("terrain_restore")) {
                mapStatus_->setText(tr("Saved terrain material restored."));
            }
            refreshActions();
        }
    }
    dispatchOverlay();
}

bool RegionDialog::requestPreview(const QString &action, QJsonObject data) {
    if (!previewReady_ || !previewAction_.isEmpty()) {
        return false;
    }
    data.insert(QStringLiteral("action"), action);
    data.insert(QStringLiteral("id"), ++requestId_);
    QSaveFile request(previewSession_->filePath(QStringLiteral("request.json")));
    const QByteArray payload = QJsonDocument(data).toJson(QJsonDocument::Compact);
    if (!request.open(QIODevice::WriteOnly) || request.write(payload) != payload.size() || !request.commit()) {
        if (mode_ == Mode::Scene && (saving_ || sculptState_.value(QStringLiteral("dirty")).toBool())) {
            const QString reason = tr("Could not send the command to the renderer. The terrain draft is still open. Try again.");
            if (saving_) {
                finishTerrainSave({{QStringLiteral("error"), reason}});
            } else {
                mapStatus_->setText(reason);
            }
            refreshActions();
            return false;
        }
        failPreview(tr("Could not send settings to the Godot preview."));
        return false;
    }
    previewAction_ = action;
    sculptCommand_ = action == QStringLiteral("sculpt") ? data.value(QStringLiteral("command")).toString() : QString{};
    if (sculptCommand_ == QStringLiteral("save")) {
        previewTimeout_.stop(); // A long bake must never kill the publishing process.
    } else {
        previewTimeout_.start();
    }
    refreshActions();
    return true;
}

QJsonObject RegionDialog::previewEnvironment() const {
    const bool followGlobal = environmentSource_->currentData().toBool();
    const auto *global = PreviewWeatherState::instance();
    return global->worldEnvironment(loadedLevel_, {
        {QStringLiteral("follow_global"), followGlobal},
        {QStringLiteral("time_minutes"), followGlobal ? global->timeMinutes() : timeOfDay_->value()},
        {QStringLiteral("time_default"), !followGlobal && sceneTime_->isChecked()},
        {QStringLiteral("weather"), followGlobal ? global->worldWeatherPath() : previewWeather_->currentData().toString()}
    });
}

void RegionDialog::dispatchOverlay() {
    if (!previewReady_ || !previewAction_.isEmpty()) {
        return;
    }
    const auto *viewport = previewViewport();
    const bool rendering = previewIsRendering() && viewport && viewport->nativeVisible();
    if (rendering != previewRendering_) {
        if (requestPreview(QStringLiteral("visibility"), {{QStringLiteral("visible"), rendering}})) {
            previewRendering_ = rendering;
        }
    } else if (releasePending_) {
        releasePending_ = false;
        requestPreview(QStringLiteral("release_input"));
    } else if (mode_ == Mode::Scene && overlayModePending_) {
        overlayModePending_ = false;
        requestPreview(QStringLiteral("brush_overlay"), {{QStringLiteral("mode"), brushOverlayMode_}});
    } else if (!loading_ && !pendingFocus_.isEmpty()) {
        QJsonObject request = std::move(pendingFocus_);
        pendingFocus_ = {};
        const QString action = request.take(QStringLiteral("action")).toString();
        if (request.take(QStringLiteral("level")).toString() == loadedLevel_) {
            requestPreview(action, request);
        }
    } else if (mode_ == Mode::Scene && (!savedMaterial_.isEmpty() || !pendingMaterial_.isEmpty())) {
        QJsonObject data = std::exchange(savedMaterial_.isEmpty() ? pendingMaterial_ : savedMaterial_, {});
        const QString action = data.take(QStringLiteral("action")).toString();
        requestPreview(action, data);
    } else if (mode_ == Mode::Scene && !saving_ && !pendingCommands_.isEmpty()) {
        auto data = pendingCommands_.dequeue();
        const auto action = data.take(QStringLiteral("action")).toString();
        requestPreview(action, data);
    } else if (mode_ == Mode::Scene && !pendingBrush_.isEmpty()) {
        requestPreview(QStringLiteral("sculpt"), std::exchange(pendingBrush_, {}));
    } else if (mode_ == Mode::Scene && saving_) {
        requestPreview(QStringLiteral("sculpt"), {{QStringLiteral("command"), QStringLiteral("save")}});
    } else if (!pendingGenerated_.isEmpty()) {
        requestPreview(QStringLiteral("region_generated"), std::exchange(pendingGenerated_, {}));
    } else if (regionPending_ && !readingRegionStrokes_) {
        regionPending_ = false;
        auto overlay = regionOverlay_;
        overlay.insert(QStringLiteral("revision"), regionRevision_);
        overlay.insert(QStringLiteral("ack_sequence"), regionSequence_);
        requestPreview(QStringLiteral("region_overlay"), overlay);
    } else if (!updatedTextureSets_.isEmpty()) {
        QJsonArray paths;
        for (const auto &path : std::as_const(updatedTextureSets_)) {
            paths.append(path);
        }
        updatedTextureSets_.clear();
        requestPreview(QStringLiteral("region_material_saved"), {{"paths", paths}, {"level", loadedLevel_}});
    } else if (!pendingRegionDraft_.isEmpty() && !regionDraftDelay_.isActive()) {
        auto draft = std::exchange(pendingRegionDraft_, {});
        const bool active = draft.value("active").toBool();
        // Compare against the last dispatched snapshot, never an intermediate slider value.
        const auto rows = draft.value("unified_regions").toArray();
        if (active && sentDraftId_ >= 0 && rows.size() == sentDraftRecords_.size()) {
            QJsonArray changes;
            bool sameOrder = true;
            for (int i = 0; i < rows.size(); ++i) {
                if (rows.at(i) == sentDraftRecords_.at(i)) {
                    continue;
                }
                if (rows.at(i)["id"] != sentDraftRecords_.at(i)["id"]) {
                    sameOrder = false;
                    break;
                }
                changes.append(QJsonObject{{"index", i}, {"row", rows.at(i)}});
            }
            if (sameOrder) {
                draft.remove("unified_regions");
                draft.insert("base_id", sentDraftId_);
                draft.insert("region_changes", changes);
            }
        }
        if (draft.value("level").toString() == loadedLevel_ && requestPreview(QStringLiteral("region_draft"), draft)) {
            draftSent_ = active;
            draftRequestId_ = active ? requestId_ : -1;
            sentDraftId_ = draftRequestId_;
            sentDraftRecords_ = rows;
        }
    } else if (mode_ == Mode::Scene && previewCellBorders_ != cellBordersAction_->isChecked()) {
        const bool enabled = cellBordersAction_->isChecked();
        if (requestPreview(QStringLiteral("cell_borders"), {{QStringLiteral("enabled"), enabled}})) {
            previewCellBorders_ = enabled;
        }
    } else if (mode_ == Mode::Scene && environmentDirty_ && !environmentDelay_.isActive()) {
        environmentDirty_ = false;
        requestPreview(QStringLiteral("environment"), previewEnvironment());
    }
}

void RegionDialog::linkRegionScene(RegionDialog *scene) {
    if (!regionMap_ || !scene || scene->mode_ != Mode::Scene) {
        return;
    }
    regionPeer_ = scene;
    scene->regionPeer_ = this;
    refreshActions();
    syncRegionDraft();
}

bool RegionDialog::matchingScene() const {
    return regionMap_ && regionPeer_ && regionPeer_->previewReady_ && !loadedLevel_.isEmpty() &&
           regionPeer_->loadedLevel_ == loadedLevel_;
}

bool RegionDialog::regionPainting() const {
    return regionPeer_ && regionOverlay_.value(QStringLiteral("paint")).toBool();
}

void RegionDialog::disableRegionOverlay() {
    if (!regionMap_) {
        return;
    }
    const QSignalBlocker show(showRegions3D_);
    const QSignalBlocker paint(paintRegions3D_);
    paintRegions3D_->setChecked(false);
    showRegions3D_->setChecked(false);
    syncRegionOverlay();
}

void RegionDialog::toggleRegionOverlay(const QString &level) {
    if (!regionMap_ || level.isEmpty() || saving_ || regionMap_->isDrawing()) {
        return;
    }
    if (!loading_ && level == loadedLevel_ && matchingScene()) {
        showRegions3D_->toggle();
        return;
    }
    // R can be pressed before the modeless editor has finished loading the level catalogue.
    pendingRegionToggle_ = requestedLevel_ != level || !pendingRegionToggle_;
    focusLevel(level);
    if (!loading_) {
        pendingRegionToggle_ = false;
        if (regionPeer_) {
            regionPeer_->refreshActions();
        }
    }
}

QJsonArray RegionDialog::areaRecords() const {
    // Physical IDs still address a contour for vertex editing and 3D picking.
    // The displayed name and paint target always belong to its authored area.
    QJsonArray records;
    for (const auto &entry : regions_) {
        const auto record = entry.toObject();
        const auto groups = areaGroups(record);
        const auto name = record.value("name").toString();
        int index = 0;
        for (int i = 0; i < groups.size(); ++i) {
            for (const auto &outline : groups.at(i)) {
                records.append(QJsonObject{
                    {"id", areaId(record.value("id").toString(), index++)}, {"area_index", i},
                    {"name", groups.size() > 1 ? tr("%1 · %2").arg(name).arg(i + 1) : name},
                    {"points", outline}, {"color", regionColor(record).name()},
                    {"priority", record.value("priority").toInt()}, {"enabled", record.value("enabled").toBool(true)},
                    {"falloff", record.value("falloff").toDouble()}
                });
            }
        }
    }
    return records;
}

QJsonObject RegionDialog::regionSnapshot(bool visible) const {
    const auto selected = visible ? selectedAreaId() : QString{};
    const auto style = Appearance::regionOverlaySettings();
    return {{"level", loadedLevel_}, {"records", visible ? areaRecords() : QJsonArray{}},
            {"opacity", style.value("opacity")}, {"borders", style.value("borders")}, {"border_width", style.value("border_width")},
            {"selected", selected}, {"visible", visible}, {"colors", visible && regionColors_->isChecked()},
            {"automatic", false}, {"preview_materials", false},
            {"paint", !selected.isEmpty() && enabled_->isChecked() && paintRegions3D_->isChecked()}, {"radius", regionRadius_->value()}};
}

void RegionDialog::syncRegionOverlay(bool fromStroke) {
    if (!matchingScene()) {
        return;
    }
    auto *scene = regionPeer_.data();
    if (fromStroke) {
        // The worker already owns this stroke. Echoing it back could invalidate
        // a second stroke before Qt has received it.
        scene->regionOverlay_.insert("records", areaRecords());
        scene->regionOverlay_.insert("selected", selectedAreaId());
        return;
    }
    scene->readRegionStrokes();
    const bool visible = showRegions3D_->isChecked();
    if (!visible && !scene->regionOverlay_.value("visible").toBool()) {
        return;
    }
    auto state = regionSnapshot(visible);
    if (state == scene->regionOverlay_) {
        return;
    }
    const bool starting = !scene->regionPainting() && state.value("paint").toBool();
    ++scene->regionRevision_;
    // Rapid wheel steps can arrive while a previous brush update is still in flight.
    // Never carry those commands into a different area or painting session.
    if (!scene->regionPainting() || !state.value("paint").toBool() || state.value("selected") != scene->regionOverlay_.value("selected")) {
        scene->regionBrushRevision_ = scene->regionRevision_;
    }
    scene->regionOverlay_ = state;
    scene->regionPending_ = true;
    if (starting && (scene->landscapeAction_->isChecked() || scene->sculptState_.value("enabled").toBool())) {
        scene->setLandscapeActive(false);
    }
    scene->refreshActions();
    scene->dispatchOverlay();
}

void RegionDialog::readRegionStrokes() {
    if (!previewReady_ || !previewSession_ || !regionPeer_ || !regionOverlay_.value("visible").toBool() ||
            readingRegionStrokes_ || regionPeer_->loading_ || regionPeer_->regionMap_->isDrawing()) {
        return;
    }
    const auto latest = readJson(previewSession_->filePath(QStringLiteral("region_stroke.json")));
    if (latest.value("sequence").toInteger() <= regionSequence_) {
        return;
    }
    const QScopedValueRollback guard(readingRegionStrokes_, true);
    auto events = latest.value("events").toArray();
    if (events.isEmpty()) {
        events.append(latest);
    }
    auto *editor = regionPeer_.data();
    const auto expected = regionRevision_;
    for (const auto &entry : std::as_const(events)) {
        const auto stroke = entry.toObject();
        const auto sequence = stroke.value("sequence").toInteger();
        if (sequence <= regionSequence_) {
            continue;
        }
        regionSequence_ = sequence;
        const auto id = stroke.value("id").toString();
        const auto command = stroke.value("command").toString();
        const auto revision = stroke.value("revision").toInteger(-1);
        const bool sampled = regionPickSequence_ > 0 && stroke.value("pick_sequence").toInteger(-1) == regionPickSequence_;
        const bool brushSetting = command.startsWith("radius_") || command.startsWith("falloff_") || command == "stop";
        if (stroke.value("level") != loadedLevel_ || editor->loadedLevel_ != loadedLevel_ ||
                (revision != expected && !sampled && !(brushSetting && revision >= regionBrushRevision_ && revision < expected))) {
            continue;
        }
        if (!stroke.value("error").toString().isEmpty()) {
            editor->setRegionStatus(stroke.value("error").toString());
        } else if (command == "pick" && !id.isEmpty()) {
            if (editor->hasPendingStroke()) {
                regionPending_ = true;
                continue;
            }
            regionPickSequence_ = sequence;
            editor->selectArea(id);
            if (editor->selectedAreaId() == id && editor->paintRegions3D_->isEnabled()) {
                editor->paintRegions3D_->setChecked(true);
            }
        } else if (id.isEmpty() || regionOverlay_.value("selected") != id || editor->selectedAreaId() != id || !regionPainting()) {
            continue;
        } else if (command == "save") {
            // Finish consuming this batch before publishing its last stroke.
            QTimer::singleShot(0, editor, [editor, level = loadedLevel_] {
                if (editor->loadedLevel_ == level && editor->matchingScene() && !editor->loading_) {
                    editor->saveRegions();
                }
            });
        } else if (!command.isEmpty()) {
            editor->regionCommand(command);
        } else if (stroke.value("area_polygons").isArray()) {
            const auto selected = stroke.value("selected").toString();
            bool valid = false;
            const int index = selected.section(u'/', -1).toInt(&valid);
            if (valid && selected.section(u'/', 0, -2) == editor->boundaryKey() &&
                    stroke.value("area_index").toInt(-1) == editor->area_->currentIndex()) {
                editor->applyBrushAreas(stroke.value("area_polygons").toArray(), index - editor->area_->currentData().toInt(), true);
            }
        } else if (stroke.value("points").isArray()) {
            editor->applyBoundary(stroke.value("points").toArray(), true, true);
        }
    }
}

QString RegionDialog::boundaryKey() const {
    const int row = list_->currentRow();
    return row < 0 || row >= regions_.size() ? QString{} : regions_.at(row).toObject().value("id").toString();
}

QString RegionDialog::selectedAreaId() const {
    const QString key = boundaryKey();
    return key.isEmpty() || area_->currentIndex() < 0 ? QString{} : areaId(key, area_->currentData().toInt() + selectedPart_);
}

void RegionDialog::selectArea(const QString &id) {
    if (id.isEmpty()) {
        list_->setCurrentRow(-1);
        return;
    }
    const auto key = id.section(u'/', 0, -2);
    bool valid = false;
    const int index = id.section(u'/', -1).toInt(&valid);
    if (!valid || index < 0) {
        return;
    }
    for (int row = 0; row < regions_.size(); ++row) {
        const auto region = regions_.at(row).toObject();
        if (region.value("id") == key && index <= region.value("areas").toArray().size()) {
            revealRegion(row);
            selectContour(index);
            return;
        }
    }
}

void RegionDialog::selectContour(int index) {
    for (int i = 0; i < area_->count(); ++i) {
        const int part = index - area_->itemData(i).toInt();
        if (part >= 0 && part < area_->itemData(i, Qt::UserRole + 1).toInt()) {
            if (area_->currentIndex() != i || part != selectedPart_) {
                const QSignalBlocker block(area_);
                area_->setCurrentIndex(i);
                selectedPart_ = part;
                updateRegionMap();
                refreshActions();
            }
            return;
        }
    }
}

void RegionDialog::chooseMergeAreas() {
    if (matchingScene()) {
        regionPeer_->readRegionStrokes();
    }
    if (!mergeAreas_->isEnabled() || regionMap_->brushDragging()) {
        return;
    }
    const int active = area_->currentIndex();
    const auto original = areaGroups(regions_.at(list_->currentRow()).toObject());
    auto *dialog = new QDialog(this);
    dialog->setObjectName("regionMergeDialog");
    dialog->setAttribute(Qt::WA_DeleteOnClose);
    dialog->setWindowTitle(tr("Merge Areas — %1").arg(name_->text()));
    auto *layout = new QVBoxLayout(dialog);
    auto *title = new QLabel(tr("Combine Area %1 with").arg(active + 1), dialog);
    auto font = title->font();
    font.setBold(true);
    title->setFont(font);
    layout->addWidget(title);

    auto *scroll = new QScrollArea(dialog);
    scroll->setWidgetResizable(true);
    auto *body = new QWidget(scroll);
    auto *rows = new QVBoxLayout(body);
    rows->setAlignment(Qt::AlignTop);
    QList<QCheckBox *> options;
    for (int i = 0; i < area_->count(); ++i) {
        if (i == active || area_->itemData(i, Qt::UserRole + 2).toInt() < 3) {
            continue;
        }
        auto *option = new QCheckBox(area_->itemText(i), body);
        option->setObjectName("regionMergeCandidate");
        option->setProperty("areaIndex", i);
        option->setToolTip(tr("Include every contour of Area %1. Gaps between islands stay empty.").arg(i + 1));
        rows->addWidget(option);
        options.append(option);
    }
    scroll->setWidget(body);
    scroll->setMinimumWidth(body->sizeHint().width() + scroll->verticalScrollBar()->sizeHint().width() + 8);
    scroll->setMinimumHeight(qMin(body->sizeHint().height() + 4, fontMetrics().height() * 6));
    layout->addWidget(scroll);
    auto *buttons = new QDialogButtonBox(QDialogButtonBox::Cancel, dialog);
    auto *apply = buttons->addButton(tr("Merge Areas"), QDialogButtonBox::AcceptRole);
    apply->setObjectName("regionMergeApply");
    apply->setToolTip(tr("Combine the checked areas and the current area in one undoable edit."));
    apply->setDefault(true);
    apply->setEnabled(false);
    layout->addWidget(buttons);
    const auto anyChecked = [options, apply] {
        apply->setEnabled(std::any_of(options.cbegin(), options.cend(), [](QCheckBox *box) { return box->isChecked(); }));
    };
    for (auto *option : std::as_const(options)) {
        connect(option, &QCheckBox::toggled, dialog, anyChecked);
    }
    if (options.size() == 1) {
        options.first()->setChecked(true);
    } else {
        auto *all = buttons->addButton(tr("Select All"), QDialogButtonBox::ActionRole);
        all->setObjectName("regionMergeAll");
        all->setToolTip(tr("Check every other non-empty area in this region."));
        connect(all, &QPushButton::clicked, dialog, [options] {
            for (auto *option : options) {
                option->setChecked(true);
            }
        });
    }
    connect(buttons, &QDialogButtonBox::rejected, dialog, &QDialog::reject);
    connect(buttons, &QDialogButtonBox::accepted, dialog, &QDialog::accept);
    connect(dialog, &QDialog::accepted, this, [this, options, original, active, key = boundaryKey(), level = loadedLevel_] {
        if (matchingScene()) {
            regionPeer_->readRegionStrokes();
        }
        if (!mergeAreas_->isEnabled() || regionMap_->brushDragging() || loadedLevel_ != level ||
                boundaryKey() != key || area_->currentIndex() != active ||
                areaGroups(regions_.at(list_->currentRow()).toObject()) != original) {
            setRegionStatus(tr("The selection or outlines changed. Choose the areas to merge again."));
            return;
        }
        QSet<int> chosen{active};
        for (auto *option : options) {
            if (option->isChecked()) {
                chosen.insert(option->property("areaIndex").toInt());
            }
        }
        if (chosen.size() < 2) {
            return;
        }
        // Keep authored vertices and ordering, including the selected contour
        // inside a multi-part area. Never bridge the gap between islands.
        QList<QJsonArray> remaining;
        QJsonArray merged;
        int target = -1;
        int part = selectedPart_;
        for (int i = 0; i < original.size(); ++i) {
            if (!chosen.contains(i)) {
                remaining.append(original.at(i));
                continue;
            }
            if (target < 0) {
                target = remaining.size();
            }
            if (i == active) {
                part += merged.size();
            }
            for (const auto &outline : original.at(i)) {
                merged.append(outline);
            }
        }
        remaining.insert(target, merged);
        editAreas(remaining, target, part);
        setRegionStatus(tr("Merged %1 areas into Area %2. Save Regions to keep the change.").arg(chosen.size()).arg(target + 1));
    });
    dialog->resize(dialog->sizeHint().width(), qMin(dialog->minimumSizeHint().height() + 220, body->sizeHint().height() + 110));
    dialog->open();
}

void RegionDialog::rebuildAreas(int selected, int part) {
    const QSignalBlocker block(area_);
    area_->clear();
    populatedAreas_ = 0;
    selectedPart_ = 0;
    if (list_->currentRow() < 0) {
        return;
    }
    const auto groups = areaGroups(regions_.at(list_->currentRow()).toObject());
    int index = 0;
    for (int i = 0; i < groups.size(); ++i) {
        const auto &group = groups.at(i);
        int vertices = 0;
        for (const auto &outline : group) {
            vertices += outline.toArray().size();
        }
        if (vertices >= 3) {
            ++populatedAreas_;
        }
        area_->addItem(vertices ? tr("Area %1 · %2 vertices").arg(i + 1).arg(vertices) : tr("Area %1 · Empty").arg(i + 1), index);
        area_->setItemData(i, group.size(), Qt::UserRole + 1);
        area_->setItemData(i, vertices, Qt::UserRole + 2);
        index += group.size();
    }
    area_->setCurrentIndex(qBound(0, selected, area_->count() - 1));
    selectedPart_ = qBound(0, part, area_->currentData(Qt::UserRole + 1).toInt() - 1);
}

void RegionDialog::updateRegionIndicator() {
    const bool changed = dirty_ || regionMap_->draftModified() || hasPendingStroke();
    setWindowModified(changed);
    unsaved_->setVisible(changed || saving_);
    unsaved_->setText(saving_ ? tr("Saving…") : tr("Unsaved changes"));
    if (regionPeer_ && regionPeer_->mapStatus_) {
        auto *bar = regionPeer_->mapStatus_;
        const bool show = changed && matchingScene();
        if (bar->property("regionsUnsaved").toBool() != show) {
            bar->setProperty("regionsUnsaved", show);
            bar->update();
        }
    }
}

bool RegionDialog::hasPendingStroke() const {
    return brushSession_ && brushSession_->busy();
}

void RegionDialog::updateMapHint() {
    if (regionMap_->isDrawing()) {
        return;
    }
    QString text;
    if (!mapReady_) {
        text = tr("Terrain bounds unavailable. Check the level and reload.");
    } else if (mapPaint_->isChecked()) {
        text = tr("Click to paint · Shift erases · Ctrl+right-click samples");
        if (mapStatus_->fontMetrics().horizontalAdvance(text) > mapStatus_->width()) {
            text = tr("Paint · Shift to erase");
        }
    } else {
        text = tr("Select an area · Middle or right drag to pan · Scroll to zoom");
    }
    mapStatus_->setText(text);
    mapStatus_->setToolTip(mapPaint_->isChecked() ? mapPaint_->toolTip() : text);
}

void RegionDialog::startMapBrush() {
    if (!brushSession_) {
        brushSession_ = std::make_unique<RegionBrushSession>(paths_);
        brushSession_->completed = [this](const QJsonArray &polygons, int selected, const QString &error) {
            if (!error.isEmpty()) {
                saveAfterStroke_ = false;
                setRegionStatus(error);
            } else {
                applyBrushAreas(polygons, selected, false);
            }
            if (!hasPendingStroke()) {
                regionMap_->clearBrushPreview();
            }
            refreshActions();
            if (!hasPendingStroke() && std::exchange(saveAfterStroke_, false)) {
                saveRegions();
            }
        };
    }
    brushSession_->warmUp();
}

void RegionDialog::applyBrushAreas(const QJsonArray &polygons, int selected, bool fromScene) {
    const int row = list_->currentRow();
    const int active = area_->currentIndex();
    const auto reject = [this] {
        setRegionStatus(tr("The brush result does not match the selected area or exceeds the contour limit."));
        saveAfterStroke_ = false;
    };
    if (row < 0 || active < 0 || selected < 0 || selected >= polygons.size()) {
        reject();
        return;
    }
    const auto region = regions_.at(row).toObject();
    auto groups = areaGroups(region);
    const int total = region.value("areas").toArray().size() + 1;
    const int others = total - groups.at(active).size();
    if (polygons.size() + others > maxAreas_) {
        reject();
        return;
    }
    if (polygons == groups.at(active)) {
        if (!fromScene) {
            setRegionStatus(tr("Area %1 unchanged. Paint outside it to extend it, or hold Shift inside it to erase.").arg(active + 1));
        }
        return;
    }
    groups[active] = polygons;
    editAreas(groups, active, selected, fromScene);
    if (polygons.size() == 1 && polygons.first().toArray().isEmpty()) {
        setRegionStatus(tr("Area %1 is empty. Paint it again or remove it before saving.").arg(active + 1));
    }
}

void RegionDialog::updateRegionDirty() {
    dirty_ = regions_ != savedRegions_;
    landscapeDirty_ = dirty_ && !sameLandscape(regions_, savedRegions_);
    if (!landscapeDirty_) {
        setRegionStatus(dirty_ ? tr("Unsaved region changes.") : tr("No unsaved region changes."));
    } else if (!matchingScene()) {
        setRegionStatus(tr("Open a cell from this world to preview textures and objects."));
    }
    syncRegionDraft();
}

void RegionDialog::resetRegionDraftQueue() {
    regionDraftDelay_.stop();
    draftRequestId_ = -1;
    draftSent_ = false;
    lastDraftRecords_ = {};
    sentDraftRecords_ = {};
    sentDraftId_ = -1;
    pendingRegionDraft_ = {};
}

void RegionDialog::syncRegionDraft(bool discard) {
    if (!matchingScene()) {
        return;
    }
    auto *scene = regionPeer_.data();
    if (discard || !landscapeDirty_) {
        scene->regionDraftDelay_.stop();
        scene->draftRequestId_ = -1;
        scene->lastDraftRecords_ = {};
        scene->pendingRegionDraft_ = {};
        if (scene->draftSent_) {
            scene->pendingRegionDraft_ = {{"level", loadedLevel_}, {"active", false}};
            scene->dispatchOverlay();
        }
        return;
    }
    if ((scene->draftSent_ || !scene->pendingRegionDraft_.isEmpty()) &&
            sameLandscape(regions_, scene->lastDraftRecords_) &&
            scene->pendingRegionDraft_.value("active").toBool(true)) {
        return;
    }
    const bool alreadyQueued = scene->pendingRegionDraft_.value("active").toBool();
    scene->draftRequestId_ = -1;
    scene->lastDraftRecords_ = regions_;
    scene->pendingRegionDraft_ = {{"level", loadedLevel_}, {"active", true}, {"unified_regions", regions_}};
    if (!scene->draftSent_) {
        scene->pendingRegionDraft_.insert("saved_regions", savedRegions_);
    }
    // Give the first edit one frame. Once the timer has expired, a busy
    // renderer must send the latest queued value as soon as its reply arrives.
    if (!alreadyQueued) {
        scene->regionDraftDelay_.start(scene->draftSent_ ? 60 : 16);
    }
    setRegionStatus(tr("Previewing region changes on saved terrain heights…"));
}

void RegionDialog::readRegionDraftStatus() {
    if (draftRequestId_ < 0 || !regionPeer_ || !regionPeer_->matchingScene() || regionPeer_->saving_) {
        return;
    }
    const auto result = readJson(previewSession_->filePath(QStringLiteral("region_draft_status.json")));
    if (result.value("id").toInteger(-1) == draftRequestId_) {
        draftRequestId_ = -1;
        regionPeer_->setRegionStatus(result.value("message").toString());
    }
}

void RegionDialog::regionMaterialSaved(const QString &path) {
    if (mode_ == Mode::Scene && previewReady_ && !path.isEmpty()) {
        updatedTextureSets_.insert(path);
        dispatchOverlay();
    }
}

void RegionDialog::updateRegionColor() {
    if (!regionColor_) {
        return;
    }
    const auto row = list_->currentRow();
    if (row < 0) {
        regionColor_->setIcon({});
        regionColor_->setText(tr("Choose…"));
        return;
    }
    const auto record = regions_.at(row).toObject();
    const auto icon = regionSwatch(record);
    regionColor_->setIcon(icon);
    regionColor_->setText(regionColor(record).name());
    list_->item(row)->setIcon(icon);
}

void RegionDialog::applyBoundary(const QJsonArray &points, bool fromStroke, bool record) {
    const int row = list_->currentRow();
    if (row < 0 || row >= regions_.size() || area_->currentIndex() < 0 || loading_) {
        return;
    }
    auto groups = areaGroups(regions_.at(row).toObject());
    groups[area_->currentIndex()].replace(selectedPart_, points);
    editAreas(groups, area_->currentIndex(), selectedPart_, fromStroke, record);
}

void RegionDialog::editAreas(const QList<QJsonArray> &groups, int selected, int part, bool fromStroke, bool record) {
    const int row = list_->currentRow();
    auto region = regions_.at(row).toObject();
    const auto before = areaGroups(region);
    if (before != groups) {
        if (record) {
            auto &history = boundaryHistory_[boundaryKey()];
            history.undo.append(AreaState{before, area_->currentIndex(), selectedPart_});
            history.redo.clear();
        }
        storeAreaGroups(region, groups);
        regions_.replace(row, region);
        rebuildAreas(selected, part);
        updateRegionDirty();
        updateRegionMap(fromStroke);
    }
    refreshActions();
}

void RegionDialog::regionCommand(const QString &command) {
    if (loading_ || regionMap_->isDrawing() || list_->currentRow() < 0 || (hasPendingStroke() && (command == "undo" || command == "redo"))) {
        return;
    }
    if (matchingScene()) {
        regionPeer_->readRegionStrokes();
    }
    if (command == "undo" || command == "redo") {
        auto &history = boundaryHistory_[boundaryKey()];
        auto &source = command == "undo" ? history.undo : history.redo;
        auto &destination = command == "undo" ? history.redo : history.undo;
        if (!source.isEmpty()) {
            const int row = list_->currentRow();
            auto region = regions_.at(row).toObject();
            const auto state = source.takeLast();
            if (state.objectFields.isEmpty()) {
                destination.append(AreaState{areaGroups(region), area_->currentIndex(), selectedPart_});
                editAreas(state.groups, state.selected, state.part, false, false);
            } else {
                destination.append(AreaState{{}, 0, 0, exchangeFields(region, state.objectFields)});
                regions_.replace(row, region);
                objectEditor_->setRegion(region);
                if (state.objectFields.contains("seed")) {
                    textureEditor_->setRegion(region);
                }
                updateRegionDirty();
                refreshActions();
            }
        }
    } else if (command == "stop") {
        paintRegions3D_->setChecked(false);
    } else if (command == "falloff_0" || command == "falloff_10" || command == "falloff_30" || command == "falloff_100") {
        falloff_->setValue(command.section(u'_', -1).toInt());
    } else if (command == "radius_up" || command == "radius_down") {
        const auto value = regionRadius_->value();
        regionRadius_->setValue(value + (command == "radius_up" ? 1 : -1) * qMax(0.1, value * 0.1));
    } else if (command == "falloff_up" || command == "falloff_down") {
        const auto value = falloff_->value();
        falloff_->setValue(value + (command == "falloff_up" ? 1 : -1) * qMax(1.0, value * 0.1));
    }
}

void RegionDialog::updateRegionMap(bool fromStroke) {
    if (!regionMap_) {
        return;
    }
    regionMap_->setRegions(areaRecords(), selectedAreaId());
    syncRegionOverlay(fromStroke);
}

void RegionDialog::beginDrawing() {
    if (!regionMap_ || !draw_->isEnabled()) {
        return;
    }
    mapPaint_->setChecked(false);
    paintRegions3D_->setChecked(false);
    const auto region = regions_.at(list_->currentRow()).toObject();
    regionMap_->beginDraft(selectedAreaId(), areaGroups(region).at(area_->currentIndex()).at(selectedPart_).toArray());
    regionMap_->setFocus(Qt::ShortcutFocusReason);
    refreshActions();
}

void RegionDialog::cancelDrawing() {
    if (regionMap_ && regionMap_->isDrawing()) {
        if (regionMap_->draftModified() && QMessageBox::question(this, tr("Unsaved Boundary"),
                    tr("Discard the changes made since you started editing this boundary?"),
                    QMessageBox::Discard | QMessageBox::Cancel, QMessageBox::Cancel) != QMessageBox::Discard) {
            return;
        }
        regionMap_->cancelDraft();
        mapStatus_->setText(tr("Draft cancelled. Click a region to select it."));
        refreshActions();
    }
}

bool RegionDialog::showCellInRenderWindow(const QString &level, int worldX, int worldZ, double size, const QRectF &frame) {
    if (mode_ != Mode::Scene || level.isEmpty() || !qIsFinite(size) || size <= 0.0 || saving_) {
        return false;
    }
    const int levelIndex = level_->findData(level);
    if (level != requestedLevel_) {
        if (!allowClose()) {
            return false;
        }
        pendingMaterial_ = {};
        savedMaterial_ = {};
    }
    requestedLevel_ = level;
    openedCell_ = {{QStringLiteral("world_x"), worldX}, {QStringLiteral("world_z"), worldZ}, {QStringLiteral("cell_size"), size}};
    if (frame.isValid()) {
        openedCell_.insert(QStringLiteral("frame"), QJsonArray{frame.center().x(), frame.center().y(), frame.width(), frame.height()});
    }
    pendingFocus_ = openedCell_;
    pendingFocus_.insert(QStringLiteral("action"), QStringLiteral("focus_cell"));
    pendingFocus_.insert(QStringLiteral("level"), level);
    if (storeReady_ && levelIndex < 0) {
        // A world may have been created after the modeless window was opened.
        stopPreview();
        loadedLevel_.clear();
        loadLevels();
    }
    if (contentReady_ && storeReady_) {
        const QSignalBlocker block(level_);
        level_->setCurrentIndex(levelIndex);
        if (loadedLevel_ != level) {
            stopPreview();
            loadedLevel_ = level;
        }
        loading_ = false;
    } else if (levelIndex >= 0) {
        const QSignalBlocker block(level_);
        level_->setCurrentIndex(levelIndex);
    }
    showInRenderWindow();
    return true;
}

void RegionDialog::focusRegion(const QString &id) {
    if (mode_ != Mode::RegionMap || hasPendingStroke() || saving_) {
        return;
    }
    const QString target = requestedLevel_.isEmpty() ? loadedLevel_ : requestedLevel_;
    if (!loading_ && target != loadedLevel_) {
        return;
    }
    if (regionMap_->isDrawing()) {
        return;
    }
    regionTabs_->setCurrentIndex(0);
    if (loading_) {
        pendingFocus_ = {{QStringLiteral("level"), target}, {QStringLiteral("region"), id}};
        return;
    }
    for (qsizetype index = 0; index < regions_.size(); ++index) {
        if (regions_.at(index).toObject().value(QStringLiteral("id")).toString() == id) {
            revealRegion(static_cast<int>(index));
            regionMap_->focusRegion(selectedAreaId());
            break;
        }
    }
}

void RegionDialog::focusLevel(const QString &path, bool landscapeTextures) {
    if (saving_ || hasPendingStroke() || (regionMap_ && regionMap_->isDrawing())) {
        return;
    }
    if (landscapeTextures && regionMap_) {
        regionTabs_->setCurrentIndex(1);
    }
    requestedLevel_ = path;
    pendingFocus_ = {};
    const int levelIndex = level_->findData(path);
    if (storeReady_ && !loading_ && levelIndex < 0 && !path.isEmpty()) {
        loadLevels();
        return;
    }
    if (!loading_ && levelIndex >= 0) {
        level_->setCurrentIndex(levelIndex);
    }
}

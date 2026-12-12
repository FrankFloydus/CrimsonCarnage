#include "RegionDialog.h"

#include "Appearance.h"
#include "AssetReferenceDrop.h"
#include "AuthoringNumberBox.h"
#include "AuthoringSlider.h"

#include <QCheckBox>
#include <QComboBox>
#include <QDir>
#include <QDoubleSpinBox>
#include <QEvent>
#include <QFile>
#include <QFileInfo>
#include <QFormLayout>
#include <QGroupBox>
#include <QHBoxLayout>
#include <QJsonDocument>
#include <QKeyEvent>
#include <QKeySequence>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QMessageBox>
#include <QPushButton>
#include <QSaveFile>
#include <QScrollArea>
#include <QScopedValueRollback>
#include <QShortcut>
#include <QSignalBlocker>
#include <QSlider>
#include <QSpinBox>
#include <QSplitter>
#include <QTemporaryDir>
#include <QTimeEdit>
#include <QUuid>
#include <QVBoxLayout>

#include <limits>

#ifdef Q_OS_WIN
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#endif

#include "PreviewViewport.h"
#include "PreviewWeatherState.h"
#include "RenderWindow.h"

namespace {

constexpr int catalogueReferenceRole = Qt::UserRole + 1;
const char *const sceneNavigationHelp = QT_TRANSLATE_NOOP("RegionDialog",
        "Middle drag orbits, Shift+middle drag pans, right drag looks around, and WASD and Q/E fly. Scroll to move closer or farther. Esc returns focus to the controls.");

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
    setWindowTitle(regionEditor ? tr("Climate and Weather Regions") : tr("World Preview Controls"));
    if (regionEditor) {
        setWindowFlag(Qt::WindowMinMaxButtonsHint);
    }
    resize(regionEditor ? QSize(1160, 735) : QSize(395, 130));
    setMinimumWidth(regionEditor ? 795 : 330);
    buildUi();
    Appearance::applyTitleBarTheme(*this);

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
    if (auto *render = regionEditor ? nullptr : RenderWindow::instance()) {
        connect(render, &RenderWindow::presentationChanged, this, [this] {
            syncPreviewWindow();
            dispatchOverlay();
        });
    }
    refreshActions();
    QTimer::singleShot(0, this, &RegionDialog::loadCatalogues);
}

RegionDialog::~RegionDialog() {
    stopPreview();
    if (mode_ == Mode::Scene) {
        if (auto *render = RenderWindow::instance()) {
            render->release(this);
        }
    }
}

void RegionDialog::buildUi() {
    const bool regionEditor = mode_ == Mode::RegionMap;
    auto *layout = new QVBoxLayout(this);
    auto *splitter = regionEditor ? new QSplitter(Qt::Horizontal, this) : nullptr;
    QWidget *panelParent = splitter ? static_cast<QWidget *>(splitter) : this;
    auto *controlPanel = new QWidget(panelParent);
    previewToolbar_ = new QWidget(panelParent);
    previewToolbar_->setObjectName(QStringLiteral("regionPreviewToolbar"));
    if (splitter) {
        splitter->setChildrenCollapsible(false);
        splitter->addWidget(controlPanel);
        splitter->addWidget(previewToolbar_);
        layout->addWidget(splitter, 1);
    } else {
        previewToolbar_->hide();
        layout->addWidget(controlPanel, 1);
    }
    controlPanel->setObjectName(QStringLiteral("regionControls"));
    controlPanel->setMinimumWidth(284);
    auto *controlLayout = new QVBoxLayout(controlPanel);
    controlLayout->setContentsMargins(0, 0, 0, 0);
    auto *levelRow = new QHBoxLayout;
    auto *levelControls = regionEditor ? controlPanel : previewToolbar_;
    level_ = new QComboBox(levelControls);
    level_->setObjectName(QStringLiteral("regionLevel"));
    level_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    const QString levelHelp = regionEditor ? tr("Choose the level whose climate-region boundaries you want to edit.") :
            tr("Choose a level to preview in the Godot renderer.");
    level_->setToolTip(levelHelp);
    auto *levelLabel = new QLabel(tr("Level"), levelControls);
    levelLabel->setBuddy(level_);
    levelLabel->setToolTip(levelHelp);
    levelRow->addWidget(levelLabel);
    levelRow->addWidget(level_, 1);
    reload_ = new QPushButton(tr("Reload"), levelControls);
    reload_->setAutoDefault(false);
    reload_->setToolTip(regionEditor ? tr("Read the regions again from the saved level data.") : tr("Reload the saved level in the preview."));
    levelRow->addWidget(reload_);
    if (regionEditor) {
        controlLayout->addLayout(levelRow);
    } else {
        levelLabel->hide();
        level_->hide();
    }

    auto *scroll = new QScrollArea(controlPanel);
    scroll->setFrameShape(QFrame::NoFrame);
    scroll->setWidgetResizable(true);
    auto *controlBody = new QWidget(scroll);
    auto *controlBodyLayout = new QVBoxLayout(controlBody);
    controlBodyLayout->setContentsMargins(0, 0, 6, 0);
    scroll->setWidget(controlBody);
    controlLayout->addWidget(scroll, 1);
    scroll->setVisible(regionEditor);

    auto *sidebar = new QWidget(controlBody);
    auto *sidebarLayout = new QVBoxLayout(sidebar);
    sidebarLayout->setContentsMargins(0, 0, 0, 0);
    controlBodyLayout->addWidget(sidebar, 1);
    sidebar->setVisible(regionEditor);
    list_ = new QListWidget(sidebar);
    list_->setObjectName(QStringLiteral("regionList"));
    list_->setAccessibleName(tr("Regions"));
    list_->setToolTip(tr("Select a region to view its boundary and edit its climate and weather assignments."));
    auto *listLabel = new QLabel(tr("Regions"), sidebar);
    listLabel->setBuddy(list_);
    listLabel->setToolTip(list_->toolTip());
    sidebarLayout->addWidget(listLabel);
    sidebarLayout->addWidget(list_, 1);

    const auto button = [](const QString &text, const QString &help, QWidget *parent, QHBoxLayout *row) {
        auto *control = new QPushButton(text, parent);
        control->setToolTip(help);
        control->setAutoDefault(false);
        row->addWidget(control);
        return control;
    };
    auto *regionButtons = new QHBoxLayout;
    add_ = button(tr("New Region"), tr("Add a region with an editable name and no boundary yet."), sidebar, regionButtons);
    add_->setObjectName(QStringLiteral("regionAdd"));
    remove_ = button(tr("Remove"), tr("Remove the selected region when you save the level."), sidebar, regionButtons);
    sidebarLayout->addLayout(regionButtons);

    auto *fields = new QFormLayout;
    const auto field = [this, sidebar, fields](const QString &label, QWidget *control, const QString &help) {
        auto *fieldLabel = new QLabel(label, sidebar);
        fieldLabel->setBuddy(control);
        fieldLabel->setToolTip(help);
        control->setToolTip(help);
        fields->addRow(fieldLabel, control);
        regionFields_.append(control);
    };
    name_ = new QLineEdit(sidebar);
    name_->setObjectName(QStringLiteral("regionName"));
    name_->setMaxLength(128);
    field(tr("Name"), name_, tr("Display name for this region in the kit and Godot scene tree."));
    climate_ = new QComboBox(sidebar);
    climate_->setObjectName(QStringLiteral("regionClimate"));
    climate_->addItem(tr("None"), QString{});
    field(tr("Climate"), climate_, tr("Seasonal weather probabilities, timing and temperature offsets within this region. Choose or drop a Climate record."));
    installRecordDrop(climate_, QStringLiteral("Climate"));
    weather_ = new QComboBox(sidebar);
    weather_->setObjectName(QStringLiteral("regionWeather"));
    weather_->addItem(tr("None"), QString{});
    field(tr("Weather"), weather_, tr("Weather profile used in this region while its climate has no current automatic weather. Choose or drop a Weather record."));
    installRecordDrop(weather_, QStringLiteral("Weather"));
    priority_ = new QSpinBox(sidebar);
    priority_->setRange(std::numeric_limits<int>::min(), std::numeric_limits<int>::max());
    priority_->setKeyboardTracking(false);
    const auto numberField = [sidebar, &field](const QString &label, const QString &name, auto *number,
            const QString &help, const AuthoringSliderRange &range) {
        number->setObjectName(name);
        number->setAccessibleName(label);
        number->setToolTip(help);
        field(label, authoringSlider(number, sidebar, range), help);
    };
    numberField(tr("Priority"), QStringLiteral("regionPriority"), priority_,
            tr("Controls the order that overlapping regions are applied. Higher values apply over lower values."),
            {-50, 50, 1, 84});
    falloff_ = metres(sidebar, 0);
    numberField(tr("Edge Falloff"), QStringLiteral("regionFalloff"), falloff_,
            tr("Distance outside the boundary or elevation range in metres over which the region blends into surrounding weather."),
            {0, 1000, 1, 96});
    minHeight_ = metres(sidebar, -1000000);
    numberField(tr("Minimum Elevation"), QStringLiteral("regionMinHeight"), minHeight_,
            tr("Lower world Y limit in metres where the region can have full influence."), {-500, 3000, 1, 96});
    maxHeight_ = metres(sidebar, -1000000);
    numberField(tr("Maximum Elevation"), QStringLiteral("regionMaxHeight"), maxHeight_,
            tr("Upper world Y limit in metres where the region can have full influence."), {-500, 3000, 1, 96});
    enabled_ = new QCheckBox(tr("Enabled"), sidebar);
    enabled_->setToolTip(tr("Apply the region’s settings in game when the player is within its area or falloff."));
    fields->addRow(enabled_);
    regionFields_.append(enabled_);
    boundary_ = new QLabel(sidebar);
    field(tr("Boundary"), boundary_, tr("Number of vertices in the closed boundary on the world X/Z plane."));
    sidebarLayout->addLayout(fields);

    auto *boundaryTools = new QGroupBox(tr("Boundary Tools"), sidebar);
    auto *boundaryLayout = new QVBoxLayout(boundaryTools);
    auto *drawRow = new QHBoxLayout;
    auto *draftRow = new QHBoxLayout;
    draw_ = button(tr("Draw Boundary"), tr("Edit the selected region’s shape. Click or drag on the map to add points."), boundaryTools, drawRow);
    draw_->setObjectName(QStringLiteral("regionDraw"));
    undo_ = button(tr("Undo Point"), tr("Remove the last draft point. Shortcut in the map: Backspace."), boundaryTools, drawRow);
    clear_ = button(tr("Clear Draft"), tr("Clear the draft so you can begin tracing a new boundary."), boundaryTools, draftRow);
    finish_ = button(tr("Finish"), tr("Close the draft polygon and apply it to the selected region. Shortcut in the map: Enter."), boundaryTools, draftRow);
    finish_->setObjectName(QStringLiteral("regionFinish"));
    cancel_ = button(tr("Cancel Draft"), tr("Discard the draft and restore the previously applied boundary."), boundaryTools, draftRow);
    boundaryLayout->addLayout(drawRow);
    boundaryLayout->addLayout(draftRow);
    sidebarLayout->addWidget(boundaryTools);

    auto *map = previewToolbar_;
    auto *mapLayout = new QVBoxLayout(map);
    mapLayout->setContentsMargins(0, 0, 0, 0);

    localEnvironment_ = new QWidget(map);
    auto *environment = localEnvironment_;
    auto *environmentLayout = new QHBoxLayout(environment);
    environmentLayout->setContentsMargins(0, 0, 0, 0);
    sceneTime_ = new QCheckBox(tr("Level Time"), environment);
    sceneTime_->setToolTip(tr("Preview the level’s configured time of day. Clear this to preview a different time."));
    sceneTime_->setChecked(true);
    environmentLayout->addWidget(sceneTime_);
    timeOfDay_ = new QSlider(Qt::Horizontal, environment);
    timeOfDay_->setObjectName(QStringLiteral("regionTime"));
    timeOfDay_->setAccessibleName(tr("Preview time"));
    timeOfDay_->setRange(0, 1439);
    timeOfDay_->setPageStep(60);
    timeOfDay_->setValue(720);
    timeOfDay_->setToolTip(tr("Local preview time from 00:00 to 23:59, adjustable in one-minute steps. This setting is not saved."));
    timeOfDay_->setMinimumWidth(75);
    timeOfDay_->setMaximumWidth(190);
    environmentLayout->addWidget(timeOfDay_, 1);
    timeValue_ = new QTimeEdit(QTime(12, 0), environment);
    timeValue_->setObjectName(QStringLiteral("regionTimeText"));
    timeValue_->setAccessibleName(tr("Preview time"));
    timeValue_->setDisplayFormat(QStringLiteral("HH:mm"));
    timeValue_->setTimeRange(QTime(0, 0), QTime(23, 59));
    timeValue_->setKeyboardTracking(false);
    timeValue_->setFixedWidth(74);
    timeValue_->setToolTip(timeOfDay_->toolTip());
    environmentLayout->addWidget(timeValue_);
    environmentLayout->addSpacing(8);
    previewWeather_ = new QComboBox(environment);
    previewWeather_->setObjectName(QStringLiteral("regionPreviewWeather"));
    previewWeather_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    previewWeather_->setMinimumContentsLength(14);
    previewWeather_->addItem(tr("Level Weather"), QString{});
    previewWeather_->setToolTip(tr("Choose or drop a Weather record for a temporary preview, or use the level’s starting weather. This setting is not saved."));
    installRecordDrop(previewWeather_, QStringLiteral("Weather"));
    auto *weatherLabel = new QLabel(tr("Weather"), environment);
    weatherLabel->setBuddy(previewWeather_);
    weatherLabel->setToolTip(previewWeather_->toolTip());
    environmentLayout->addWidget(weatherLabel);
    environmentLayout->addWidget(previewWeather_);
    environmentLayout->addStretch();
    environment->hide();
    if (!regionEditor) {
        controlBodyLayout->addStretch(1);
    }

    auto *viewToolbar = new QHBoxLayout;
    if (regionEditor) {
        viewToolbar->addWidget(new QLabel(tr("Region Map"), map));
        viewToolbar->addStretch();
    } else {
        viewToolbar->addLayout(levelRow);
        viewToolbar->addStretch();
    }
    environmentSource_ = new QComboBox(map);
    environmentSource_->setObjectName(QStringLiteral("worldPreviewEnvironmentSource"));
    environmentSource_->setAccessibleName(tr("Preview environment source"));
    environmentSource_->addItem(tr("Follow Global"), true);
    environmentSource_->addItem(tr("Local Override"), false);
    environmentSource_->setToolTip(tr("Follow the main Preview Weather toolbar, or set independent weather and time for this view. This does not edit the level."));
    environmentSource_->setVisible(!regionEditor);
    viewToolbar->addWidget(environmentSource_);
    reset_ = button(regionEditor ? tr("Fit Map") : tr("Reset View"), regionEditor ? tr("Fit the level’s terrain in the map viewport.") :
            tr("Return to the initial scene perspective."), map, viewToolbar);
    reset_->setObjectName(QStringLiteral("renderResetView"));
    mapLayout->addLayout(viewToolbar);
    mapLayout->addWidget(environment);
    if (splitter) {
        mapViewport_ = new PreviewViewport(map);
        mapViewport_->setObjectName(QStringLiteral("regionMapViewport"));
        mapViewport_->setMinimumSize(475, 355);
        mapViewport_->installEventFilter(this);
        mapLayout->addWidget(mapViewport_, 1);
        splitter->setStretchFactor(1, 1);
        splitter->setSizes({305, 825});
    }
    mapStatus_ = new QLabel(regionEditor ? tr("Opening preview…") : tr("Loading levels and presets…"), map);
    mapStatus_->setObjectName(QStringLiteral("regionMapStatus"));
    mapStatus_->setWordWrap(true);
    mapStatus_->setToolTip(regionEditor ?
            tr("Scroll to zoom and drag with the middle or right button to pan. Left click selects a region. When drawing, left click or drag adds points, Backspace removes a point, and Enter closes the boundary. Esc releases navigation and preserves the current draft.") :
            tr(sceneNavigationHelp));
    mapLayout->addWidget(mapStatus_);

    auto *bottom = new QHBoxLayout;
    if (regionEditor) {
        status_ = new QLabel(tr("Loading levels and presets…"), controlPanel);
        status_->setObjectName(QStringLiteral("regionStatus"));
        status_->setWordWrap(true);
        controlLayout->addWidget(status_);
        mapViewport_->setToolTip(mapStatus_->toolTip());
    } else {
        status_ = mapStatus_;
    }
    save_ = button(tr("Save Regions"), tr("Save all region assignments and boundaries for the selected level."), controlPanel, bottom);
    save_->setObjectName(QStringLiteral("regionSave"));
    save_->setVisible(regionEditor);
    bottom->addStretch();
    auto *close = button(tr("Close"), tr("Close this window."), controlPanel, bottom);
    controlLayout->addLayout(bottom);

    auto *release = new QShortcut(QKeySequence(Qt::Key_Escape), previewToolbar_);
    release->setAutoRepeat(false);
    connect(release, &QShortcut::activated, this, &RegionDialog::releasePreviewInput);
    undoShortcut_ = new QShortcut(QKeySequence(Qt::Key_Backspace), previewToolbar_);
    undoShortcut_->setAutoRepeat(false);
    connect(undoShortcut_, &QShortcut::activated, undo_, &QPushButton::click);
    finishShortcut_ = new QShortcut(previewToolbar_);
    finishShortcut_->setKeys({QKeySequence(Qt::Key_Return), QKeySequence(Qt::Key_Enter)});
    finishShortcut_->setAutoRepeat(false);
    connect(finishShortcut_, &QShortcut::activated, finish_, &QPushButton::click);

    connect(close, &QPushButton::clicked, this, &RegionDialog::reject);
    connect(reload_, &QPushButton::clicked, this, &RegionDialog::openLevel);
    connect(level_, &QComboBox::currentIndexChanged, this, &RegionDialog::openLevel);
    connect(list_, &QListWidget::currentRowChanged, this, &RegionDialog::selectRegion);
    connect(add_, &QPushButton::clicked, this, &RegionDialog::addRegion);
    connect(remove_, &QPushButton::clicked, this, &RegionDialog::removeRegion);
    connect(save_, &QPushButton::clicked, this, &RegionDialog::saveRegions);
    connect(draw_, &QPushButton::clicked, this, &RegionDialog::beginDrawing);
    connect(undo_, &QPushButton::clicked, this, [this] { requestPreview(QStringLiteral("undo")); });
    connect(clear_, &QPushButton::clicked, this, [this] { requestPreview(QStringLiteral("clear")); });
    connect(finish_, &QPushButton::clicked, this, [this] { requestPreview(QStringLiteral("finish")); });
    connect(cancel_, &QPushButton::clicked, this, &RegionDialog::cancelDrawing);
    connect(reset_, &QPushButton::clicked, this, [this] { requestPreview(QStringLiteral("reset_camera")); });
    const auto queueEnvironment = [this] {
        environmentDirty_ = true;
        environmentDelay_.start();
    };
    connect(environmentSource_, &QComboBox::currentIndexChanged, this, [this, queueEnvironment] {
        localEnvironment_->setVisible(mode_ == Mode::Scene && !environmentSource_->currentData().toBool());
        refreshActions();
        queueEnvironment();
    });
    connect(PreviewWeatherState::instance(), &PreviewWeatherState::changed, this, [this, queueEnvironment] {
        if (mode_ == Mode::Scene && environmentSource_->currentData().toBool()) {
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
    connect(name_, &QLineEdit::textEdited, this, [this](const QString &value) { editField(QStringLiteral("name"), value); });
    connect(climate_, &QComboBox::currentIndexChanged, this, [this] { editField(QStringLiteral("climate"), climate_->currentData().toString()); });
    connect(weather_, &QComboBox::currentIndexChanged, this, [this] { editField(QStringLiteral("weather"), weather_->currentData().toString()); });
    connect(enabled_, &QCheckBox::toggled, this, [this](bool value) { editField(QStringLiteral("enabled"), value); });
    connect(priority_, &QSpinBox::valueChanged, this, [this](int value) { editField(QStringLiteral("priority"), value); });
    connect(falloff_, &QDoubleSpinBox::valueChanged, this, [this](double value) { editField(QStringLiteral("falloff"), value); });
    connect(minHeight_, &QDoubleSpinBox::valueChanged, this, [this](double value) { editField(QStringLiteral("min_height"), value); });
    connect(maxHeight_, &QDoubleSpinBox::valueChanged, this, [this](double value) { editField(QStringLiteral("max_height"), value); });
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
            if (type == QStringLiteral("Climate") || type == QStringLiteral("Weather")) {
                auto *picker = type == QStringLiteral("Climate") ? climate_ : weather_;
                picker->addItem(record.value(QStringLiteral("name")).toString(), record.value(QStringLiteral("path")).toString());
                picker->setItemData(picker->count() - 1, record.value(QStringLiteral("path")).toString(), Qt::ToolTipRole);
                picker->setItemData(picker->count() - 1, true, catalogueReferenceRole);
                if (type == QStringLiteral("Weather")) {
                    previewWeather_->addItem(picker->itemText(picker->count() - 1), picker->itemData(picker->count() - 1));
                    previewWeather_->setItemData(previewWeather_->count() - 1, record.value(QStringLiteral("path")).toString(), Qt::ToolTipRole);
                    previewWeather_->setItemData(previewWeather_->count() - 1, true, catalogueReferenceRole);
                }
            }
        }
        contentReady_ = true;
        if (storeReady_) {
            openLevel();
        }
    });
    storeBridge_.submit(storePaths_, {{QStringLiteral("action"), QStringLiteral("catalog")}}, [this](const QJsonObject &response) {
        if (!response.value(QStringLiteral("ok")).toBool()) {
            status_->setText(response.value(QStringLiteral("error")).toString());
            return;
        }
        const QSignalBlocker block(level_);
        for (const QJsonValue &value : response.value(QStringLiteral("levels")).toArray()) {
            const QJsonObject level = value.toObject();
            level_->addItem(level.value(QStringLiteral("name")).toString(), level.value(QStringLiteral("path")).toString());
            level_->setItemData(level_->count() - 1, level.value(QStringLiteral("path")).toString(), Qt::ToolTipRole);
        }
        if (level_->count() == 0) {
            status_->setText(tr("No preview level is available."));
            if (mapStatus_ != status_) {
                mapStatus_->clear();
            }
            return;
        }
        storeReady_ = true;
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
        loadedLevel_ = level;
        loading_ = false;
        startPreview();
        return;
    }
    if (!confirmDiscard()) {
        const QSignalBlocker block(level_);
        selectPath(level_, loadedLevel_);
        return;
    }
    loading_ = true;
    refreshActions();
    status_->setText(tr("Reading regions…"));
    storeBridge_.submit(storePaths_, {
        {QStringLiteral("action"), QStringLiteral("read")},
        {QStringLiteral("level"), level}
    }, [this](const QJsonObject &response) { receiveLevel(response, false); });
}

void RegionDialog::receiveLevel(const QJsonObject &response, bool saveOperation) {
    loading_ = false;
    saving_ = false;
    if (!response.value(QStringLiteral("ok")).toBool()) {
        status_->setText(response.value(QStringLiteral("error")).toString());
        if (!loadedLevel_.isEmpty()) {
            const QSignalBlocker block(level_);
            selectPath(level_, loadedLevel_);
        }
        refreshActions();
        return;
    }
    const QString level = response.value(QStringLiteral("level")).toString();
    QString previous = list_->currentRow() < 0 ? QString{} :
            regions_.at(list_->currentRow()).toObject().value(QStringLiteral("id")).toString();
    if (pendingFocus_.value(QStringLiteral("level")).toString() == level &&
            pendingFocus_.value(QStringLiteral("action")).toString() == QStringLiteral("focus_region")) {
        previous = pendingFocus_.value(QStringLiteral("region")).toString();
    }
    const bool newMap = level != loadedLevel_ || !previewReady_ || saveOperation;
    regions_ = response.value(QStringLiteral("regions")).toArray();
    loadedLevel_ = level;
    revision_ = response.value(QStringLiteral("revision")).toString();
    dirty_ = false;
    status_->setText(saveOperation ? tr("Regions saved.") : tr("%1 region(s) loaded.").arg(regions_.size()));
    rebuildRegionList(previous);
    if (newMap) {
        startPreview();
    } else if (!drawingId_.isEmpty()) {
        cancelDrawing();
    }
}

void RegionDialog::saveRegions() {
    if (!save_->isEnabled()) {
        return;
    }
    for (qsizetype index = 0; index < regions_.size(); ++index) {
        const QJsonObject region = regions_.at(index).toObject();
        const QString name = region.value(QStringLiteral("name")).toString().trimmed();
        if (name.isEmpty() || region.value(QStringLiteral("points")).toArray().size() < 3 ||
                (region.value(QStringLiteral("climate")).toString().isEmpty() && region.value(QStringLiteral("weather")).toString().isEmpty()) ||
                region.value(QStringLiteral("min_height")).toDouble() > region.value(QStringLiteral("max_height")).toDouble()) {
            status_->setText(tr("Complete the name, boundary, elevation range and climate or weather for region %1.").arg(name.isEmpty() ? tr("(unnamed)") : name));
            list_->setCurrentRow(static_cast<int>(index));
            return;
        }
    }
    loading_ = true;
    saving_ = true;
    refreshActions();
    status_->setText(tr("Saving regions…"));
    storeBridge_.submit(storePaths_, {
        {QStringLiteral("action"), QStringLiteral("save")},
        {QStringLiteral("level"), loadedLevel_},
        {QStringLiteral("revision"), revision_},
        {QStringLiteral("regions"), regions_}
    }, [this](const QJsonObject &response) { receiveLevel(response, true); });
}

bool RegionDialog::confirmDiscard() {
    if (!dirty_ && drawingId_.isEmpty()) {
        return true;
    }
    releasePreviewInput();
    QTimer::singleShot(0, this, &RegionDialog::syncPreviewWindow);
    const auto answer = QMessageBox::question(this, tr("Unsaved Regions"), tr("Discard the unsaved region changes and draft boundary?"),
            QMessageBox::Discard | QMessageBox::Cancel, QMessageBox::Cancel);
    syncPreviewWindow();
    return answer == QMessageBox::Discard;
}

void RegionDialog::reject() {
    if (saving_) {
        return;
    }
    if (confirmDiscard()) {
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
            list_->addItem(name.isEmpty() ? tr("(Unnamed Region)") : name);
            if (region.value(QStringLiteral("id")).toString() == preferred) {
                index = list_->count() - 1;
            }
        }
        list_->setCurrentRow(index >= 0 ? index : (list_->count() ? 0 : -1));
    }
    selectRegion(list_->currentRow());
}

void RegionDialog::selectRegion(int index) {
    const QScopedValueRollback update(populating_, true);
    const QJsonObject region = index < 0 ? QJsonObject{} : regions_.at(index).toObject();
    name_->setText(region.value(QStringLiteral("name")).toString());
    selectPath(climate_, region.value(QStringLiteral("climate")).toString());
    selectPath(weather_, region.value(QStringLiteral("weather")).toString());
    priority_->setValue(region.value(QStringLiteral("priority")).toInt());
    falloff_->setValue(region.value(QStringLiteral("falloff")).toDouble());
    minHeight_->setValue(region.value(QStringLiteral("min_height")).toDouble());
    maxHeight_->setValue(region.value(QStringLiteral("max_height")).toDouble());
    enabled_->setChecked(region.value(QStringLiteral("enabled")).toBool());
    const qsizetype points = region.value(QStringLiteral("points")).toArray().size();
    boundary_->setText(points ? tr("%1 vertices").arg(points) : tr("No boundary"));
    overlayDirty_ = true;
    dispatchOverlay();
    refreshActions();
}

void RegionDialog::addRegion() {
    const QString id = QUuid::createUuid().toString(QUuid::WithoutBraces);
    regions_.append(QJsonObject{
        {QStringLiteral("id"), id},
        {QStringLiteral("name"), tr("Region %1").arg(regions_.size() + 1)},
        {QStringLiteral("climate"), QString()},
        {QStringLiteral("weather"), QString()},
        {QStringLiteral("priority"), 0},
        {QStringLiteral("falloff"), 30.0},
        {QStringLiteral("min_height"), -1000.0},
        {QStringLiteral("max_height"), 1000.0},
        {QStringLiteral("enabled"), true},
        {QStringLiteral("points"), QJsonArray()}
    });
    dirty_ = true;
    status_->setText(tr("Assign climate or weather and draw the region’s boundary."));
    rebuildRegionList(id);
}

void RegionDialog::removeRegion() {
    const int index = list_->currentRow();
    if (index < 0) {
        return;
    }
    regions_.removeAt(index);
    dirty_ = true;
    status_->setText(tr("Region removed. Save to apply the change."));
    const int next = qMin(index, static_cast<int>(regions_.size()) - 1);
    rebuildRegionList(next < 0 ? QString{} : regions_.at(next).toObject().value(QStringLiteral("id")).toString());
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
    if (key == QStringLiteral("name")) {
        list_->item(index)->setText(value.toString().isEmpty() ? tr("(Unnamed Region)") : value.toString());
    }
    dirty_ = true;
    status_->setText(tr("Unsaved changes."));
    overlayDirty_ = true;
    dispatchOverlay();
    refreshActions();
}

void RegionDialog::refreshActions() {
    const bool drawing = !drawingId_.isEmpty();
    const bool open = !loading_ && !loadedLevel_.isEmpty();
    const bool selected = open && list_->currentRow() >= 0;
    const bool map = previewReady_ && previewAction_.isEmpty();
    level_->setEnabled(!loading_ && !drawing && level_->count() > 0);
    reload_->setEnabled(!loading_ && !drawing && level_->count() > 0);
    list_->setEnabled(open && !drawing);
    add_->setEnabled(open && !drawing && regions_.size() < 128);
    remove_->setEnabled(selected && !drawing);
    for (auto *field : std::as_const(regionFields_)) {
        field->setEnabled(selected && !drawing);
    }
    draw_->setEnabled(selected && map && !drawing);
    undo_->setEnabled(map && drawing);
    clear_->setEnabled(map && drawing);
    finish_->setEnabled(map && drawing);
    cancel_->setEnabled(map && drawing);
    reset_->setEnabled(map);
    environmentSource_->setEnabled(mode_ == Mode::Scene);
    sceneTime_->setEnabled(previewReady_);
    const bool manualTime = previewReady_ && !sceneTime_->isChecked();
    timeOfDay_->setEnabled(manualTime);
    timeValue_->setEnabled(manualTime);
    previewWeather_->setEnabled(previewReady_);
    save_->setEnabled(open && dirty_ && !drawing);
    undoShortcut_->setEnabled(map && drawing);
    finishShortcut_->setEnabled(map && drawing);
}

bool RegionDialog::event(QEvent *event) {
    const bool handled = QDialog::event(event);
    if (mapViewport_ && (event->type() == QEvent::Move || event->type() == QEvent::Show ||
            event->type() == QEvent::Hide || event->type() == QEvent::WindowStateChange)) {
        if ((event->type() == QEvent::Show || event->type() == QEvent::WindowStateChange) &&
                previewIsRendering() && !loading_ && !loadedLevel_.isEmpty() && !previewSession_) {
            startPreview();
        }
        syncPreviewWindow();
        dispatchOverlay();
    }
    return handled;
}

bool RegionDialog::eventFilter(QObject *watched, QEvent *event) {
    if (watched == mapViewport_ && (event->type() == QEvent::Resize || event->type() == QEvent::Move)) {
        syncPreviewWindow();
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
    if (mapViewport_) {
        return mapViewport_;
    }
    const auto *render = RenderWindow::instance();
    return render ? render->viewport() : nullptr;
}

bool RegionDialog::previewIsRendering() const {
    if (mapViewport_) {
        return isVisible() && !isMinimized();
    }
    const auto *render = RenderWindow::instance();
    return render && render->renderingFor(this);
}

void RegionDialog::showInRenderWindow() {
    auto *render = RenderWindow::instance();
    if (!render || mode_ != Mode::Scene || openedCell_.isEmpty()) {
        return;
    }
    const QString levelName = level_->currentData().toString() == requestedLevel_ ? level_->currentText() : QString{};
    render->presentNative(this, levelName.isEmpty() ? tr("Terrain Cell") : levelName, previewToolbar_);
    if (!loading_ && !loadedLevel_.isEmpty() && !previewSession_) {
        startPreview();
    } else {
        syncPreviewWindow();
        dispatchOverlay();
    }
}

void RegionDialog::startPreview() {
    stopPreview();
    if (!previewIsRendering() || (mode_ == Mode::Scene && openedCell_.isEmpty())) {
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
        mode_ == Mode::RegionMap ? QStringLiteral("map") : QStringLiteral("scene")
    });
    diagnostics_.clear();
    closingPreview_ = false;
    mapStatus_->setText(mode_ == Mode::RegionMap ? tr("Opening the region map…") : tr("Opening terrain cell…"));
    previewTimeout_.start();
    previewPoll_.start();
    previewProcess_.start();
#endif
}

void RegionDialog::stopPreview() {
    previewPoll_.stop();
    previewTimeout_.stop();
    previewAction_.clear();
    closingPreview_ = true;
    previewReady_ = false;
    if (mapViewport_) {
        mapViewport_->syncNativeWindow(previewWindow_, false);
        mapViewport_->detachNativeWindow();
    } else if (auto *render = RenderWindow::instance()) {
        render->syncNativeWindow(this, previewWindow_, false);
    }
    previewWindow_ = 0;
    previewRendering_ = true;
    requestId_ = 0;
    draftRevision_ = -1;
    selectionRevision_ = -1;
    focusRevision_ = -1;
    releasePending_ = false;
    drawingId_.clear();
    if (previewProcess_.state() != QProcess::NotRunning) {
        previewProcess_.kill();
        previewProcess_.waitForFinished(1000);
    }
    previewSession_.reset();
    refreshActions();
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
    if (mapViewport_) {
        mapViewport_->syncNativeWindow(previewWindow_);
    } else if (auto *render = RenderWindow::instance()) {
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
    QWidget *controls = mode_ == Mode::Scene ? static_cast<QWidget *>(RenderWindow::instance()) : this;
    if (!controls->isActiveWindow() && foreground == nativePreview) {
        controls->activateWindow();
    }
#endif
    if (level_->isEnabled()) {
        level_->setFocus(Qt::ShortcutFocusReason);
    } else if (reset_->isEnabled()) {
        reset_->setFocus(Qt::ShortcutFocusReason);
    }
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
        previewTimeout_.stop();
        if (sceneTime_->isChecked()) {
            timeOfDay_->setValue(ready.value(QStringLiteral("time_minutes")).toInt(720));
        }
        const bool regionEditor = mode_ == Mode::RegionMap;
        mapStatus_->setText(regionEditor ? tr("Click a region to select it. Middle or right drag to pan, scroll to zoom.") :
                tr(sceneNavigationHelp));
        overlayDirty_ = regionEditor;
        environmentDirty_ = !regionEditor;
        refreshActions();
        dispatchOverlay();
        return;
    }
    syncPreviewWindow();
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
            if (!response.value(QStringLiteral("ok")).toBool()) {
                if (completed == QStringLiteral("draw")) {
                    drawingId_.clear();
                }
                mapStatus_->setText(response.value(QStringLiteral("error")).toString(tr("The preview action failed.")));
            } else if (completed == QStringLiteral("cancel")) {
                drawingId_.clear();
                mapStatus_->setText(tr("Draft cleared. Click a region to select it."));
            } else if (completed == QStringLiteral("finish")) {
                readDraft(response.value(QStringLiteral("draft")).toObject());
            }
            refreshActions();
        }
    }
    if (mode_ == Mode::Scene) {
        dispatchOverlay();
        return;
    }
    if (!drawingId_.isEmpty()) {
        readDraft(readJson(previewSession_->filePath(QStringLiteral("draft.json"))));
    } else {
        const QJsonObject selection = readJson(previewSession_->filePath(QStringLiteral("selection.json")));
        const qint64 revision = selection.value(QStringLiteral("revision")).toInteger(-1);
        if (revision > selectionRevision_) {
            selectionRevision_ = revision;
            const QString id = selection.value(QStringLiteral("id")).toString();
            if (id.isEmpty()) {
                list_->setCurrentRow(-1);
            }
            for (qsizetype index = 0; index < regions_.size(); ++index) {
                if (regions_.at(index).toObject().value(QStringLiteral("id")).toString() == id) {
                    list_->setCurrentRow(static_cast<int>(index));
                    break;
                }
            }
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
        failPreview(tr("Could not send settings to the Godot preview."));
        return false;
    }
    previewAction_ = action;
    previewTimeout_.start();
    refreshActions();
    return true;
}

QJsonObject RegionDialog::previewEnvironment() const {
    const bool followGlobal = environmentSource_->currentData().toBool();
    const auto *global = PreviewWeatherState::instance();
    return {
        {QStringLiteral("time_minutes"), followGlobal ? global->timeMinutes() : timeOfDay_->value()},
        {QStringLiteral("time_default"), !followGlobal && sceneTime_->isChecked()},
        {QStringLiteral("weather"), followGlobal ? global->weatherPath() : previewWeather_->currentData().toString()}
    };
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
    } else if (mode_ == Mode::RegionMap && overlayDirty_ && drawingId_.isEmpty()) {
        const int row = list_->currentRow();
        const QString selected = row < 0 ? QString{} : regions_.at(row).toObject().value(QStringLiteral("id")).toString();
        overlayDirty_ = false;
        requestPreview(QStringLiteral("show"), {{QStringLiteral("regions"), regions_}, {QStringLiteral("selected"), selected}});
    } else if (!loading_ && drawingId_.isEmpty() && !pendingFocus_.isEmpty()) {
        QJsonObject request = std::move(pendingFocus_);
        pendingFocus_ = {};
        const QString action = request.take(QStringLiteral("action")).toString();
        if (request.take(QStringLiteral("level")).toString() == loadedLevel_) {
            requestPreview(action, request);
        }
    } else if (mode_ == Mode::Scene && environmentDirty_ && !environmentDelay_.isActive()) {
        environmentDirty_ = false;
        requestPreview(QStringLiteral("environment"), previewEnvironment());
    }
}

void RegionDialog::beginDrawing() {
    if (!draw_->isEnabled()) {
        return;
    }
    if (!previewIsRendering()) {
        return;
    }
    const QJsonObject region = regions_.at(list_->currentRow()).toObject();
    drawingId_ = region.value(QStringLiteral("id")).toString();
    if (!requestPreview(QStringLiteral("draw"), {
            {QStringLiteral("region"), drawingId_},
            {QStringLiteral("points"), region.value(QStringLiteral("points"))}
        })) {
        drawingId_.clear();
        refreshActions();
    } else {
        mapStatus_->setText(tr("Click or drag to trace the boundary. Press Enter or click its first point to finish."));
    }
}

void RegionDialog::readDraft(const QJsonObject &draft) {
    const QString id = draft.value(QStringLiteral("region")).toString();
    const qint64 revision = draft.value(QStringLiteral("revision")).toInteger(-1);
    if (drawingId_.isEmpty() || id != drawingId_ || revision <= draftRevision_) {
        return;
    }
    draftRevision_ = revision;
    const QJsonArray points = draft.value(QStringLiteral("points")).toArray();
    if (!draft.value(QStringLiteral("closed")).toBool() || points.size() < 3) {
        const QString error = draft.value(QStringLiteral("error")).toString();
        mapStatus_->setText(error.isEmpty() ? tr("%1 draft vertices. Press Enter when the boundary is complete.").arg(points.size()) : error);
        return;
    }
    drawingId_.clear();
    editField(QStringLiteral("points"), points);
    selectRegion(list_->currentRow());
    mapStatus_->setText(tr("Boundary applied. Save Regions to use it in the level."));
}

void RegionDialog::cancelDrawing() {
    if (!drawingId_.isEmpty() && requestPreview(QStringLiteral("cancel"))) {
        overlayDirty_ = true;
    }
}

void RegionDialog::showCellInRenderWindow(const QString &level, int worldX, int worldZ, double size) {
    if (mode_ != Mode::Scene || level.isEmpty() || !qIsFinite(size) || size <= 0.0) {
        return;
    }
    const int levelIndex = level_->findData(level);
    if (storeReady_ && levelIndex < 0) {
        status_->setText(tr("The requested level is unavailable in Cell View."));
        return;
    }
    requestedLevel_ = level;
    openedCell_ = {{QStringLiteral("world_x"), worldX}, {QStringLiteral("world_z"), worldZ}, {QStringLiteral("cell_size"), size}};
    pendingFocus_ = openedCell_;
    pendingFocus_.insert(QStringLiteral("action"), QStringLiteral("focus_cell"));
    pendingFocus_.insert(QStringLiteral("level"), level);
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
}

void RegionDialog::focusRegion(const QString &id) {
    if (mode_ != Mode::RegionMap) {
        return;
    }
    const QString target = requestedLevel_.isEmpty() ? loadedLevel_ : requestedLevel_;
    if (!loading_ && target != loadedLevel_) {
        return;
    }
    pendingFocus_ = {{QStringLiteral("action"), QStringLiteral("focus_region")},
        {QStringLiteral("level"), target}, {QStringLiteral("region"), id}};
    if (!loading_ && drawingId_.isEmpty()) {
        for (qsizetype index = 0; index < regions_.size(); ++index) {
            if (regions_.at(index).toObject().value(QStringLiteral("id")).toString() == id) {
                list_->setCurrentRow(static_cast<int>(index));
                break;
            }
        }
    }
    dispatchOverlay();
}

void RegionDialog::focusLevel(const QString &path) {
    requestedLevel_ = path;
    pendingFocus_ = {};
    const int levelIndex = level_->findData(path);
    if (!loading_ && levelIndex >= 0) {
        level_->setCurrentIndex(levelIndex);
    }
}

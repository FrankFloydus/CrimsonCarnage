#include "GeneratorDialog.h"
#include "WarningsWindow.h"
#include "AuthoringSection.h"

#include "Appearance.h"
#include "AuthoringNumberBox.h"
#include "AxisLink.h"
#include "PreviewChannelPicker.h"
#include "PreviewEnvironmentPanel.h"
#include "PreviewViewport.h"

#include <QCheckBox>
#include <QComboBox>
#include <QDir>
#include <QDoubleSpinBox>
#include <QEvent>
#include <QFileDialog>
#include <QFileInfo>
#include <QFormLayout>
#include <QGroupBox>
#include <QHBoxLayout>
#include <QJsonDocument>
#include <QLabel>
#include <QMessageBox>
#include <QPushButton>
#include <QRandomGenerator>
#include <QSaveFile>
#include <QScrollArea>
#include <QSignalBlocker>
#include <QSlider>
#include <QSpinBox>
#include <QSplitter>
#include <QTemporaryDir>
#include <QVBoxLayout>

#include <cmath>
#include <utility>

#ifdef Q_OS_WIN
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#endif

namespace {

QJsonObject readJson(const QString &path) {
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        return {};
    }
    return QJsonDocument::fromJson(file.readAll()).object();
}

int decimalPlaces(double value) {
    int decimals = 0;
    while (decimals < 4 && std::abs(value - std::round(value)) > 1e-8) {
        value *= 10.0;
        ++decimals;
    }
    return decimals;
}

QDoubleSpinBox *number(QWidget *parent, double minimum, double maximum, double step, double value,
        const QString &suffix = {}) {
    auto *field = new AuthoringNumberBox(parent);
    field->setDecimals(qMax(decimalPlaces(step), qMax(decimalPlaces(minimum), decimalPlaces(maximum))));
    field->setRange(minimum, maximum);
    field->setSingleStep(step);
    field->setValue(value);
    field->setSuffix(suffix);
    field->setKeyboardTracking(false);
    return field;
}

double generatorValue(const QDoubleSpinBox &field, const QJsonValue &original = {}) {
    const double current = field.value();
    if (original.isDouble() && std::abs(current - original.toDouble()) <= 0.50001 * std::pow(10.0, -field.decimals())) {
        return original.toDouble();
    }
    return current;
}

void addField(QFormLayout &form, const QString &title, QWidget &control) {
    auto *label = new QLabel(title, form.parentWidget());
    label->setBuddy(&control);
    label->setToolTip(control.toolTip());
    form.addRow(label, &control);
}

QSlider *sliderFor(QSpinBox &value, QWidget *parent) {
    auto *slider = new QSlider(Qt::Horizontal, parent);
    slider->setRange(value.minimum(), value.maximum());
    slider->setValue(value.value());
    slider->setToolTip(value.toolTip());
    slider->setPageStep(qMax(1, (value.maximum() - value.minimum()) / 10));
    QObject::connect(slider, &QSlider::valueChanged, &value, &QSpinBox::setValue);
    QObject::connect(&value, &QSpinBox::valueChanged, slider, &QSlider::setValue);
    return slider;
}

QWidget *sliderField(QDoubleSpinBox &value, const QString &caption, QWidget *parent) {
    auto *row = new QWidget(parent);
    auto *layout = new QHBoxLayout(row);
    layout->setContentsMargins(0, 0, 0, 0);
    auto *slider = new QSlider(Qt::Horizontal, row);
    slider->setAccessibleName(caption);
    slider->setToolTip(value.toolTip());
    row->setToolTip(value.toolTip());
    const double minimum = value.minimum(), maximum = value.maximum(), step = value.singleStep();
    const int steps = qRound(qBound(1.0, (maximum - minimum) / step, 2000.0));
    slider->setRange(0, steps);
    slider->setPageStep(qMax(1, steps / 10));
    const auto position = [minimum, maximum, steps](double number) {
        return maximum > minimum ? qRound((number - minimum) * steps / (maximum - minimum)) : 0;
    };
    slider->setValue(position(value.value()));
    QObject::connect(slider, &QSlider::valueChanged, &value, [&value, minimum, maximum, step, steps](int position) {
        const double raw = minimum + (maximum - minimum) * position / steps;
        value.setValue(position == steps ? maximum : minimum + std::round((raw - minimum) / step) * step);
    });
    QObject::connect(&value, &QDoubleSpinBox::valueChanged, slider, [slider, position](double number) {
        const QSignalBlocker block(slider);
        slider->setValue(position(number));
    });
    value.setMaximumWidth(110);
    layout->addWidget(slider, 1);
    layout->addWidget(&value);
    return row;
}

void addSliderField(QFormLayout &form, const QString &caption, QDoubleSpinBox &value) {
    addField(form, caption, *sliderField(value, caption, form.parentWidget()));
}

void addChoices(QComboBox *combo, const QJsonArray &choices) {
    combo->clear();
    for (const QJsonValue &entry : choices) {
        const QJsonObject option = entry.toObject();
        const QString id = entry.isString() ? entry.toString() : option.value(QStringLiteral("id")).toString();
        const QString name = entry.isString() ? entry.toString() : option.value(QStringLiteral("name")).toString(id);
        combo->addItem(name, id);
    }
}

QString parameterLabel(QString key) {
    key.replace(u'_', u' ');
    if (!key.isEmpty()) {
        key[0] = key.at(0).toUpper();
    }
    return key;
}

struct NativeRange {
    double minimum;
    double maximum;
    double step;
};

NativeRange mountainRange(const QString &key) {
    static const QHash<QString, NativeRange> ranges{
        {QStringLiteral("boulder_count"), {1, 12, 1}},
        {QStringLiteral("boulder_spread"), {0.25, 2, 0.01}},
        {QStringLiteral("boulder_min_scale"), {0.15, 1, 0.01}},
        {QStringLiteral("boulder_max_scale"), {0.15, 1, 0.01}},
        {QStringLiteral("scatter_count"), {0, 24, 1}},
        {QStringLiteral("scatter_min_size"), {0.05, 20000, 0.01}},
        {QStringLiteral("scatter_max_size"), {0.05, 20000, 0.01}},
        {QStringLiteral("scatter_min_distance"), {0, 20000, 0.01}},
        {QStringLiteral("scatter_max_distance"), {0, 20000, 0.01}},
        {QStringLiteral("scatter_arc"), {5, 360, 1}},
        {QStringLiteral("scatter_direction"), {-180, 180, 1}},
        {QStringLiteral("detail_scale"), {0.5, 3, 0.01}},
        {QStringLiteral("erosion_scale"), {0.5, 3, 0.01}},
        {QStringLiteral("deposit_angle"), {5, 50, 0.01}},
        {QStringLiteral("peak_count"), {1, 9, 1}},
        {QStringLiteral("spread"), {0.45, 1.5, 0.01}},
        {QStringLiteral("lean"), {-1, 1, 0.01}},
        {QStringLiteral("facet_tilt"), {0, 2, 0.01}},
        {QStringLiteral("taper"), {-1, 1, 0.01}},
        {QStringLiteral("lean_x"), {-1, 1, 0.01}},
        {QStringLiteral("lean_z"), {-1, 1, 0.01}},
    };
    return ranges.value(key, NativeRange{0, 1, 0.01});
}

QString mountainTooltip(const QString &key) {
    static const QHash<QString, QString> descriptions {
        {QStringLiteral("ruggedness"), GeneratorDialog::tr("Amount of uneven surface relief, including fractures and rough rock detail.")},
        {QStringLiteral("sharpness"), GeneratorDialog::tr("Shape of the summits. Higher values produce narrower, sharper tips.")},
        {QStringLiteral("ridges"), GeneratorDialog::tr("Strength of ridges radiating from the peaks.")},
        {QStringLiteral("erosion"), GeneratorDialog::tr("Strength of erosion cutting into the mountain surface.")},
        {QStringLiteral("detail_scale"), GeneratorDialog::tr("Spatial scale of the procedural surface details.")},
        {QStringLiteral("spread"), GeneratorDialog::tr("Horizontal spread of peaks relative to the overall formation.")},
        {QStringLiteral("lean"), GeneratorDialog::tr("Shift of the peak tips away from their bases. Negative values lean in the opposite direction.")},
        {QStringLiteral("erosion_scale"), GeneratorDialog::tr("Spatial scale of the erosion channels.")},
        {QStringLiteral("terraces"), GeneratorDialog::tr("Strength of step-like shelves on slopes.")},
        {QStringLiteral("rock_softness"), GeneratorDialog::tr("Degree of rounding and smoothing of the rock's outline and surface.")},
        {QStringLiteral("erosion_duration"), GeneratorDialog::tr("Normalized duration of erosion. Higher values increase the amount of surface wear.")},
        {QStringLiteral("deposition"), GeneratorDialog::tr("Amount of eroded material that accumulates on lower slopes.")},
        {QStringLiteral("deposit_angle"), GeneratorDialog::tr("Slope in degrees used to determine where loose eroded material settles.")},
        {QStringLiteral("base_level"), GeneratorDialog::tr("Relative height of the low terrain around the peaks.")},
        {QStringLiteral("cliff_faces"), GeneratorDialog::tr("Strength of steep exposed faces on the mountain slopes.")},
        {QStringLiteral("rock_ledges"), GeneratorDialog::tr("Strength and visibility of the rock ledges along the slopes.")},
        {QStringLiteral("facet_strength"), GeneratorDialog::tr("Depth of the broad faces that give the rock its faceted shape.")},
        {QStringLiteral("facet_tilt"), GeneratorDialog::tr("Variation in the angles of the rock's side faces.")},
        {QStringLiteral("taper"), GeneratorDialog::tr("Positive values narrow the rock toward the top. Negative values narrow it toward the base.")},
        {QStringLiteral("lean_x"), GeneratorDialog::tr("Tilt along the local X axis. Positive values shift the top toward positive X.")},
        {QStringLiteral("lean_z"), GeneratorDialog::tr("Tilt along the local Z axis. Positive values shift the top toward positive Z.")},
        {QStringLiteral("base_cut"), GeneratorDialog::tr("Amount of the underside flattened to make contact with the ground.")},
        {QStringLiteral("top_flatness"), GeneratorDialog::tr("How much of the upper surface is flattened into a platform.")},
        {QStringLiteral("top_width"), GeneratorDialog::tr("How far the flattened top extends toward the edges.")},
        {QStringLiteral("top_roughness"), GeneratorDialog::tr("Amount of surface variation added to the flattened top.")},
        {QStringLiteral("peak_count"), GeneratorDialog::tr("Number of peaks used to generate the mountain's profile.")},
        {QStringLiteral("boulder_count"), GeneratorDialog::tr("Number of central boulders in the clump, including its largest boulder.")},
        {QStringLiteral("boulder_spread"), GeneratorDialog::tr("How far apart the central boulders are placed. Higher values spread the clump out.")},
        {QStringLiteral("boulder_min_scale"), GeneratorDialog::tr("Minimum size of a secondary boulder as a fraction of the largest boulder's envelope.")},
        {QStringLiteral("boulder_max_scale"), GeneratorDialog::tr("Maximum size of a secondary boulder as a fraction of the largest boulder's envelope.")},
        {QStringLiteral("scatter_count"), GeneratorDialog::tr("Number of smaller rocks scattered around the central clump. Zero leaves only its boulders.")},
        {QStringLiteral("scatter_min_size"), GeneratorDialog::tr("Smallest diameter in meters for a scattered rock.")},
        {QStringLiteral("scatter_max_size"), GeneratorDialog::tr("Largest diameter in meters for a scattered rock.")},
        {QStringLiteral("scatter_min_distance"), GeneratorDialog::tr("Shortest distance in meters between the clump center and a scattered rock's center.")},
        {QStringLiteral("scatter_max_distance"), GeneratorDialog::tr("Farthest distance in meters between the clump center and a scattered rock's center.")},
        {QStringLiteral("scatter_arc"), GeneratorDialog::tr("Angle in degrees over which rocks are scattered. 360 covers a full circle.")},
        {QStringLiteral("scatter_direction"), GeneratorDialog::tr("Rotation in degrees of the center of the scatter arc around the clump.")},
        {QStringLiteral("scatter_regularity"), GeneratorDialog::tr("How evenly the rocks are spaced around the scatter arc. Values closer to 1 give more regular spacing.")},
    };
    return descriptions.value(key);
}

}

GeneratorDialog::GeneratorDialog(const WorkspacePaths &paths, const QString &kind, QWidget *parent,
        const QString &assetPath) :
        QDialog(parent), paths_(paths), kind_(kind), assetPath_(assetPath) {
    const bool inspection = isInspection();
    setWindowTitle(inspection ? tr("Object Preview") : tr("Mountain Generator"));
    setObjectName(inspection ? QStringLiteral("assetInspectionDialog") : QStringLiteral("mountainGeneratorDialog"));
    setWindowFlag(Qt::WindowMinMaxButtonsHint);
    setWindowModality(Qt::NonModal);
    setMinimumSize(720, 490);
    resize(1060, 685);

    auto *layout = new QVBoxLayout(this);
    previewToolbar_ = new QWidget(this);
    previewToolbar_->setObjectName(QStringLiteral("generatorRenderToolbar"));
    auto *previewLayout = new QVBoxLayout(previewToolbar_);
    previewLayout->setContentsMargins(0, 0, 0, 0);
    auto *viewportToolbar = new QHBoxLayout;
    if (!inspection) {
        viewportToolbar->addStretch();
    }
    auto *viewLabel = new QLabel(tr("View"), previewToolbar_);
    previewChannel_ = PreviewChannels::makePicker(previewToolbar_);
    viewLabel->setBuddy(previewChannel_);
    viewLabel->setToolTip(previewChannel_->toolTip());
    viewportToolbar->addWidget(viewLabel);
    viewportToolbar->addWidget(previewChannel_);
    if (inspection) {
        viewportToolbar->addStretch();
        reloadModel_ = new QPushButton(tr("Reload Model"), previewToolbar_);
        reloadModel_->setObjectName(QStringLiteral("inspectorReloadModel"));
        reloadModel_->setAutoDefault(false);
        reloadModel_->setToolTip(tr("Read the latest saved model and collision from disk while keeping the current view."));
        viewportToolbar->addWidget(reloadModel_);
        connect(reloadModel_, &QPushButton::clicked, this, [this] {
            pendingAsset_ = InspectionAsset{kind_, assetPath_, displayName_, true};
            dispatch();
            updateActions();
        });
    }
    reset_ = new QPushButton(tr("Reset View"), previewToolbar_);
    reset_->setObjectName(QStringLiteral("generatorResetView"));
    reset_->setAutoDefault(false);
    reset_->setToolTip(tr("Restore the preview camera's default angle and zoom for this asset."));
    viewportToolbar->addWidget(reset_);
    previewLayout->addLayout(viewportToolbar);
    connect(previewChannel_, &QComboBox::currentIndexChanged, this, [this] {
        if (ready_) {
            channelDirty_ = true;
            changeTimer_.start();
        }
    });
    previewSettings_ = new PreviewEnvironmentPanel(previewToolbar_);
    previewSettings_->setChangedCallback([this] { queueEnvironment(); });
    if (!inspection) {
        viewportToolbar->insertWidget(0, authoringSection(previewSettings_, QStringLiteral("generatorLighting"),
                tr("Lighting and Weather"), tr("Show preview weather, time and lighting controls.")));
    }
    previewLayout->addWidget(previewSettings_);
    if (inspection) {
        buildInspection(*layout);
    }

    if (!inspection) {
        layout->addWidget(previewToolbar_);
        auto *splitter = new QSplitter(Qt::Horizontal, this);
        splitter->setObjectName(QStringLiteral("generatorSplitter"));
        splitter->setChildrenCollapsible(false);
        layout->addWidget(splitter, 1);
        auto *scroll = new QScrollArea(splitter);
        scroll->setObjectName(QStringLiteral("generatorSidebar"));
        scroll->setWidgetResizable(true);
        scroll->setMinimumWidth(320);
        scroll->setFrameShape(QFrame::NoFrame);
        auto *sidebar = new QWidget(scroll);
        auto *sidebarLayout = new QVBoxLayout(sidebar);
        sidebarLayout->setContentsMargins(6, 6, 6, 6);
        scroll->setWidget(sidebar);
        controls_ = new QWidget(sidebar);
        sidebarLayout->addWidget(controls_);
        auto *settings = new QVBoxLayout(controls_);
        settings->setContentsMargins(0, 0, 0, 0);
        auto *fields = new QFormLayout;
        fields->setRowWrapPolicy(QFormLayout::WrapLongRows);
        fields->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
        settings->addLayout(fields);
        const auto section = [this, settings](const QString &id, const QString &title, const QString &help,
                                     bool expanded, QToolButton **toggle = nullptr) {
            auto *panel = new QWidget(controls_);
            auto *form = new QFormLayout(panel);
            form->setContentsMargins(8, 0, 0, 0);
            form->setRowWrapPolicy(QFormLayout::WrapLongRows);
            form->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
            auto *header = authoringSection(panel, id, title, help, expanded);
            settings->addWidget(header, 0, Qt::AlignLeft);
            settings->addWidget(panel);
            if (toggle) {
                *toggle = header;
                header->hide();
            }
            return form;
        };
        preset_ = new QComboBox(controls_);
        preset_->setObjectName(QStringLiteral("generatorPreset"));
        preset_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
        preset_->setMinimumContentsLength(12);
        preset_->setToolTip(tr("Choose the kind of rock or mountain to generate. The preset supplies its starting dimensions and shape settings."));
        addField(*fields, tr("Preset"), *preset_);
        seed_ = new QSpinBox(controls_);
        seed_->setObjectName(QStringLiteral("generatorSeed"));
        seed_->setRange(1, 2147483647);
        seed_->setKeyboardTracking(false);
        seed_->setToolTip(tr("Reproduces the same procedural variation with the same seed and settings."));
        auto *seedControl = new QWidget(controls_);
        seedControl->setToolTip(seed_->toolTip());
        auto *seedRow = new QHBoxLayout(seedControl);
        seedRow->setContentsMargins(0, 0, 0, 0);
        auto *seedSlider = sliderFor(*seed_, controls_);
        seedSlider->setAccessibleName(tr("Seed"));
        seedRow->addWidget(seedSlider, 1);
        seed_->setMaximumWidth(104);
        seedRow->addWidget(seed_);
        auto *reroll = new QPushButton(tr("Reroll Seed"), controls_);
        reroll->setObjectName(QStringLiteral("generatorReroll"));
        reroll->setToolTip(tr("Choose a different random seed and update the preview with the current settings."));
        seedRow->addWidget(reroll);
        addField(*fields, tr("Seed"), *seedControl);
        connect(reroll, &QPushButton::clicked, this, [this] {
            const qint64 offset = 1LL + QRandomGenerator::global()->bounded(seed_->maximum() - 1);
            const qint64 next = (seed_->value() - 1LL + offset) % seed_->maximum();
            seed_->setValue(static_cast<int>(next + 1));
        });
        connect(seed_, &QSpinBox::valueChanged, this, &GeneratorDialog::queuePreview);
        connect(preset_, &QComboBox::currentIndexChanged, this, &GeneratorDialog::applyPreset);

        const auto connectNumber = [this](QDoubleSpinBox *field) {
            connect(field, &QDoubleSpinBox::valueChanged, this, &GeneratorDialog::queuePreview);
        };
        const QString axes[] = {tr("Width (X)"), tr("Height (Y)"), tr("Depth (Z)")};
        const QString dimensions[] = {
            tr("Target width of the formation along the local X axis in meters."),
            tr("Target height of the formation along the local Y axis in meters."),
            tr("Target depth of the formation along the local Z axis in meters."),
        };
        for (size_t index = 0; index < dimensions_.size(); ++index) {
            dimensions_[index] = number(controls_, 0.05, 20000, 0.1, 100, QStringLiteral(" m"));
            dimensions_[index]->setToolTip(dimensions[index]);
        }
        dimensionLink_ = AxisLink::create({dimensions_[0], dimensions_[1], dimensions_[2]}, controls_, [this](bool linkedEdit) {
            dimensionsEditedTogether_ |= linkedEdit;
            queuePreview();
        });
        dimensionLink_->setObjectName(QStringLiteral("generatorLinkDimensions"));
        fields = section(QStringLiteral("generatorSizeSection"), tr("Dimensions"),
                         tr("Show the local X, Y and Z dimensions and their proportional link."), true);
        addField(*fields, tr("Proportions"), *dimensionLink_);
        for (size_t index = 0; index < dimensions_.size(); ++index) {
            addSliderField(*fields, axes[index], *dimensions_[index]);
        }
        shape_ = section(QStringLiteral("generatorShapeSection"), tr("Shape and Layout"),
                         tr("Show shape controls for the selected preset."), true);
        detail_ = section(QStringLiteral("generatorDetailSection"), tr("Surface and Erosion"),
                          tr("Show erosion, weathering and surface detail for this preset."), false, &detailToggle_);
        scatter_ = section(QStringLiteral("generatorScatterSection"), tr("Scatter"),
                           tr("Show small rock count, size and distribution around the primary formation."), false, &scatterToggle_);
        fields = section(QStringLiteral("generatorMeshSection"), tr("Mesh and Collision"),
                         tr("Show mesh resolution, texture density and collision settings."), false);
        resolution_ = new QSpinBox(controls_);
        resolution_->setRange(16, 384);
        resolution_->setKeyboardTracking(false);
        resolution_->setToolTip(tr("Sampling resolution of the generated mesh. Higher values preserve smaller features and increase geometry cost."));
        auto *resolutionRow = new QWidget(controls_);
        auto *resolutionLayout = new QHBoxLayout(resolutionRow);
        resolutionLayout->setContentsMargins(0, 0, 0, 0);
        resolutionSlider_ = sliderFor(*resolution_, resolutionRow);
        resolutionSlider_->setAccessibleName(tr("Resolution"));
        resolutionLayout->addWidget(resolutionSlider_, 1);
        resolutionLayout->addWidget(resolution_);
        resolutionRow->setToolTip(resolution_->toolTip());
        addField(*fields, tr("Resolution"), *resolutionRow);
        connect(resolution_, &QSpinBox::valueChanged, this, &GeneratorDialog::queuePreview);
        textureDensity_ = number(controls_, 0, 8192, 1, 0, tr(" tex/m"));
        textureDensity_->setToolTip(tr("Target texture density in texels per meter. Zero uses the material's original density."));
        addSliderField(*fields, tr("Texture Density"), *textureDensity_);
        connectNumber(textureDensity_);
        collision_ = new QCheckBox(tr("Generate Collision"), controls_);
        collision_->setToolTip(tr("Build static collision from the generated rock mesh when saving a Godot scene."));
        fields->addRow(collision_);
        connect(collision_, &QCheckBox::toggled, this, &GeneratorDialog::queuePreview);
        sidebarLayout->addStretch();
        integratedPreview_ = new PreviewViewport(splitter);
        integratedPreview_->setObjectName(QStringLiteral("generatorPreview"));
        integratedPreview_->setToolTip(tr("Middle-drag to orbit. Shift+middle-drag pans. Ctrl+middle-drag or scroll zooms. "
                "Right-drag looks around. W, A, S and D move. Q and E lower or raise the camera. Shift+right-drag rotates the light."));
        integratedPreview_->installEventFilter(this);
        integratedPreview_->setMinimumSize(360, 330);
        splitter->setStretchFactor(0, 0);
        splitter->setStretchFactor(1, 1);
        splitter->setSizes({355, 685});
    }

    status_ = new QLabel(tr("Starting Godot renderer…"), this);
    status_->setObjectName(QStringLiteral("generatorStatus"));
    status_->setWordWrap(true);
    if (inspection) {
        auto *buttons = new QHBoxLayout;
        buttons->addWidget(status_, 1);
        auto *close = new QPushButton(tr("Close"), this);
        close->setAutoDefault(false);
        close->setToolTip(tr("Close this object inspector."));
        buttons->addWidget(close);
        layout->addLayout(buttons);
        connect(close, &QPushButton::clicked, this, &QDialog::reject);
    } else {
        auto *buttons = new QHBoxLayout;
        buttons->addWidget(status_, 1);
        save_ = new QPushButton(tr("Save Asset…"), this);
        save_->setObjectName(QStringLiteral("generatorSave"));
        save_->setToolTip(tr("Save the current formation as a new Godot scene (.tscn) or mesh resource (.res)."));
        buttons->addWidget(save_);
        connect(save_, &QPushButton::clicked, this, &GeneratorDialog::saveAsset);
        auto *close = new QPushButton(tr("Close"), this);
        close->setToolTip(tr("Close the preview and discard any unsaved generator settings."));
        buttons->addWidget(close);
        layout->addLayout(buttons);
        connect(close, &QPushButton::clicked, this, &QDialog::reject);
    }
    connect(reset_, &QPushButton::clicked, this, [this] {
        resetPending_ = true;
        dispatch();
    });
    updateActions();
    Appearance::applyTitleBarTheme(*this);

    pollTimer_.setInterval(55);
    connect(&pollTimer_, &QTimer::timeout, this, &GeneratorDialog::poll);
    changeTimer_.setSingleShot(true);
    changeTimer_.setInterval(175);
    connect(&changeTimer_, &QTimer::timeout, this, &GeneratorDialog::dispatch);
    timeout_.setSingleShot(true);
    timeout_.setInterval(60000);
    connect(&timeout_, &QTimer::timeout, this, [this] {
        fail(tr("Godot preview timed out."));
    });
    connect(&process_, &QProcess::readyReadStandardError, this, [this] {
        diagnostics_.append(process_.readAllStandardError());
        diagnostics_ = diagnostics_.right(3000);
    });
    connect(&process_, &QProcess::readyReadStandardOutput, this, [this] {
        process_.readAllStandardOutput();
    });
    connect(&process_, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart) {
            fail(tr("Could not start Godot: %1").arg(process_.errorString()));
        }
    });
    connect(&process_, &QProcess::finished, this, [this](int exitCode) {
        if (!failed_) {
            fail(tr("Godot preview exited (code %1).").arg(exitCode));
        }
    });
    QTimer::singleShot(0, this, &GeneratorDialog::start);
}

GeneratorDialog::~GeneratorDialog() {
    process_.disconnect(this);
    if (process_.state() == QProcess::NotRunning) {
        return;
    }
    if (ready_ && !failed_) {
        QSaveFile request(job_->filePath(QStringLiteral("request.json")));
        const QJsonObject close{{QStringLiteral("id"), static_cast<qint64>(++requestId_)},
                                {QStringLiteral("action"), QStringLiteral("close")}};
        const QByteArray json = QJsonDocument(close).toJson(QJsonDocument::Compact);
        if (request.open(QIODevice::WriteOnly) && request.write(json) == json.size() &&
                request.commit() && process_.waitForFinished(300)) {
            return;
        }
    }
    // The parent HWND must remain valid until the renderer exits.
    process_.kill();
    process_.waitForFinished(2000);
}

bool GeneratorDialog::isSaving() const {
    return collisionSaving_ || (!failed_ && runningAction_ == QStringLiteral("save"));
}

void GeneratorDialog::saveChanges(SaveResult done) {
    if (isSaving()) {
        saveResults_.append(std::move(done));
    } else {
        done(true, {});
    }
}

void GeneratorDialog::completePublication(bool ok, const QString &error) {
    const auto results = std::exchange(saveResults_, {});
    const auto message = ok ? QString{} : (error.isEmpty() ? tr("The asset could not be saved.") : error);
    for (const auto &done : results) {
        done(ok, message);
    }
}

void GeneratorDialog::reject() {
    if (isSaving()) {
        status_->setText(tr("Saving asset…"));
        return;
    }
    QDialog::reject();
}

bool GeneratorDialog::event(QEvent *event) {
    const bool handled = QDialog::event(event);
    if (integratedPreview_ && (event->type() == QEvent::Move || event->type() == QEvent::Show ||
            event->type() == QEvent::Hide || event->type() == QEvent::WindowStateChange)) {
        syncPreviewWindow();
    }
    return handled;
}

bool GeneratorDialog::eventFilter(QObject *watched, QEvent *event) {
    if (watched == integratedPreview_ && (event->type() == QEvent::Move || event->type() == QEvent::Resize)) {
        syncPreviewWindow();
    }
    return QDialog::eventFilter(watched, event);
}

bool GeneratorDialog::isInspection() const {
    return kind_ == QStringLiteral("vegetation") || kind_ == QStringLiteral("model");
}

void GeneratorDialog::buildInspection(QVBoxLayout &layout) {
    auto *splitter = new QSplitter(Qt::Horizontal, this);
    splitter->setObjectName(QStringLiteral("assetInspectorSplitter"));
    splitter->setChildrenCollapsible(false);
    layout.addWidget(splitter, 1);
    auto *scroll = new QScrollArea(splitter);
    scroll->setWidgetResizable(true);
    scroll->setMinimumWidth(310);
    auto *sidebar = new QWidget(scroll);
    scroll->setWidget(sidebar);
    auto *fields = new QVBoxLayout(sidebar);
    fields->setContentsMargins(6, 6, 6, 6);

    auto *properties = new QGroupBox(tr("Model"), sidebar);
    auto *summary = new QFormLayout(properties);
    const auto modelValue = [&](const QString &title, const QString &help) {
        auto *value = new QLabel(QStringLiteral("—"), properties);
        value->setWordWrap(true);
        value->setTextFormat(Qt::PlainText);
        value->setTextInteractionFlags(Qt::TextSelectableByMouse);
        value->setToolTip(help);
        addField(*summary, title, *value);
        return value;
    };
    assetName_ = modelValue(tr("Name"), tr("Display name of the selected project object."));
    assetType_ = modelValue(tr("Resource Type"), tr("Native Godot resource type of the selected project object."));
    assetMeshes_ = modelValue(tr("Meshes"), tr("Number of visible mesh instances in the loaded model."));
    assetCollisions_ = modelValue(tr("Collision Shapes"), tr("Number of actual collision shapes on the loaded scene."));
    assetName_->setText(QFileInfo(assetPath_).completeBaseName());
    fields->addWidget(properties);

    auto *collision = new QGroupBox(tr("Collision"), sidebar);
    auto *collisionLayout = new QFormLayout(collision);
    collisionShape_ = new QComboBox(collision);
    collisionShape_->setObjectName(QStringLiteral("inspectorCollisionShape"));
    collisionShape_->addItem(tr("Box"), QStringLiteral("box"));
    collisionShape_->addItem(tr("Convex Hull"), QStringLiteral("convex"));
    collisionShape_->addItem(tr("Triangle Mesh"), QStringLiteral("trimesh"));
    collisionShape_->setCurrentIndex(1);
    collisionShape_->setToolTip(tr("Box uses bounding boxes. Convex Hull follows the shape's exterior. "
                                   "Triangle Mesh follows static geometry including concave surfaces."));
    addField(*collisionLayout, tr("Shape"), *collisionShape_);
    showCollision_ = new QCheckBox(tr("Show Collision"), collision);
    showCollision_->setObjectName(QStringLiteral("inspectorShowCollision"));
    showCollision_->setToolTip(tr("Draw active collision shapes from the loaded model in teal."));
    collisionLayout->addRow(showCollision_);
    connect(showCollision_, &QCheckBox::toggled, this, [this] {
        collisionDisplayDirty_ = true;
        dispatch();
    });
    generateCollision_ = new QPushButton(tr("Generate Collision"), collision);
    generateCollision_->setObjectName(QStringLiteral("inspectorGenerateCollision"));
    generateCollision_->setAutoDefault(false);
    generateCollision_->setToolTip(tr("Generate and save collisions of the selected type for this scene. "
                                      "Existing authored collision shapes are preserved."));
    removeCollision_ = new QPushButton(tr("Remove Collision"), collision);
    removeCollision_->setObjectName(QStringLiteral("inspectorRemoveCollision"));
    removeCollision_->setAutoDefault(false);
    restoreCollision_ = new QPushButton(tr("Restore Authored Collision"), collision);
    restoreCollision_->setObjectName(QStringLiteral("inspectorRestoreCollision"));
    restoreCollision_->setAutoDefault(false);
    restoreCollision_->setToolTip(tr("Save the scene with its previously disabled authored collision enabled again."));
    collisionLayout->addRow(generateCollision_);
    collisionLayout->addRow(removeCollision_);
    collisionLayout->addRow(restoreCollision_);
    connect(generateCollision_, &QPushButton::clicked, this, [this] { saveCollision(QStringLiteral("generate")); });
    connect(removeCollision_, &QPushButton::clicked, this, [this] {
        if (managedCollisions_ > 0) {
            saveCollision(QStringLiteral("remove"));
        } else {
            if (QMessageBox::question(this, tr("Disable Authored Collision"),
                    tr("Disable and save the authored collision on %1? You can restore it later.").arg(displayName_),
                    QMessageBox::Yes | QMessageBox::No, QMessageBox::No) == QMessageBox::Yes) {
                saveCollision(QStringLiteral("disable_authored"));
            }
        }
    });
    connect(restoreCollision_, &QPushButton::clicked, this, [this] { saveCollision(QStringLiteral("restore_authored")); });
    collisionStatus_ = new QLabel(collision);
    collisionStatus_->setWordWrap(true);
    collisionStatus_->setTextFormat(Qt::PlainText);
    collisionLayout->addRow(collisionStatus_);
    fields->addWidget(collision);

    fields->addStretch();
    auto *previewPane = new QWidget(splitter);
    auto *previewPaneLayout = new QVBoxLayout(previewPane);
    previewPaneLayout->setContentsMargins(0, 0, 0, 0);
    previewPaneLayout->addWidget(previewToolbar_);
    integratedPreview_ = new PreviewViewport(previewPane);
    integratedPreview_->setObjectName(QStringLiteral("assetInspectionPreview"));
    integratedPreview_->setMinimumSize(360, 330);
    integratedPreview_->setToolTip(tr("Middle-drag to orbit. Shift+middle-drag pans. Ctrl+middle-drag or scroll zooms. "
            "Right-drag looks around. W, A, S and D move. Q and E lower or raise the camera. Shift+right-drag rotates the light."));
    integratedPreview_->installEventFilter(this);
    previewPaneLayout->addWidget(integratedPreview_, 1);
    splitter->setStretchFactor(0, 0);
    splitter->setStretchFactor(1, 1);
    splitter->setSizes({330, 710});
}

void GeneratorDialog::updateAssetInfo(const QJsonObject &result) {
    const QString loaded = result.value(QStringLiteral("asset_path")).toString();
    const QString type = result.value(QStringLiteral("asset_type")).toString();
    if (loaded.isEmpty() || loaded != assetPath_) {
        return;
    }
    const QString name = displayName_.isEmpty() ? QFileInfo(loaded).completeBaseName() : displayName_;
    setWindowTitle(tr("Object Preview — %1").arg(name));
    assetName_->setText(name);
    assetName_->setToolTip(tr("Project model path: %1").arg(loaded));
    assetType_->setText(type);
    assetMeshes_->setText(QString::number(result.value(QStringLiteral("mesh_count")).toInt()));
    assetCollisions_->setText(QString::number(result.value(QStringLiteral("collision_count")).toInt()));
}

void GeneratorDialog::updateCollisionState(const QJsonObject &result) {
    const bool ok = result.value(QStringLiteral("ok")).toBool();
    collisionEditable_ = ok && result.value(QStringLiteral("editable")).toBool();
    collisionRevision_ = result.value(QStringLiteral("revision")).toString();
    collisionMeshes_ = result.value(QStringLiteral("mesh_count")).toInt();
    managedCollisions_ = result.value(QStringLiteral("managed_count")).toInt();
    authoredCollisions_ = result.value(QStringLiteral("custom_count")).toInt();
    disabledCollisions_ = result.value(QStringLiteral("disabled_count")).toInt();
    inheritedCollisions_ = result.value(QStringLiteral("inherited_count")).toInt();
    if (!collisionEditable_) {
        collisionStatus_->setText(result.value(ok ? QStringLiteral("reason") : QStringLiteral("error"))
                .toString(tr("This model's collision is read-only.")));
        return;
    }
    QStringList counts;
    counts << tr("%1 generated").arg(managedCollisions_) << tr("%1 authored").arg(authoredCollisions_);
    if (disabledCollisions_ > 0) {
        counts << tr("%1 disabled").arg(disabledCollisions_);
    }
    if (inheritedCollisions_ > 0) {
        counts << tr("%1 inherited").arg(inheritedCollisions_);
    }
    collisionStatus_->setText(counts.join(QStringLiteral(" · ")));
}

void GeneratorDialog::saveCollision(const QString &operation) {
    if (!collisionEditable_ || collisionRevision_.isEmpty() || collisionSaving_ ||
            pendingAsset_ || requestedAsset_) {
        return;
    }
    collisionSaving_ = true;
    collisionStatus_->setText(tr("Saving collision…"));
    updateActions();
    const InspectionAsset asset{kind_, assetPath_, displayName_, true};
    const QString before = collisionRevision_;
    collisionBridge_.submit(paths_, {{QStringLiteral("action"), QStringLiteral("static_collision_save")},
            {QStringLiteral("path"), asset.path}, {QStringLiteral("revision"), before}, {QStringLiteral("operation"), operation},
            {QStringLiteral("shape"), collisionShape_->currentData().toString()}}, [this, asset, before](const QJsonObject &result) {
        collisionSaving_ = false;
        const auto after = result.value(QStringLiteral("revision")).toString();
        const bool ok = result.value(QStringLiteral("ok")).toBool() && !after.isEmpty();
        if (!ok) {
            collisionStatus_->setText(result.value(QStringLiteral("error")).toString(tr("Could not save collision.")));
        } else {
            updateCollisionState(result);
            collisionStatus_->setText(tr("Collision saved."));
            if (assetSaved && !after.isEmpty() && after != before) {
                assetSaved(asset.path, before, after);
            }
            if (!pendingAsset_) {
                pendingAsset_ = asset;
            }
        }
        updateActions();
        dispatch();
        completePublication(ok, collisionStatus_->text());
    });
}

void GeneratorDialog::inspectAsset(const QString &kind, const QString &assetPath, const QString &displayName) {
    if (!isInspection() || (kind != QStringLiteral("vegetation") && kind != QStringLiteral("model")) || assetPath.isEmpty()) {
        return;
    }
    const QString name = displayName.isEmpty() ? QFileInfo(assetPath).completeBaseName() : displayName;
    if (!job_ && !failed_) {
        kind_ = kind;
        assetPath_ = assetPath;
        displayName_ = name;
        setWindowTitle(tr("Object Preview — %1").arg(name));
        assetName_->setText(name);
        return;
    }
    if (!requestedAsset_ && assetPath_ == assetPath && kind_ == kind && !collisionSaving_) {
        pendingAsset_.reset();
        displayName_ = name;
        setWindowTitle(tr("Object Preview — %1").arg(name));
        assetName_->setText(name);
        updateActions();
        return;
    }
    pendingAsset_ = InspectionAsset{kind, assetPath, name};
    changeTimer_.start();
    updateActions();
}

void GeneratorDialog::start() {
#ifndef Q_OS_WIN
    fail(tr("The embedded preview requires Windows."));
#else
    const QString script = QFileInfo(paths_.bridge).dir().filePath(QStringLiteral("generator_preview.gd"));
    if (!QFileInfo(script).isFile() || !QFileInfo(paths_.godot).isFile() ||
            !QFileInfo(QDir(paths_.project).filePath(QStringLiteral("project.godot"))).isFile()) {
        fail(tr("Open a project with the custom Godot executable and generator bridge."));
        return;
    }
    job_ = std::make_unique<QTemporaryDir>();
    if (!job_->isValid()) {
        fail(tr("Could not create the preview session directory."));
        return;
    }
    if (!previewSettings_->writeStartupEnvironment(QDir(job_->path()))) {
        fail(tr("Could not write the starting preview weather and time."));
        return;
    }
    PreviewViewport *viewport = integratedPreview_;
    syncPreviewWindow();
    const QRect bounds = viewport->screenBounds();
    const QSize size = bounds.size().expandedTo(QSize(64, 64));
    const QPoint launchPosition = bounds.topLeft() -
            QPoint(GetSystemMetrics(SM_XVIRTUALSCREEN), GetSystemMetrics(SM_YVIRTUALSCREEN));
    const QString handle = QString::number(static_cast<quintptr>(viewport->winId()));
    process_.setWorkingDirectory(paths_.project);
    process_.setProgram(paths_.godot);
    PreviewViewport::keepStartupHidden(process_);
    QStringList arguments{
        QStringLiteral("--path"), paths_.project,
        QStringLiteral("--rendering-method"), QStringLiteral("forward_plus"),
        QStringLiteral("--wid"), handle,
        QStringLiteral("--position"), QStringLiteral("%1,%2").arg(launchPosition.x()).arg(launchPosition.y()),
        QStringLiteral("--resolution"), QStringLiteral("%1x%2").arg(size.width()).arg(size.height()),
        QStringLiteral("--script"), script,
        QStringLiteral("--"), job_->path(), kind_
    };
    if (isInspection()) {
        arguments.append(assetPath_);
    }
    process_.setArguments(arguments);
    timeout_.start();
    pollTimer_.start();
    process_.start();
#endif
}

void GeneratorDialog::poll() {
    integratedPreview_->pollProjectSave(*job_);
    if (!ready_) {
        const QJsonObject result = readJson(job_->filePath(QStringLiteral("ready.json")));
        if (result.isEmpty()) {
            return;
        }
        timeout_.stop();
        if (!result.value(QStringLiteral("ok")).toBool()) {
            fail(result.value(QStringLiteral("error")).toString(tr("Godot could not prepare the preview.")));
            return;
        }
        bool validHandle = false;
        previewWindow_ = static_cast<quintptr>(result.value(QStringLiteral("window")).toString()
                .toULongLong(&validHandle));
        if (!validHandle || !previewWindow_) {
            fail(tr("Godot did not provide an embeddable preview window."));
            return;
        }
#ifdef Q_OS_WIN
        DWORD previewPid = 0;
        GetWindowThreadProcessId(reinterpret_cast<HWND>(previewWindow_), &previewPid);
        if (previewPid != process_.processId()) {
            previewWindow_ = 0;
            fail(tr("Godot returned a preview window from a different process."));
            return;
        }
#endif
        syncPreviewWindow();
        ready_ = true;
        modelRoot_ = result.value(QStringLiteral("model_root")).toString();
        previewSettings_->setWeatherCatalogue(result.value(QStringLiteral("weather_presets")).toArray());
        if (isInspection()) {
            // Apply global changes that happened while the worker was starting.
            environmentDirty_ = true;
            assetPath_ = result.value(QStringLiteral("asset_path")).toString();
            if (assetPath_.isEmpty()) {
                status_->setText(result.value(QStringLiteral("asset_error")).toString(tr("Select an object to inspect.")));
            } else {
                updateAssetInfo(result);
                updateCollisionState(result.value(QStringLiteral("collision_state")).toObject());
                status_->setText(tr("Middle-drag to orbit. Scroll to zoom. Right-drag to look around."));
            }
            updateActions();
            dispatch();
        } else {
            loadCatalogue(result.value(QStringLiteral("catalog")).toArray());
        }
        return;
    }
    syncPreviewWindow();
    const QJsonObject lighting = readJson(job_->filePath(QStringLiteral("lighting_input.json")));
    const qint64 lightingRevision = lighting.value(QStringLiteral("revision")).toInteger();
    if (lightingRevision > lightingRevision_) {
        lightingRevision_ = lightingRevision;
        previewSettings_->applyLightingSnapshot(lighting);
    }
    if (runningAction_.isEmpty()) {
        dispatch();
        return;
    }

    const QJsonObject result = readJson(job_->filePath(QStringLiteral("response.json")));
    if (static_cast<quint64>(result.value(QStringLiteral("id")).toInteger()) != requestId_) {
        return;
    }
    timeout_.stop();
    const QString completed = std::move(runningAction_);
    runningAction_.clear();
    const bool ok = result.value(QStringLiteral("ok")).toBool() &&
            (completed != QStringLiteral("save") || !result.value(QStringLiteral("path")).toString().isEmpty());
    if (completed == QStringLiteral("preview")) {
        canSave_ = ok;
    }
    if (completed == QStringLiteral("asset") && requestedAsset_) {
        if (ok) {
            const QString previous = assetPath_;
            kind_ = requestedAsset_->kind;
            assetPath_ = requestedAsset_->path;
            displayName_ = requestedAsset_->name;
            updateAssetInfo(result);
            updateCollisionState(result.value(QStringLiteral("collision_state")).toObject());
            if (previous != assetPath_) {
                status_->setText(tr("Middle-drag to orbit. Scroll to zoom. Right-drag to look around."));
            } else {
                status_->setText(tr("Model reloaded."));
            }
        }
        requestedAsset_.reset();
    }
    if (!ok) {
        status_->setText(result.value(QStringLiteral("error")).toString(tr("Godot could not complete the request.")));
    } else if (completed == QStringLiteral("save")) {
        status_->setText(result.value(QStringLiteral("message")).toString(tr("Asset saved.")));
    } else if (completed == QStringLiteral("preview")) {
        status_->setText(result.value(QStringLiteral("message")).toString(tr("Middle-drag to orbit. Scroll to zoom. Right-drag to look around.")));
    } else if (completed == QStringLiteral("environment") && (!isInspection() || !assetPath_.isEmpty())) {
        status_->setText(tr("Preview environment updated."));
    } else if (completed == QStringLiteral("channel")) {
        status_->setText(tr("Preview surface updated."));
    }
    updateActions();
    dispatch();
    if (completed == QStringLiteral("save")) {
        completePublication(ok, status_->text());
    }
}

void GeneratorDialog::syncPreviewWindow() {
    if (!integratedPreview_) {
        return;
    }
    const bool rendering = previewWindow_ ? integratedPreview_->syncNativeWindow(previewWindow_)
                                          : integratedPreview_->canPresent();
    if (!job_ || (publishedRendering_ && *publishedRendering_ == rendering)) {
        return;
    }
    QSaveFile file(job_->filePath(QStringLiteral("viewport_visibility.json")));
    const QByteArray json = rendering ? QByteArrayLiteral("{\"rendering\":true}")
                                      : QByteArrayLiteral("{\"rendering\":false}");
    if (file.open(QIODevice::WriteOnly) && file.write(json) == json.size() && file.commit()) {
        publishedRendering_ = rendering;
    }
}

void GeneratorDialog::loadCatalogue(const QJsonArray &catalogue) {
    if (catalogue.isEmpty()) {
        fail(tr("This project has no entries for this generator."));
        return;
    }
    catalogue_ = catalogue;
    {
        const QSignalBlocker block(preset_);
        addChoices(preset_, catalogue_);
    }
    seed_->setValue(catalogue_.first().toObject().value(QStringLiteral("defaults")).toObject()
            .value(QStringLiteral("seed")).toInt(1));
    applyPreset();
    updateActions();
}

void GeneratorDialog::applyPreset() {
    const int index = preset_->currentIndex();
    if (index < 0 || index >= catalogue_.size()) {
        return;
    }
    const QJsonObject entry = catalogue_.at(index).toObject();
    const QJsonObject defaults = entry.value(QStringLiteral("defaults")).toObject();
    const QJsonArray size = defaults.value(QStringLiteral("size")).toArray();
    const bool linkDimensions = dimensionLink_->isChecked();
    dimensionLink_->setChecked(false);
    for (size_t axis = 0; axis < dimensions_.size(); ++axis) {
        dimensions_[axis]->setValue(size.at(axis).toDouble(100));
    }
    dimensionLink_->setChecked(linkDimensions);
    dimensionsEditedTogether_ = false;
    const int maximum = entry.value(QStringLiteral("kind")).toString() == QStringLiteral("rock") ? 64 : 384;
    resolution_->setMaximum(maximum);
    resolutionSlider_->setMaximum(maximum);
    resolutionSlider_->setPageStep(qMax(1, (maximum - resolution_->minimum()) / 10));
    resolution_->setValue(defaults.value(QStringLiteral("resolution")).toInt(128));
    parameters_.clear();
    for (auto *form : {shape_, detail_, scatter_}) {
        while (form->rowCount() > 0) {
            form->removeRow(0);
        }
    }
    static const QStringList surfaceKeys{
        QStringLiteral("ruggedness"), QStringLiteral("detail_scale"), QStringLiteral("erosion"),
        QStringLiteral("erosion_scale"), QStringLiteral("erosion_duration"), QStringLiteral("deposition"),
        QStringLiteral("deposit_angle"), QStringLiteral("rock_softness"), QStringLiteral("top_roughness")
    };
    const QJsonObject ranges = entry.value(QStringLiteral("ranges")).toObject();
    for (auto it = defaults.begin(); it != defaults.end(); ++it) {
        const QString key = it.key();
        if (!it.value().isDouble() || key == QStringLiteral("seed") ||
                key == QStringLiteral("resolution") || key == QStringLiteral("texture_density")) {
            continue;
        }
        NativeRange range = mountainRange(key);
        const QJsonArray specified = ranges.value(key).toArray();
        if (specified.size() == 3) {
            range = {specified.at(0).toDouble(), specified.at(1).toDouble(), specified.at(2).toDouble()};
        }
        auto *field = number(controls_, range.minimum, range.maximum, range.step, it.value().toDouble());
        field->setObjectName(QStringLiteral("generatorParameter_") + key);
        const QString tooltip = mountainTooltip(key);
        field->setToolTip(tooltip.isEmpty() ? tr("Adjust %1 for the selected formation preset.").arg(parameterLabel(key).toLower()) : tooltip);
        parameters_.insert(key, field);
        auto *form = key.startsWith(QStringLiteral("scatter_")) ? scatter_ :
                (surfaceKeys.contains(key) ? detail_ : shape_);
        addSliderField(*form, parameterLabel(key), *field);
        connect(field, &QDoubleSpinBox::valueChanged, this, &GeneratorDialog::queuePreview);
    }
    const auto syncSection = [](QFormLayout *form, QToolButton *toggle) {
        toggle->setVisible(form->rowCount() > 0);
        form->parentWidget()->setVisible(form->rowCount() > 0 && toggle->isChecked());
    };
    syncSection(detail_, detailToggle_);
    syncSection(scatter_, scatterToggle_);
    queuePreview();
}

void GeneratorDialog::queuePreview() {
    if (!ready_) {
        return;
    }
    previewDirty_ = true;
    changeTimer_.start();
    updateActions();
}

void GeneratorDialog::queueEnvironment() {
    if (ready_) {
        environmentDirty_ = true;
        if (!changeTimer_.isActive()) {
            changeTimer_.start();
        }
    }
}

void GeneratorDialog::dispatch() {
    if (!ready_ || failed_ || collisionSaving_ || !runningAction_.isEmpty() || changeTimer_.isActive()) {
        return;
    }
    if (pendingAsset_) {
        requestedAsset_ = std::move(pendingAsset_);
        pendingAsset_.reset();
        submit(QStringLiteral("asset"));
    } else if (collisionDisplayDirty_) {
        collisionDisplayDirty_ = false;
        submit(QStringLiteral("collision"));
    } else if (previewDirty_) {
        previewDirty_ = false;
        environmentDirty_ = false;
        channelDirty_ = false;
        submit(QStringLiteral("preview"));
    } else if (channelDirty_) {
        channelDirty_ = false;
        submit(QStringLiteral("channel"));
    } else if (environmentDirty_) {
        environmentDirty_ = false;
        submit(QStringLiteral("environment"));
    } else if (resetPending_) {
        resetPending_ = false;
        submit(QStringLiteral("reset_camera"));
    }
}

void GeneratorDialog::submit(const QString &action, const QString &path) {
    ++requestId_;
    QJsonObject request{
        {QStringLiteral("action"), action},
        {QStringLiteral("id"), static_cast<qint64>(requestId_)},
        {QStringLiteral("options"), options()},
        {QStringLiteral("environment"), previewSettings_->environment()},
        {QStringLiteral("channel"), PreviewChannels::currentChannel(*previewChannel_)}
    };
    if (!path.isEmpty()) {
        request.insert(QStringLiteral("path"), path);
    }
    if (action == QStringLiteral("asset") && requestedAsset_) {
        request.insert(QStringLiteral("kind"), requestedAsset_->kind);
        request.insert(QStringLiteral("path"), requestedAsset_->path);
        request.insert(QStringLiteral("reload"), requestedAsset_->reload);
    } else if (action == QStringLiteral("collision")) {
        request.insert(QStringLiteral("visible"), showCollision_->isChecked());
    }
    QSaveFile file(job_->filePath(QStringLiteral("request.json")));
    const QByteArray json = QJsonDocument(request).toJson(QJsonDocument::Compact);
    if (!file.open(QIODevice::WriteOnly) || file.write(json) != json.size() || !file.commit()) {
        fail(tr("Could not send settings to Godot."));
        return;
    }
    runningAction_ = action;
    timeout_.start();
    if (action == QStringLiteral("save")) {
        status_->setText(tr("Saving asset…"));
    } else if (action == QStringLiteral("preview")) {
        status_->setText(tr("Generating preview…"));
    } else if (action == QStringLiteral("asset")) {
        status_->setText(tr("Opening %1…").arg(requestedAsset_->name));
    }
    updateActions();
}

void GeneratorDialog::saveAsset() {
    if (!save_->isEnabled()) {
        return;
    }
    const QDir project(paths_.project);
    const QString base = modelRoot_.startsWith(QStringLiteral("res://")) ? modelRoot_.mid(6) : QStringLiteral("models");
    const QString subdirectory = base + QStringLiteral("/environment/mountains");
    if (!project.mkpath(subdirectory)) {
        status_->setText(tr("Could not create the published mountain model folder."));
        return;
    }
    const QString id = preset_->currentData().toString().replace(u'-', u'_');
    const QString filename = QStringLiteral("%1_%2").arg(id).arg(seed_->value());
    const QString sceneFilter = tr("Godot Scene (*.tscn)");
    const QString alternateFilter = tr("ArrayMesh (*.res)");
    const QString alternateExtension = QStringLiteral("res");
    QString selectedFilter = sceneFilter;
    QString path = QFileDialog::getSaveFileName(this, tr("Save Generated Asset"),
            project.filePath(subdirectory + u'/' + filename), sceneFilter + QStringLiteral(";;") + alternateFilter,
            &selectedFilter, QFileDialog::DontConfirmOverwrite);
    if (path.isEmpty()) {
        return;
    }
    if (QFileInfo(path).suffix().isEmpty()) {
        path += u'.' + (selectedFilter == alternateFilter ? alternateExtension : QStringLiteral("tscn"));
    }
    const QString relative = project.relativeFilePath(path);
    const QString extension = QFileInfo(relative).suffix().toLower();
    if (QDir::isAbsolutePath(relative) || relative == QStringLiteral("..") || relative.startsWith(QStringLiteral("../")) ||
            (extension != QStringLiteral("tscn") && extension != alternateExtension)) {
        QMessageBox::warning(this, tr("Save Generated Asset"),
                tr("Choose a .tscn or .%1 file inside the current project.").arg(alternateExtension));
        return;
    }
    if (QFileInfo::exists(path)) {
        QMessageBox::warning(this, tr("Save Generated Asset"), tr("Choose a new file name. That asset already exists."));
        return;
    }
    submit(QStringLiteral("save"), QStringLiteral("res://") + relative);
}

void GeneratorDialog::updateActions() {
    const bool active = ready_ && !failed_;
    if (controls_) {
        controls_->setEnabled(active);
        save_->setEnabled(active && canSave_ && !previewDirty_ && runningAction_.isEmpty());
    }
    previewSettings_->setEnabled(active);
    previewChannel_->setEnabled(active);
    reset_->setEnabled(active);
    if (isInspection()) {
        const bool present = active && !assetPath_.isEmpty();
        const bool stable = present && !collisionSaving_ && !pendingAsset_ && !requestedAsset_;
        const bool editable = stable && collisionEditable_ && !collisionRevision_.isEmpty();
        reloadModel_->setEnabled(stable);
        const bool canGenerate = editable && collisionMeshes_ > 0 && authoredCollisions_ == 0 && inheritedCollisions_ == 0;
        showCollision_->setEnabled(present);
        collisionShape_->setEnabled(canGenerate);
        generateCollision_->setEnabled(canGenerate);
        removeCollision_->setText(managedCollisions_ == 0 && authoredCollisions_ > 0
                ? tr("Disable Authored Collision…") : tr("Remove Collision"));
        removeCollision_->setToolTip(managedCollisions_ == 0 && authoredCollisions_ > 0
                ? tr("Disable the local authored collision in the saved scene. It can be restored later.")
                : tr("Remove and save the collision shapes generated by the Creation Kit."));
        removeCollision_->setEnabled(editable && (managedCollisions_ > 0 || authoredCollisions_ > 0));
        restoreCollision_->setVisible(disabledCollisions_ > 0);
        restoreCollision_->setEnabled(editable && managedCollisions_ == 0);
    }
}

void GeneratorDialog::fail(const QString &message) {
    WarningsWindow::reportError(this, tr("Asset Preview"), assetPath_, (message + "\n" + QString::fromUtf8(diagnostics_)).trimmed());
    const bool savingAsset = !failed_ && runningAction_ == QStringLiteral("save");
    failed_ = true;
    pollTimer_.stop();
    changeTimer_.stop();
    timeout_.stop();
    previewWindow_ = 0;
    syncPreviewWindow();
    if (process_.state() != QProcess::NotRunning) {
        process_.kill();
    }
    const QString details = QString::fromUtf8(diagnostics_).trimmed();
    status_->setText(details.isEmpty() ? message : message + QStringLiteral("\n") + details.right(350));
    updateActions();
    if (savingAsset) {
        completePublication(false, status_->text());
    }
}

QJsonObject GeneratorDialog::options() const {
    if (!preset_) {
        return {};
    }
    QJsonObject result{{QStringLiteral("seed"), seed_->value()}};
    result.insert(QStringLiteral("preset"), preset_->currentData().toString());
    const QJsonObject defaults = catalogue_.at(preset_->currentIndex()).toObject().value(QStringLiteral("defaults")).toObject();
    const QJsonArray size = defaults.value(QStringLiteral("size")).toArray();
    result.insert(QStringLiteral("size"), QJsonArray{
        generatorValue(*dimensions_[0], dimensionsEditedTogether_ ? QJsonValue{} : size.at(0)),
        generatorValue(*dimensions_[1], dimensionsEditedTogether_ ? QJsonValue{} : size.at(1)),
        generatorValue(*dimensions_[2], dimensionsEditedTogether_ ? QJsonValue{} : size.at(2))
    });
    result.insert(QStringLiteral("resolution"), resolution_->value());
    result.insert(QStringLiteral("texture_density"), textureDensity_->value());
    result.insert(QStringLiteral("generate_collision"), collision_->isChecked());
    for (auto it = parameters_.cbegin(); it != parameters_.cend(); ++it) {
        result.insert(it.key(), generatorValue(*it.value(), defaults.value(it.key())));
    }
    return result;
}

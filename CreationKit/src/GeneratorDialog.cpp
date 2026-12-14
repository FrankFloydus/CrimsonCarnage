#include "GeneratorDialog.h"
#include "WarningsWindow.h"
#include "AuthoringSection.h"
#include "AssetReferenceDrop.h"

#include "Appearance.h"
#include "AuthoringNumberBox.h"
#include "AxisLink.h"
#include "PreviewChannelPicker.h"
#include "PreviewEnvironmentPanel.h"
#include "PreviewViewport.h"
#include "MaterialStackPane.h"
#include "MaterialRecipes.h"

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
#include <QLineEdit>
#include <QMessageBox>
#include <QPushButton>
#include <QRandomGenerator>
#include <QRegularExpression>
#include <QSaveFile>
#include <QScopedValueRollback>
#include <QScrollArea>
#include <QSignalBlocker>
#include <QSlider>
#include <QSpinBox>
#include <QSplitter>
#include <QTabWidget>
#include <QTabBar>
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
    value.setButtonSymbols(QAbstractSpinBox::NoButtons);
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
        const QString &assetPath, const QString &surface) :
        QDialog(parent), paths_(paths), kind_(kind), assetPath_(assetPath), targetSlot_(surface) {
    const bool inspection = isInspection();
    setWindowTitle(inspection ? tr("Object Preview") : tr("Mountain Generator"));
    setObjectName(inspection ? QStringLiteral("assetInspectionDialog") : QStringLiteral("mountainGeneratorDialog"));
    if (targetSlot_.isEmpty()) setWindowFlag(Qt::WindowMinMaxButtonsHint);
    else setWindowFlags(Qt::Widget);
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
        reloadModel_ = new QToolButton(previewToolbar_);
        reloadModel_->setObjectName(QStringLiteral("inspectorReloadModel"));
        Appearance::iconButton(reloadModel_,"Refresh",tr("Reload Model"));
        reloadModel_->setToolTip(tr("Read the latest saved model and collision from disk while keeping the current view."));
        viewportToolbar->addWidget(reloadModel_);
        connect(reloadModel_, &QToolButton::clicked, this, [this] {
            if (hasUnsavedChanges() && QMessageBox::question(this, tr("Reload Model"),
                    tr("Discard the unsaved material changes and reload the model?"),
                    QMessageBox::Discard | QMessageBox::Cancel, QMessageBox::Cancel) != QMessageBox::Discard) {
                return;
            }
            materialDraft_ = {};
            materialDraftDirty_ = false;
            materialStack_->discard();
            pendingAsset_ = InspectionAsset{kind_, assetPath_, displayName_, true};
            dispatch();
            updateActions();
        });
    }
    reset_ = new QToolButton(previewToolbar_);
    reset_->setObjectName(QStringLiteral("generatorResetView"));
    Appearance::iconButton(reset_,"MapFit",tr("Reset View"));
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
        // The channel picker is inactive when the layer view owns shading.
        // Reuse that row for lighting and the camera controls.
        buildInspection(*layout);
        connect(inspectorTabs_, &QTabWidget::currentChanged, this, [this,viewLabel,viewportToolbar,previewLayout] {
            const bool painting = stackTabActive();
            viewLabel->setVisible(!painting);
            previewChannel_->setVisible(!painting);
            if (painting) {
                previewLayout->removeWidget(previewSettings_);
                viewportToolbar->insertWidget(0,previewSettings_,1);
            } else {
                viewportToolbar->removeWidget(previewSettings_);
                previewLayout->insertWidget(1,previewSettings_);
            }
        });
    }

    if (!inspection) {
        layout->addWidget(previewToolbar_);
        auto *splitter = new QSplitter(Qt::Horizontal, this);
        splitter->setObjectName(QStringLiteral("generatorSplitter"));
        splitter->setChildrenCollapsible(false);
        layout->addWidget(splitter, 1);
        inspectorTabs_ = new QTabWidget(splitter);
        inspectorTabs_->setObjectName(QStringLiteral("mountainAuthoringTabs"));
        inspectorTabs_->setMinimumWidth(320);
        auto *scroll = new QScrollArea(inspectorTabs_);
        inspectorTabs_->addTab(scroll, tr("Shape"));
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
        connect(seed_, &QSpinBox::valueChanged, this, [this] {
        if (assetFilename_) {
            assetFilename_->setPlaceholderText(generatedFilename());
        }
        queuePreview();
    });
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
        buildStackPane();
        materialStack_->useAssetSave();
        materialStack_->setSlots(QStringLiteral("mountain"), QJsonArray{QJsonObject{
            {QStringLiteral("id"), QStringLiteral(".:0")},
            {QStringLiteral("node"), QStringLiteral(".")},
            {QStringLiteral("name"), tr("Mountain")},
            {QStringLiteral("stack_editable"), true}
        }});
        integratedPreview_ = new PreviewViewport(splitter);
        integratedPreview_->setObjectName(QStringLiteral("generatorPreview"));
        integratedPreview_->setToolTip(tr("Middle-drag to orbit. Shift+middle-drag pans. Ctrl+middle-drag or scroll zooms. "
                "Right-drag looks around. W, A, S and D move. Q and E lower or raise the camera. Hold Shift before right-drag to scrub local time or rotate the studio light. Press Shift after starting flight to accelerate."));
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
        if (!targetSlot_.isEmpty()) close->hide();
        close->setToolTip(targetSlot_.isEmpty() ? tr("Close this object inspector.") : tr("Close the material editor."));
        buttons->addWidget(close);
        layout->addLayout(buttons);
        connect(close, &QPushButton::clicked, this, [this] { window()->close(); });
    } else {
        auto *destination = new QHBoxLayout;
        auto *filenameLabel = new QLabel(tr("Asset name"), this);
        assetFilename_ = new QLineEdit(this);
        assetFilename_->setObjectName(QStringLiteral("generatorAssetName"));
        assetFilename_->setMaxLength(100);
        assetFilename_->setToolTip(tr("Name the project asset with letters, digits and underscores. Leave empty to use the preset and seed."));
        filenameLabel->setBuddy(assetFilename_);
        destination->addWidget(filenameLabel);
        destination->addWidget(assetFilename_, 1);
        outputFormat_ = new QComboBox(this);
        outputFormat_->setObjectName(QStringLiteral("generatorOutputFormat"));
        outputFormat_->setToolTip(tr("Save a placeable scene with optional collision, or save the mesh resource by itself."));
        outputFormat_->addItem(tr("Scene"), QStringLiteral("tscn"));
        outputFormat_->addItem(tr("Mesh"), QStringLiteral("res"));
        destination->addWidget(outputFormat_);
        save_ = new QPushButton(tr("Save Asset"), this);
        save_->setObjectName(QStringLiteral("generatorSave"));
        save_->setAutoDefault(false);
        save_->setToolTip(tr("Publish the formation and material layers into the project's mountain models folder."));
        destination->addWidget(save_);
        layout->addLayout(destination);
        connect(save_, &QPushButton::clicked, this, &GeneratorDialog::saveAsset);
        auto *buttons = new QHBoxLayout;
        buttons->addWidget(status_, 1);
        auto *close = new QPushButton(tr("Close"), this);
        close->setAutoDefault(false);
        close->setToolTip(tr("Close the preview and discard unsaved generator settings and material layers."));
        buttons->addWidget(close);
        layout->addLayout(buttons);
        connect(close, &QPushButton::clicked, this, &QDialog::reject);
    }
    connect(reset_, &QToolButton::clicked, this, [this] {
        resetPending_ = true;
        dispatch();
    });
    updateActions();
    if (targetSlot_.isEmpty()) Appearance::applyTitleBarTheme(*this);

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
    if (inspection) {
        inspectorTabs_->tabBar()->hide();
        inspectorTabs_->setCurrentIndex(targetSlot_.isEmpty() ? 0 : 1);
        inspectorTabs_->setTabVisible(targetSlot_.isEmpty() ? 1 : 0, false);
        if (!targetSlot_.isEmpty()) {
            layout->setContentsMargins(0, 0, 0, 0);
            reloadModel_->hide();
        }
    }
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

bool GeneratorDialog::hasUnsavedChanges() const {
    return isInspection() && (!materialDraft_.isEmpty() || (materialStack_ && materialStack_->dirty()));
}

bool GeneratorDialog::isSaving() const {
    return collisionSaving_ || materialSaving_ || stackExporting_ ||
            (!failed_ && (runningAction_ == QStringLiteral("save") || runningAction_ == QStringLiteral("mountain_export")));
}

void GeneratorDialog::saveChanges(SaveResult done) {
    readStackPaint();
    if (isSaving() || hasUnsavedChanges()) {
        saveResults_.append(std::move(done));
        if (!isSaving()) {
            if (materialStack_ && materialStack_->dirty()) {
                saveMaterialStack();
            } else {
                saveMaterialSlots();
            }
        }
    } else {
        done(true, {});
    }
}

void GeneratorDialog::discardChanges() {
    if (!hasUnsavedChanges()) {
        return;
    }
    materialDraft_ = {};
    materialDraftDirty_ = false;
    if (materialStack_) {
        materialStack_->discard();
    }
    pendingAsset_ = InspectionAsset{kind_, assetPath_, displayName_, true};
    updateActions();
    dispatch();
}

void GeneratorDialog::completePublication(bool ok, const QString &error) {
    const auto results = std::exchange(saveResults_, {});
    const auto message = ok ? QString{} : (error.isEmpty() ? tr("The asset could not be saved.") : error);
    for (const auto &done : results) {
        done(ok, message);
    }
}

void GeneratorDialog::reject() {
    if (!targetSlot_.isEmpty() && window() != this) {
        window()->close();
        return;
    }
    readStackPaint();
    if (isSaving()) {
        status_->setText(tr("Saving asset…"));
        return;
    }
    if ((hasUnsavedChanges() || (!isInspection() && materialStack_->dirty())) && QMessageBox::question(this, windowTitle(),
            tr("Discard the unsaved material changes?"), QMessageBox::Discard | QMessageBox::Cancel,
            QMessageBox::Cancel) != QMessageBox::Discard) {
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
    inspectorTabs_ = new QTabWidget(splitter);
    inspectorTabs_->setMinimumWidth(330);
    auto *scroll = new QScrollArea(inspectorTabs_);
    scroll->setWidgetResizable(true);
    inspectorTabs_->addTab(scroll, tr("Model"));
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
    buildMaterialSlots(*fields, sidebar);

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
    buildStackPane();
    materialStack_->surfaceChanged = [this](const QString &id) {
        const QSignalBlocker block(materialSlot_);
        materialSlot_->setCurrentIndex(materialSlot_->findData(id));
        if (surfaceFocused) surfaceFocused(id);
        updateMaterialActions();
    };
    auto *previewPane = new QWidget(splitter);
    auto *previewPaneLayout = new QVBoxLayout(previewPane);
    previewPaneLayout->setContentsMargins(0, 0, 0, 0);
    previewPaneLayout->addWidget(previewToolbar_);
    integratedPreview_ = new PreviewViewport(previewPane);
    integratedPreview_->setObjectName(QStringLiteral("assetInspectionPreview"));
    integratedPreview_->setMinimumSize(360, 330);
    integratedPreview_->setToolTip(tr("Middle-drag to orbit. Shift+middle-drag pans. Ctrl+middle-drag or scroll zooms. "
            "Right-drag looks around. W, A, S and D move. Q and E lower or raise the camera. Hold Shift before right-drag to scrub local time or rotate the studio light. Press Shift after starting flight to accelerate."));
    integratedPreview_->installEventFilter(this);
    previewPaneLayout->addWidget(integratedPreview_, 1);
    splitter->setStretchFactor(0, 0);
    splitter->setStretchFactor(1, 1);
    splitter->setSizes({330, 710});
}

void GeneratorDialog::buildMaterialSlots(QVBoxLayout &layout, QWidget *sidebar) {
    auto *group = new QGroupBox(tr("Material Slots"), sidebar);
    auto *fields = new QFormLayout(group);
    materialSlot_ = new QComboBox(group);
    materialSlot_->setObjectName(QStringLiteral("inspectorMaterialSlot"));
    materialSlot_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    materialSlot_->setMinimumContentsLength(12);
    materialSlot_->setToolTip(tr("Select a mesh surface to inspect the material it uses."));
    addField(*fields, tr("Surface"), *materialSlot_);
    materialPath_ = new QLabel(group);
    materialPath_->setWordWrap(true);
    materialPath_->setTextFormat(Qt::PlainText);
    materialPath_->setTextInteractionFlags(Qt::TextSelectableByMouse);
    addField(*fields, tr("Material"), *materialPath_);
    auto *row = new QHBoxLayout;
    openMaterial_ = new QPushButton(tr("Open Material"), group);
    assignMaterial_ = new QPushButton(tr("Assign…"), group);
    restoreMaterial_ = new QPushButton(tr("Restore"), group);
    openMaterial_->setToolTip(tr("Edit this material and generate mask textures on the current model."));
    assignMaterial_->setToolTip(tr("Choose a saved Material or drop one from the Object Window."));
    restoreMaterial_->setToolTip(tr("Restore the surface's original material in the draft."));
    for (auto *button : {openMaterial_, assignMaterial_, restoreMaterial_}) {
        button->setAutoDefault(false);
        row->addWidget(button);
    }
    fields->addRow(row);

    auto *saveRow = new QHBoxLayout;
    saveMaterials_ = new QPushButton(tr("Save Materials"), group);
    discardMaterials_ = new QPushButton(tr("Discard"), group);
    saveMaterials_->setAutoDefault(false);
    saveMaterials_->setToolTip(tr("Publish material assignments to the saved model."));
    discardMaterials_->setAutoDefault(false);
    discardMaterials_->setToolTip(tr("Reload this model's saved material assignments."));
    saveRow->addWidget(saveMaterials_);
    saveRow->addWidget(discardMaterials_);
    fields->addRow(saveRow);
    materialStatus_ = new QLabel(group);
    materialStatus_->setWordWrap(true);
    materialStatus_->setTextFormat(Qt::PlainText);
    fields->addRow(materialStatus_);
    layout.addWidget(group);

    connect(materialSlot_, &QComboBox::currentIndexChanged, this, [this] {
        updateMaterialActions();
        if (materialStack_) {
            materialStack_->selectSlot(selectedMaterialSlot().value(QStringLiteral("id")).toString());
        }
    });
    connect(openMaterial_, &QPushButton::clicked, this, [this] {
        if (openMaterial) openMaterial(selectedMaterialSlot(), assetPath_, kind_);
    });
    connect(assignMaterial_, &QPushButton::clicked, this, [this] {
        const QDir project(paths_.project);
        const auto chosen = QFileDialog::getOpenFileName(this, tr("Assign a Material"),
                project.filePath(QStringLiteral("materials")), tr("Godot Material (*.tres *.res *.material)"));
        if (chosen.isEmpty()) {
            return;
        }
        const auto relative = project.relativeFilePath(chosen);
        if (QDir::isAbsolutePath(relative) || relative == QStringLiteral("..") || relative.startsWith(QStringLiteral("../"))) {
            materialStatus_->setText(tr("Choose a Material saved inside this project."));
            return;
        }
        changeMaterialSlot(QStringLiteral("res://") + relative);
    });
    AssetReferenceDrop::install(assignMaterial_, [this](const AssetReferenceDrop::Asset &asset) {
        return assignMaterial_->isEnabled() && asset.type == QStringLiteral("Material");
    }, [this](const AssetReferenceDrop::Asset &asset) { changeMaterialSlot(asset.path); });
    connect(restoreMaterial_, &QPushButton::clicked, this, [this] { changeMaterialSlot({}); });
    connect(saveMaterials_, &QPushButton::clicked, this, &GeneratorDialog::saveMaterialSlots);
    connect(discardMaterials_, &QPushButton::clicked, this, &GeneratorDialog::discardChanges);
}

QJsonObject GeneratorDialog::selectedMaterialSlot() const {
    const int index = materialSlot_ ? materialSlot_->currentIndex() : -1;
    return index >= 0 && index < materialSlots_.size() ? materialSlots_.at(index).toObject() : QJsonObject{};
}

void GeneratorDialog::refreshModel(const QString &model) {
    if (model != assetPath_ || pendingAsset_ || requestedAsset_ || hasUnsavedChanges() || isSaving()) return;
    pendingAsset_ = InspectionAsset{kind_, assetPath_, displayName_, true};
    dispatch();
}

QWidget *GeneratorDialog::takeInspector() const {
    return inspectorTabs_;
}

void GeneratorDialog::publishLayers(SaveResult done) {
    saveResults_.append(std::move(done));
    saveMaterialStack();
}

void GeneratorDialog::listBaseSurfaces(QComboBox &combo) const {
    combo.clear();
    for (const auto &value : materialSlots_) {
        const auto row = value.toObject();
        const auto path = row.value("material_path").toString();
        const auto id = row.value("id").toString();
        const int index = materialSlot_->findData(id);
        if (path.isEmpty() || index < 0) continue;
        combo.addItem(materialSlot_->itemText(index), id);
        combo.setItemData(combo.count() - 1, path, Qt::ToolTipRole);
    }
}

void GeneratorDialog::focusMaterialSurface(const QString &id) {
    materialStack_->selectSlot(id);
}

QString GeneratorDialog::focusedMaterialSurface() const {
    return materialStack_->slot();
}

void GeneratorDialog::updateMaterialSlots(const QJsonObject &result) {
    const auto selected = materialSlot_->currentData();
    const QSignalBlocker block(materialSlot_);
    materialSlots_ = result.value(QStringLiteral("slots")).toArray();
    materialRevision_ = result.value(QStringLiteral("revision")).toString();
    materialSlot_->clear();
    for (const auto &entry : materialSlots_) {
        const auto slot = entry.toObject();
        auto node = slot.value(QStringLiteral("node")).toString();
        if (node == QStringLiteral(".")) {
            node = tr("Root");
        }
        const auto name = slot.value(QStringLiteral("name")).toString();
        const int index = slot.value(QStringLiteral("surface")).toInt();
        const auto title = name.isEmpty() ? tr("%1 · Surface %2").arg(node).arg(index)
                                          : tr("%1 · %2").arg(node, name);
        materialSlot_->addItem(title, slot.value(QStringLiteral("id")).toString());
    }
    const int current = materialSlot_->findData(targetSlot_.isEmpty() ? selected : QVariant(targetSlot_));
    if (!targetSlot_.isEmpty() && current < 0) {
        materialSlots_ = {};
        materialSlot_->clear();
        materialStack_->setSlots(assetPath_, {});
        if (materialSlotsChanged) materialSlotsChanged();
        materialStack_->setFeedback(tr("This surface no longer exists on the model."));
        updateMaterialActions();
        return;
    }
    if (current >= 0) materialSlot_->setCurrentIndex(current);
    // The opening slot sets the initial paint focus, not the scope of the stack.
    materialStack_->setSlots(assetPath_, materialSlots_, materialSlot_->currentData().toString());
    materialSlot_->setCurrentIndex(materialSlot_->findData(materialStack_->slot()));
    if (materialSlotsChanged) materialSlotsChanged();
    updateMaterialActions();
    if (stackTabActive()) {
        queueStackPreview();
    }
}

void GeneratorDialog::updateMaterialActions() {
    const auto slot = selectedMaterialSlot();
    const auto path = slot.value(QStringLiteral("material_path")).toString();
    const bool settled = ready_ && !failed_ && !pendingAsset_ && !requestedAsset_ &&
            !collisionSaving_ && !materialSaving_ && !stackExporting_ && runningAction_ != QStringLiteral("material_draft") && !materialDraftDirty_;
    const bool savedStack = !slot.value(QStringLiteral("stack")).toObject().value(QStringLiteral("layers")).toArray().isEmpty();
    const bool stackDraft = materialStack_ && materialStack_->dirty();
    const bool editable = settled && !stackDraft && !savedStack && slot.value(QStringLiteral("editable")).toBool();
    openMaterial_->setEnabled(settled && bool(openMaterial) && materialDraft_.isEmpty() &&
            (slot.value("stack_editable").toBool() || !path.isEmpty()));
    assignMaterial_->setEnabled(editable);
    restoreMaterial_->setEnabled(editable && slot.value(QStringLiteral("override")).toBool());
    saveMaterials_->setEnabled(settled && !materialDraft_.isEmpty());
    discardMaterials_->setEnabled(!materialSaving_ && !materialDraft_.isEmpty());
    if (materialStack_) {
        materialSlot_->setEnabled(!stackDraft);
        materialStack_->setAvailable(settled && materialDraft_.isEmpty());
        inspectorTabs_->setTabEnabled(inspectorTabs_->indexOf(materialStack_), materialDraft_.isEmpty());
    }
    materialPath_->setText(slot.value(QStringLiteral("material")).toString(tr("No material slots")));
    const auto variant = slot.value("layer_material").toString();
    if (!variant.isEmpty()) materialPath_->setText(QFileInfo(variant).completeBaseName());
    materialPath_->setToolTip(variant.isEmpty() ? path : variant);
    if (stackTabActive()) {
        setWindowTitle(tr("Material Editor — %1 · %2").arg(materialPath_->text(), displayName_));
    }
    if (settled && !hasUnsavedChanges() && !slot.isEmpty() && !slot.value("stack_editable").toBool() && !slot.value(QStringLiteral("editable")).toBool()) {
        materialStatus_->setText(tr("Edit materials in the authored source of this imported, inherited or procedural surface."));
    }
}

void GeneratorDialog::changeMaterialSlot(const QString &path) {
    const auto slot = selectedMaterialSlot();
    const bool savedStack = !slot.value(QStringLiteral("stack")).toObject().value(QStringLiteral("layers")).toArray().isEmpty();
    if (!slot.value(QStringLiteral("editable")).toBool() || materialSaving_ || savedStack || materialStack_->dirty()) {
        return;
    }
    materialDraft_.insert(slot.value(QStringLiteral("id")).toString(), path);
    materialDraftDirty_ = true;
    materialStatus_->setText(tr("Updating material preview…"));
    dispatch();
    updateActions();
}

void GeneratorDialog::saveMaterialSlots() {
    if (isSaving() || failed_ || materialRevision_.isEmpty() || materialDraftDirty_ ||
            runningAction_ == QStringLiteral("material_draft")) {
        completePublication(false, tr("Wait for the material preview or reload the model."));
        return;
    }
    const InspectionAsset asset{kind_, assetPath_, displayName_, true};
    const auto before = materialRevision_;
    materialSaving_ = true;
    materialStatus_->setText(tr("Saving material assignments…"));
    updateActions();
    collisionBridge_.submit(paths_, {{QStringLiteral("action"), QStringLiteral("model_material_slots_save")},
            {QStringLiteral("path"), asset.path}, {QStringLiteral("revision"), before},
            {QStringLiteral("overrides"), materialDraft_}}, [this, asset, before](const QJsonObject &result) {
        materialSaving_ = false;
        const auto after = result.value(QStringLiteral("revision")).toString();
        const bool ok = result.value(QStringLiteral("ok")).toBool() && !after.isEmpty();
        if (ok) {
            materialDraft_ = {};
            updateMaterialSlots(result);
            materialStatus_->setText(tr("Material assignments saved."));
            if (assetSaved && before != after) {
                assetSaved(asset.path, before, after);
            }
            if (!pendingAsset_) {
                pendingAsset_ = asset;
            }
        } else {
            materialStatus_->setText(result.value(QStringLiteral("error")).toString(tr("Could not save material assignments.")));
        }
        updateActions();
        dispatch();
        completePublication(ok, materialStatus_->text());
    });
}

void GeneratorDialog::buildStackPane() {
    materialStack_ = new MaterialStackPane(paths_.project, inspectorTabs_);
    MaterialRecipes::install(*materialStack_, paths_.project);
    inspectorTabs_->addTab(materialStack_, isInspection() ? tr("Material Editor") : tr("Material Layers"));
    materialStack_->editBase = [this](const QString &) {
        if (openMaterial) openMaterial(selectedMaterialSlot(), assetPath_, kind_);
    };
    materialStack_->inspectMask = [this](const QString &path) {
        if (inspectMask) inspectMask(path);
    };
    previewToolbar_->layout()->addWidget(materialStack_->paintToolbar());
    materialStack_->painted = [this] { updateActions(); };
    materialStack_->brushChanged = [this] {
        brushDirty_ = true;
        dispatch();
    };
    materialStack_->changed = [this] { queueStackPreview(); };
    materialStack_->save = [this] { saveMaterialStack(); };
    materialStack_->exportMaps = [this] { exportMaterialStack(); };
    connect(inspectorTabs_, &QTabWidget::currentChanged, this, [this] {
        readStackPaint();
        materialStack_->paintToolbar()->setVisible(stackTabActive());
        if (isInspection() && !stackTabActive()) setWindowTitle(tr("Object Preview — %1").arg(displayName_));
        if (stackTabActive()) {
            channelDirty_ = false;
        }
        queueStackPreview();
    });
}

bool GeneratorDialog::stackTabActive() const {
    return materialStack_ && inspectorTabs_->currentWidget() == materialStack_;
}

void GeneratorDialog::readStackPaint() {
    if (!job_ || !materialStack_ || materialSaving_ || runningAction_ == QStringLiteral("save")) {
        return;
    }
    materialStack_->applyBrush(readJson(job_->filePath("brush_input.json")));
    const auto sequence = readJson(job_->filePath("stroke_ready.json")).value("sequence").toInteger();
    if (sequence <= lastStroke_) return;
    const auto paint = readJson(job_->filePath(QStringLiteral("stack_paint.json")));
    if (!paint.isEmpty()) {
        lastStroke_ = paint.value("sequence").toInteger();
        materialStack_->applyPaint(paint);
    }
}

void GeneratorDialog::setBaseDraft(const QJsonObject &draft) {
    if (draft == baseDraft_) return;
    baseDraft_ = draft;
    queueStackPreview();
}

void GeneratorDialog::queueStackPreview() {
    if (!isInspection()) {
        queuePreview();
        return;
    }
    updateActions();
    if (!ready_ || failed_ || assetPath_.isEmpty()) {
        return;
    }
    stackPreviewDirty_ = true;
    if (stackTabActive()) {
        changeTimer_.start();
    } else {
        dispatch();
    }
}

void GeneratorDialog::saveMaterialStack() {
    readStackPaint();
    if (isSaving() || failed_ || pendingAsset_ || requestedAsset_ || materialRevision_.isEmpty() ||
            materialStack_->slot().isEmpty() || !materialDraft_.isEmpty()) {
        completePublication(false, tr("Wait for the model to load before saving layers."));
        return;
    }
    const InspectionAsset asset{kind_, assetPath_, displayName_, true};
    const auto before = materialRevision_;
    materialSaving_ = true;
    materialStack_->setFeedback(tr("Publishing material layers…"));
    updateActions();
    syncPreviewWindow();
    collisionBridge_.submit(paths_, {{QStringLiteral("action"), QStringLiteral("model_stack_save")},
            {QStringLiteral("path"), asset.path}, {QStringLiteral("revision"), before},
            {QStringLiteral("slot"), materialStack_->slot()}, {QStringLiteral("stack"), materialStack_->stack()}},
            [this, asset, before](const QJsonObject &result) {
        // A stroke received during publication belongs to the old preview request.
        QFile::remove(job_->filePath(QStringLiteral("stack_paint.json")));
        materialSaving_ = false;
        const auto after = result.value(QStringLiteral("revision")).toString();
        const bool ok = result.value(QStringLiteral("ok")).toBool() && !after.isEmpty();
        const auto message = ok ? tr("Material saved. Select a layer to inspect its saved mask.") :
                result.value(QStringLiteral("error")).toString(tr("Could not save this material stack."));
        if (ok) {
            updateMaterialSlots(result);
            if (assetSaved && before != after) {
                assetSaved(asset.path, before, after);
            }
            if (!pendingAsset_) {
                pendingAsset_ = asset;
            }
        }
        if (ok && assetPublished) {
            for (const auto &row : materialSlots_) {
                const auto output = row.toObject().value("layer_material").toString();
                if (!output.isEmpty()) assetPublished(output);
            }
        }
        materialStack_->setFeedback(message);
        status_->setText(message);
        updateActions();
        dispatch();
        completePublication(ok, message);
    });
}

void GeneratorDialog::exportMaterialStack() {
    readStackPaint();
    if (!isInspection()) {
        if (!isSaving() && !failed_ && !previewDirty_ && runningAction_.isEmpty() && canSave_) {
            submit(QStringLiteral("mountain_export"), generatedPath());
        }
        return;
    }
    if (isSaving() || failed_ || pendingAsset_ || requestedAsset_ || materialRevision_.isEmpty() ||
            materialStack_->slot().isEmpty() || materialStack_->stack().value(QStringLiteral("layers")).toArray().isEmpty()) {
        return;
    }
    stackExporting_ = true;
    materialStack_->setFeedback(tr("Exporting layer maps…"));
    updateActions();
    collisionBridge_.submit(paths_, {{QStringLiteral("action"), QStringLiteral("model_stack_export")},
            {QStringLiteral("path"), assetPath_}, {QStringLiteral("revision"), materialRevision_},
            {QStringLiteral("slot"), materialStack_->slot()}, {QStringLiteral("stack"), materialStack_->stack()}},
            [this](const QJsonObject &result) {
        stackExporting_ = false;
        const auto folder = result.value(QStringLiteral("folder")).toString();
        const bool ok = result.value(QStringLiteral("ok")).toBool() && !folder.isEmpty();
        const auto message = ok ? tr("Exported maps to %1. Use the generated UV2 atlas.").arg(folder) :
                result.value(QStringLiteral("error")).toString(tr("Could not export the material stack maps."));
        materialStack_->setFeedback(message);
        status_->setText(message);
        updateActions();
        dispatch();
        if (!saveResults_.isEmpty()) {
            if (materialStack_->dirty()) {
                saveMaterialStack();
            } else {
                completePublication(true, {});
            }
        }
    });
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
    if (!collisionEditable_ || collisionRevision_.isEmpty() || isSaving() || hasUnsavedChanges() ||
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
    if (!requestedAsset_ && assetPath_ == assetPath && kind_ == kind && !isSaving()) {
        pendingAsset_.reset();
        displayName_ = name;
        setWindowTitle(tr("Object Preview — %1").arg(name));
        assetName_->setText(name);
        updateActions();
        return;
    }
    readStackPaint();
    if (hasUnsavedChanges() && !materialSaving_) {
        if (QMessageBox::question(this, tr("Open Model"), tr("Discard the unsaved material changes?"),
                QMessageBox::Discard | QMessageBox::Cancel, QMessageBox::Cancel) != QMessageBox::Discard) {
            return;
        }
        materialDraft_ = {};
        materialDraftDirty_ = false;
        materialStack_->discard();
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
    readStackPaint();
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
                updateMaterialSlots(result.value(QStringLiteral("material_state")).toObject());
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
            updateMaterialSlots(result.value(QStringLiteral("material_state")).toObject());
            if (previous != assetPath_) {
                status_->setText(tr("Middle-drag to orbit. Scroll to zoom. Right-drag to look around."));
            } else {
                status_->setText(tr("Model reloaded."));
            }
        }
        requestedAsset_.reset();
    }
    if (completed == QStringLiteral("material_draft")) {
        if (ok) {
            updateMaterialSlots(result.value(QStringLiteral("material_state")).toObject());
            materialStatus_->setText(tr("Unsaved material assignments."));
        } else {
            materialStatus_->setText(result.value(QStringLiteral("error")).toString(tr("Could not preview material assignments.")));
        }
    }
    if ((completed == QStringLiteral("stack_preview") || (!isInspection() && completed == QStringLiteral("preview"))) &&
            stackTabActive() && !materialStack_->slot().isEmpty()) {
        materialStack_->setPreviewFeedback(ok ? result.value(QStringLiteral("message")).toString() :
                result.value(QStringLiteral("error")).toString(tr("Could not preview the stack.")));
    }
    if (!ok) {
        status_->setText(result.value(QStringLiteral("error")).toString(tr("Godot could not complete the request.")));
        if (!isInspection() && (completed == QStringLiteral("save") || completed == QStringLiteral("mountain_export"))) {
            materialStack_->setFeedback(status_->text());
        }
    } else if (completed == QStringLiteral("save")) {
        status_->setText(result.value(QStringLiteral("message")).toString(tr("Asset saved.")));
        if (!isInspection()) {
            QFile::remove(job_->filePath(QStringLiteral("stack_paint.json")));
            materialStack_->markSaved();
            materialStack_->setFeedback(status_->text());
            if (assetPublished) {
                assetPublished(result.value(QStringLiteral("path")).toString());
            }
        }
    } else if (completed == QStringLiteral("mountain_export")) {
        const auto folder = result.value(QStringLiteral("folder")).toString();
        status_->setText(result.value(QStringLiteral("message")).toString(tr("Exported maps to %1. Use the generated UV2 atlas.").arg(folder)));
        materialStack_->setFeedback(status_->text());
    } else if (completed == QStringLiteral("preview")) {
        status_->setText(result.value(QStringLiteral("message")).toString(tr("Middle-drag to orbit. Scroll to zoom. Right-drag to look around.")));
    } else if (completed == QStringLiteral("environment") && (!isInspection() || !assetPath_.isEmpty())) {
        status_->setText(tr("Preview environment updated."));
    } else if (completed == QStringLiteral("channel")) {
        status_->setText(tr("Preview surface updated."));
    }
    updateActions();
    dispatch();
    if (completed == QStringLiteral("save") || completed == QStringLiteral("mountain_export")) {
        completePublication(ok, status_->text());
    }
}

void GeneratorDialog::syncPreviewWindow() {
    if (!integratedPreview_) {
        return;
    }
    // The native child receives brush input independently of disabled Qt controls.
    // Suspend it while publishing a stack snapshot so strokes cannot arrive mid-save.
    const bool previewAvailable = !(materialSaving_ && materialStack_ && materialStack_->dirty()) &&
            runningAction_ != QStringLiteral("save");
    const bool rendering = previewWindow_ ? integratedPreview_->syncNativeWindow(previewWindow_, previewAvailable)
                                          : previewAvailable && integratedPreview_->canPresent();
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
    assetFilename_->setPlaceholderText(generatedFilename());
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
    if (!ready_ || failed_ || collisionSaving_ || materialSaving_ || stackExporting_ || shapeChangePrompt_ ||
            !runningAction_.isEmpty() || changeTimer_.isActive()) {
        return;
    }
    if (pendingAsset_) {
        requestedAsset_ = std::move(pendingAsset_);
        pendingAsset_.reset();
        submit(QStringLiteral("asset"));
    } else if (stackPreviewDirty_) {
        stackPreviewDirty_ = false;
        submit(QStringLiteral("stack_preview"));
    } else if (materialDraftDirty_) {
        materialDraftDirty_ = false;
        submit(QStringLiteral("material_draft"));
    } else if (collisionDisplayDirty_) {
        collisionDisplayDirty_ = false;
        submit(QStringLiteral("collision"));
    } else if (previewDirty_) {
        if (!isInspection()) {
            checkPaintAfterShapeChange();
            changeTimer_.stop();
        }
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
    } else if (brushDirty_) {
        brushDirty_ = false;
        if (stackTabActive()) submit("brush");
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
    if (!isInspection() && (action == QStringLiteral("preview") || action == QStringLiteral("save") ||
            action == QStringLiteral("mountain_export"))) {
        const bool editingLayers = action == QStringLiteral("preview") && stackTabActive();
        request.insert(QStringLiteral("layers"), mountainLayers(editingLayers));
        if (editingLayers) {
            request.insert(QStringLiteral("channel"), QStringLiteral("lit"));
        }
    }
    if (action == QStringLiteral("asset") && requestedAsset_) {
        request.insert(QStringLiteral("kind"), requestedAsset_->kind);
        request.insert(QStringLiteral("path"), requestedAsset_->path);
        request.insert(QStringLiteral("reload"), requestedAsset_->reload);
    } else if (action == QStringLiteral("collision")) {
        request.insert(QStringLiteral("visible"), showCollision_->isChecked());
    } else if (action == QStringLiteral("material_draft")) {
        request.insert(QStringLiteral("path"), assetPath_);
        request.insert(QStringLiteral("revision"), materialRevision_);
        request.insert(QStringLiteral("overrides"), materialDraft_);
    } else if (action == QStringLiteral("stack_preview")) {
        request.insert(QStringLiteral("path"), assetPath_);
        request.insert(QStringLiteral("revision"), materialRevision_);
        if (stackTabActive()) {
            if (!baseDraft_.isEmpty()) request.insert("base_draft", baseDraft_);
            const auto draft = materialStack_->preview();
            for (auto it = draft.constBegin(); it != draft.constEnd(); ++it) {
                request.insert(it.key(), it.value());
            }
        } else {
            request.insert(QStringLiteral("slot"), QString{});
        }
    }
    if (action == "brush") request.insert("brush",materialStack_->preview().value("brush"));
    QSaveFile file(job_->filePath(QStringLiteral("request.json")));
    const QByteArray json = QJsonDocument(request).toJson(QJsonDocument::Compact);
    if (!file.open(QIODevice::WriteOnly) || file.write(json) != json.size() || !file.commit()) {
        fail(tr("Could not send settings to Godot."));
        return;
    }
    runningAction_ = action;
    const bool publishing = action == QStringLiteral("save") || action == QStringLiteral("mountain_export");
    timeout_.start(publishing ? 3600000 : (action == QStringLiteral("stack_preview") ||
            action == QStringLiteral("preview") ? 180000 : 60000));
    if (action == QStringLiteral("save")) {
        status_->setText(tr("Saving asset…"));
        syncPreviewWindow();
    } else if (action == QStringLiteral("mountain_export")) {
        status_->setText(tr("Exporting layer maps…"));
        materialStack_->setFeedback(status_->text());
    } else if (action == QStringLiteral("preview")) {
        status_->setText(tr("Generating preview…"));
    } else if (action == QStringLiteral("asset")) {
        status_->setText(tr("Opening %1…").arg(requestedAsset_->name));
    }
    updateActions();
}

QJsonObject GeneratorDialog::mountainLayers(bool editing) const {
    auto layers = materialStack_->preview();
    if (!editing) {
        layers.insert(QStringLiteral("view"), QStringLiteral("lit"));
        layers.insert(QStringLiteral("solo"), false);
        layers.insert(QStringLiteral("brush"), QJsonObject{{QStringLiteral("tool"), QStringLiteral("off")}});
    }
    return layers;
}

void GeneratorDialog::checkPaintAfterShapeChange() {
    auto geometry = options();
    geometry.remove(QStringLiteral("texture_density"));
    geometry.remove(QStringLiteral("generate_collision"));
    if (!previewGeometry_.isEmpty() && previewGeometry_ != geometry && materialStack_->hasPaint()) {
        const QScopedValueRollback guard(shapeChangePrompt_, true);
        QMessageBox prompt(QMessageBox::Question, tr("Shape Changed"),
                tr("The paint uses positions on the previous shape."), QMessageBox::NoButton, this);
        auto *keep = prompt.addButton(tr("Keep Paint"), QMessageBox::AcceptRole);
        auto *clear = prompt.addButton(tr("Reset Paint"), QMessageBox::DestructiveRole);
        prompt.setDefaultButton(keep);
        prompt.setEscapeButton(keep);
        prompt.exec();
        if (prompt.clickedButton() == clear) {
            materialStack_->clearPaint();
        }
    }
    previewGeometry_ = geometry;
}

QString GeneratorDialog::generatedFilename() const {
    const auto id = preset_->currentData().toString().replace(u'-', u'_');
    return QStringLiteral("%1_%2").arg(id).arg(seed_->value());
}

QString GeneratorDialog::generatedPath() const {
    static const QRegularExpression allowed(QStringLiteral("^[a-z0-9][a-z0-9_]*$"));
    static const QRegularExpression device(QStringLiteral("^(con|prn|aux|nul|com[0-9]|lpt[0-9])$"));
    const QString name = assetFilename_->text().trimmed().toLower();
    const QString stem = name.isEmpty() ? generatedFilename() : name;
    if (!allowed.match(stem).hasMatch() || device.match(stem).hasMatch()) {
        return {};
    }
    const QDir project(paths_.project);
    const QString base = modelRoot_.startsWith(QStringLiteral("res://")) ? modelRoot_.mid(6) : QStringLiteral("models");
    const QString destination = base + QStringLiteral("/environment/mountains/");
    const QString extension = outputFormat_->currentData().toString();
    QString candidate = destination + stem + u'.' + extension;
    for (int copy = 2; QFileInfo::exists(project.filePath(candidate)); ++copy) {
        candidate = destination + QStringLiteral("%1_%2.%3").arg(stem).arg(copy).arg(extension);
    }
    return QStringLiteral("res://") + candidate;
}

void GeneratorDialog::saveAsset() {
    readStackPaint();
    if (!save_->isEnabled()) {
        return;
    }
    const auto path = generatedPath();
    if (path.isEmpty()) {
        status_->setText(tr("Use letters, digits or underscores for the asset name and start with a letter or digit."));
        assetFilename_->setFocus();
        return;
    }
    const QDir project(paths_.project);
    if (!project.mkpath(QFileInfo(path.mid(6)).path())) {
        status_->setText(tr("Could not create the published mountain model folder."));
        return;
    }
    submit(QStringLiteral("save"), path);
}

void GeneratorDialog::updateActions() {
    const bool active = ready_ && !failed_;
    if (controls_) {
        controls_->setEnabled(active && !isSaving());
        save_->setEnabled(active && canSave_ && !previewDirty_ && runningAction_.isEmpty());
        assetFilename_->setEnabled(active && !isSaving());
        outputFormat_->setEnabled(active && !isSaving());
        materialStack_->setAvailable(active && !isSaving());
        materialStack_->setPublicationReady(save_->isEnabled());
    }
    previewSettings_->setEnabled(active);
    previewChannel_->setEnabled(active && !stackTabActive());
    reset_->setEnabled(active);
    if (isInspection()) {
        const bool present = active && !assetPath_.isEmpty();
        const bool stable = present && !isSaving() && !pendingAsset_ && !requestedAsset_;
        const bool editable = stable && !hasUnsavedChanges() && collisionEditable_ && !collisionRevision_.isEmpty();
        reloadModel_->setEnabled(stable);
        updateMaterialActions();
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
    const bool savingAsset = !failed_ && (runningAction_ == QStringLiteral("save") || runningAction_ == QStringLiteral("mountain_export"));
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
    if (!preset_ || preset_->currentIndex() < 0 || preset_->currentIndex() >= catalogue_.size()) {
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

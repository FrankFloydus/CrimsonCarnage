#include "LandscapeToolOptions.h"

#include "AuthoringNumberBox.h"
#include "AuthoringSection.h"
#include "AuthoringSlider.h"

#include <QCheckBox>
#include <QComboBox>
#include <QDir>
#include <QFileDialog>
#include <QFormLayout>
#include <QHBoxLayout>
#include <QLabel>
#include <QLineEdit>
#include <QPushButton>
#include <QSignalBlocker>
#include <QVBoxLayout>

LandscapeToolOptions::LandscapeToolOptions(bool paint, QWidget *parent) : QWidget(parent) {
    auto *layout = new QVBoxLayout(this);
    layout->setContentsMargins(0, 0, 0, 0);
    layout->setSpacing(3);
    form_ = new QFormLayout;
    layout->addLayout(form_);
    form_->setContentsMargins(0, 0, 0, 0);
    form_->setVerticalSpacing(3);
    form_->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    const auto prefix = paint ? QStringLiteral("landscapePaint") : QStringLiteral("landscapeHeight");
    auto *advanced = new QWidget(this);
    advancedForm_ = new QFormLayout(advanced);
    advancedForm_->setContentsMargins(8, 0, 0, 0);
    advancedForm_->setVerticalSpacing(3);
    advancedForm_->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    advancedButton_ = authoringSection(advanced, prefix + "Options",
            paint ? tr("Paint limits and blending") : tr("Tool details"),
            tr("Show additional settings for this tool. Closing the section keeps all settings active."));
    layout->addWidget(advancedButton_, 0, Qt::AlignLeft);
    layout->addWidget(advanced);
    tool_ = new QComboBox(this);
    tool_->setObjectName(prefix + QStringLiteral("Tool"));
    const auto add = [this](const char *key, const QString &name, const QString &help) {
        tool_->addItem(name, QString::fromLatin1(key));
        tool_->setItemData(tool_->count() - 1, help, Qt::ToolTipRole);
    };
    if (paint) {
        add("paint", tr("Paint"), tr("Release and paint again to add more weight. Shift removes the sampled material, including generated paint. Restore brings the original surface back."));
    } else {
        add("raise", tr("Raise"), tr("Raise ground inside the brush. Shift lowers it."));
        add("lower", tr("Lower"), tr("Lower ground inside the brush. Shift raises it."));
    }
    add("smooth", tr("Smooth"), paint ? tr("Average nearby paint weights.") : tr("Soften sharp changes in height."));
    add("flatten", tr("Flatten"), paint ? tr("Match a sampled or specified material weight.") :
                                        tr("Level ground toward the first point or a fixed height."));
    if (!paint) {
        add("ramp", tr("Ramp"), tr("Drag between two heights, then release to join them. Width equals twice the radius."));
        add("erosion", tr("Erosion"), tr("Move material down steep slopes with thermal erosion."));
        add("hydro_erosion", tr("Hydro Erosion"), tr("Simulate rainfall and sediment transport over the brush area."));
    }
    add("noise", tr("Noise"), paint ? tr("Vary the weight of the selected material.") : tr("Add or remove small terrain features."));
    add("visibility", tr("Visibility"), tr("Open holes in the terrain. Hold Shift to restore the surface."));
    if (!paint) {
        add("ridge", tr("Ridge"), tr("Draw the ridge path, then release to raise it. Width equals twice the radius."));
        add("erase", tr("Erase"), tr("Remove height edits from the active edit layer."));
    }
    add("region_selection", tr("Edit Mask"), tr("Limit sculpt and paint to a temporary mask. Shift removes from the mask. For biomes use World > Regions."));
    auto *label = new QLabel(paint ? tr("Paint tool") : tr("Sculpt tool"), this);
    label->setBuddy(tool_);
    label->setToolTip(paint ? tr("Paint tool for left-drag. Tap Tab to switch modes or hold Tab to switch temporarily.") :
                              tr("Tool for the left mouse button. Starts on Raise."));
    form_->addRow(label, tool_);
    const auto option = [this, prefix](const QStringList &tools, const QString &key, QWidget *field, QWidget *control,
                                       const QString &name, const QString &help, const char *property, const Condition &when) {
        control->setObjectName(prefix + u'_' + tools.first() + u'_' + key);
        control->setToolTip(help);
        field->setToolTip(help);
        const bool extra = key == "restriction" || key == "max_layers" || key == "allow_list_action" ||
                key == "exclusive_mode" || key == "gamma" || key == "use_weight" || key == "target_weight" ||
                key == "layer_hardness" || key == "detail_smooth" || key == "detail_scale" ||
                (key == "noise_scale" && tools.contains("erosion"));
        auto *rows = extra ? advancedForm_ : form_;
        if (name.isEmpty()) {
            rows->addRow(QString{}, field);
        } else {
            auto *caption = new QLabel(name, this);
            caption->setBuddy(control);
            caption->setToolTip(help);
            rows->addRow(caption, field);
        }
        options_.append({tools, key, field, control, property, control->property(property), when, extra});
    };
    const auto refresh = [this] {
        if (!signalsBlocked()) {
            updateRows();
            emit changed();
        }
    };
    const auto check = [this, &option, refresh](const QStringList &tools, const QString &key, const QString &name,
                                                const QString &help, bool initial = false, const Condition &when = {}) {
        auto *toggle = new QCheckBox(name, this);
        toggle->setChecked(initial);
        option(tools, key, toggle, toggle, {}, help, "checked", when);
        connect(toggle, &QCheckBox::toggled, this, refresh);
        return toggle;
    };
    const auto numeric = [this, &option, prefix](const QStringList &tools, const QString &key, const QString &name,
                                                const AuthoringSliderRange &range, double initial, int precision,
                                                const QString &help, const Condition &when = {}) {
        auto *box = new AuthoringNumberBox(this);
        box->setObjectName(prefix + u'_' + tools.first() + u'_' + key);
        box->setKeyboardTracking(false);
        box->setDecimals(precision);
        box->setRange(range.minimum, range.maximum);
        box->setSingleStep(range.step);
        box->setValue(initial);
        box->setAccessibleName(name);
        box->setToolTip(help);
        auto sizing = range;
        sizing.inputWidth = qMax(76, box->sizeHint().width());
        auto *field = authoringSlider(box, this, sizing);
        option(tools, key, field, box, name, help, "value", when);
        connect(box, &QDoubleSpinBox::valueChanged, this, &LandscapeToolOptions::changed);
    };
    const auto choice = [this, &option, refresh](const QStringList &tools, const QString &key, const QString &name,
                                                const QStringList &choices, const QString &help, const Condition &when = {}) {
        auto *modes = new QComboBox(this);
        for (const auto &text : choices) {
            modes->addItem(text, modes->count());
        }
        option(tools, key, modes, modes, name, help, "currentIndex", when);
        connect(modes, &QComboBox::currentIndexChanged, this, refresh);
        return modes;
    };

    // Ramp and Ridge use paths. Erase always uses the circular footprint.
    const QStringList brushes = paint
        ? QStringList{"paint", "smooth", "flatten", "noise", "visibility", "region_selection"}
        : QStringList{"raise", "lower", "smooth", "flatten", "erosion", "hydro_erosion", "noise", "visibility", "region_selection"};
    auto *shape = choice(brushes, "shape", tr("Brush shape"),
                         {tr("Circle"), tr("Alpha Stamp"), tr("Tiled Pattern"), tr("Component")},
                         tr("Circle fades at the edge by default. Stamp a mask, repeat it over the ground or edit whole terrain cells."));
    const auto alpha = [shape] { return shape->currentIndex() == 1; };
    const auto pattern = [shape] { return shape->currentIndex() == 2; };
    const auto component = [shape] { return shape->currentIndex() == 3; };
    const auto textured = [alpha, pattern] { return alpha() || pattern(); };
    QStringList circular = brushes;
    if (!paint) {
        circular.append("erase");
    }
    choice(circular, "falloff_curve", tr("Falloff curve"),
           {tr("Smooth"), tr("Linear"), tr("Spherical"), tr("Tip")},
           tr("Controls how the circular edge fades. Smooth eases both ends, Linear fades evenly, Spherical keeps a fuller edge and Tip narrows it."),
           [this, shape] { return tool() == "erase" || shape->currentIndex() == 0; });
    numeric(brushes, "component_size", tr("Side (cells)"), {1, 64, 1}, 1, 0,
            tr("Width and depth of the square in terrain cells. Starts at one cell."), component);
    check(brushes, "component_include_border", tr("Include border"),
          tr("Edit the outer row shared with adjacent cells. On by default. Interior seams always stay covered."), true, component);

    auto *maskRow = new QWidget(this);
    auto *maskLayout = new QHBoxLayout(maskRow);
    maskLayout->setContentsMargins(0, 0, 0, 0);
    maskLayout->setSpacing(4);
    auto *mask = new QLineEdit(maskRow);
    mask->setClearButtonEnabled(true);
    mask->setPlaceholderText(tr("Built-in soft mask"));
    auto *browse = new QPushButton(tr("Browse…"), maskRow);
    browse->setAutoDefault(false);
    const auto maskHelp = tr("Choose a local image or enter a res:// texture path. Bright pixels apply more strength. Clear to use the built-in soft mask.");
    browse->setToolTip(maskHelp);
    maskLayout->addWidget(mask, 1);
    maskLayout->addWidget(browse);
    option(brushes, "texture", maskRow, mask, tr("Brush mask"), maskHelp, "text", textured);
    connect(mask, &QLineEdit::editingFinished, this, &LandscapeToolOptions::changed);
    connect(mask, &QLineEdit::textEdited, this, [this](const QString &text) {
        if (text.isEmpty()) {
            emit changed();
        }
    });
    connect(browse, &QPushButton::clicked, this, [this, mask] {
        const auto initial = QDir::isAbsolutePath(mask->text()) ? mask->text() : QString{};
        const auto path = QFileDialog::getOpenFileName(this, tr("Choose Brush Mask"), initial,
                                                       tr("Brush images (*.png *.jpg *.jpeg *.webp)"));
        if (!path.isEmpty()) {
            mask->setText(path);
            emit changed();
        }
    });
    choice(brushes, "texture_channel", tr("Mask channel"), {tr("Red"), tr("Green"), tr("Blue"), tr("Alpha")},
           tr("Read brush strength from this image channel. Red is the default."), textured);
    auto *rotate = check(brushes, "auto_rotate", tr("Follow stroke"),
                         tr("Turn the stamp along the stroke by default. Turn off to set a fixed angle."), true, alpha);
    numeric(brushes, "rotation_degrees", tr("Rotation (°)"), {-360, 360, 1}, 0, 0,
            tr("Rotate the stamp or pattern in degrees. Zero keeps the original orientation."),
            [alpha, pattern, rotate] { return pattern() || (alpha() && !rotate->isChecked()); });
    auto *world = check(brushes, "pattern_world_space", tr("Use world space"),
                        tr("Anchor repeats to world coordinates. Off by default to use the local terrain grid."), false, pattern);
    const auto localPattern = [pattern, world] { return pattern() && !world->isChecked(); };
    const auto worldPattern = [pattern, world] { return pattern() && world->isChecked(); };
    numeric(brushes, "pattern_scale", tr("Pattern scale"), {0.005, 5, 0.005}, 0.5, 3,
            tr("Scale each repeat relative to the terrain grid. Starts at 0.5."), localPattern);
    numeric(brushes, "pan_u", tr("Pan U"), {0, 1, 0.01}, 0.5, 2,
            tr("Horizontal offset in texture repeats. Starts at half a repeat."), localPattern);
    numeric(brushes, "pan_v", tr("Pan V"), {0, 1, 0.01}, 0.5, 2,
            tr("Vertical offset in texture repeats. Starts at half a repeat."), localPattern);
    numeric(brushes, "origin_x", tr("Origin X (m)"), {-10000, 10000, 0.01}, 0, 2,
            tr("World X anchor of the pattern in metres. Starts at zero."), worldPattern);
    numeric(brushes, "origin_z", tr("Origin Z (m)"), {-10000, 10000, 0.01}, 0, 2,
            tr("World Z anchor of the pattern in metres. Starts at zero."), worldPattern);
    numeric(brushes, "pattern_world_repeat_m", tr("Repeat size (m)"), {0.005, 10000, 0.005}, 32, 3,
            tr("World distance in metres covered by one tile. Starts at 32 m."), worldPattern);
    check(brushes, "pattern_world_centered", tr("Center on origin"),
          tr("Align a tile center with the world anchor. Off by default to align a corner."), false, worldPattern);

    numeric({"smooth"}, "kernel", tr("Kernel (samples)"), {1, 31, 1}, 4, 0,
            tr("Averaging radius in terrain samples. Starts at four."));
    choice(paint ? QStringList{"noise", "flatten"} : QStringList{"noise", "erosion"}, "direction", tr("Direction"),
           {tr("Both"), tr("Raise"), tr("Lower")},
           tr("Allow both directions by default, or limit changes to increases or decreases."));
    numeric({"noise"}, "noise_scale", tr("Noise scale"), {1, 512, 0.1}, 128, 1,
            tr("Size of the largest noise features in samples. Starts at 128."));
    const QStringList restricted = paint ? QStringList{"paint", "smooth", "flatten", "noise", "visibility"} : QStringList{"visibility"};
    const auto layerTool = [this] { return tool() != "paint" || !baseTarget_; };
    auto *restriction = choice(restricted, "restriction", tr("Restriction"),
                               {tr("None"), tr("Limit Layer Count"), tr("Existing Layers Only"), tr("Component Allow List")},
                               tr("By default every cell is editable. Limit layers per cell, require existing coverage or follow the cell allow list."),
                               layerTool);
    numeric(restricted, "max_layers", tr("Layers per cell"), {0, 64, 1}, 0, 0,
            tr("Maximum painted targets per cell. Zero removes the count limit."),
            [layerTool, restriction] { return layerTool() && (restriction->currentIndex() == 1 || restriction->currentIndex() == 2); });
    if (paint) {
        const auto editingList = [layerTool, restriction, component] {
            return layerTool() && restriction->currentIndex() == 3 && !component();
        };
        auto *action = choice({"paint"}, "allow_list_action", tr("List action"),
                              {tr("Paint allowed cells"), tr("Allow layer"), tr("Remove layer and coverage")},
                              tr("Paint allowed cells by default. Allow adds permission under the brush. Remove also clears this layer in each touched cell."),
                              editingList);
        action->setItemData(2, -1);
        const auto painting = [this, action, editingList] {
            return tool() != "paint" || !editingList() || action->currentIndex() == 0;
        };
        const auto paintingLayer = [layerTool, painting] { return layerTool() && painting(); };
        auto *blend = choice({"paint"}, "exclusive_mode", tr("Weight blending"), {tr("Exclusive"), tr("Non-Exclusive")},
                             tr("Exclusive reduces other layers in the blend group as the selected layer gains weight. Non-Exclusive leaves their weights intact."),
                             paintingLayer);
        blend->setItemData(0, 2);
        blend->setItemData(1, 3);
        numeric({"paint"}, "gamma", tr("Strength gamma"), {0.1, 5, 0.1}, 1.0, 1,
                tr("The default 1.0 gives linear paint strength per stroke. Higher values soften light strokes. Lower values amplify them."), painting);
        auto *weight = check({"paint", "flatten", "noise"}, "use_weight", tr("Use target weight"),
                             tr("Approach a fixed coverage. Off by default. Flatten otherwise samples the first point."), false, paintingLayer);
        numeric({"paint", "flatten", "noise"}, "target_weight", tr("Target weight (%)"), {0, 100, 1}, 100, 0,
                tr("Coverage to approach with Use target weight. Starts at 100%."),
                [weight, paintingLayer] { return paintingLayer() && weight->isChecked(); });
    } else {
        check({"raise", "lower"}, "clay", tr("Clay"), tr("Work toward a local plane for a softer edge. Off by default."));
        auto *flatten = choice({"flatten"}, "direction", tr("Flatten mode"),
                               {tr("Both"), tr("Raise"), tr("Lower"), tr("Interval"), tr("Terrace")},
                               tr("Both moves ground up and down by default. Interval rounds the target height to a step. Terrace creates successive steps."));
        // The native editor displays Interval before Terrace while retaining the original mode IDs.
        flatten->setItemData(3, 4);
        flatten->setItemData(4, 3);
        const auto terrace = [flatten] { return flatten->currentData().toInt() == 3; };
        auto *fixed = check({"flatten"}, "use_height", tr("Use fixed height"),
                            tr("Choose a height instead of sampling the first point. Off by default."), false,
                            [terrace] { return !terrace(); });
        numeric({"flatten"}, "target_height", tr("Height (m)"), {-4096, 4096, 0.01}, 0, 2,
                tr("Target elevation in world metres when fixed height is enabled. Starts at zero."),
                [fixed, terrace] { return !terrace() && fixed->isChecked(); });
        check({"flatten"}, "match_slope", tr("Match slope"),
              tr("Tilt the plane to the sampled surface. Off by default for a level plane."), false,
              [fixed, flatten] { return !fixed->isChecked() && flatten->currentIndex() < 3; });
        check({"flatten"}, "pick_each_apply", tr("Sample each apply"),
              tr("Resample height and slope as the brush moves. Off by default to keep the first reference."), false,
              [fixed, terrace] { return !terrace() && !fixed->isChecked(); });
        numeric({"flatten"}, "terrace_interval", tr("Step height (m)"), {0.01, 327.68, 0.01}, 1, 2,
                tr("Vertical spacing of the interval or terrace levels in metres. Starts at one metre."),
                [flatten] { return flatten->currentIndex() >= 3; });
        numeric({"flatten"}, "terrace_smoothness", tr("Terrace smoothing"), {0.0001, 1, 0.0001}, 0.0001, 4,
                tr("Start at 0.0001 for sharp steps. Larger values soften the edges. At one the original slope is preserved."), terrace);
        numeric({"ridge"}, "rise", tr("Rise (m)"), {0, 500, 0.1}, 5, 1,
                tr("Metres added along the ridge path. Starts at five."));
        numeric({"erosion"}, "talus", tr("Threshold"), {0, 256, 1}, 64, 0,
                tr("Minimum drop between adjacent samples. Starts at 64 units, equal to half a metre."));
        numeric({"erosion"}, "iterations", tr("Iterations"), {1, 300, 1}, 28, 0,
                tr("Thermal erosion passes per application. Starts at 28."));
        numeric({"hydro_erosion"}, "rainfall", tr("Rain amount"), {1, 512, 1}, 128, 0,
                tr("Rainfall in height units. Starts at 128 units, equal to one metre."));
        numeric({"hydro_erosion"}, "sediment", tr("Sediment capacity"), {0.1, 1, 0.01}, 0.3, 2,
                tr("Fraction of mobile sediment carried by water. Starts at 0.3."));
        numeric({"hydro_erosion"}, "iterations", tr("Iterations"), {1, 300, 1}, 75, 0,
                tr("Rain simulation passes per application. Starts at 75."));
        choice({"hydro_erosion"}, "direction", tr("Rain distribution"), {tr("Both"), tr("Positive")},
               tr("Both applies rain where noise is positive. Positive distributes rain across the brush."));
        numeric({"erosion", "hydro_erosion"}, "noise_scale", tr("Noise scale"), {1, 512, 0.1}, 60, 1,
                tr("Size of erosion or rainfall variations in terrain samples. Starts at 60."));
    }
    check({"region_selection"}, "invert_selection", tr("Protect painted area"),
          tr("Apply edits outside the new selection. By default edits are limited to the painted area."));
    if (!paint) {
        check({"erosion"}, "layer_hardness", tr("Use layer hardness"),
              tr("Reduce erosion according to the hardness of the painted layers. Off by default."));
    }
    auto *detail = check({"smooth"}, "detail_smooth", tr("Detail smooth"), tr("Filter small variations separately. Off by default."));
    numeric({"smooth"}, "detail_scale", tr("Detail scale"), {0, 0.99, 0.01}, 0.3, 2,
            tr("Detail filter scale while Detail smooth is enabled. Starts at 0.3."), [detail] { return detail->isChecked(); });
    if (!paint) {
        auto *afterRain = check({"hydro_erosion"}, "detail_smooth", tr("Detail smooth"),
                                tr("Smooth fine detail after rain. On by default."), true);
        numeric({"hydro_erosion"}, "detail_scale", tr("Detail scale"), {0, 0.99, 0.01}, 0.01, 2,
                tr("Detail filter scale after rainfall. Starts at 0.01."), [afterRain] { return afterRain->isChecked(); });
    }
    connect(tool_, &QComboBox::currentIndexChanged, this, [this] {
        switchTool();
        emit changed();
    });
    switchTool();
}

QString LandscapeToolOptions::tool() const {
    return tool_->currentData().toString();
}

bool LandscapeToolOptions::setTool(const QString &tool) {
    const int index = tool_->findData(tool);
    if (index < 0) {
        return false;
    }
    tool_->setCurrentIndex(index);
    return true;
}

void LandscapeToolOptions::setBaseTarget(bool base) {
    if (baseTarget_ != base) {
        baseTarget_ = base;
        updateRows();
    }
}

QString LandscapeToolOptions::toolLabel() const {
    return tool_->currentText();
}

void LandscapeToolOptions::switchTool() {
    // Keep every editor value, even when its row is temporarily hidden. Only
    // the completed switch sends a brush request, never an intermediate mix.
    const QSignalBlocker block(this);
    const QString next = tool();
    const auto restored = values_.value(next);
    for (const auto &row : options_) {
        if (row.tools.contains(currentTool_)) {
            values_[currentTool_].insert(row.key, row.control->property(row.property));
        }
        if (row.tools.contains(next)) {
            row.control->setProperty(row.property, restored.value(row.key, row.initial));
        }
    }
    currentTool_ = next;
    updateRows();
}

void LandscapeToolOptions::updateRows() {
    tool_->setToolTip(tool_->currentData(Qt::ToolTipRole).toString());
    bool hasAdvanced = false;
    for (auto &row : options_) {
        row.active = row.tools.contains(currentTool_) && (!row.applicable || row.applicable());
        (row.advanced ? advancedForm_ : form_)->setRowVisible(row.field, row.active);
        hasAdvanced |= row.advanced && row.active;
    }
    advancedButton_->setVisible(hasAdvanced);
    advancedForm_->parentWidget()->setVisible(hasAdvanced && advancedButton_->isChecked());
}

QJsonObject LandscapeToolOptions::settings() const {
    QJsonObject result;
    for (const auto &row : options_) {
        if (!row.active || row.key.startsWith(QStringLiteral("use_"))) {
            continue;
        }
        QVariant value = row.control->property(row.property);
        if (auto *combo = qobject_cast<QComboBox *>(row.control)) {
            value = combo->currentData();
        } else if (row.key == "target_weight") {
            value = value.toDouble() / 100.0;
        }
        result.insert(row.key, QJsonValue::fromVariant(value));
    }
    return result;
}

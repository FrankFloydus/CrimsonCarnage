#include "MaterialStackPane.h"

#include "AssetReferenceDrop.h"
#include "AuthoringNumberBox.h"
#include "AuthoringSection.h"
#include "AuthoringSlider.h"
#include "Appearance.h"
#include <QButtonGroup>
#include <QActionGroup>
#include <QToolButton>
#include <QMenu>
#include <QResizeEvent>
#include <QFrame>

#include <QCheckBox>
#include <QCryptographicHash>
#include <QImageReader>
#include <QPixmap>
#include <QComboBox>
#include <QDir>
#include <QFileDialog>
#include <QFileInfo>
#include <QFormLayout>
#include <QGridLayout>
#include <QHBoxLayout>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QPushButton>
#include <QSaveFile>
#include <QScopedValueRollback>
#include <QShortcut>
#include <QSignalBlocker>
#include <QVBoxLayout>

namespace {

// Keep the tools together. Wrap the three parameter controls as a unit.
class PaintStrip final : public QWidget {
public:
    explicit PaintStrip(QWidget *parent) : QWidget(parent) {
        setSizePolicy(QSizePolicy::Expanding, QSizePolicy::Fixed);
        row = new QBoxLayout(QBoxLayout::TopToBottom, this);
        row->setContentsMargins(2, 4, 2, 4);
        row->setSpacing(6);
        icons = new QHBoxLayout;
        icons->setSpacing(1);
        row->addLayout(icons);
        controls = new QHBoxLayout;
        controls->setSpacing(12);
        row->addLayout(controls, 1);
        setMaximumWidth(1180);
    }
    void divider() {
        auto *line = new QFrame(this);
        line->setFixedSize(1,18);
        line->setStyleSheet("background: palette(mid);");
        icons->addSpacing(5);
        icons->addWidget(line);
        icons->addSpacing(5);
    }
    QBoxLayout *row;
    QHBoxLayout *icons;
    QHBoxLayout *controls;
    QList<QBoxLayout *> parameters;
    QSize minimumSizeHint() const override { return {346, sizeHint().height()}; }

protected:
    void resizeEvent(QResizeEvent *event) override {
        QWidget::resizeEvent(event);
        const int w = event->size().width();
        const bool wide = w >= 940;
        row->setDirection(wide ? QBoxLayout::LeftToRight : QBoxLayout::TopToBottom);
        row->setSpacing(wide ? 18 : 4);
        controls->setSpacing(w < 500 ? 5 : 12);
        for (auto *parameter : parameters) {
            parameter->setDirection(w < 570 ? QBoxLayout::TopToBottom : QBoxLayout::LeftToRight);
        }
    }
};

QToolButton *paintButton(QWidget *parent, const QString &icon, const QString &title, const QString &tip) {
    auto *button = new QToolButton(parent);
    button->setObjectName("meshPaint_" + icon);
    Appearance::iconButton(button, icon, title);
    button->setToolTip(title + "\n" + tip);
    return button;
}

constexpr int layerLimit = 8;
constexpr int historyLimit = 30;

struct Choice {
    QString text;
    QString value;
};

QComboBox *picker(QWidget *parent, std::initializer_list<Choice> choices, const QString &help) {
    auto *combo = new QComboBox(parent);
    combo->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    combo->setMinimumContentsLength(12);
    combo->setToolTip(help);
    for (const auto &choice : choices) {
        combo->addItem(choice.text, choice.value);
    }
    return combo;
}

void setChoice(QComboBox &combo, const QString &value) {
    combo.setCurrentIndex(qMax(0, combo.findData(value)));
}

void addField(QFormLayout &form, const QString &label, QWidget &control, double logUnit = 0.0) {
    auto *caption = new QLabel(label, form.parentWidget());
    if (auto *field = qobject_cast<QDoubleSpinBox *>(&control)) {
        field->setAccessibleName(label);
        auto *tuning = new TuningControl(field, 78, logUnit);
        caption->setBuddy(tuning->slider);
        caption->setToolTip(control.toolTip());
        form.addRow(caption, tuning);
        return;
    }
    caption->setBuddy(&control);
    caption->setToolTip(control.toolTip());
    form.addRow(caption, &control);
}

QDoubleSpinBox *number(QWidget *parent, double minimum, double maximum, double step, double value,
        const QString &help, const QString &suffix = {}) {
    auto *field = new AuthoringNumberBox(parent);
    field->setRange(minimum, maximum);
    field->setDecimals(step < 0.1 ? 3 : step < 1 ? 2 : 0);
    field->setSingleStep(step);
    field->setValue(value);
    field->setSuffix(suffix);
    field->setKeyboardTracking(false);
    field->setToolTip(help);
    return field;
}

QPushButton *push(QHBoxLayout &row, const QString &label, const QString &help) {
    auto *button = new QPushButton(label, row.parentWidget());
    button->setAutoDefault(false);
    button->setToolTip(help);
    row.addWidget(button);
    return button;
}

QJsonArray values(const QList<QDoubleSpinBox *> &fields) {
    QJsonArray result;
    for (const auto *field : fields) {
        result.append(field->value());
    }
    return result;
}

void loadValues(const QList<QDoubleSpinBox *> &fields, const QJsonArray &values, const QJsonArray &defaults) {
    for (qsizetype i = 0; i < fields.size(); ++i) {
        fields.at(i)->setValue(i < values.size() ? values.at(i).toDouble() : defaults.at(i).toDouble());
    }
}

QJsonObject defaultStack() {
    return {{QStringLiteral("mode"), QStringLiteral("masks")}, {QStringLiteral("resolution"), 512},
            {QStringLiteral("layers"), QJsonArray{}}};
}

QJsonObject presetLayer(const QString &preset, const QString &label) {
    QJsonObject layer{
        {QStringLiteral("name"), label}, {QStringLiteral("enabled"), true},
        {QStringLiteral("activation"), QStringLiteral("permanent")}, {QStringLiteral("projection"), QStringLiteral("auto")},
        {QStringLiteral("material"), QString{}}, {QStringLiteral("mask"), QString{}}, {QStringLiteral("vertex"), QStringLiteral("none")},
        {QStringLiteral("coverage"), 1.0}, {QStringLiteral("opacity"), 1.0}, {QStringLiteral("slope"), 90.0},
        {QStringLiteral("softness"), 6.0}, {QStringLiteral("height_min"), 0.0}, {QStringLiteral("height_max"), 1.0},
        {QStringLiteral("height_falloff"), 0.05}, {QStringLiteral("direction"), QJsonArray{0.0, 1.0, 0.0}},
        {QStringLiteral("noise"), 0.0}, {QStringLiteral("scale"), 4.0}, {QStringLiteral("curvature"), 0.0},
        {QStringLiteral("ao"), 0.0}, {QStringLiteral("exposure"), 0.0}, {QStringLiteral("strokes"), QJsonArray{}}};
    QString material;
    if (preset == QStringLiteral("summit_snow")) {
        material = QStringLiteral("snow");
        layer.insert(QStringLiteral("slope"), 65.0);
        layer.insert(QStringLiteral("height_min"), 0.55);
        layer.insert(QStringLiteral("height_falloff"), 0.16);
        layer.insert(QStringLiteral("noise"), 0.25);
    } else if (preset == QStringLiteral("snow_patina")) {
        material = QStringLiteral("snow");
        layer.insert(QStringLiteral("slope"), 42.0);
        layer.insert(QStringLiteral("softness"), 18.0);
        layer.insert(QStringLiteral("patina"), 0.25);
        layer.insert(QStringLiteral("noise"), 0.35);
    } else if (preset == QStringLiteral("foliage_snow") || preset == QStringLiteral("fresh_snow")) {
        material = QStringLiteral("snow");
        layer.insert(QStringLiteral("activation"), QStringLiteral("snow"));
        layer.insert(QStringLiteral("noise"), 0.25);
        if (preset == QStringLiteral("foliage_snow")) {
            layer.insert(QStringLiteral("projection"), QStringLiteral("foliage"));
        } else {
            layer.insert(QStringLiteral("slope"), 55.0);
        }
    } else if (preset == QStringLiteral("dust")) {
        material = QStringLiteral("dust");
        layer.insert(QStringLiteral("activation"), QStringLiteral("dust"));
        layer.insert(QStringLiteral("slope"), 35.0);
        layer.insert(QStringLiteral("noise"), 0.45);
    } else if (preset == QStringLiteral("permanent_snow") || preset == QStringLiteral("heavy_snow")) {
        material = QStringLiteral("snow");
        const bool heavy = preset == QStringLiteral("heavy_snow");
        layer.insert(QStringLiteral("slope"), heavy ? 78.0 : 55.0);
        layer.insert(QStringLiteral("noise"), heavy ? 0.1 : 0.3);
        if (heavy) {
            layer.insert(QStringLiteral("activation"), QStringLiteral("snow"));
        }
    } else if (preset == QStringLiteral("wind_sand") || preset == QStringLiteral("foliage_dust")) {
        material = QStringLiteral("dust");
        layer.insert(QStringLiteral("activation"), QStringLiteral("dust"));
        layer.insert(QStringLiteral("noise"), 0.36);
        layer.insert(QStringLiteral("direction"), QJsonArray{0.75, 1.0, 0.15});
        layer.insert(QStringLiteral("slope"), 63.0);
        if (preset == QStringLiteral("foliage_dust")) {
            layer.insert(QStringLiteral("projection"), QStringLiteral("foliage"));
        }
    } else if (preset == QStringLiteral("frost")) {
        material = QStringLiteral("ice");
        layer.insert(QStringLiteral("slope"), 115.0);
        layer.insert(QStringLiteral("opacity"), 0.52);
        layer.insert(QStringLiteral("noise"), 0.65);
    } else if (preset == QStringLiteral("weathering")) {
        material = QStringLiteral("rock");
        layer.insert(QStringLiteral("slope"), 155.0);
        layer.insert(QStringLiteral("curvature"), 0.85);
        layer.insert(QStringLiteral("noise"), 0.55);
    } else if (preset == QStringLiteral("moss")) {
        material = preset;
        layer.insert(QStringLiteral("height_max"), 0.45);
        layer.insert(QStringLiteral("noise"), 0.45);
        layer.insert(QStringLiteral("ao"), 0.35);
    } else if (preset == QStringLiteral("ice")) {
        material = preset;
        layer.insert(QStringLiteral("noise"), 0.3);
        layer.insert(QStringLiteral("curvature"), -0.5);
    } else if (preset == QStringLiteral("wet")) {
        material = preset;
        layer.insert(QStringLiteral("activation"), QStringLiteral("wetness"));
        layer.insert(QStringLiteral("noise"), 0.15);
    }
    if (!material.isEmpty()) {
        layer.insert(QStringLiteral("material"), QStringLiteral("res://materials/coatings/%1.tres").arg(material));
    }
    return layer;
}

} // namespace

MaterialStackPane::MaterialStackPane(const QString &project, QWidget *parent) : QWidget(parent), project_(project) {
    setObjectName(QStringLiteral("materialStackPane"));
    auto *layout = new QVBoxLayout(this);
    layout->setContentsMargins(6, 6, 6, 6);
    header_ = new QWidget(this);
    auto *head = new QVBoxLayout(header_);
    head->setContentsMargins(0, 0, 0, 0);
    head->setSpacing(4);
    layout->addWidget(header_);
    auto *binding = surfaceForm_ = new QFormLayout;
    surface_ = picker(this, {}, tr("Choose the surface to paint or inspect. Each group has its own Apply To setting."));
    surface_->setObjectName(QStringLiteral("materialStackSurface"));
    addField(*binding, tr("&Surface"), *surface_);
    base_ = new QPushButton(this);
    base_->setObjectName("layerBaseMaterial");
    base_->setAutoDefault(false);
    base_->hide();
    connect(base_, &QPushButton::clicked, this, [this] {
        if (editBase) editBase(base_->property("path").toString());
    });
    head->addLayout(binding);
    recipeHost_ = new QVBoxLayout;
    recipeHost_->setObjectName("materialRecipeHost");
    head->addLayout(recipeHost_);
    auto *content = new QWidget(this);
    auto *fields = new QVBoxLayout(content);
    fields->setContentsMargins(0, 0, 4, 0);
    layout->addWidget(authoringScrollArea(content), 1);
    buildLayers(*head);
    head->addWidget(base_);
    base_->show();
    savedMask_ = new QPushButton(content);
    savedMask_->setObjectName("layerSavedMask");
    savedMask_->setAutoDefault(false);
    savedMask_->setIconSize(QSize(36, 36));
    fields->addWidget(savedMask_);
    connect(savedMask_, &QPushButton::clicked, this, [this] {
        if (inspectMask) inspectMask(savedMask_->property("path").toString());
    });
    output_ = new QLabel(content);
    output_->setTextFormat(Qt::PlainText);
    output_->setTextInteractionFlags(Qt::TextSelectableByMouse);
    output_->setWordWrap(true);
    fields->addWidget(output_);
    buildRules(*fields);
    buildPreview(*fields);
    buildPublication(*fields, *layout);
    fields->addStretch();
    connect(surface_, &QComboBox::currentIndexChanged, this, [this] {
        if (updating_) {
            return;
        }
        loadSurface(true);
        if (surfaceChanged) {
            surfaceChanged(slot());
        }
        notify();
    });
    refresh();
}

void MaterialStackPane::buildLayers(QVBoxLayout &layout) {
    auto *addRow = new QHBoxLayout;
    preset_ = picker(this, {{tr("Custom Layer"), QStringLiteral("custom")}, {tr("Summit Snow"), QStringLiteral("summit_snow")},
            {tr("Snow Patina"), QStringLiteral("snow_patina")},
            {tr("Fresh Snow"), QStringLiteral("fresh_snow")}, {tr("Foliage Snow"), QStringLiteral("foliage_snow")},
            {tr("Desert Dust"), QStringLiteral("dust")}, {tr("Moss"), QStringLiteral("moss")},
            {tr("Ice"), QStringLiteral("ice")}, {tr("Wet Surface"), QStringLiteral("wet")},
            {tr("Permanent Snow"), QStringLiteral("permanent_snow")}, {tr("Heavy Snow"), QStringLiteral("heavy_snow")},
            {tr("Windblown Sand"), QStringLiteral("wind_sand")}, {tr("Foliage Dust"), QStringLiteral("foliage_dust")},
            {tr("Frost"), QStringLiteral("frost")}, {tr("Rock Weathering"), QStringLiteral("weathering")}},
            tr("Choose a starting layer. You can edit all of its properties after adding it."));
    preset_->setObjectName(QStringLiteral("materialStackPreset"));
    addRow->addWidget(preset_, 1);
    add_ = push(*addRow, tr("Add Group"), tr("Add a material group. Surface finishes start below snow and weather deposits."));

    layout.addLayout(addRow);
    layers_ = new QListWidget(this);
    layers_->setObjectName(QStringLiteral("materialStackLayers"));
    layers_->setAccessibleName(tr("Material stack"));
    layers_->setToolTip(tr("The top group covers those below. Clear a checkbox to disable a group. Weather deposits settle over permanent surfaces."));
    layers_->setFixedHeight(90);
    layout.addWidget(layers_);
    auto *order = addRow;
    up_ = push(*order, tr("Up"), tr("Move the selected layer above its neighbor."));
    down_ = push(*order, tr("Down"), tr("Move the selected layer below its neighbor."));
    remove_ = push(*order, tr("Remove"), tr("Remove the selected layer from this draft."));
    const auto compact = [](QPushButton *tool, const QString &icon) {
        tool->setAccessibleName(tool->text());
        tool->setText({});
        tool->setIcon(Appearance::recordIcon(icon));
        tool->setFlat(true);
        tool->setFixedSize(26, 26);
    };
    compact(add_, "AreaAdd");
    compact(up_, "MoveEarlier");
    compact(down_, "MoveLater");
    compact(remove_, "AreaRemove");

    connect(add_, &QPushButton::clicked, this, &MaterialStackPane::addLayer);
    connect(up_, &QPushButton::clicked, this, [this] { moveLayer(1); });
    connect(down_, &QPushButton::clicked, this, [this] { moveLayer(-1); });
    connect(remove_, &QPushButton::clicked, this, [this] {
        auto layers = draft_.value(QStringLiteral("layers")).toArray();
        if (layer_ >= 0 && layer_ < layers.size()) {
            layers.removeAt(layer_);
            editLayers(layers, qMin(layer_, int(layers.size()) - 1), 0);
        }
    });
    connect(layers_, &QListWidget::currentRowChanged, this, [this](int row) {
        if (!updating_) {
            if (row >= 0 && layerSelected) layerSelected();
            layer_ = row < 0 ? -1 : layers_->count() - row - 1;
            operation_ = 0;
            refresh();
            notify();
        }
    });
    connect(layers_, &QListWidget::itemChanged, this, [this](QListWidgetItem *item) {
        if (updating_) {
            return;
        }
        auto layers = draft_.value(QStringLiteral("layers")).toArray();
        const int index = layers_->count() - layers_->row(item) - 1;
        auto layer = layers.at(index).toObject();
        layer.insert(QStringLiteral("enabled"), item->checkState() == Qt::Checked);
        layers.replace(index, layer);
        // Preserve the selected items while the list emits its check-state change.
        auto stack = draft_;
        stack.insert(QStringLiteral("layers"), layers);
        undo_.append({draft_, layer_, operation_});
        if (undo_.size() > historyLimit) {
            undo_.removeFirst();
        }
        redo_.clear();
        draft_ = stack;
        notify();
    });
}

void MaterialStackPane::buildOperations(QVBoxLayout &layout) {
    operationPanel_ = new QWidget(rules_);
    auto *column = new QVBoxLayout(operationPanel_);
    column->setContentsMargins(0, 0, 0, 0);
    auto *actions = new QHBoxLayout;
    auto *label = new QLabel(tr("Mask"), operationPanel_);
    operations_ = picker(operationPanel_, {}, tr("Choose a mask operation to edit or paint. Operations are applied in the listed order."));
    operations_->setObjectName("materialMaskOperations");
    operations_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    operations_->setMinimumContentsLength(12);
    label->setBuddy(operations_);
    actions->addWidget(label);
    actions->addWidget(operations_, 1);

    const auto button = [&](const QString &icon, const QString &name, const QString &title, const QString &tooltip) {
        auto *tool = paintButton(operationPanel_, icon, title, tooltip);
        tool->setObjectName(name);
        actions->addWidget(tool);
        return tool;
    };
    addOperation_ = button("AreaAdd", "materialMaskOperationAdd", tr("Add Mask Operation"),
            tr("Add procedural rules and paint to the current group."));
    earlierOperation_ = button("MoveEarlier", "materialMaskOperationUp", tr("Apply Earlier"),
            tr("Use this operation before the previous operation."));
    laterOperation_ = button("MoveLater", "materialMaskOperationDown", tr("Apply Later"),
            tr("Use this operation after the next operation."));
    removeOperation_ = button("AreaRemove", "materialMaskOperationRemove", tr("Remove Mask Operation"),
            tr("Remove this operation from the draft."));
    column->addLayout(actions);
    connect(addOperation_, &QToolButton::clicked, this, &MaterialStackPane::addOperation);
    connect(earlierOperation_, &QToolButton::clicked, this, [this] { moveOperation(-1); });
    connect(laterOperation_, &QToolButton::clicked, this, [this] { moveOperation(1); });
    connect(removeOperation_, &QToolButton::clicked, this, &MaterialStackPane::removeOperation);
    connect(operations_, &QComboBox::currentIndexChanged, this, [this](int index) {
        if (updating_ || index < 0 || index == operation_) return;
        operation_ = index;
        refresh();
        notify();
    });

    operationFields_ = new QWidget(operationPanel_);
    auto *form = new QFormLayout(operationFields_);
    form->setContentsMargins(0, 0, 0, 0);
    auto *identity = new QWidget(operationFields_);
    auto *identityRow = new QHBoxLayout(identity);
    identityRow->setContentsMargins(0, 0, 0, 0);
    operationEnabled_ = new QCheckBox(identity);
    operationEnabled_->setAccessibleName(tr("Enable Mask Operation"));
    operationEnabled_->setToolTip(tr("Include this operation when combining the mask."));
    identityRow->addWidget(operationEnabled_);
    operationName_ = new QLineEdit(identity);
    operationName_->setObjectName("materialMaskOperationName");
    operationName_->setMaxLength(80);
    operationName_->setAccessibleName(tr("Mask Operation Name"));
    identityRow->addWidget(operationName_, 1);
    form->addRow(tr("Operation"), identity);

    blend_ = picker(operationFields_, {{tr("Add"), "add"}, {tr("Subtract"), "subtract"},
            {tr("Multiply"), "multiply"}, {tr("Minimum"), "min"}, {tr("Maximum"), "max"},
            {tr("Replace"), "replace"}}, tr("Combine this mask with the result of earlier operations."));
    blend_->setObjectName("materialMaskOperationBlend");
    addField(*form, tr("Blend"), *blend_);
    operationOpacity_ = number(operationFields_, 0, 1, .01, 1, tr("Strength of this operation in the combined mask."));
    operationOpacity_->setObjectName("materialMaskOperationStrength");
    addField(*form, tr("Strength"), *operationOpacity_);
    connect(operationName_, &QLineEdit::editingFinished, this, [this] {
        setOperationValue("name", operationName_->text().trimmed());
    });
    connect(operationEnabled_, &QCheckBox::toggled, this, [this](bool enabled) { setOperationValue("enabled", enabled); });
    connect(blend_, &QComboBox::currentIndexChanged, this, [this] { setOperationValue("blend", blend_->currentData().toString()); });
    connect(operationOpacity_, &QDoubleSpinBox::valueChanged, this, [this](double strength) { setOperationValue("opacity", strength); });
    column->addWidget(operationFields_);
    layout.addWidget(operationPanel_);
}

void MaterialStackPane::buildRules(QVBoxLayout &layout) {
    rules_ = new QWidget(this);
    auto *rows = new QVBoxLayout(rules_);
    rows->setContentsMargins(0, 0, 0, 0);
    auto *base = new QFormLayout;
    name_ = new QLineEdit(rules_);
    name_->setMaxLength(80);
    name_->setToolTip(tr("Name shown in the layer list."));
    addField(*base, tr("Name"), *name_);
    connect(name_, &QLineEdit::editingFinished, this, [this] { setLayerValue(QStringLiteral("name"), name_->text().trimmed()); });

    const auto resourceRow = [&](QLineEdit *&field, const QString &label, const QString &hint,
            const QString &directory, const QString &filter, const QString &key, const QString &type) {
        auto *holder = new QWidget(rules_);
        auto *row = new QHBoxLayout(holder);
        row->setContentsMargins(0, 0, 0, 0);
        holder->setToolTip(hint);
        field = new QLineEdit(holder);
        field->setToolTip(hint);
        row->addWidget(field, 1);
        auto *browse = push(*row, tr("…"), hint);
        browse->setAccessibleName(tr("Choose %1").arg(label));
        base->addRow(label, holder);
        const auto commit = [this, field, key](const QString &path) {
            field->setText(path);
            setLayerValue(key, path);
        };
        connect(field, &QLineEdit::editingFinished, this, [field, commit] { commit(field->text().trimmed()); });
        connect(browse, &QPushButton::clicked, this, [this, field, label, directory, filter, key] {
            chooseResource(*field, tr("Choose %1").arg(label), directory, filter, key);
        });
        AssetReferenceDrop::install(field, [type](const auto &asset) { return asset.type == type; },
                [commit](const auto &asset) { commit(asset.path); });
    };
    resourceRow(material_, tr("Material"), tr("Choose a saved PBR Material or drop one from the Object Window."),
            QStringLiteral("materials"), tr("Godot Material (*.tres *.res *.material)"),
            QStringLiteral("material"), QStringLiteral("Material"));
    activation_ = picker(rules_, {{tr("Permanent"), QStringLiteral("permanent")}, {tr("Snow Accumulation"), QStringLiteral("snow")},
            {tr("Dust Accumulation"), QStringLiteral("dust")}, {tr("Wetness"), QStringLiteral("wetness")},
            {tr("Manual"), QStringLiteral("manual")}}, tr("Choose whether the layer is always present, follows the weather, or uses its authored opacity."));
    targetMode_ = picker(rules_, {{tr("Entire Mesh"), "all"}, {tr("Selected Surfaces"), "selected"}},
            tr("Apply this group and all its masks to every supported surface or choose individual ones."));
    targetMode_->setObjectName("layerTargetMode");
    targetForm_ = base;
    addField(*base, tr("Apply To"), *targetMode_);
    targets_ = new QListWidget(rules_);
    targets_->setObjectName("layerTargets");
    targets_->setAccessibleName(tr("Selected Surfaces"));
    targets_->setSelectionMode(QAbstractItemView::SingleSelection);
    targets_->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    targets_->setTextElideMode(Qt::ElideMiddle);
    base->addRow(targets_);
    connect(targetMode_, &QComboBox::currentIndexChanged, this, [this](int index) {
        if (updating_ || layer_ < 0) return;
        setLayerValue("targets", index == 0 ? QJsonValue(QJsonValue::Undefined) : QJsonValue(QJsonArray{slot()}));
    });
    connect(targets_, &QListWidget::itemChanged, this, [this](QListWidgetItem *item) {
        if (updating_ || layer_ < 0) return;
        QJsonArray ids;
        for (int i = 0; i < targets_->count(); ++i) {
            const auto *entry = targets_->item(i);
            if (entry->checkState() == Qt::Checked) ids.append(entry->data(Qt::UserRole).toString());
        }
        if (ids.isEmpty()) {
            const QSignalBlocker block(targets_);
            item->setCheckState(Qt::Checked);
            setFeedback(tr("Keep one surface selected or disable the group."));
            return;
        }
        setLayerValue("targets", ids);
    });
    projection_ = picker(rules_, {{tr("Auto"), QStringLiteral("auto")}, {tr("Geometric"), QStringLiteral("geometric")}, {tr("Foliage"), QStringLiteral("foliage")},
            {tr("Texture Mask"), QStringLiteral("mask")}, {tr("Texture Variant"), QStringLiteral("variant")}},
            tr("Auto chooses Foliage for leaves and grass, Geometric for wood and solid surfaces. Geometric projection follows mesh normals. Foliage works with alpha cards. A texture mask or variant uses the surface's UV coordinates."));
    addField(*base, tr("Activation"), *activation_);
    connect(activation_, &QComboBox::currentIndexChanged, this, [this] { setLayerValue(QStringLiteral("activation"), activation_->currentData().toString()); });
    connect(projection_, &QComboBox::currentIndexChanged, this, [this] { setLayerValue(QStringLiteral("projection"), projection_->currentData().toString()); });

    const auto scalar = [&](QFormLayout &form, const QString &key, const QString &label, double minimum,
            double maximum, double step, double defaultValue, const QString &help, const QString &suffix = {}) {
        auto *field = number(form.parentWidget() ? form.parentWidget() : rules_, minimum, maximum, step, defaultValue, help, suffix);
        field->setProperty("layerDefault", defaultValue);
        field->setObjectName("layer_" + key);
        parameters_.insert(key, field);
        // A quarter-unit asinh scale puts the default 4 near mid-travel.
        addField(form, label, *field, key == QStringLiteral("scale") ? 0.25 : 0.0);
        connect(field, &QDoubleSpinBox::valueChanged, this, [this, key](double value) { setLayerValue(key, value); });
    };
    scalar(*base, QStringLiteral("opacity"), tr("Group Opacity"), 0, 1, .01, 1,
            tr("Maximum blend of the material with the combined mask."));
    rows->addLayout(base);
    buildOperations(*rows);
    auto *maskSettings = new QFormLayout;
    addField(*maskSettings, tr("Projection"), *projection_);
    scalar(*maskSettings, QStringLiteral("coverage"), tr("Coverage"), 0, 1, .01, 1, tr("Amount of the procedural mask to fill, from 0 to 1."));
    scalar(*maskSettings, QStringLiteral("patina"), tr("Patina"), 0, 1, .01, 0,
            tr("Minimum geometric coating on steep faces. Fades under overhangs. Height, noise, masks, paint and activation still apply."));
    rows->addLayout(maskSettings);

    auto *conditions = new QWidget(rules_);
    auto *advanced = new QFormLayout(conditions);
    scalar(*advanced, QStringLiteral("slope"), tr("Maximum Slope"), 0, 180, 1, 90,
            tr("Angle from the projection direction. Values above 90° allow coverage under overhangs."), tr("°"));
    scalar(*advanced, QStringLiteral("softness"), tr("Edge Softness"), 0, 90, 1, 6,
            tr("Blend width in degrees, up to Maximum Slope or 90°, whichever is smaller."), tr("°"));
    auto *direction = new QWidget(conditions);
    auto *vector = new QFormLayout(direction);
    vector->setContentsMargins(0, 0, 0, 0);
    direction->setToolTip(tr("Local-space direction entered as X, Y, Z. The default points upwards."));
    for (const auto &axis : {tr("X"), tr("Y"), tr("Z")}) {
        auto *field = number(direction, -10, 10, .01, axis == tr("Y") ? 1 : 0, direction->toolTip());
        field->setAccessibleName(tr("Direction %1").arg(axis));
        auto *axisControl = new TuningControl(field);
        vector->addRow(axis, axisControl);
        direction_.append(field);
        connect(field, &QDoubleSpinBox::valueChanged, this, [this] { setLayerValue(QStringLiteral("direction"), values(direction_)); });
    }
    advanced->addRow(tr("Direction"), direction);

    heightUnits_ = picker(conditions, {{tr("Relative (0–1)"), QStringLiteral("relative")},
            {tr("Local Y (m)"), QStringLiteral("metres")}},
            tr("Use fractions of mesh height or absolute Y coordinates in local metres. Changing units resets the height range."));
    addField(*advanced, tr("Height Units"), *heightUnits_);
    connect(heightUnits_, &QComboBox::currentIndexChanged, this, [this] {
        setLayerValue(QStringLiteral("height_units"), heightUnits_->currentData().toString());
    });
    scalar(*advanced, QStringLiteral("height_min"), tr("Minimum Height"), 0, 1, .01, 0,
            tr("Lower edge relative to the bottom (0) and top (1) of the mesh."));
    scalar(*advanced, QStringLiteral("height_max"), tr("Maximum Height"), 0, 1, .01, 1,
            tr("Upper edge relative to the bottom (0) and top (1) of the mesh."));
    scalar(*advanced, QStringLiteral("height_falloff"), tr("Height Falloff"), 0, 1, .01, .05,
            tr("Blend width around the height boundaries as a fraction of the mesh height."));
    scalar(*advanced, QStringLiteral("noise"), tr("Noise"), 0, 1, .01, 0, tr("Strength of the variation in coverage, from 0 to 1."));
    scalar(*advanced, QStringLiteral("scale"), tr("Noise Scale"), .01, 128, .001, 4,
            tr("Size of the 3D pattern. Increase for finer patches. Set Noise above zero to see the effect."));
    scalar(*advanced, QStringLiteral("curvature"), tr("Curvature"), -1, 1, .01, 0,
            tr("Shape preference. Negative favors concavity, positive favors convexity, and zero disables it."));
    scalar(*advanced, QStringLiteral("curvature_gain"), tr("Curvature Contrast"), 0, 8, .01, 1,
            tr("Amplify subtle ridges and grooves around neutral curvature. Requires nonzero Curvature."));
    scalar(*advanced, QStringLiteral("ao"), tr("Ambient Occlusion"), -1, 1, .01, 0,
            tr("Occlusion preference. Positive favors sheltered areas, negative favors open areas, and zero disables it."));
    scalar(*advanced, QStringLiteral("ao_gain"), tr("AO Gain"), 0, 5, .01, 1,
            tr("Amplify partial occlusion before selecting sheltered or open areas. Requires nonzero Ambient Occlusion."));
    scalar(*advanced, QStringLiteral("exposure"), tr("Exposure"), 0, 1, .01, 0,
            tr("Influence of exposure in the projection direction, from 0 to 1."));
    vertex_ = picker(conditions, {{tr("None"), QStringLiteral("none")}, {tr("Red"), QStringLiteral("r")},
            {tr("Green"), QStringLiteral("g")}, {tr("Blue"), QStringLiteral("b")}, {tr("Alpha"), QStringLiteral("a")}},
            tr("Optional vertex color channel to use as an additional mask."));
    addField(*advanced, tr("Vertex Mask"), *vertex_);
    for (auto *slider : rules_->findChildren<QSlider *>()) {
        connect(slider, &QSlider::sliderPressed, this, [this] {
            dragActive_ = true;
            dragRecorded_ = false;
        });
        connect(slider, &QSlider::sliderReleased, this, [this] { dragActive_ = false; });
    }
    connect(vertex_, &QComboBox::currentIndexChanged, this, [this] { setLayerValue(QStringLiteral("vertex"), vertex_->currentData().toString()); });
    rows->addWidget(authoringSection(conditions, QStringLiteral("stackConditions"), tr("Procedural Conditions"),
            tr("Control where this mask operation applies to the selected mesh surface.")));
    rows->addWidget(conditions);

    auto *maskForm = new QFormLayout;
    base = maskForm;
    resourceRow(mask_, tr("Mask Texture"), tr("Optional greyscale image sampled in the original mesh UVs. Leave blank for unrestricted coverage."),
            QStringLiteral("textures"), tr("Images and Godot Textures (*.png *.webp *.jpg *.jpeg *.tga *.dds *.exr *.tres *.res)"),
            QStringLiteral("mask"), QStringLiteral("Texture"));
    rows->addLayout(maskForm);
    layout.addWidget(rules_);
}

void MaterialStackPane::buildPreview(QVBoxLayout &layout) {
    auto *preview = new QWidget(this);
    auto *rows = new QFormLayout(preview);
    view_ = picker(preview, {{tr("Lit"), QStringLiteral("lit")}, {tr("Mask"), QStringLiteral("mask")},
            {tr("Normals"), QStringLiteral("normals")}, {tr("Curvature"), QStringLiteral("curvature")},
            {tr("Paint"), QStringLiteral("paint")}}, tr("Preview the complete stack or inspect one of its inputs."));
    addField(*rows, tr("View"), *view_);
    solo_ = new QCheckBox(tr("Isolate Selected Group"), preview);
    solo_->setToolTip(tr("See the selected layer over the base material without the other layers."));
    rows->addRow(solo_);
    simulate_ = new QCheckBox(tr("Simulate"), preview);
    simulate_->setObjectName("simulateLayerWeather");
    simulate_->setToolTip(tr("Use live weather accumulation. Turn off to preview layers with the sliders in any weather."));
    rows->addRow(simulate_);
    connect(simulate_, &QCheckBox::toggled, this, [this] { notify(); });
    connect(view_, &QComboBox::currentIndexChanged, this, [this] { notify(); });
    connect(solo_, &QCheckBox::toggled, this, [this] { notify(); });
    for (const auto &label : {tr("Rain"), tr("Snow"), tr("Dust")}) {
        auto *field = number(preview, 0, 100, 1, 100, tr("Preview activation from 0 to 100 percent. This value is not saved."), tr("%"));
        addField(*rows, label, *field);
        weather_.append(field);
        connect(field, &QDoubleSpinBox::valueChanged, this, [this] { notify(); });
    }
    layout.addWidget(authoringSection(preview, QStringLiteral("stackPreview"), tr("Layer Preview"),
            tr("Inspect the layer mask and test weather activation without changing the saved asset.")));
    layout.addWidget(preview);

    auto *paint = new PaintStrip(this);
    paintToolbar_ = paint;
    paint->setObjectName("meshPaintToolbar");
    paint->setAccessibleName(tr("Paint Mask"));
    paint->hide();
    tools_ = new QButtonGroup(this);
    const auto mode = [this,paint](const QString &id, const QString &icon, const QString &title, const QString &tip) {
        auto *button = paintButton(paint, icon, title, tip);
        button->setCheckable(true);
        button->setProperty("tool", id);
        tools_->addButton(button);
        paint->icons->addWidget(button);
        button->setChecked(id == "off");
    };
    mode("off","Navigate",tr("Navigate"),tr("Turn off painting and use the camera."));
    mode("paint","RegionBrush",tr("Paint"),tr("Drag to add to the mask. Hold Shift to erase."));
    mode("erase","MaskErase",tr("Erase"),tr("Drag to erase the mask. Hold Shift to paint."));
    mode("smooth","MaskSmooth",tr("Smooth"),tr("Soften mask edges. Hold Shift to erase."));
    connect(tools_, &QButtonGroup::buttonToggled, this, [this](QAbstractButton *,bool checked) {
        if (checked) notify();
    });
    paint->divider();
    alpha_ = paintButton(paint,"MaskRound",tr("Brush Alpha"),tr("Round"));
    alpha_->setObjectName("meshBrushAlpha");
    alpha_->setPopupMode(QToolButton::InstantPopup);
    auto *menu = new QMenu(alpha_);
    alpha_->setMenu(menu);
    auto *group = new QActionGroup(menu);
    const auto addAlpha = [this,menu,group](const QIcon &icon,const QString &label,const QString &id) {
        auto *action = menu->addAction(icon,label);
        group->addAction(action);
        action->setCheckable(true);
        action->setChecked(id.isEmpty());
        action->setData(id);
        connect(action,&QAction::triggered,this,[this,action] {
            alpha_->setIcon(action->icon());
            alpha_->setProperty("alphaId", action->data());
            alpha_->setToolTip(tr("Brush Alpha · %1").arg(action->text()));
            if (!updating_ && brushChanged && brushTool() != "off") brushChanged();
        });
        return action;
    };
    addAlpha(Appearance::recordIcon("MaskRound"),tr("Round"),{});
    const QDir folder(QDir(project_).filePath("CreationKit/brushes"));
    const QPixmap atlas(folder.filePath("grunge.png"));
    const QList<Choice> shapes{{tr("Sponge"),"sponge"},{tr("Powder"),"powder"},
        {tr("Bristles"),"bristles"},{tr("Lichen"),"lichen"}};
    for (int i = 0; !atlas.isNull() && i < shapes.size(); ++i) {
        const int half = atlas.width()/2;
        addAlpha(QIcon(atlas.copy((i%2)*half,(i/2)*half,half,half)), shapes[i].text, shapes[i].value);
    }
    for (const auto &name : folder.entryList({"*.png"}, QDir::Files | QDir::NoSymLinks)) {
        if (name != "grunge.png") addAlpha(QIcon(folder.filePath(name)), QFileInfo(name).completeBaseName(), name);
    }
    paint->icons->addWidget(alpha_);
    auto *load = paintButton(paint,"Open",tr("Import Alpha…"),tr("Add a grayscale or transparent PNG to the brush library."));
    paint->icons->addWidget(load);
    connect(load,&QToolButton::clicked,this,[this,folder,menu,addAlpha] {
        const auto path = QFileDialog::getOpenFileName(this,tr("Import Brush Alpha"),project_,tr("PNG image (*.png)"));
        if (path.isEmpty()) return;
        QImageReader reader(path,"png");
        const auto size = reader.size();
        if (!size.isValid() || size.width() > 2048 || size.height() > 2048 || reader.read().isNull()) {
            setFeedback(tr("Choose a valid PNG up to 2048 × 2048."));
            return;
        }
        QFile input(path);
        if (!input.open(QIODevice::ReadOnly)) { setFeedback(input.errorString()); return; }
        const auto bytes = input.readAll();
        const auto name = QFileInfo(path).completeBaseName().left(40) + "_" +
                QString::fromLatin1(QCryptographicHash::hash(bytes,QCryptographicHash::Sha256).toHex().left(16)) + ".png";
        const auto destination = folder.filePath(name);
        if (!QFileInfo::exists(destination)) {
            QSaveFile file(destination);
            if (!file.open(QIODevice::WriteOnly) || file.write(bytes) != bytes.size() || !file.commit()) {
                setFeedback(file.errorString());
                return;
            }
        }
        for (auto *action : menu->actions()) {
            if (action->data().toString() == name) { action->trigger(); return; }
        }
        addAlpha(QIcon(destination),QFileInfo(path).completeBaseName(),name)->trigger();
    });
    const auto brushEdit = [this] {
        if (!updating_ && brushChanged && brushTool() != "off") brushChanged();
    };
    const auto brushNumber = [&](const QString &label, double minimum, double maximum, double value, const QString &help) {
        auto *field = number(paint, minimum, maximum, 1, value, help, tr("%"));
        brush_.append(field);
        field->setAccessibleName(label);
        auto *column = new QBoxLayout(QBoxLayout::LeftToRight);
        column->setSpacing(5);
        auto *caption = new QLabel(label, paint);
        caption->setToolTip(help);
        column->addWidget(caption);
        auto *adjust = new TuningControl(field, 44);
        caption->setSizePolicy(QSizePolicy::Fixed,QSizePolicy::Preferred);
        adjust->slider->setMinimumWidth(42);
        field->setAlignment(Qt::AlignCenter);
        field->setFrame(false);
        column->addWidget(adjust,1);
        paint->parameters.append(column);
        paint->controls->addLayout(column,1);
        connect(field, &QDoubleSpinBox::valueChanged, this, brushEdit);
    };
    brushNumber(tr("Radius"), 1, 100, 3, tr("Shift + wheel or [ / ] changes radius relative to the longest mesh axis."));
    brushNumber(tr("Strength"), 1, 100, 100, tr("Ctrl + wheel or Ctrl + [ / ] changes strength."));
    brushNumber(tr("Falloff"), 0, 100, 50, tr("Ctrl + Shift + wheel or Ctrl + Shift + [ / ] changes edge softness."));
    paint->divider();

    paintEdits_ = new QWidget(paint);
    auto *paintTools = new QGridLayout(paintEdits_);
    paintTools->setSpacing(1);
    paintTools->setContentsMargins(0, 0, 0, 0);
    const QList<Choice> operations{{tr("Fill"), QStringLiteral("fill")}, {tr("Clear"), QStringLiteral("clear")},
            {tr("Invert"), QStringLiteral("invert")}, {tr("Reset Paint"), QStringLiteral("reset")}};
    const QStringList icons{"MaskFill", "BoundaryClear", "MaskInvert", "MaskReset"};
    for (int i = 0; i < operations.size(); ++i) {
        const auto &operation = operations.at(i);
        const auto tip = operation.value == QStringLiteral("reset") ? tr("Remove the brush edits and restore the procedural mask.") :
                tr("Apply this action to the entire selected layer mask.");
        auto *button = paintButton(paintEdits_,icons.at(i),operation.text,tip);
        paintTools->addWidget(button, 0, i);
        connect(button, &QToolButton::clicked, this, [this, operation] { editPaint(operation.value); });
    }
    paint->icons->addWidget(paintEdits_);
    paint->icons->addStretch();
    paint->setToolTip(tr("Hold Shift to invert the brush. Shift + wheel: radius. Ctrl + wheel: strength. Ctrl + Shift + wheel: falloff."));
}

void MaterialStackPane::buildPublication(QVBoxLayout &layout, QVBoxLayout &footer) {
    auto *publication = new QWidget(this);
    auto *form = new QFormLayout(publication);
    mode_ = picker(publication, {{tr("Baked Masks"), QStringLiteral("masks")}, {tr("Baked Material"), QStringLiteral("material")},
            {tr("Runtime Procedural"), QStringLiteral("runtime")}},
            tr("Masks retain separate layer textures. Save again to refresh changed material properties. A baked material flattens permanent layers. Runtime procedural evaluates rules on the mesh."));
    resolution_ = picker(publication, {{QStringLiteral("256"), QStringLiteral("256")}, {QStringLiteral("512"), QStringLiteral("512")},
            {QStringLiteral("1024"), QStringLiteral("1024")}}, tr("Width and height in pixels for the generated textures."));
    addField(*form, tr("Output"), *mode_);
    addField(*form, tr("Resolution"), *resolution_);
    layout.addWidget(publication);
    connect(mode_, &QComboBox::currentIndexChanged, this, [this] {
        if (updating_) {
            return;
        }
        const auto mode = mode_->currentData().toString();
        if (mode == QStringLiteral("material")) {
            for (const auto &entry : draft_.value(QStringLiteral("layers")).toArray()) {
                const auto activation = entry.toObject().value(QStringLiteral("activation")).toString();
                if (activation != QStringLiteral("permanent") && activation != QStringLiteral("manual")) {
                    refresh();
                    setFeedback(tr("A baked material requires Permanent or Manual activation on every layer."));
                    return;
                }
            }
        }
        auto stack = draft_;
        stack.insert(QStringLiteral("mode"), mode);
        edit(stack, layer_);
    });
    connect(resolution_, &QComboBox::currentIndexChanged, this, [this] {
        if (!updating_) {
            auto stack = draft_;
            stack.insert(QStringLiteral("resolution"), resolution_->currentData().toString().toInt());
            edit(stack, layer_);
        }
    });
    auto *buttons = new QHBoxLayout;
    undoButton_ = push(*buttons, tr("Undo"), tr("Undo the last layer edit or stroke."));
    redoButton_ = push(*buttons, tr("Redo"), tr("Reapply the last undone edit or stroke."));
    discardButton_ = push(*buttons, tr("Discard"), tr("Restore the saved stack for the entire model."));
    buttons->setObjectName("stackHistoryActions");
    footer.addLayout(buttons);
    saveButton_ = new QPushButton(tr("Save Material"), this);
    saveButton_->setAutoDefault(false);
    saveButton_->setToolTip(tr("Save the stack and publish masks for every targeted surface. Shared base materials stay unchanged."));
    saveButton_->setObjectName(QStringLiteral("materialStackSave"));
    auto *publish = new QHBoxLayout;
    publish->addWidget(saveButton_);
    exportMapsButton_ = push(*publish, tr("Export Maps"), tr("Export masks and compatible PBR maps at full layer activation. These textures use the generated UV2 atlas. This does not save the mesh."));
    exportMapsButton_->setObjectName(QStringLiteral("materialStackExportMaps"));
    footer.addLayout(publish);
    connect(undoButton_, &QPushButton::clicked, this, [this] { stepHistory(true); });
    connect(redoButton_, &QPushButton::clicked, this, [this] { stepHistory(false); });
    auto *undoShortcut = new QShortcut(QKeySequence::Undo, this);
    auto *redoShortcut = new QShortcut(QKeySequence::Redo, this);
    undoShortcut->setContext(Qt::WidgetWithChildrenShortcut);
    redoShortcut->setContext(Qt::WidgetWithChildrenShortcut);
    connect(undoShortcut, &QShortcut::activated, undoButton_, &QPushButton::click);
    connect(redoShortcut, &QShortcut::activated, redoButton_, &QPushButton::click);
    connect(discardButton_, &QPushButton::clicked, this, &MaterialStackPane::discard);
    connect(saveButton_, &QPushButton::clicked, this, [this] { if (save) save(); });
    connect(exportMapsButton_, &QPushButton::clicked, this, [this] { if (exportMaps) exportMaps(); });
    feedback_ = new QLabel(this);
    feedback_->setTextFormat(Qt::PlainText);
    feedback_->setWordWrap(true);
    footer.addWidget(feedback_);
}

void MaterialStackPane::setSlots(const QString &model, const QJsonArray &rows, const QString &selected) {
    const bool sameModel = model_ == model;
    const auto previous = sameModel ? slot() : QString{};
    const int previousLayer = layer_;
    const int previousOperation = operation_;
    model_ = model;
    surfaces_ = rows;
    const QScopedValueRollback guard(updating_, true);
    surface_->clear();
    for (const auto &value : surfaces_) {
        const auto row = value.toObject();
        auto node = row.value(QStringLiteral("node")).toString();
        if (node == QStringLiteral(".")) {
            node = tr("Root");
        }
        const auto name = row.value(QStringLiteral("name")).toString();
        const auto id = row.value("id").toString();
        QString title = node.isEmpty() ? id : node;
        if (!name.isEmpty() && name != node) title = tr("%1 · %2").arg(title, name);
        if (name.isEmpty() && !node.isEmpty()) title = tr("%1 · Surface %2").arg(node).arg(row.value("surface").toInt());
        if (surface_->findText(title) >= 0) title += tr(" (slot %1)").arg(row.value("surface").toInt());
        surface_->addItem(title, id);
    }
    surfaceForm_->setRowVisible(surface_, surface_->count() > 1);
    const auto target = previous.isEmpty() || surface_->findData(previous) < 0 ? selected : previous;
    setChoice(*surface_, target);
    loadSurface();
    if (sameModel && previous == slot() && previousLayer >= 0 && previousLayer < layers_->count()) {
        layer_ = previousLayer;
        operation_ = previousOperation;
        refresh();
    }
}

void MaterialStackPane::selectSlot(const QString &id) {
    if (id == slot()) {
        return;
    }
    const int row = surface_->findData(id);
    if (row >= 0) {
        surface_->setCurrentIndex(row);
    }
}

QString MaterialStackPane::slot() const {
    return surface_->currentData().toString();
}

void MaterialStackPane::useAssetSave() {
    saveButton_->hide();
    base_->hide();
}

bool MaterialStackPane::needsPublication() const {
    return saveButton_->isEnabled();
}

QWidget *MaterialStackPane::detachStack() {
    layout()->removeWidget(header_);
    saveButton_->hide();
    base_->setCheckable(true);
    for (const auto &[tool, key] : {qMakePair(undoButton_, "Undo"), qMakePair(redoButton_, "Redo"),
                                    qMakePair(discardButton_, "MaskReset")}) {
        tool->setAccessibleName(tool->text());
        tool->setText({});
        tool->setIcon(Appearance::recordIcon(key));
        tool->setFlat(true);
        tool->setFixedSize(26, 26);
    }
    auto *actions = findChild<QHBoxLayout *>("stackHistoryActions");
    if (actions) actions->addWidget(exportMapsButton_, 1);
    base_->setIcon(Appearance::recordIcon("Material"));
    connect(layers_, &QListWidget::itemClicked, this, [this] { if (layerSelected) layerSelected(); });
    connect(add_, &QPushButton::clicked, this, [this] { if (layerSelected) layerSelected(); });
    return header_;
}

void MaterialStackPane::showBaseSelection(bool base) {
    base_->setChecked(base);
    const QSignalBlocker block(layers_);
    if (base) layers_->clearSelection();
    else if (auto *item = layers_->currentItem()) item->setSelected(true);
    up_->setVisible(!base);
    down_->setVisible(!base);
    remove_->setVisible(!base);
}

void MaterialStackPane::setPublicationReady(bool ready) {
    publicationReady_ = ready;
    updateControls();
}

void MaterialStackPane::markSaved() {
    original_ = draft_;
    updateControls();
}

bool MaterialStackPane::hasPaint() const {
    const auto layers = draft_.value(QStringLiteral("layers")).toArray();
    for (const auto &value : layers) {
        const auto group = value.toObject();
        if (!group.value("strokes").toArray().isEmpty()) return true;
        for (const auto &operation : group.value("operations").toArray()) {
            if (!operation.toObject().value("strokes").toArray().isEmpty()) return true;
        }
    }
    return false;
}

void MaterialStackPane::clearPaint() {
    auto layers = draft_.value(QStringLiteral("layers")).toArray();
    for (int i = 0; i < layers.size(); ++i) {
        auto layer = layers.at(i).toObject();
        layer.remove("strokes");
        auto operations = layer.value("operations").toArray();
        for (auto &&entry : operations) {
            auto operation = entry.toObject();
            operation.remove("strokes");
            entry = operation;
        }
        if (!operations.isEmpty()) layer.insert("operations", operations);
        layers.replace(i, layer);
    }
    editLayers(layers, layer_);
}

void MaterialStackPane::setAvailable(bool available) {
    available_ = available;
    updateControls();
}

void MaterialStackPane::setFeedback(const QString &message) {
    previewFeedback_ = false;
    feedback_->setText(message);
}

void MaterialStackPane::setPreviewFeedback(const QString &message) {
    if (!message.isEmpty() || previewFeedback_) {
        feedback_->setText(message);
        previewFeedback_ = !message.isEmpty();
    }
}

bool MaterialStackPane::targetsCurrentSurface() const {
    const auto group = activeLayer();
    return !group.contains("targets") || group.value("targets").toArray().contains(slot());
}

void MaterialStackPane::refreshTargets(const QJsonObject &group) {
    const bool restricted = group.contains("targets");
    const auto ids = group.value("targets").toArray();
    targetForm_->setRowVisible(targetMode_, surfaces_.size() > 1 || restricted);
    targetMode_->setCurrentIndex(restricted ? 1 : 0);
    targets_->setVisible(restricted);
    if (!restricted) return;
    const QSignalBlocker block(targets_);
    while (targets_->count() > surfaces_.size()) delete targets_->takeItem(targets_->count() - 1);
    for (int i = 0; i < surfaces_.size(); ++i) {
        const auto row = surfaces_.at(i).toObject();
        auto *item = i < targets_->count() ? targets_->item(i) : new QListWidgetItem(targets_);
        const bool allowed = row.value("stack_editable").toBool(row.value("editable").toBool());
        const auto id = row.value("id").toString();
        item->setFlags(allowed ? Qt::ItemIsEnabled | Qt::ItemIsSelectable | Qt::ItemIsUserCheckable : Qt::NoItemFlags);
        item->setData(Qt::UserRole, id);
        item->setText(surface_->itemText(i));
        item->setToolTip(allowed ? id + "\n" + row.value("material_path").toString() : tr("Unsupported surface"));
        item->setCheckState(ids.contains(id) ? Qt::Checked : Qt::Unchecked);
    }
    targets_->setFixedHeight(qBound(1, targets_->count(), 5) * qMax(20, targets_->sizeHintForRow(0)) + 6);
}

void MaterialStackPane::loadSurface(bool keepStack) {
    const auto index = surface_->currentIndex();
    const auto row = index >= 0 && index < surfaces_.size() ? surfaces_.at(index).toObject() : QJsonObject{};
    editable_ = row.value(QStringLiteral("stack_editable")).toBool(row.value(QStringLiteral("editable")).toBool());
    const auto basePath = row.value("material_path").toString();
    base_->setProperty("path", basePath);
    const auto label = basePath.isEmpty() ? row.value("material").toString(tr("Embedded")) :
            QFileInfo(basePath).completeBaseName();
    base_->setText(tr("Base Material  /  %1").arg(fontMetrics().elidedText(label, Qt::ElideMiddle, 180)));
    base_->setToolTip(tr("Edit the shared base material on this model.\n%1").arg(basePath));
    base_->setEnabled(!basePath.isEmpty() && bool(editBase));
    const auto output = row.value("layer_material").toString();
    output_->setText(tr("Saved · %1").arg(fontMetrics().elidedText(QFileInfo(output).fileName(), Qt::ElideMiddle, 218)));
    output_->setToolTip(output);
    output_->setVisible(!output.isEmpty());
    if (keepStack) {
        refresh();
        return;
    }
    QStringList stale;
    for (const auto &item : surfaces_) {
        const auto surface = item.toObject();
        if (surface.value("stale_normal").toBool()) stale.append(surface.value("id").toString());
    }
    saveButton_->setProperty("staleNormal", !stale.isEmpty());
    original_ = surfaces_.isEmpty() ? QJsonObject{} : surfaces_.first().toObject().value("mesh_stack").toObject();
    if (original_.isEmpty()) {
        // Old assets have independent stacks. Preserve their scope on first edit.
        QJsonArray groups;
        for (const auto &value : surfaces_) {
            const auto source = value.toObject();
            const auto stack = source.value("stack").toObject();
            if (stack.isEmpty()) continue;
            if (original_.isEmpty()) original_ = stack;
            if (stack.value("mode") != original_.value("mode")) original_.insert("mode", "masks");
            original_.insert("resolution", qMax(original_.value("resolution").toInt(), stack.value("resolution").toInt()));
            for (const auto &item : stack.value("layers").toArray()) {
                auto group = item.toObject();
                if (surfaces_.size() > 1) group.insert("targets", QJsonArray{source.value("id")});
                groups.append(group);
            }
        }
        if (original_.isEmpty()) original_ = defaultStack();
        original_.insert("layers", groups);
    }
    original_.insert("mesh_stack", true);
    draft_ = original_;
    undo_.clear();
    redo_.clear();
    layer_ = draft_.value(QStringLiteral("layers")).toArray().isEmpty() ? -1 : 0;
    operation_ = 0;
    setFeedback(!editable_ ? tr("This mesh surface cannot publish a material stack.") :
            stale.isEmpty() ? QString{} : tr("Base maps changed on %1. Use Save Material to update the layered materials.").arg(stale.join(", ")));
    refresh();
}

QJsonObject MaterialStackPane::activeLayer() const {
    const auto layers = draft_.value(QStringLiteral("layers")).toArray();
    return layer_ >= 0 && layer_ < layers.size() ? layers.at(layer_).toObject() : QJsonObject{};
}

QJsonObject MaterialStackPane::activeOperation() const {
    const auto group = activeLayer();
    const auto operations = group.value("operations").toArray();
    return operation_ > 0 && operation_ <= operations.size() ? operations.at(operation_ - 1).toObject() : group;
}

void MaterialStackPane::refreshOperations(const QJsonObject &group) {
    const auto operations = group.value("operations").toArray();
    operation_ = qBound(0, operation_, int(operations.size()));
    const int count = layer_ < 0 ? 0 : int(operations.size()) + 1;
    while (operations_->count() > count) operations_->removeItem(operations_->count() - 1);
    while (operations_->count() < count) operations_->addItem(QString{});
    if (count > 0) operations_->setItemText(0, tr("Initial Mask"));
    for (int i = 0; i < operations.size(); ++i) {
        const auto operation = operations.at(i).toObject();
        auto name = operation.value("name").toString();
        if (name.isEmpty()) name = tr("Operation %1").arg(i + 1);
        operations_->setItemText(i + 1, operation.value("enabled").toBool(true) ? name : tr("%1 (disabled)").arg(name));
    }
    operations_->setCurrentIndex(count == 0 ? -1 : operation_);
    operationFields_->setVisible(operation_ > 0);
    if (operation_ > 0) {
        const auto entry = operations.at(operation_ - 1).toObject();
        operationName_->setText(entry.value("name").toString());
        operationEnabled_->setChecked(entry.value("enabled").toBool(true));
        setChoice(*blend_, entry.value("blend").toString("add"));
        operationOpacity_->setValue(entry.value("opacity").toDouble(1));
    }
}

void MaterialStackPane::refresh() {
    const QScopedValueRollback guard(updating_, true);
    const auto layers = draft_.value(QStringLiteral("layers")).toArray();
    const int index = surface_->currentIndex();
    const auto masks = index >= 0 && index < surfaces_.size() ?
            surfaces_.at(index).toObject().value("masks").toArray() : QJsonArray{};
    const auto path = !dirty() && targetsCurrentSurface() && layer_ >= 0 && layer_ < masks.size() ? masks.at(layer_).toString() : QString{};
    if (path != savedMask_->property("path").toString()) {
        savedMask_->setProperty("path", path);
        if (!path.isEmpty()) {
            QImageReader reader(QDir(project_).filePath(path.mid(6)));
            reader.setScaledSize(QSize(36, 36));
            savedMask_->setIcon(QIcon(QPixmap::fromImage(reader.read())));
            savedMask_->setText(tr("Open mask · %1").arg(fontMetrics().elidedText(QFileInfo(path).fileName(), Qt::ElideMiddle, 170)));
            savedMask_->setToolTip(tr("Inspect the saved grayscale texture.\n%1").arg(path));
        }
    }
    savedMask_->setVisible(!path.isEmpty());
    // Update items in place so changing the selection doesn't invalidate an item used by Qt.
    while (layers_->count() > layers.size()) {
        delete layers_->takeItem(layers_->count() - 1);
    }
    while (layers_->count() < layers.size()) {
        auto *item = new QListWidgetItem(layers_);
        item->setFlags(item->flags() | Qt::ItemIsUserCheckable);
    }
    for (int i = 0; i < layers.size(); ++i) {
        auto *item = layers_->item(layers_->count() - i - 1);
        const auto layer = layers.at(i).toObject();
        item->setText(layer.value(QStringLiteral("name")).toString(tr("Layer")));
        item->setCheckState(layer.value(QStringLiteral("enabled")).toBool(true) ? Qt::Checked : Qt::Unchecked);
    }
    layers_->setVisible(!layers.isEmpty());
    layers_->setCurrentRow(layer_ < 0 ? -1 : layers_->count() - layer_ - 1);
    if (base_->isChecked()) layers_->clearSelection();
    const auto group = activeLayer();
    refreshTargets(group);
    refreshOperations(group);
    const auto layer = activeOperation();
    name_->setText(group.value(QStringLiteral("name")).toString());
    material_->setText(group.value(QStringLiteral("material")).toString());
    mask_->setText(layer.value(QStringLiteral("mask")).toString());
    setChoice(*activation_, group.value(QStringLiteral("activation")).toString());
    setChoice(*projection_, layer.value(QStringLiteral("projection")).toString("geometric"));
    setChoice(*vertex_, layer.value(QStringLiteral("vertex")).toString("none"));
    setChoice(*heightUnits_, layer.value(QStringLiteral("height_units")).toString(QStringLiteral("relative")));
    const bool metric = heightUnits_->currentData() == QStringLiteral("metres");
    for (const auto &key : {QStringLiteral("height_min"), QStringLiteral("height_max"), QStringLiteral("height_falloff")}) {
        auto *field = parameters_.value(key);
        field->setRange(metric && key != QStringLiteral("height_falloff") ? -100000.0 : 0.0, metric ? 100000.0 : 1.0);
        field->setSuffix(metric ? tr(" m") : QString{});
        field->setToolTip(metric ? tr("Height or transition width in the local coordinates of this mesh, in metres.") :
                                   tr("Height or transition width relative to the mesh height, from 0 to 1."));
        static_cast<TuningControl *>(field->parentWidget())->sync();
    }
    // The mask uses max(slope - softness, 0). Keep the whole slider useful
    // without overwriting the authored softness when slope temporarily drops.
    auto *softness = parameters_.value("softness");
    softness->setMaximum(qMin(90., layer.value("slope").toDouble(90.)));
    static_cast<TuningControl *>(softness->parentWidget())->sync();
    for (auto item = parameters_.cbegin(); item != parameters_.cend(); ++item) {
        const auto &definition = item.key() == "opacity" ? group : layer;
        item.value()->setValue(definition.value(item.key()).toDouble(item.value()->property("layerDefault").toDouble()));
    }
    loadValues(direction_, layer.value(QStringLiteral("direction")).toArray(), {0.0, 1.0, 0.0});
    setChoice(*mode_, draft_.value(QStringLiteral("mode")).toString());
    setChoice(*resolution_, QString::number(draft_.value(QStringLiteral("resolution")).toInt(512)));
    updateControls();
}

void MaterialStackPane::setLayerValue(const QString &key, const QJsonValue &value) {
    if (updating_ || layer_ < 0) {
        return;
    }
    const bool groupField = key == "name" || key == "material" || key == "activation" || key == "opacity" || key == "targets";
    const bool editOperation = operation_ > 0 && !groupField;
    auto layer = editOperation ? activeOperation() : activeLayer();
    if (key == QStringLiteral("activation") && mode_->currentData() == QStringLiteral("material") &&
            value != QStringLiteral("permanent") && value != QStringLiteral("manual")) {
        refresh();
        setFeedback(tr("Use Baked Masks or Runtime Procedural for weather-driven activation."));
        return;
    }
    layer.insert(key, value);
    auto layers = draft_.value(QStringLiteral("layers")).toArray();
    if (key == QStringLiteral("height_units")) {
        layer.insert(QStringLiteral("height_min"), value == QStringLiteral("metres") ? -100000.0 : 0.0);
        layer.insert(QStringLiteral("height_max"), value == QStringLiteral("metres") ? 100000.0 : 1.0);
        layer.insert(QStringLiteral("height_falloff"), 0.05);
    }
    // Preserve a valid height interval while making either endpoint editable.
    if (key == QStringLiteral("height_min") && value.toDouble() > layer.value(QStringLiteral("height_max")).toDouble(1)) {
        layer.insert(QStringLiteral("height_max"), value);
    } else if (key == QStringLiteral("height_max") && value.toDouble() < layer.value(QStringLiteral("height_min")).toDouble()) {
        layer.insert(QStringLiteral("height_min"), value);
    }
    if (editOperation) {
        auto operations = activeLayer().value("operations").toArray();
        operations.replace(operation_ - 1, layer);
        editOperations(operations, operation_);
    } else {
        layers.replace(layer_, layer);
        editLayers(layers, layer_);
    }
}

void MaterialStackPane::editOperations(const QJsonArray &operations, int operation) {
    auto layers = draft_.value("layers").toArray();
    auto group = activeLayer();
    if (operations.isEmpty()) {
        group.remove("operations");
    } else {
        group.insert("operations", operations);
    }
    layers.replace(layer_, group);
    editLayers(layers, layer_, operation);
}

void MaterialStackPane::setOperationValue(const QString &key, const QJsonValue &value) {
    if (updating_ || operation_ <= 0) return;
    auto operations = activeLayer().value("operations").toArray();
    if (operation_ > operations.size()) return;
    auto operation = operations.at(operation_ - 1).toObject();
    operation.insert(key, value);
    operations.replace(operation_ - 1, operation);
    editOperations(operations, operation_);
}

void MaterialStackPane::addOperation() {
    if (layer_ < 0) return;
    auto operations = activeLayer().value("operations").toArray();
    const auto inherited = activeOperation();
    // Start from the selected mask settings so similar slope bands are quick to author.
    auto operation = inherited;
    for (const auto *key : {"activation", "material", "operations", "strokes", "mask", "targets"}) operation.remove(key);
    if (operation.value("projection").toString() == "mask") operation.insert("projection", "geometric");
    operation.insert("name", tr("Operation %1").arg(operations.size() + 1));
    operation.insert("blend", "max");
    operation.insert("opacity", 1.0);
    operation.insert("enabled", true);
    operations.append(operation);
    editOperations(operations, int(operations.size()));
}

void MaterialStackPane::moveOperation(int direction) {
    auto operations = activeLayer().value("operations").toArray();
    const int next = operation_ + direction;
    if (operation_ < 1 || next < 1 || next > operations.size()) return;
    const auto operation = operations.at(operation_ - 1);
    operations.replace(operation_ - 1, operations.at(next - 1));
    operations.replace(next - 1, operation);
    editOperations(operations, next);
}

void MaterialStackPane::removeOperation() {
    auto operations = activeLayer().value("operations").toArray();
    if (operation_ < 1 || operation_ > operations.size()) return;
    operations.removeAt(operation_ - 1);
    editOperations(operations, qMin(operation_, int(operations.size())));
}

void MaterialStackPane::edit(const QJsonObject &stack, int layer, int operation) {
    if (stack == draft_) {
        return;
    }
    if (!dragActive_ || !dragRecorded_) {
        undo_.append({draft_, layer_, operation_});
        if (undo_.size() > historyLimit) undo_.removeFirst();
        dragRecorded_ = dragActive_;
    }
    redo_.clear();
    draft_ = stack;
    operation_ = operation >= 0 ? operation : (layer == layer_ ? operation_ : 0);
    layer_ = layer;
    refresh();
    notify();
}

void MaterialStackPane::editLayers(const QJsonArray &layers, int layer, int operation) {
    auto stack = draft_;
    stack.insert(QStringLiteral("layers"), layers);
    edit(stack, layer, operation);
}

void MaterialStackPane::applyRecipe(const QJsonObject &stack, const QJsonValue &maps) {
    if (!canApplyRecipe()) return;
    auto recipe = stack;
    recipe.insert("mesh_stack", true);
    Edit previous{draft_, layer_, operation_};
    if (maps.isObject() && recipeMaps && applyRecipeMaps) {
        if (mapsAvailable && !mapsAvailable()) {
            setFeedback(tr("Open Base Material on this surface before applying map settings."));
            return;
        }
        previous.mapSlot = slot();
        previous.restoreMaps = recipeMaps();
        previous.expectedMaps = maps;
        applyRecipeMaps(maps.toObject());
    }
    undo_.append(previous);
    if (undo_.size() > historyLimit) undo_.removeFirst();
    redo_.clear();
    draft_ = recipe;
    layer_ = 0;
    operation_ = 0;
    refresh();
    if (layerSelected) layerSelected();
    notify();
}

void MaterialStackPane::stepHistory(bool undo) {
    auto &source = undo ? undo_ : redo_;
    auto &target = undo ? redo_ : undo_;
    if (source.isEmpty()) {
        return;
    }
    const Edit entry = source.takeLast();
    Edit inverse{draft_, layer_, operation_};
    if (entry.restoreMaps.isObject() && slot() == entry.mapSlot && recipeMaps && applyRecipeMaps
            && (!mapsAvailable || mapsAvailable()) && recipeMaps() == entry.expectedMaps.toObject()) {
        inverse.mapSlot = entry.mapSlot;
        inverse.restoreMaps = entry.expectedMaps;
        inverse.expectedMaps = entry.restoreMaps;
        applyRecipeMaps(entry.restoreMaps.toObject());
    }
    target.append(inverse);
    draft_ = entry.stack;
    layer_ = entry.layer;
    operation_ = entry.operation;
    refresh();
    notify();
}

void MaterialStackPane::addLayer() {
    auto layers = draft_.value(QStringLiteral("layers")).toArray();
    if (layers.size() >= layerLimit) {
        return;
    }
    auto layer = presetLayer(preset_->currentData().toString(), preset_->currentText());
    if (mode_->currentData() == QStringLiteral("material")) {
        layer.insert(QStringLiteral("activation"), QStringLiteral("permanent"));
    }
    // Keep new surface finishes underneath coats even when added last.
    const auto deposit = [](const QJsonObject &item) {
        const auto activation = item.value("activation").toString("permanent");
        return (activation != "permanent" && activation != "manual") ||
                item.value("material").toString() == "res://materials/coatings/snow.tres";
    };
    int index = int(layers.size());
    if (!deposit(layer)) {
        for (int i = 0; i < layers.size(); ++i) {
            if (deposit(layers.at(i).toObject())) {
                index = i;
                break;
            }
        }
    }
    layers.insert(index, layer);
    editLayers(layers, index, 0);
}

void MaterialStackPane::moveLayer(int direction) {
    auto layers = draft_.value(QStringLiteral("layers")).toArray();
    const int next = layer_ + direction;
    if (layer_ < 0 || next < 0 || next >= layers.size()) {
        return;
    }
    const auto current = layers.at(layer_);
    layers.replace(layer_, layers.at(next));
    layers.replace(next, current);
    editLayers(layers, next, operation_);
}

void MaterialStackPane::discard() {
    if (dirty()) {
        loadSurface();
        notify();
    }
}

void MaterialStackPane::editPaint(const QString &tool) {
    if (layer_ < 0) {
        return;
    }
    auto strokes = activeOperation().value(QStringLiteral("strokes")).toArray();
    if (tool == QStringLiteral("reset")) {
        for (int i = int(strokes.size()) - 1; i >= 0; --i) {
            if (strokes.at(i).toObject().value("slot").toString(slot()) == slot()) strokes.removeAt(i);
        }
    } else {
        strokes.append(QJsonObject{{QStringLiteral("tool"), tool}, {"slot", slot()}});
    }
    setLayerValue(QStringLiteral("strokes"), strokes);
}

void MaterialStackPane::applyBrush(const QJsonObject &message) {
    const auto sequence = message.value("sequence").toInteger();
    if (sequence <= brushSequence_) return;
    brushSequence_ = sequence;
    const auto values = message.value("brush").toObject();
    const QScopedValueRollback guard(updating_, true);
    int index = 0;
    for (const auto *key : {"radius","strength","falloff"}) {
        if (values.contains(key)) brush_[index]->setValue(values.value(key).toDouble() * 100);
        ++index;
    }
}

void MaterialStackPane::applyPaint(const QJsonObject &message) {
    const qint64 sequence = message.value(QStringLiteral("sequence")).toInteger();
    if (sequence <= paintSequence_) {
        return;
    }
    paintSequence_ = sequence;
    if (message.value(QStringLiteral("slot")).toString() != slot()) {
        return;
    }
    const int index = message.value(QStringLiteral("layer")).toInt(-1);
    auto layers = draft_.value(QStringLiteral("layers")).toArray();
    if (index < 0 || index >= layers.size() || !message.value(QStringLiteral("strokes")).isArray()) {
        return;
    }
    auto current = layers.at(index).toObject();
    const QScopedValueRollback live(liveEdit_, message.value("live").toBool());
    if (const int operation = message.value("operation").toInt(); operation > 0) {
        auto operations = current.value("operations").toArray();
        if (operation > operations.size()) {
            return;
        }
        auto edited = operations.at(operation - 1).toObject();
        edited.insert("strokes", message.value("strokes"));
        operations.replace(operation - 1, edited);
        current.insert("operations", operations);
    } else {
        current.insert("strokes", message.value("strokes"));
    }
    layers.replace(index, current);
    editLayers(layers, layer_);
}


void MaterialStackPane::chooseResource(QLineEdit &field, const QString &caption, const QString &directory,
        const QString &filter, const QString &key) {
    const QString file = QFileDialog::getOpenFileName(this, caption, QDir(project_).filePath(directory), filter);
    if (file.isEmpty()) {
        return;
    }
    const QDir root(QFileInfo(project_).canonicalFilePath());
    const QString relative = QDir::fromNativeSeparators(root.relativeFilePath(QFileInfo(file).canonicalFilePath()));
    if (relative.startsWith(QStringLiteral("../")) || QDir::isAbsolutePath(relative)) {
        setFeedback(tr("Choose a resource saved inside this project."));
        return;
    }
    const QString path = QStringLiteral("res://") + relative;
    field.setText(path);
    setLayerValue(key, path);
}

QString MaterialStackPane::brushTool() const {
    return tools_->checkedButton()->property("tool").toString();
}

QJsonObject MaterialStackPane::preview() const {
    QJsonArray weather;
    for (int index = 0; index < weather_.size(); ++index) {
        const double level = simulate_->isChecked() ? 1.0 : weather_.at(index)->value() / 100;
        weather.append(weatherActive(index) ? level : 0.0);
    }
    const QJsonObject brush{
            {QStringLiteral("tool"), layer_ < 0 || !targetsCurrentSurface() ? QStringLiteral("off") : brushTool()},
            {QStringLiteral("alpha"), alpha_->property("alphaId").toString()},
            {QStringLiteral("radius"), brush_.at(0)->value() / 100},
            {QStringLiteral("strength"), brush_.at(1)->value() / 100},
            {QStringLiteral("falloff"), brush_.at(2)->value() / 100}};
    return {{QStringLiteral("slot"), editable_ ? slot() : QString{}},
            {QStringLiteral("stack"), draft_}, {QStringLiteral("view"), view_->currentData().toString()},
            {QStringLiteral("layer"), qMax(0, layer_)}, {QStringLiteral("operation"), operation_},
            {QStringLiteral("solo"), solo_->isChecked()},
            {QStringLiteral("simulate"), simulate_->isChecked()},
            {QStringLiteral("weather"), weather}, {QStringLiteral("brush"), brush}};
}

bool MaterialStackPane::weatherActive(int index) const {
    static const QStringList activation{QStringLiteral("wetness"), QStringLiteral("snow"), QStringLiteral("dust")};
    const auto layers = draft_.value(QStringLiteral("layers")).toArray();
    for (int i = 0; i < layers.size(); ++i) {
        const auto layer = layers.at(i).toObject();
        if (layer.value(QStringLiteral("enabled")).toBool(true) && (!solo_->isChecked() || i == layer_) &&
                layer.value(QStringLiteral("activation")).toString() == activation.at(index)) {
            return true;
        }
    }
    return false;
}

void MaterialStackPane::updateControls() {
    const bool active = available_ && editable_;
    const int count = layers_->count();
    const bool selected = layer_ >= 0;
    surface_->setEnabled(available_ && surface_->count() > 1);
    preset_->setEnabled(active);
    add_->setEnabled(active && count < layerLimit);
    layers_->setEnabled(active);
    rules_->setEnabled(active && selected);
    const auto operationCount = operations_->count();
    earlierOperation_->setEnabled(operation_ > 1);
    laterOperation_->setEnabled(operation_ > 0 && operation_ + 1 < operationCount);
    removeOperation_->setEnabled(operation_ > 0);
    for (int i = 0; i < recipeHost_->count(); ++i) {
        if (auto *widget = recipeHost_->itemAt(i)->widget()) {
            widget->setEnabled(active);
        }
    }
    const bool geometric = projection_->currentData() == "geometric" || projection_->currentData() == "auto";
    for (const auto &key : {"patina", "slope"}) {
        parameters_.value(key)->parentWidget()->setEnabled(geometric);
    }
    parameters_.value("softness")->parentWidget()->setEnabled(geometric && parameters_.value("slope")->value() > 0);
    parameters_.value("scale")->parentWidget()->setEnabled(parameters_.value("noise")->value() > 0);
    parameters_.value("curvature_gain")->parentWidget()->setEnabled(parameters_.value("curvature")->value() != 0);
    parameters_.value("ao_gain")->parentWidget()->setEnabled(parameters_.value("ao")->value() != 0);
    parameters_.value("height_falloff")->parentWidget()->setEnabled(heightUnits_->currentData() == "metres"
            || parameters_.value("height_min")->value() > 0 || parameters_.value("height_max")->value() < 1);
    up_->setEnabled(active && selected && layer_ < count - 1);
    down_->setEnabled(active && layer_ > 0);
    remove_->setEnabled(active && selected);
    view_->setEnabled(active && selected);
    solo_->setEnabled(active && selected);
    simulate_->setEnabled(active && selected);
    for (int index = 0; index < weather_.size(); ++index) {
        weather_.at(index)->parentWidget()->setEnabled(active && !simulate_->isChecked() && weatherActive(index));
    }
    paintToolbar_->setEnabled(active && selected && targetsCurrentSurface());
    for (auto *field : brush_) {
        field->parentWidget()->setEnabled(active && selected && brushTool() != QStringLiteral("off"));
    }
    paintEdits_->setEnabled(active && selected && targetsCurrentSurface());
    mode_->setEnabled(active && count > 0);
    resolution_->setEnabled(active && count > 0 && mode_->currentData() != QStringLiteral("runtime"));
    undoButton_->setEnabled(active && !undo_.isEmpty());
    redoButton_->setEnabled(active && !redo_.isEmpty());
    discardButton_->setEnabled(active && dirty());
    const int index = surface_->currentIndex();
    const auto row = index >= 0 && index < surfaces_.size() ? surfaces_.at(index).toObject() : QJsonObject{};
    const bool embedded = count > 0 && !row.value("stack").toObject().isEmpty() && row.value("layer_material").toString().isEmpty();
    saveButton_->setEnabled(active && (dirty() || embedded || saveButton_->property("staleNormal").toBool()));
    exportMapsButton_->setEnabled(active && publicationReady_ && count > 0);
}

void MaterialStackPane::notify() {
    if (updating_) {
        return;
    }
    updateControls();
    if (liveEdit_ && painted) {
        painted();
    } else if (changed) {
        changed();
    }
}

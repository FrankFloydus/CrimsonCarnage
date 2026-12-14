#include "TerrainLayerPanel.h"

#include "Appearance.h"
#include "AuthoringNumberBox.h"
#include "AuthoringSection.h"
#include "AuthoringSlider.h"
#include "AuthoringTree.h"
#include "TerrainTextureThumbnail.h"
#include "TextureSetListModel.h"

#include <QCheckBox>
#include <QComboBox>
#include <QCompleter>
#include <QFormLayout>
#include <QGroupBox>
#include <QHeaderView>
#include <QLabel>
#include <QLineEdit>
#include <QListView>
#include <QPushButton>
#include <QScopedValueRollback>
#include <QTabWidget>
#include <QToolButton>
#include <QTreeWidget>
#include <QVBoxLayout>

#include <algorithm>

namespace {

QToolButton *button(QHBoxLayout *row, const QString &name, const QString &icon, const QString &label, const QString &tip) {
    auto *control = new QToolButton;
    control->setObjectName(name);
    Appearance::iconButton(control, icon, label);
    control->setText(label);
    control->setToolTip(label + "\n" + tip);
    row->addWidget(control);
    return control;
}

QTreeWidget *table(QWidget *parent, const QString &name, const QStringList &titles, const QString &tip) {
    auto *list = new QTreeWidget(parent);
    list->setObjectName(name);
    list->setRootIsDecorated(false);
    list->setAlternatingRowColors(true);
    list->setUniformRowHeights(true);
    list->setHeaderLabels(titles);
    list->setMinimumHeight(110);
    list->setToolTip(tip);
    list->setHorizontalScrollMode(QAbstractItemView::ScrollPerPixel);
    AuthoringTree::configure(list, titles.size() == 2 ? QList<int>{180, 95} : QList<int>{160, 90, 72, 72});
    return list;
}

int originalRow(const QTreeWidget *tree) {
    const auto *item = tree->currentItem();
    return item ? item->data(0, AuthoringTree::orderRole).toInt() : -1;
}

QComboBox *picker(QWidget *parent, const QString &name, const QString &tip) {
    auto *box = new QComboBox(parent);
    box->setObjectName(name);
    box->setToolTip(tip);
    box->setEditable(true);
    box->setInsertPolicy(QComboBox::NoInsert);
    box->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    box->setMinimumContentsLength(12);
    box->completer()->setFilterMode(Qt::MatchContains);
    box->completer()->setCaseSensitivity(Qt::CaseInsensitive);
    box->lineEdit()->setClearButtonEnabled(true);
    box->lineEdit()->setPlaceholderText(QObject::tr("Find a material…"));
    return box;
}

// Typing in an editable combo does not clear its last selected index.
int match(const QComboBox *box) {
    if (box->currentIndex() >= 0 && box->itemText(box->currentIndex()) == box->currentText()) {
        return box->currentIndex();
    }
    return box->findText(box->currentText(), Qt::MatchFixedString);
}

QFormLayout *form(QWidget *parent) {
    auto *layout = new QFormLayout(parent);
    layout->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    layout->setVerticalSpacing(5);
    return layout;
}

void field(QFormLayout *layout, const QString &label, QWidget *widget) {
    layout->addRow(label, widget);
    layout->labelForField(widget)->setToolTip(widget->toolTip());
    widget->setAccessibleName(label);
}

AuthoringNumberBox *number(QFormLayout *layout, const QString &key, const QString &label, const QString &tip,
                           double minimum = 0, double maximum = 1, double step = 0.01) {
    auto *box = new AuthoringNumberBox(layout->parentWidget());
    box->setObjectName(key);
    box->setAccessibleName(label);
    box->setRange(minimum, maximum);
    box->setDecimals(step < 0.1 ? 2 : 1);
    box->setSingleStep(step);
    box->setKeyboardTracking(false);
    box->setToolTip(tip);
    auto *control = authoringSlider(box, layout->parentWidget(), {minimum, maximum, step, 86});
    field(layout, label, control);
    return box;
}

// Keep the numeric value live while dragging. Only the release should cause
// a layer recomposition and history snapshot. Keyboard steps still apply directly.
template <typename Apply>
void onCommit(AuthoringNumberBox *box, Apply apply) {
    auto *slider = box->parentWidget()->findChild<QSlider *>();
    QObject::connect(slider, &QSlider::sliderPressed, box, [box] {
        box->setProperty("dragStart", box->value());
    });
    QObject::connect(box, &QDoubleSpinBox::valueChanged, box, [slider, apply](double value) {
        if (!slider->isSliderDown()) {
            apply(value);
        }
    });
    QObject::connect(slider, &QSlider::sliderReleased, box, [box, apply] {
        if (box->value() != box->property("dragStart").toDouble()) {
            apply(box->value());
        }
    });
}

QString targetLabel(const QJsonObject &target) {
    const QString key = target.value("key").toString();
    const QString name = target.value("name").toString();
    return name.isEmpty() ? key : QObject::tr("%1 · %2").arg(name, key);
}

QString blendName(int mode) {
    switch (mode) {
    case 1: return QObject::tr("Legacy");
    case 2: return QObject::tr("Advanced");
    default: return QObject::tr("Independent");
    }
}

}

TerrainLayerPanel::TerrainLayerPanel(QWidget *parent) : QWidget(parent) {
    auto *layout = new QVBoxLayout(this);
    layout->setContentsMargins(0, 0, 0, 0);
    setMinimumWidth(365);
    tabs_ = new QTabWidget(this);
    tabs_->setObjectName("terrainLayerTabs");
    materials_ = buildPalette();
    tabs_->addTab(authoringScrollArea(materials_), tr("Materials"));
    tabs_->addTab(authoringScrollArea(buildLayers()), tr("Edit Layers"));
    auto *regions = new QPushButton(tr("Regions…"), tabs_);
    regions->setObjectName("paletteRegions");
    regions->setAutoDefault(false);
    regions->setToolTip(tr("Open Regions to draw areas and generate landscape textures in this worldspace."));
    tabs_->setCornerWidget(regions);
    connect(regions, &QPushButton::clicked, this, &TerrainLayerPanel::regionsRequested);
    layout->addWidget(tabs_, 1);
    status_ = new QLabel(this);
    status_->setWordWrap(true);
    status_->setTextFormat(Qt::PlainText);
    auto *feedback = new QHBoxLayout;
    feedback->addWidget(status_, 1);
    showLayer_ = button(feedback, "paletteShowLayer", "BoundaryEdit", tr("Show Active Layer"),
            tr("Open Edit Layers to inspect the layer blocking paint."));
    connect(showLayer_, &QToolButton::clicked, this, [this] {
        tabs_->setCurrentIndex(1);
        rows_->setFocus();
        if (rows_->currentItem()) rows_->scrollToItem(rows_->currentItem());
    });
    connect(tabs_, &QTabWidget::currentChanged, this, [this](int index) {
        showLayer_->setVisible(paletteBlocked_ && index == 0);
    });
    layout->addLayout(feedback);
    for (auto *tree : {targets_, rows_}) {
        restoreAuthoringColumns(tree->objectName(), tree->header());
    }
    setState({});
}

void TerrainLayerPanel::hideEvent(QHideEvent *event) {
    for (auto *tree : {targets_, rows_}) {
        saveAuthoringColumns(tree->objectName(), tree->header());
    }
    QWidget::hideEvent(event);
}

void TerrainLayerPanel::sendPalette(const QString &action, QJsonObject fields) {
    if (updating_ || paletteBlocked_) {
        return;
    }
    fields.insert("command", "palette");
    fields.insert("op", action);
    if (action != "add") {
        if (!targets_->currentItem()) {
            return;
        }
        fields.insert("key", targets_->currentItem()->data(0, Qt::UserRole).toString());
    }
    refreshTargets_ = true;
    emit commandRequested(fields);
}

void TerrainLayerPanel::sendLayer(const QString &op, QJsonObject fields) {
    if (updating_) {
        return;
    }
    fields.insert("command", "layers");
    fields.insert("op", op);
    if (op != "enable" && op != "create" && op != "combined" && op != "collapse" && op != "select") {
        fields.insert("layer_id", layer_.value("id"));
    }
    refreshLayers_ = true;
    emit commandRequested(fields);
}

QWidget *TerrainLayerPanel::buildPalette() {
    auto *page = new QWidget(tabs_);
    auto *layout = new QVBoxLayout(page);
    auto *order = new QHBoxLayout;
    order->setSpacing(2);
    layout->addLayout(order);
    order->addWidget(new QLabel(tr("Paint Targets"), page));
    order->addStretch();
    targets_ = table(page, "paletteTargets", {tr("Paint Target"), tr("Blend")},
                     tr("Choose a target to change its assignment and rules. Use for Paint selects the target in Landscape Edit Settings."));
    layout->addWidget(targets_, 1);
    useForPaint_ = button(order, "paletteUseForPaint", "RegionBrush", tr("Use for Paint"),
            tr("Open Landscape Edit Settings with this target and the Paint brush selected."));
    connect(useForPaint_, &QToolButton::clicked, this, [this] {
        if (auto *item = targets_->currentItem()) emit paintTargetRequested(item->data(0, Qt::UserRole).toString());
    });
    order->addSpacing(8);
    earlier_ = button(order, "paletteUp", "MoveEarlier", tr("Up"), tr("Move this target earlier in the palette. Painted weights stay with their target."));
    later_ = button(order, "paletteDown", "MoveLater", tr("Down"), tr("Move this target later in the palette without changing its coverage."));
    remove_ = button(order, "paletteRemove", "Delete", tr("Remove"), tr("Remove this paint target from the terrain. The base is required. The material asset is kept."));
    connect(earlier_, &QToolButton::clicked, this, [this] {
        AuthoringTree::clearSort(targets_);
        sendPalette("move", {{"index", originalRow(targets_) - 1}});
    });
    connect(later_, &QToolButton::clicked, this, [this] {
        AuthoringTree::clearSort(targets_);
        sendPalette("move", {{"index", originalRow(targets_) + 1}});
    });
    connect(remove_, &QToolButton::clicked, this, [this] { sendPalette("remove"); });

    auto *assignment = new QHBoxLayout;
    layout->addLayout(assignment);
    const auto swatch = [page, assignment](const QString &name, const QString &title) {
        auto *column = new QVBoxLayout;
        column->setSpacing(3);
        column->addWidget(new QLabel(title, page), 0, Qt::AlignHCenter);
        auto *preview = new TerrainTextureThumbnail(page);
        preview->setObjectName(name);
        preview->setAccessibleName(title);
        preview->setFixedSize(72, 72);
        preview->setIconSize(QSize(66, 66));
        column->addWidget(preview, 0, Qt::AlignHCenter);
        assignment->addLayout(column);
        return preview;
    };
    thumbnail_ = swatch("paletteThumbnail", tr("Assigned"));
    candidate_ = swatch("paletteCandidate", tr("Candidate"));
    auto *selection = new QVBoxLayout;
    assignment->addLayout(selection, 1);
    selection->addWidget(new QLabel(tr("Project Material"), page));
    picker_ = picker(page, "palettePicker", tr("Search project materials by name. Choose an unused material to add or replace a target. Empty leaves the palette unchanged."));
    picker_->setAccessibleName(tr("Project material"));
    picker_->setMinimumContentsLength(6);
    selection->addWidget(picker_);
    auto *assign = new QHBoxLayout;
    assign->setSpacing(2);
    selection->addLayout(assign);
    add_ = button(assign, "paletteAdd", "New", tr("Add"), tr("Create a paint target with this material. New targets have no painted coverage."));
    replace_ = button(assign, "paletteReplace", "Replace", tr("Replace"), tr("Change the material on the selected target, preserving all of its existing paint."));
    assign->addStretch();
    connect(picker_, &QComboBox::currentTextChanged, this, [this] { if (!updating_) updateMaterialActions(); });
    const auto assignMaterial = [this](const QString &action) {
        nextMaterial_ = picker_->itemData(match(picker_)).toString();
        if (!nextMaterial_.isEmpty()) {
            sendPalette(action, {{"material", nextMaterial_}});
        }
    };
    connect(add_, &QToolButton::clicked, this, [assignMaterial] { assignMaterial("add"); });
    connect(replace_, &QToolButton::clicked, this, [assignMaterial] { assignMaterial("replace"); });

    targetSettings_ = new QWidget(page);
    layout->addWidget(authoringSection(targetSettings_, "paletteBlendOptions", tr("Blending and erosion"),
            tr("Show the selected target's blend method, blend group and erosion hardness.")), 0, Qt::AlignLeft);
    layout->addWidget(targetSettings_);
    auto *settings = form(targetSettings_);
    settings->setContentsMargins(8, 0, 0, 0);
    blend_ = new QComboBox(targetSettings_);
    blend_->setObjectName("paletteBlendMode");
    blend_->addItems({tr("No Weight Blending"), tr("Weight Blending (Legacy)"), tr("Advanced Weight Blending")});
    blend_->setToolTip(tr("Independent targets keep separate weights. Legacy normalizes one shared group. Advanced blends targets in the same named group."));
    field(settings, tr("Blend Method"), blend_);
    group_ = picker(targetSettings_, "paletteBlendGroup", tr("Advanced targets in the same group affect one another when painting. Leave blank for the unnamed group. Press Enter to apply."));
    group_->lineEdit()->setMaxLength(128);
    group_->lineEdit()->setPlaceholderText(tr("Unassigned"));
    field(settings, tr("Blend Group"), group_);
    hardness_ = number(settings, "paletteHardness", tr("Layer Hardness"), tr("Thermal erosion resistance. At 0 all material can move. At 1 full coverage resists erosion."));
    connect(blend_, &QComboBox::currentIndexChanged, this, [this, settings](int mode) {
        settings->setRowVisible(group_, mode == 2);
    });
    settings->setRowVisible(group_, false);
    connect(blend_, &QComboBox::activated, this, [this](int mode) {
        sendPalette("settings", {{"blend_mode", mode}});
    });
    const auto applyGroup = [this] {
        const QString value = group_->currentText().trimmed();
        if (!updating_ && group_->isEnabled() && value != group_->property("applied").toString()) {
            group_->setProperty("applied", value);
            sendPalette("settings", {{"group", value}});
        }
    };
    connect(group_->lineEdit(), &QLineEdit::editingFinished, this, applyGroup);
    connect(group_, &QComboBox::activated, this, applyGroup);
    onCommit(hardness_, [this](double value) {
        sendPalette("settings", {{"hardness", value}});
    });
    connect(targets_, &QTreeWidget::currentItemChanged, this, [this] { if (!updating_) updateTarget(); });
    return page;
}

QWidget *TerrainLayerPanel::buildLayers() {
    auto *page = new QWidget(tabs_);
    auto *layout = new QVBoxLayout(page);
    enableLayers_ = new QPushButton(tr("Enable Edit Layers"), page);
    enableLayers_->setObjectName("enableEditLayers");
    enableLayers_->setToolTip(tr("Keep the existing terrain as the first layer and enable separate sculpt and paint layers."));
    layout->addWidget(enableLayers_);
    connect(enableLayers_, &QPushButton::clicked, this, [this] { sendLayer("enable"); });

    stack_ = new QWidget(page);
    layout->addWidget(stack_, 1);
    auto *content = new QVBoxLayout(stack_);
    content->setContentsMargins(0, 0, 0, 0);
    rows_ = table(stack_, "editLayerStack", {tr("Layer"), tr("Blend"), tr("Visible"), tr("Locked")},
                  tr("Layers are shown from top to bottom. Select a layer to make it the destination for sculpt and paint edits."));
    content->addWidget(rows_, 1);
    connect(rows_, &QTreeWidget::currentItemChanged, this, [this](QTreeWidgetItem *item) {
        if (!updating_ && item) {
            // A second click can arrive before the bridge acknowledges selection.
            updateLayerFields();
            sendLayer("select", {{"layer_id", item->data(0, Qt::UserRole).toLongLong()}});
        }
    });
    auto *actions = new QHBoxLayout;
    actions->setSpacing(2);
    content->addLayout(actions);
    actions->addWidget(new QLabel(tr("Edit Layers"), stack_));
    actions->addStretch();
    auto *create = button(actions, "editLayerCreate", "New", tr("Add Layer"), tr("Create a visible, unlocked additive layer with full sculpt and paint influence."));
    up_ = button(actions, "editLayerUp", "MoveEarlier", tr("Up"), tr("Move the active layer above its neighbor in the stack. Unlock it first."));
    down_ = button(actions, "editLayerDown", "MoveLater", tr("Down"), tr("Move the active layer below its neighbor in the stack. Unlock it first."));
    delete_ = button(actions, "editLayerDelete", "Delete", tr("Delete"), tr("Remove the active layer and its contributions. At least one layer must remain."));
    collapse_ = button(actions, "editLayerCollapse", "AreaMerge", tr("Collapse All"), tr("Combine sculpt, paint and visibility into one layer. All layers must be visible, unlocked and additive."));
    connect(create, &QToolButton::clicked, this, [this] { sendLayer("create"); });
    connect(up_, &QToolButton::clicked, this, [this] {
        AuthoringTree::clearSort(rows_);
        sendLayer("move", {{"index", rows_->topLevelItemCount() - originalRow(rows_)}});
    });
    connect(down_, &QToolButton::clicked, this, [this] {
        AuthoringTree::clearSort(rows_);
        sendLayer("move", {{"index", rows_->topLevelItemCount() - originalRow(rows_) - 2}});
    });
    connect(delete_, &QToolButton::clicked, this, [this] { sendLayer("delete"); });
    connect(collapse_, &QToolButton::clicked, this, [this] { sendLayer("collapse"); });

    auto *details = new QGroupBox(tr("Active Layer"), stack_);
    content->addWidget(details);
    auto *fields = form(details);
    name_ = new QLineEdit(details);
    name_->setObjectName("editLayerName");
    name_->setMaxLength(128);
    name_->setToolTip(tr("Give this layer a unique name. Press Enter to rename it. Blank keeps the current name."));
    field(fields, tr("Name"), name_);
    connect(name_, &QLineEdit::editingFinished, this, [this] {
        const QString name = name_->text().trimmed();
        if (name.isEmpty()) {
            name_->setText(layer_.value("name").toString());
        } else if (name != layer_.value("name").toString()) {
            sendLayer("rename", {{"name", name}});
        }
    });
    auto *flags = new QHBoxLayout;
    visible_ = new QCheckBox(tr("Visible"), details);
    visible_->setObjectName("editLayerVisible");
    visible_->setToolTip(tr("Include the layer in the composed terrain. Hidden layers retain their data but cannot receive brush strokes."));
    locked_ = new QCheckBox(tr("Locked"), details);
    locked_->setObjectName("editLayerLocked");
    locked_->setToolTip(tr("Protect the layer from editing. Clear the lock to allow changes."));
    flags->addWidget(visible_);
    flags->addWidget(locked_);
    fields->addRow(flags);
    connect(visible_, &QCheckBox::clicked, this, [this](bool on) { sendLayer("visible", {{"value", on}}); });
    connect(locked_, &QCheckBox::clicked, this, [this](bool on) { sendLayer("locked", {{"value", on}}); });
    alpha_ = number(fields, "editLayerAlpha", tr("Height Alpha"), tr("Scale the height contribution. 1 uses full height, 0 removes the effect and negative values invert additive changes."), -1, 1);
    paintAlpha_ = number(fields, "editLayerPaintAlpha", tr("Paint Alpha"), tr("Scale all material weights on this layer. 1 keeps the original weights and 0 removes their effect."));
    onCommit(alpha_, [this](double v) { sendLayer("alpha", {{"value", v}}); });
    onCommit(paintAlpha_, [this](double v) { sendLayer("paint_alpha", {{"value", v}}); });
    auto *advanced = new QWidget(stack_);
    content->addWidget(authoringSection(advanced, "editLayerBlendOptions", tr("Paint blending and brush input"),
            tr("Inspect subtractive targets or choose which layers contribute to brush sampling.")), 0, Qt::AlignLeft);
    content->addWidget(advanced);
    auto *paint = form(advanced);
    paint->setContentsMargins(8, 0, 0, 0);
    layerTarget_ = picker(advanced, "editLayerTarget", tr("Select the target whose blend to inspect. This does not change the active paint brush."));
    field(paint, tr("Paint Target"), layerTarget_);
    subtractive_ = new QCheckBox(tr("Subtractive Blend"), advanced);
    subtractive_->setObjectName("editLayerSubtractive");
    subtractive_->setToolTip(tr("Subtract this target's weight from the same material below. When off, the layer adds paint normally."));
    paint->addRow(subtractive_);
    connect(layerTarget_, &QComboBox::currentTextChanged, this, [this] { if (!updating_) updateLayerTarget(); });
    connect(subtractive_, &QCheckBox::clicked, this, [this](bool on) {
        sendLayer("subtractive", {{"target", layerTarget_->itemData(match(layerTarget_)).toString()}, {"value", on}});
    });
    combined_ = new QCheckBox(tr("Sample combined layers"), advanced);
    combined_->setObjectName("editLayersCombined");
    combined_->setToolTip(tr("Use this layer and those below as brush input. When off, sample only the active layer. Both modes write to the active layer."));
    paint->addRow(combined_);
    connect(combined_, &QCheckBox::clicked, this, [this](bool on) { sendLayer("combined", {{"value", on}}); });
    return page;
}

void TerrainLayerPanel::setState(const QJsonObject &state) {
    const QScopedValueRollback<bool> guard(updating_, true);
    const auto catalog = state.value("catalog").toArray();
    const auto palette = state.value("palette").toObject();
    const auto layers = state.value("layers").toObject();
    const bool switching = partition_ != state.value("partition");
    partition_ = state.value("partition");
    if (switching) {
        nextMaterial_.clear();
        targets_->clear();
        layerTarget_->clear();
    }
    const bool catalogChanged = catalog_ != catalog;
    const bool previewsChanged = previews_ != state.value("targets").toArray();
    if (previewsChanged) {
        previews_ = state.value("targets").toArray();
    }
    const bool targetsChanged = switching || refreshTargets_ || palette_.value("targets") != palette.value("targets");
    const bool layersChanged = refreshLayers_ || layers_ != layers;
    refreshTargets_ = false;
    refreshLayers_ = false;
    catalog_ = catalog;
    palette_ = palette;
    layers_ = layers;

    const bool available = !palette_.isEmpty() || !layers_.isEmpty();
    tabs_->setEnabled(available);
    tabs_->widget(1)->setEnabled(!layers_.isEmpty());
    if (catalogChanged || targetsChanged) {
        updatePalette();
    } else if (previewsChanged) {
        updateMaterialActions();
    }
    if (layersChanged || targetsChanged) {
        updateLayers();
    }
    const bool blocked = layers_.value("enabled").toBool() &&
                         (layer_.value("locked").toBool() || !layer_.value("visible").toBool() || layer_.value("blend").toInt() == 2);
    materials_->setEnabled(!palette_.isEmpty());
    showLayer_->setVisible(blocked && tabs_->currentIndex() == 0);
    if (paletteBlocked_ != blocked) {
        paletteBlocked_ = blocked;
        updateMaterialActions();
    }
    if (!available) {
        status_->setText(tr("Open a terrain cell to manage its materials and layers."));
    } else if (blocked) {
        const auto reason = layer_.value("locked").toBool() ? tr("locked") :
                !layer_.value("visible").toBool() ? tr("hidden") : tr("a spline layer");
        status_->setText(tr("Read only. %1 is %2. Select a visible, unlocked paint layer.")
                .arg(layer_.value("name").toString(tr("The active layer")), reason));
    } else {
        status_->setText(tr("Materials and layers apply to the selected terrain partition. Use Save Terrain to publish changes."));
    }
}

void TerrainLayerPanel::updatePalette() {
    const QString selected = targets_->currentItem() ? targets_->currentItem()->data(0, Qt::UserRole).toString() : QString();
    const QString paintKey = layerTarget_->currentData().toString();
    targets_->clear();
    layerTarget_->clear();
    group_->clear();
    auto entries = palette_.value("targets").toArray();
    QTreeWidgetItem *chosen = nullptr;
    QSet<QString> used;
    for (const auto &entry : entries) {
        const auto target = entry.toObject();
        const QString key = target.value("key").toString();
        const QString material = target.value("material").toString();
        const QString group = target.value("group").toString();
        auto *item = new AuthoringTree::Item(targets_, {targetLabel(target), blendName(target.value("blend_mode").toInt())});
        item->setData(0, AuthoringTree::orderRole, targets_->topLevelItemCount() - 1);
        item->setData(0, Qt::UserRole, key);
        item->setToolTip(0, key == "base" ? tr("Base covers the surface with the ground material. Use Restore to undo local retouches.") : targetLabel(target));
        if ((!nextMaterial_.isEmpty() && material == nextMaterial_) || (nextMaterial_.isEmpty() && selected == key)) {
            chosen = item;
        }
        if (!group.isEmpty() && group_->findText(group) < 0) {
            group_->addItem(group);
        }
        if (key != "base") {
            layerTarget_->addItem(targetLabel(target), key);
        }
        used.insert(material);
    }
    nextMaterial_.clear();
    if (layerTarget_->findData(paintKey) >= 0) {
        layerTarget_->setCurrentIndex(layerTarget_->findData(paintKey));
    }
    picker_->setModel(new TextureSetListModel(catalog_, picker_, false, used));
    if (auto *list = qobject_cast<QListView *>(picker_->view())) {
        list->setUniformItemSizes(true);
    }
    picker_->setEnabled(picker_->count() > 0);
    picker_->lineEdit()->setPlaceholderText(picker_->count() ? tr("Find a material…") : tr("All materials assigned"));
    targets_->setCurrentItem(chosen ? chosen : targets_->topLevelItem(0));
    AuthoringTree::applySort(targets_);
    updateTarget();
}

void TerrainLayerPanel::updateTarget() {
    const QScopedValueRollback<bool> guard(updating_, true);
    const int row = originalRow(targets_);
    const QJsonObject target = row >= 0 ? palette_.value("targets").toArray().at(row).toObject() : QJsonObject();
    blend_->setCurrentIndex(target.value("blend_mode").toInt());
    const QString group = target.value("group").toString();
    group_->setCurrentIndex(group_->findText(group));
    group_->setEditText(group);
    group_->setProperty("applied", group);
    hardness_->setValue(target.value("hardness").toDouble());
    picker_->setCurrentIndex(-1);
    picker_->clearEditText();
    updateMaterialActions();
}

void TerrainLayerPanel::updateMaterialActions() {
    const int index = match(picker_);
    const int row = originalRow(targets_);
    const auto target = row >= 0 ? palette_.value("targets").toArray().at(row).toObject() : QJsonObject();
    const auto key = target.value("key").toString();
    const bool canPaint = !key.isEmpty() && std::any_of(previews_.constBegin(), previews_.constEnd(), [&key](const auto &row) {
        return row.toObject().value("key").toString() == key;
    });
    useForPaint_->setEnabled(!paletteBlocked_ && canPaint);
    add_->setEnabled(!paletteBlocked_ && index >= 0);
    replace_->setEnabled(!paletteBlocked_ && index >= 0 && targets_->currentItem());
    targetSettings_->setEnabled(!paletteBlocked_ && !target.isEmpty());
    earlier_->setEnabled(!paletteBlocked_ && row > 0);
    later_->setEnabled(!paletteBlocked_ && row >= 0 && row + 1 < targets_->topLevelItemCount());
    remove_->setEnabled(!paletteBlocked_ && row >= 0 && target.value("key").toString() != "base");
    const auto preview = [this](TerrainTextureThumbnail *swatch, const QString &title, const QString &path) {
        for (const auto &entry : previews_) {
            const auto data = entry.toObject();
            if (data.value("material") == path && !data.value("texture").toString().isEmpty()) {
                swatch->setTexture(title, data.value("texture").toString());
                return;
            }
        }
        swatch->setMaterial(title, path);
    };
    preview(thumbnail_, target.value("name").toString(), target.value("material").toString());
    preview(candidate_, picker_->itemText(index), picker_->itemData(index).toString());
}

void TerrainLayerPanel::setProjectPath(const QString &project) {
    thumbnail_->setProjectPath(project);
    candidate_->setProjectPath(project);
}

void TerrainLayerPanel::updateLayers() {
    const bool enabled = layers_.value("enabled").toBool();
    enableLayers_->setVisible(!enabled);
    stack_->setVisible(enabled);
    rows_->clear();
    layer_ = {};
    if (!enabled) {
        return;
    }
    combined_->setChecked(layers_.value("combined").toBool());
    const auto collection = layers_.value("layers").toArray();
    const auto active = layers_.value("active").toInteger();
    bool canCollapse = collection.size() > 1;
    // The engine numbers layers bottom to top. The list starts at the top.
    for (int i = collection.size() - 1; i >= 0; --i) {
        const auto layer = collection.at(i).toObject();
        const bool locked = layer.value("locked").toBool();
        const bool visible = layer.value("visible").toBool();
        const int mode = layer.value("blend").toInt();
        const auto id = layer.value("id").toInteger();
        const QString blend = mode == 2 ? tr("Spline") : mode == 1 ? tr("Alpha") : tr("Additive");
        auto *item = new AuthoringTree::Item(rows_, {layer.value("name").toString(), blend,
                                               visible ? tr("Yes") : tr("No"), locked ? tr("Yes") : tr("No")});
        item->setData(0, Qt::UserRole, id);
        item->setData(0, AuthoringTree::orderRole, rows_->topLevelItemCount() - 1);
        item->setToolTip(1, tr("The layer type is fixed at creation. New sculpt and paint layers use additive blending."));
        canCollapse &= visible && !locked && mode == 0;
        if (id == active) {
            rows_->setCurrentItem(item);
        }
    }
    collapse_->setEnabled(canCollapse);
    AuthoringTree::applySort(rows_);
    updateLayerFields();
}

void TerrainLayerPanel::updateLayerFields() {
    const QScopedValueRollback<bool> guard(updating_, true);
    const int row = originalRow(rows_);
    const auto collection = layers_.value("layers").toArray();
    layer_ = row < 0 ? QJsonObject() : collection.at(collection.size() - row - 1).toObject();
    const bool editable = row >= 0 && !layer_.value("locked").toBool();
    up_->setEnabled(editable && row > 0);
    down_->setEnabled(editable && row + 1 < rows_->topLevelItemCount());
    delete_->setEnabled(editable && rows_->topLevelItemCount() > 1);
    name_->setText(layer_.value("name").toString());
    name_->setEnabled(editable);
    visible_->setChecked(layer_.value("visible").toBool());
    locked_->setChecked(layer_.value("locked").toBool());
    visible_->setEnabled(row >= 0);
    locked_->setEnabled(row >= 0);
    alpha_->setValue(layer_.value("alpha").toDouble());
    paintAlpha_->setValue(layer_.value("paint_alpha").toDouble());
    const bool adjustable = editable && layer_.value("blend").toInt() != 2;
    alpha_->parentWidget()->setEnabled(adjustable);
    paintAlpha_->parentWidget()->setEnabled(adjustable && visible_->isChecked());
    layerTarget_->setEnabled(layerTarget_->count() > 0);
    updateLayerTarget();
}

void TerrainLayerPanel::updateLayerTarget() {
    const QString key = layerTarget_->itemData(match(layerTarget_)).toString();
    subtractive_->setChecked(layer_.value("subtractive").toArray().contains(key));
    subtractive_->setEnabled(!key.isEmpty() && layer_.value("visible").toBool()
                             && !layer_.value("locked").toBool() && layer_.value("blend").toInt() != 2);
}

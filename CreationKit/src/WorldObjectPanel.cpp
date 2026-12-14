#include "WorldObjectPanel.h"

#include "Appearance.h"
#include "AuthoringNumberBox.h"
#include "AuthoringSection.h"
#include "AuthoringSlider.h"

#include <QAbstractListModel>
#include <QButtonGroup>
#include <QCheckBox>
#include <QComboBox>
#include <QCompleter>
#include <QGridLayout>
#include <QGroupBox>
#include <QLabel>
#include <QLineEdit>
#include <QListView>
#include <QPushButton>
#include <QShortcut>
#include <QSignalBlocker>
#include <QSlider>
#include <QTimer>
#include <QToolButton>
#include <QVBoxLayout>

#include <utility>

namespace {

const QString keys[] = {
    QStringLiteral("x"), QStringLiteral("y"), QStringLiteral("z"), QStringLiteral("rx"),
    QStringLiteral("ry"), QStringLiteral("rz"), QStringLiteral("scale")
};
const QString gizmoModes[] = {QStringLiteral("move"), QStringLiteral("rotate"), QStringLiteral("scale")};
const QString brushModes[] = {QStringLiteral("add"), QStringLiteral("exclude"), QStringLiteral("restore")};

QToolButton *tool(QWidget *parent, const QString &name, const QString &icon, const QString &label, const QString &tip) {
    auto *control = new QToolButton(parent);
    control->setObjectName(name);
    control->setText(label);
    Appearance::iconButton(control, icon, label);
    control->setToolTip(label + "\n" + tip);
    return control;
}

// A single brush stroke can change many placements. Keep the array shared with
// the preview state and format only the rows requested by the view or search.
class RegionalEditModel final : public QAbstractListModel {
public:
    using QAbstractListModel::QAbstractListModel;

    int rowCount(const QModelIndex &parent = {}) const override {
        return parent.isValid() ? 0 : int(edits_.size());
    }

    QVariant data(const QModelIndex &index, int role) const override {
        if (!index.isValid() || index.row() >= edits_.size()) {
            return {};
        }
        const auto edit = edits_.at(index.row()).toObject();
        if (role == Qt::UserRole) {
            return edit.value(QStringLiteral("id")).toString();
        }
        if (role == Qt::DisplayRole || role == Qt::EditRole || role == Qt::ToolTipRole) {
            return (edit.value(QStringLiteral("removed")).toBool() ? tr("Removed · %1") : tr("Edited · %1"))
                    .arg(edit.value(QStringLiteral("name")).toString());
        }
        return {};
    }

    bool replace(const QJsonArray &edits) {
        if (edits_ == edits) {
            return false;
        }
        beginResetModel();
        edits_ = edits;
        endResetModel();
        return true;
    }

private:
    QJsonArray edits_;
};

}

WorldObjectPanel::WorldObjectPanel(QWidget *parent, Submit submitCommand)
    : QWidget(parent), send_(std::move(submitCommand)) {
    auto *layout = new QVBoxLayout(this);
    layout->setContentsMargins(0, 0, 0, 0);
    auto *row = new QHBoxLayout;
    layout->addLayout(row);
    row->addWidget(new QLabel(tr("Base Object"), this));
    base_ = new QComboBox(this);
    base_->setObjectName(QStringLiteral("propBaseObject"));
    base_->setEditable(true);
    base_->setInsertPolicy(QComboBox::NoInsert);
    base_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    base_->setMinimumContentsLength(12);
    base_->completer()->setFilterMode(Qt::MatchContains);
    base_->completer()->setCaseSensitivity(Qt::CaseInsensitive);
    base_->lineEdit()->setClearButtonEnabled(true);
    base_->lineEdit()->setPlaceholderText(tr("Find a model or plant…"));
    base_->setToolTip(tr("Search published models and vegetation. Choose one to place a new reference. Clearing the box leaves existing references intact."));
    row->addWidget(base_, 1);
    place_ = new QPushButton(tr("Place"), this);
    place_->setObjectName(QStringLiteral("propPlace"));
    place_->setToolTip(tr("Click once on the terrain in the 3D view to place this object. Esc cancels placement or movement."));
    row->addWidget(place_);
    auto *options = new QHBoxLayout;
    layout->addLayout(options);
    repeat_ = new QCheckBox(tr("Repeat placement"), this);
    repeat_->setObjectName(QStringLiteral("propRepeat"));
    repeat_->setToolTip(tr("After dropping a model or clicking Place, keep placing copies until Esc. Each click has its own undo step."));
    align_ = new QCheckBox(tr("Align to slope"), this);
    align_->setObjectName(QStringLiteral("propAlign"));
    align_->setToolTip(tr("Match the terrain normal on placement, Add brush strokes, Move to Ground or Drop to Ground. Leave off to preserve the original orientation."));
    options->addWidget(repeat_);
    options->addWidget(align_);
    options->addStretch();
    connect(align_, &QCheckBox::toggled, this, [this] {
        if (brushMode_ == brushModes[0]) {
            sendBrush(brushMode_);
        } else {
            submit(QStringLiteral("options"));
        }
    });
    connect(base_, &QComboBox::editTextChanged, this, [this] { refresh(); });
    connect(base_, &QComboBox::currentIndexChanged, this, [this] { refresh(); });
    connect(place_, &QPushButton::clicked, this, [this] {
        if (placing_) {
            submit(QStringLiteral("abort"));
        } else if (const auto asset = selectedAsset(); !asset.isEmpty()) {
            submit(QStringLiteral("place"), {{QStringLiteral("asset"), asset}});
        }
    });
    buildBrushControls(layout);

    transform_ = new QGroupBox(tr("Reference"), this);
    layout->addWidget(transform_);
    auto *referenceLayout = new QVBoxLayout(transform_);
    referenceLayout->setContentsMargins(8, 6, 8, 8);
    auto *modes = new QHBoxLayout;
    modes->setSpacing(2);
    referenceLayout->addLayout(modes);
    auto *tools = new QButtonGroup(transform_);
    tools->setExclusive(true);
    const auto addMode = [this, modes, tools](int index, const QString &name, const QString &label, const QString &tip) {
        const QString icons[] = {"Move", "Rotate", "Scale"};
        auto *control = tool(transform_, name, icons[index], label,
                tip + tr(" Select a visible, unlocked reference. Esc cancels the drag. Right-drag navigates."));
        gizmoButtons_[index] = control;
        control->setCheckable(true);
        tools->addButton(control, index);
        modes->addWidget(control);
    };
    addMode(0, QStringLiteral("propGizmoMove"), tr("Move (2)"),
            tr("Drag an X, Y or Z handle in the 3D view, or drag the center in the XZ plane. Hold Ctrl to snap the movement to 0.5 m steps."));
    addMode(1, QStringLiteral("propGizmoRotate"), tr("Rotate (3)"),
            tr("Drag a ring to rotate about X, Y or Z in the 3D view. Hold Ctrl to snap the rotation to 15° steps."));
    addMode(2, QStringLiteral("propGizmoScale"), tr("Scale (4)"),
            tr("Drag the scale handle in the 3D view to resize the reference uniformly. Hold Ctrl to snap the scale change to 0.1 steps."));
    connect(tools, &QButtonGroup::idClicked, this, [this](int index) {
        submit(QStringLiteral("gizmo"), {{QStringLiteral("mode"), gizmoModes[index]}});
    });

    auto *precise = new QWidget(transform_);
    auto *grid = new QGridLayout(precise);
    grid->setContentsMargins(0, 0, 0, 0);
    grid->addWidget(new QLabel(tr("Position (m)"), transform_), 0, 1);
    grid->addWidget(new QLabel(tr("Rotation (°)"), transform_), 0, 2);
    grid->setColumnStretch(1, 1);
    grid->setColumnStretch(2, 1);
    const QStringList axes = {tr("X"), tr("Y"), tr("Z")};
    for (int i = 0; i < 7; ++i) {
        auto *box = new AuthoringNumberBox(transform_);
        fields_[i] = box;
        box->setObjectName(QStringLiteral("prop_") + keys[i]);
        box->setDecimals(i < 3 || i == 6 ? 3 : 2);
        box->setSingleStep(i < 3 ? 0.1 : i < 6 ? 1.0 : 0.01);
        const auto axis = axes.at(i % 3);
        if (i < 3) {
            box->setAccessibleName(tr("Position %1").arg(axis));
            box->setRange(-1000000.0, 1000000.0);
            box->setToolTip(tr("Position on %1 in metres relative to the world origin. Y is height. The slider moves up to 10 m from the applied position. Enter a number for larger moves.").arg(axis));
            box->setFixedWidth(96);
            auto *slider = new QSlider(Qt::Horizontal, transform_);
            offsets_[i] = slider;
            slider->setRange(-1000, 1000);
            slider->setPageStep(100);
            slider->setMinimumWidth(38);
            slider->setAccessibleName(box->accessibleName());
            slider->setToolTip(box->toolTip());
            auto *position = new QHBoxLayout;
            position->addWidget(slider, 1);
            position->addWidget(box);
            grid->addWidget(new QLabel(axis, transform_), i + 1, 0);
            grid->addLayout(position, i + 1, 1);
            connect(slider, &QSlider::valueChanged, this, [this, i](int cm) {
                fields_[i]->setValue(reference_.value(keys[i]).toDouble() + cm * 0.01);
            });
        } else if (i < 6) {
            box->setAccessibleName(tr("Rotation %1").arg(axis));
            box->setRange(-360.0, 360.0);
            box->setToolTip(tr("Rotation around %1 in degrees. Zero restores the original orientation on this axis. Rotate around Y to change the facing direction.").arg(axis));
            grid->addWidget(authoringSlider(box, transform_, {-180.0, 180.0, 1.0, 72}), i - 2, 2);
        } else {
            box->setAccessibleName(tr("Uniform scale"));
            box->setRange(0.001, 1000.0);
            box->setToolTip(tr("Uniform multiplier for this reference. 1 uses the size of the base object. Existing non-uniform scale is preserved until edited."));
            grid->addWidget(new QLabel(tr("Scale"), transform_), 4, 0);
            grid->addWidget(authoringSlider(box, transform_, {0.01, 5.0, 0.01, 96}), 4, 1);
        }
        connect(box, &QDoubleSpinBox::valueChanged, this, [this, i](double value) {
            const double original = reference_.value(keys[i]).toDouble(i == 6 ? 1.0 : 0.0);
            if (i < 3) {
                const QSignalBlocker blocked(offsets_[i]);
                offsets_[i]->setValue(qRound((value - original) * 100.0));
            }
            if (!updating_) {
                if (qAbs(value - original) < (fields_[i]->decimals() == 3 ? 0.0005 : 0.005)) {
                    changes_.remove(keys[i]);
                } else {
                    changes_.insert(keys[i], value);
                }
                refresh();
            }
        });
    }

    auto *actions = new QHBoxLayout;
    referenceLayout->addLayout(actions);
    actions->addWidget(authoringSection(precise, "propTransformFields", tr("Exact transform"),
            tr("Edit position, rotation and uniform scale numerically, then apply them together.")));
    actions->addStretch();
    referenceLayout->addWidget(precise);
    const auto button = [this](const QString &text, const QString &name, const QString &tip) {
        auto *control = new QPushButton(text, transform_);
        control->setObjectName(name);
        control->setAutoDefault(false);
        control->setToolTip(tip);
        return control;
    };
    auto *move = tool(transform_, "propMove", "Navigate", tr("Move to Ground"),
                        tr("Click a point on the terrain to move the selected reference, keeping rotation and scale. Esc cancels."));
    auto *remove = tool(transform_, "propDelete", "Delete", tr("Delete"),
                          tr("Delete the selected references. Regional objects stay in the generation rules and can be restored under Region edits. Ctrl+Z undoes the change."));
    duplicate_ = tool(transform_, "propDuplicate", "Duplicate", tr("Duplicate"),
            tr("Copy the selection in place (Ctrl+D). The copies are selected and ready to move."));
    snap_ = tool(transform_, "propSnap", "Snap", tr("Drop to Ground"),
            tr("Rest each selected reference on the terrain at its X/Z coordinates (F). Enable Align to slope to match the surface."));
    modes->addSpacing(10);
    modes->addWidget(duplicate_);
    modes->addWidget(snap_);
    modes->addWidget(move);
    modes->addStretch();
    modes->addWidget(remove);
    connect(duplicate_, &QToolButton::clicked, this, [this] { submit(QStringLiteral("duplicate")); });
    connect(snap_, &QToolButton::clicked, this, [this] { submit(QStringLiteral("snap")); });
    reset_ = button(tr("Reset"), QStringLiteral("propReset"), tr("Restore the last applied position, rotation and scale for this selection."));
    apply_ = button(tr("Apply Transform"), QStringLiteral("propApplyTransform"),
                    tr("Apply the edited fields as one undoable change. Save Objects publishes the result."));
    auto *commit = new QHBoxLayout;
    commit->addStretch();
    commit->addWidget(reset_);
    commit->addWidget(apply_);
    grid->addLayout(commit, 5, 0, 1, 3);
    connect(move, &QToolButton::clicked, this, [this] { submit(QStringLiteral("move")); });
    connect(remove, &QToolButton::clicked, this, [this] { submit(QStringLiteral("delete")); });
    connect(reset_, &QPushButton::clicked, this, [this] { resetFields(); refresh(); });
    connect(apply_, &QPushButton::clicked, this, [this] {
        submit(QStringLiteral("transform"), {{QStringLiteral("fields"), changes_}});
    });

    status_ = new QLabel(this);
    status_->setWordWrap(true);
    status_->setTextFormat(Qt::PlainText);
    layout->addWidget(status_);
    layout->addStretch();
    auto *bottom = new QHBoxLayout;
    layout->addLayout(bottom);
    bottom->addStretch();
    discard_ = new QPushButton(tr("Discard Objects"), this);
    discard_->setObjectName(QStringLiteral("propDiscard"));
    discard_->setToolTip(tr("Restore the last saved placements and regional edits. Visibility and picking remain preview settings. Ctrl+Z undoes a discard."));
    save_ = new QPushButton(tr("Save Objects"), this);
    save_->setObjectName(QStringLiteral("propSave"));
    save_->setToolTip(tr("Publish manual placements and individual changes to generated objects. Terrain changes are saved separately."));
    bottom->addWidget(discard_);
    bottom->addWidget(save_);
    connect(discard_, &QPushButton::clicked, this, [this] { brushDelay_->stop(); resetFields(); submit(QStringLiteral("discard")); });
    connect(save_, &QPushButton::clicked, this, [this] { brushDelay_->stop(); submit(QStringLiteral("save")); });
    apply({});
}

QString WorldObjectPanel::selectedAsset() const {
    const auto text = base_->currentText();
    const int current = base_->currentIndex();
    const int index = current >= 0 && base_->itemText(current) == text ? current : base_->findText(text);
    return index < 0 ? QString{} : base_->itemData(index).toString();
}

void WorldObjectPanel::buildBrushControls(QVBoxLayout *layout) {
    auto *modes = new QHBoxLayout;
    layout->addLayout(modes);
    modes->setSpacing(2);
    modes->addWidget(new QLabel(tr("Brush"), this));
    modes->addSpacing(6);
    const auto mode = [this, modes](int i, const QString &name, const QString &label, const QString &tip) {
        const QString icons[] = {"RegionBrush", "MaskErase", "MaskReset"};
        auto *control = tool(this, name, icons[i], label,
                tip + tr(" Drag with the left mouse button in the 3D view. Ctrl+wheel adjusts the radius. Esc stops the brush."));
        control->setCheckable(true);
        brushButtons_[i] = control;
        modes->addWidget(control);
        connect(control, &QToolButton::clicked, this, [this, i] {
            sendBrush(brushMode_ == brushModes[i] ? QString{} : brushModes[i]);
        });
    };
    mode(0, QStringLiteral("propBrushAdd"), tr("Add"),
         tr("Paint manual copies of the chosen Base Object, up to 256 per stroke. Density controls placement frequency."));
    mode(1, QStringLiteral("propBrushExclude"), tr("Thin / Exclude"),
         tr("Thin generated objects from all assets. Set Density to 100% to exclude them all. Hold Shift to restore. Manual objects stay in place."));
    mode(2, QStringLiteral("propBrushRestore"), tr("Restore"),
         tr("Bring back removed regional objects at their last edited positions. Hold Shift to exclude. Manual objects stay in place."));

    modes->addSpacing(8);
    brushLabel_ = new QLabel(this);
    brushLabel_->setObjectName("propBrushModeLabel");
    modes->addWidget(brushLabel_, 1);
    brushSettings_ = new QWidget(this);
    layout->addWidget(brushSettings_);
    auto *fields = new QGridLayout(brushSettings_);
    fields->setContentsMargins(0, 0, 0, 0);
    fields->setColumnStretch(1, 1);
    brushDelay_ = new QTimer(this);
    brushDelay_->setSingleShot(true);
    brushDelay_->setInterval(40);
    connect(brushDelay_, &QTimer::timeout, this, [this] {
        if (isEnabled() && !gizmoDragging_ && !brushMode_.isEmpty()) {
            sendBrush(brushMode_);
        }
    });
    const auto field = [this, fields](int row, const QString &name, const QString &label, const QString &tip,
                                      AuthoringSliderRange range, double initial) {
        auto *number = new AuthoringNumberBox(brushSettings_);
        number->setObjectName(name);
        number->setAccessibleName(label);
        number->setToolTip(tip);
        number->setDecimals(row == 0 ? 2 : 0);
        number->setRange(range.minimum, range.maximum);
        number->setSingleStep(row == 0 ? 0.25 : 1.0);
        number->setValue(initial);
        number->setKeyboardTracking(false);
        fields->addWidget(new QLabel(label, brushSettings_), row, 0);
        fields->addWidget(authoringSlider(number, brushSettings_, range), row, 1);
        connect(number, &QDoubleSpinBox::valueChanged, this, [this] {
            if (!updating_ && !brushMode_.isEmpty()) {
                brushDelay_->start();
            }
        });
        return number;
    };
    brushRadius_ = field(0, QStringLiteral("propBrushRadius"), tr("Radius (m)"),
            tr("Distance from the brush centre in metres. Adjust with Ctrl+wheel in the 3D view."),
            {0.25, 64.0, 0.01, 72, AuthoringSliderRange::Scale::Logarithmic}, 5.0);
    brushDensity_ = field(1, QStringLiteral("propBrushDensity"), tr("Density (%)"),
            tr("Add places more copies at higher values. Thin / Exclude removes a fraction of generated objects, up to all at 100%. Restore ignores density."),
            {1.0, 100.0, 1.0, 72}, 100.0);
    auto *stop = new QPushButton(tr("Stop"), brushSettings_);
    stop->setObjectName(QStringLiteral("propBrushStop"));
    stop->setAutoDefault(false);
    stop->setToolTip(tr("Stop brushing and return to selection. Completed strokes stay in the draft (Esc)."));
    fields->addWidget(stop, 0, 2, 2, 1);
    stopBrush_ = new QShortcut(QKeySequence(Qt::Key_Escape), this);
    stopBrush_->setContext(Qt::WidgetWithChildrenShortcut);
    connect(stopBrush_, &QShortcut::activated, stop, &QPushButton::click);
    connect(stop, &QPushButton::clicked, this, [this] { sendBrush({}); });

    editRow_ = new QWidget(this);
    layout->addWidget(editRow_);
    auto *row = new QHBoxLayout(editRow_);
    row->setContentsMargins(0, 0, 0, 0);
    row->addWidget(new QLabel(tr("Region edits"), editRow_));
    edits_ = new QComboBox(editRow_);
    edits_->setObjectName(QStringLiteral("propGeneratedEdits"));
    edits_->setAccessibleName(tr("Regional object changes"));
    edits_->setModel(new RegionalEditModel(edits_));
    auto *list = new QListView(edits_);
    list->setUniformItemSizes(true);
    edits_->setView(list);
    edits_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    edits_->setMinimumContentsLength(8);
    edits_->setEditable(true);
    edits_->setInsertPolicy(QComboBox::NoInsert);
    edits_->lineEdit()->setClearButtonEnabled(true);
    edits_->lineEdit()->setPlaceholderText(tr("Find object or X, Z…"));
    edits_->completer()->setFilterMode(Qt::MatchContains);
    edits_->completer()->setCaseSensitivity(Qt::CaseInsensitive);
    edits_->setToolTip(tr("Search by model, X/Z position, Edited or Removed. Pick one change to reverse, including saved deletions."));
    row->addWidget(edits_, 1);
    revert_ = new QPushButton(tr("Revert"), editRow_);
    revert_->setObjectName(QStringLiteral("propRevertGenerated"));
    revert_->setAutoDefault(false);
    revert_->setToolTip(tr("Return this one object to its generated state. Save Objects publishes the change."));
    row->addWidget(revert_);
    connect(edits_, &QComboBox::editTextChanged, this, [this] { refresh(); });
    connect(edits_, &QComboBox::currentIndexChanged, this, [this] { refresh(); });
    connect(revert_, &QPushButton::clicked, this, [this] {
        submit(QStringLiteral("restore_generated"), {{QStringLiteral("edit_id"), edits_->currentData().toString()}});
    });
}

void WorldObjectPanel::sendBrush(const QString &mode) {
    brushDelay_->stop();
    if (mode.isEmpty()) {
        submit(QStringLiteral("abort"));
        return;
    }
    QJsonObject request{{QStringLiteral("mode"), mode}, {QStringLiteral("radius"), brushRadius_->value()},
                        {QStringLiteral("density"), brushDensity_->value() / 100.0}};
    if (mode == brushModes[0]) {
        request.insert(QStringLiteral("asset"), selectedAsset());
        request.insert(QStringLiteral("align"), align_->isChecked());
    }
    submit(QStringLiteral("brush"), request);
}

void WorldObjectPanel::syncRegionalEdits(const QJsonObject &state) {
    const auto mode = state.value(QStringLiteral("object_brush")).toString();
    if (mode != brushMode_) {
        brushDelay_->stop();
        brushMode_ = mode;
    }
    if (!brushDelay_->isActive()) {
        updating_ = true;
        brushRadius_->setValue(state.value(QStringLiteral("brush_radius")).toDouble(5.0));
        brushDensity_->setValue(state.value(QStringLiteral("brush_density")).toDouble(1.0) * 100.0);
        updating_ = false;
    }
    const auto asset = state.value(QStringLiteral("brush_asset")).toString();
    if (!asset.isEmpty() && asset != base_->currentData().toString()) {
        const QSignalBlocker blocked(base_);
        base_->setCurrentIndex(base_->findData(asset));
    }

    // Keep an explicit list choice until a different edited object is picked in
    // 3D. A regenerated or reordered list must never redirect Revert by row.
    const QSignalBlocker blocked(edits_);
    const auto previous = edits_->currentData().toString();
    const auto picked = state.value(QStringLiteral("generated_selected_id")).toString();
    const bool reset = static_cast<RegionalEditModel *>(edits_->model())->replace(
            state.value(QStringLiteral("generated_changes")).toArray());
    if (reset || picked != generatedSelection_) {
        const auto id = !picked.isEmpty() && picked != generatedSelection_ ? picked : previous;
        int index = id.isEmpty() ? -1 : edits_->findData(id);
        if (index < 0 && id.isEmpty() && edits_->count() == 1) {
            index = 0;
        }
        edits_->setCurrentIndex(index);
        generatedSelection_ = picked;
    }
}

void WorldObjectPanel::activateGizmo(int index) {
    if (index >= 0 && index < 3) {
        gizmoButtons_[index]->click();
    }
}

QJsonObject WorldObjectPanel::placementOptions() const {
    return {{QStringLiteral("repeat"), repeat_->isChecked()}, {QStringLiteral("align"), align_->isChecked()}};
}

void WorldObjectPanel::submit(const QString &command, QJsonObject request) {
    if (command == QStringLiteral("place") || command == QStringLiteral("move") ||
            command == QStringLiteral("options") || command == QStringLiteral("snap")) {
        request.insert(QStringLiteral("align"), align_->isChecked());
        request.insert(QStringLiteral("repeat"), repeat_->isChecked());
    }
    request.insert(QStringLiteral("action"), QStringLiteral("props"));
    request.insert(QStringLiteral("command"), command);
    request.insert(QStringLiteral("prop_id"), selected_);
    send_(request);
}

void WorldObjectPanel::resetFields() {
    updating_ = true;
    changes_ = {};
    for (int i = 0; i < 7; ++i) {
        fields_[i]->setValue(reference_.value(keys[i]).toDouble(i == 6 ? 1.0 : 0.0));
        if (i < 3) {
            const QSignalBlocker blocked(offsets_[i]);
            offsets_[i]->setValue(0);
        }
    }
    updating_ = false;
}

void WorldObjectPanel::apply(const QJsonObject &state) {
    setVisible(state.value(QStringLiteral("writable")).toBool());
    dirty_ = state.value(QStringLiteral("objects_dirty")).toBool();
    placing_ = state.value(QStringLiteral("placing")).toBool();
    gizmoAvailable_ = state.value(QStringLiteral("gizmo_available")).toBool();
    gizmoDragging_ = state.value(QStringLiteral("gizmo_dragging")).toBool();
    const auto mode = state.value(QStringLiteral("gizmo_mode")).toString();
    gizmoButtons_[mode == gizmoModes[1] ? 1 : mode == gizmoModes[2] ? 2 : 0]->setChecked(true);
    notice_ = state.value(QStringLiteral("notice")).toString();
    const auto catalog = state.value(QStringLiteral("catalog")).toArray();
    if (catalog != catalog_) {
        catalog_ = catalog;
        const QSignalBlocker blocked(base_);
        const auto asset = base_->currentData().toString();
        base_->clear();
        for (const auto &value : catalog_) {
            const auto entry = value.toObject();
            base_->addItem(entry.value(QStringLiteral("group")).toString() + QStringLiteral(" / ") +
                           entry.value(QStringLiteral("name")).toString(), entry.value(QStringLiteral("asset")).toString());
        }
        base_->setCurrentIndex(asset.isEmpty() ? -1 : base_->findData(asset));
    }
    syncRegionalEdits(state);
    const auto reference = state.value(QStringLiteral("reference")).toObject();
    const auto id = state.value(QStringLiteral("selected")).toString();
    // Mode changes and intermediate drag samples must not discard typed values.
    // A committed transform, including undo/redo, becomes the new slider origin.
    const auto selection = state.value(QStringLiteral("selection")).toArray();
    const bool generated = state.value(QStringLiteral("generated_selected")).toBool();
    transform_->setTitle(generated ? (selection.size() > 1 ? tr("%1 selected · regional pivot").arg(selection.size()) : tr("Regional object")) :
            selection.size() > 1 ? tr("%1 selected · pivot %2").arg(selection.size()).arg(id.section('/', -1)) : tr("Reference"));
    if (id != selected_ || selection_ != selection || (!gizmoDragging_ && reference != reference_) || state.isEmpty()) {
        selection_ = selection;
        selected_ = id;
        reference_ = reference;
        resetFields();
    }
    refresh();
}

void WorldObjectPanel::refresh() {
    const bool brushing = !brushMode_.isEmpty();
    const bool idle = !placing_ && !gizmoDragging_;
    const bool canPlace = !selectedAsset().isEmpty();
    for (int i = 0; i < 3; ++i) {
        brushButtons_[i]->setChecked(brushMode_ == brushModes[i]);
        brushButtons_[i]->setEnabled(idle && changes_.isEmpty() && (i != 0 || canPlace));
    }
    brushLabel_->setText(brushing ? (brushMode_ == brushModes[0] ? brushButtons_[0]->text() :
            brushMode_ == brushModes[1] ? brushButtons_[1]->text() : brushButtons_[2]->text()) : tr("Off"));
    brushSettings_->setVisible(brushing);
    brushSettings_->setEnabled(idle);
    brushDensity_->parentWidget()->setEnabled(brushMode_ != brushModes[2]);
    stopBrush_->setEnabled(brushing);
    editRow_->setVisible(!brushing && edits_->count() > 0);
    editRow_->setEnabled(idle && !brushing && changes_.isEmpty());
    revert_->setEnabled(!edits_->currentData().toString().isEmpty() && edits_->currentText() == edits_->itemText(edits_->currentIndex()));
    transform_->setVisible(!brushing);
    transform_->setEnabled(idle && !brushing && !reference_.isEmpty() && gizmoAvailable_);
    repeat_->setEnabled(idle && !brushing);
    align_->setEnabled(idle && (!brushing || brushMode_ == brushModes[0]));
    duplicate_->setEnabled(changes_.isEmpty());
    snap_->setEnabled(changes_.isEmpty());
    for (auto *control : gizmoButtons_) {
        control->setEnabled(gizmoAvailable_);
    }
    base_->setEnabled(idle && !brushing && !catalog_.isEmpty());
    base_->lineEdit()->setPlaceholderText(catalog_.isEmpty() ? tr("No published objects") : tr("Find a model or plant…"));
    place_->setText(placing_ ? tr("Cancel") : tr("Place"));
    place_->setEnabled(!brushing && !gizmoDragging_ && (placing_ || canPlace));
    apply_->setEnabled(!changes_.isEmpty());
    reset_->setEnabled(!changes_.isEmpty());
    save_->setEnabled(!placing_ && !gizmoDragging_ && dirty_ && changes_.isEmpty());
    discard_->setEnabled(!placing_ && !gizmoDragging_ && dirty_);
    status_->setText(gizmoDragging_ && brushing ? tr("Release to finish the stroke. Esc cancels.") :
                     gizmoDragging_ ? tr("Release to apply the transform. Ctrl snaps. Esc cancels.") :
                     !notice_.isEmpty() && (placing_ || changes_.isEmpty()) ? notice_ :
                     brushing ? tr("Left-drag to paint. Ctrl+wheel adjusts the radius. Esc stops.") :
                     !changes_.isEmpty() ? tr("Apply the transform before selecting another object or saving.") :
                     dirty_ ? tr("Unsaved object changes.") :
                     gizmoAvailable_ ? tr("Drag a handle in the 3D view. Ctrl snaps. Right-drag navigates.") :
                     catalog_.isEmpty() ? tr("Publish a model or plant before placing it.") :
                     tr("Drag a model from the Object Window onto terrain, or select a base object and click Place."));
}

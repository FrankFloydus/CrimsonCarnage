#include "WorldObjectPanel.h"

#include "AuthoringNumberBox.h"
#include "AuthoringSection.h"
#include "AuthoringSlider.h"

#include <QButtonGroup>
#include <QCheckBox>
#include <QComboBox>
#include <QCompleter>
#include <QGridLayout>
#include <QGroupBox>
#include <QLabel>
#include <QLineEdit>
#include <QPushButton>
#include <QSignalBlocker>
#include <QSlider>
#include <QVBoxLayout>

#include <utility>

namespace {

const QString keys[] = {
    QStringLiteral("x"), QStringLiteral("y"), QStringLiteral("z"), QStringLiteral("rx"),
    QStringLiteral("ry"), QStringLiteral("rz"), QStringLiteral("scale")
};
const QString gizmoModes[] = {QStringLiteral("move"), QStringLiteral("rotate"), QStringLiteral("scale")};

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
    align_->setToolTip(tr("Match the terrain normal on placement, Move to Ground or Drop to Ground. Leave off to preserve the original orientation."));
    options->addWidget(repeat_);
    options->addWidget(align_);
    options->addStretch();
    connect(align_, &QCheckBox::toggled, this, [this] { submit(QStringLiteral("options")); });
    connect(base_, &QComboBox::editTextChanged, this, [this] { refresh(); });
    connect(place_, &QPushButton::clicked, this, [this] {
        if (placing_) {
            submit(QStringLiteral("abort"));
        } else {
            const auto text = base_->currentText();
            const int index = base_->currentIndex() >= 0 && base_->itemText(base_->currentIndex()) == text
                              ? base_->currentIndex() : base_->findText(text);
            if (index >= 0) {
                submit(QStringLiteral("place"), {{QStringLiteral("asset"), base_->itemData(index).toString()}});
            }
        }
    });

    transform_ = new QGroupBox(tr("Reference"), this);
    layout->addWidget(transform_);
    auto *referenceLayout = new QVBoxLayout(transform_);
    referenceLayout->setContentsMargins(8, 6, 8, 8);
    auto *modes = new QHBoxLayout;
    referenceLayout->addLayout(modes);
    auto *tools = new QButtonGroup(transform_);
    tools->setExclusive(true);
    const auto addMode = [this, modes, tools](int index, const QString &name, const QString &label, const QString &tip) {
        auto *control = new QPushButton(label, transform_);
        gizmoButtons_[index] = control;
        control->setObjectName(name);
        control->setCheckable(true);
        control->setAutoDefault(false);
        control->setToolTip(tip + tr(" Select a visible, unlocked reference. Esc cancels the drag. Right-drag navigates."));
        tools->addButton(control, index);
        modes->addWidget(control, 1);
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

    auto *quick = new QHBoxLayout;
    referenceLayout->addLayout(quick);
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
    auto *move = button(tr("Move to Ground"), QStringLiteral("propMove"),
                        tr("Click a point on the terrain to move the selected reference, keeping rotation and scale. Esc cancels."));
    auto *remove = button(tr("Delete"), QStringLiteral("propDelete"),
                          tr("Remove this reference from the world. The base object remains in the catalogue. Ctrl+Z restores the reference."));
    duplicate_ = button(tr("Duplicate"), QStringLiteral("propDuplicate"),
            tr("Copy the selection in place (Ctrl+D). The copies are selected and ready to move."));
    snap_ = button(tr("Drop to Ground"), QStringLiteral("propSnap"),
            tr("Rest each selected reference on the terrain at its X/Z coordinates (F). Enable Align to slope to match the surface."));
    quick->addWidget(duplicate_);
    quick->addWidget(snap_);
    quick->addWidget(move);
    actions->addWidget(remove);
    connect(duplicate_, &QPushButton::clicked, this, [this] { submit(QStringLiteral("duplicate")); });
    connect(snap_, &QPushButton::clicked, this, [this] { submit(QStringLiteral("snap")); });
    reset_ = button(tr("Reset"), QStringLiteral("propReset"), tr("Restore the last applied position, rotation and scale for this selection."));
    apply_ = button(tr("Apply Transform"), QStringLiteral("propApplyTransform"),
                    tr("Apply the edited fields as one undoable change. Save Objects publishes the result."));
    auto *commit = new QHBoxLayout;
    commit->addStretch();
    commit->addWidget(reset_);
    commit->addWidget(apply_);
    grid->addLayout(commit, 5, 0, 1, 3);
    connect(move, &QPushButton::clicked, this, [this] { submit(QStringLiteral("move")); });
    connect(remove, &QPushButton::clicked, this, [this] { submit(QStringLiteral("delete")); });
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
    discard_->setToolTip(tr("Restore the last saved references and transforms. Visibility and picking remain preview settings. Ctrl+Z undoes a discard."));
    save_ = new QPushButton(tr("Save Objects"), this);
    save_->setObjectName(QStringLiteral("propSave"));
    save_->setToolTip(tr("Publish placed models, vegetation and their transforms for this world. Terrain changes are saved separately."));
    bottom->addWidget(discard_);
    bottom->addWidget(save_);
    connect(discard_, &QPushButton::clicked, this, [this] { resetFields(); submit(QStringLiteral("discard")); });
    connect(save_, &QPushButton::clicked, this, [this] { submit(QStringLiteral("save")); });
    apply({});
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
        base_->clear();
        for (const auto &value : catalog_) {
            const auto entry = value.toObject();
            base_->addItem(entry.value(QStringLiteral("group")).toString() + QStringLiteral(" / ") +
                           entry.value(QStringLiteral("name")).toString(), entry.value(QStringLiteral("asset")).toString());
        }
        base_->setCurrentIndex(-1);
    }
    const auto reference = state.value(QStringLiteral("reference")).toObject();
    const auto id = state.value(QStringLiteral("selected")).toString();
    // Mode changes and intermediate drag samples must not discard typed values.
    // A committed transform, including undo/redo, becomes the new slider origin.
    const auto selection = state.value(QStringLiteral("selection")).toArray();
    transform_->setTitle(selection.size() > 1 ? tr("%1 selected · pivot %2").arg(selection.size()).arg(id.section('/', -1)) : tr("Reference"));
    if (id != selected_ || selection_ != selection || (!gizmoDragging_ && reference != reference_) || state.isEmpty()) {
        selection_ = selection;
        selected_ = id;
        reference_ = reference;
        resetFields();
    }
    refresh();
}

void WorldObjectPanel::refresh() {
    transform_->setEnabled(!placing_ && !gizmoDragging_ && !reference_.isEmpty() && gizmoAvailable_);
    repeat_->setEnabled(!placing_ && !gizmoDragging_);
    align_->setEnabled(!placing_ && !gizmoDragging_);
    duplicate_->setEnabled(changes_.isEmpty());
    snap_->setEnabled(changes_.isEmpty());
    for (auto *control : gizmoButtons_) {
        control->setEnabled(gizmoAvailable_);
    }
    base_->setEnabled(!placing_ && !gizmoDragging_ && !catalog_.isEmpty());
    base_->lineEdit()->setPlaceholderText(catalog_.isEmpty() ? tr("No published objects") : tr("Find a model or plant…"));
    place_->setText(placing_ ? tr("Cancel") : tr("Place"));
    place_->setEnabled(!gizmoDragging_ && (placing_ || base_->findText(base_->currentText()) >= 0));
    apply_->setEnabled(!changes_.isEmpty());
    reset_->setEnabled(!changes_.isEmpty());
    save_->setEnabled(!placing_ && !gizmoDragging_ && dirty_ && changes_.isEmpty());
    discard_->setEnabled(!placing_ && !gizmoDragging_ && dirty_);
    status_->setText(gizmoDragging_ ? tr("Release to apply the transform. Ctrl snaps. Esc cancels.") :
                     !notice_.isEmpty() && (placing_ || changes_.isEmpty()) ? notice_ :
                     !changes_.isEmpty() ? tr("Apply the transform before selecting another object or saving.") :
                     dirty_ ? tr("Unsaved object changes.") :
                     gizmoAvailable_ ? tr("Drag a handle in the 3D view. Ctrl snaps. Right-drag navigates.") :
                     catalog_.isEmpty() ? tr("Publish a model or plant before placing it.") :
                     tr("Drag a model from the Object Window onto terrain, or select a base object and click Place."));
}

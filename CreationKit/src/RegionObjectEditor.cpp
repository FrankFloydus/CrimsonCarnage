#include "RegionObjectEditor.h"

#include "Appearance.h"
#include "AssetReferenceDrop.h"
#include "AuthoringNumberBox.h"
#include "AuthoringSection.h"
#include "AuthoringSlider.h"
#include "AuthoringTree.h"
#include "TextureSetListModel.h"

#include <QCheckBox>
#include <QComboBox>
#include <QCompleter>
#include <QFileInfo>
#include <QFormLayout>
#include <QGroupBox>
#include <QLabel>
#include <QLineEdit>
#include <QListView>
#include <QMenu>
#include <QMessageBox>
#include <QPainter>
#include <QPushButton>
#include <QScopedValueRollback>
#include <QShortcut>
#include <QSortFilterProxyModel>
#include <QSpinBox>
#include <QWidgetAction>

#include <limits>
#include <utility>

namespace {
constexpr int maxRules = 32;
constexpr int orderRole = AuthoringTree::orderRole;

QJsonObject defaults() {
    return {{"asset", ""}, {"parent", -1}, {"surface", ""}, {"ground", ""}, {"ground_radius", 1.0},
            {"radius", 4.0}, {"parent_radius", 6.0}, {"density", 30.0}, {"clustering", 0.0},
            {"slope_min", 0.0}, {"slope_max", 90.0}, {"height_min", -1000000.0}, {"height_max", 1000000.0},
            {"align", false}, {"yaw", 180.0}, {"scale_variance", 15.0}, {"sink", 0.0}, {"sink_variance", 0.0},
            {"enabled", true}};
}

QComboBox *compactCombo(QWidget *parent, const QString &name, const QString &tip) {
    auto *combo = new QComboBox(parent);
    combo->setObjectName(name);
    combo->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    combo->setMinimumContentsLength(6);
    combo->setToolTip(tip);
    return combo;
}

void addField(QFormLayout *layout, const QString &title, QWidget *field) {
    layout->addRow(title, field);
    layout->labelForField(field)->setToolTip(field->toolTip());
}

class PickerRows final : public QSortFilterProxyModel {
public:
    using QSortFilterProxyModel::QSortFilterProxyModel;
    QVariant data(const QModelIndex &index, int role) const override {
        return QSortFilterProxyModel::data(index, role == Qt::DisplayRole ? TextureSetListModel::searchRole : role);
    }
};
} // namespace

// The tree accepts published model references. A drop in the space below the
// tree rows creates a root. A drop on a row creates a child of that exact row.
class RegionObjectEditor::ObjectTree final : public QTreeWidget {
public:
    explicit ObjectTree(RegionObjectEditor *editor) : QTreeWidget(editor), editor_(editor) {
        setDragDropMode(DropOnly);
        setAcceptDrops(true);
        setDropIndicatorShown(false);
    }

protected:
    void dragEnterEvent(QDragEnterEvent *event) override { handleDrop(event); }
    void dragMoveEvent(QDragMoveEvent *event) override { handleDrop(event); }
    void dropEvent(QDropEvent *event) override { handleDrop(event); }
    void dragLeaveEvent(QDragLeaveEvent *event) override {
        hovered_ = QModelIndex();
        viewport()->update();
        event->accept();
    }
    void paintEvent(QPaintEvent *event) override {
        QTreeWidget::paintEvent(event);
        QPainter painter(viewport());
        if (!topLevelItemCount()) {
            painter.setPen(palette().placeholderText().color());
            const auto hint = editor_->assets_.isEmpty() ? tr("No published objects available.") :
                    tr("Drop an object here or choose Add Parent.");
            painter.drawText(viewport()->rect().adjusted(10, 4, -10, -4), Qt::AlignCenter | Qt::TextWordWrap, hint);
        } else if (hovered_.isValid()) {
            painter.setPen(QPen(palette().highlight(), 2));
            const auto row = visualRect(hovered_);
            painter.drawRect(QRect(1, row.y() + 1, viewport()->width() - 3, row.height() - 2));
        }
    }

private:
    void handleDrop(QDropEvent *event) {
        const auto asset = AssetReferenceDrop::read(*event->mimeData());
        if (!asset || !event->possibleActions().testFlag(Qt::CopyAction) || !isEnabled()
                || editor_->rows_.size() >= maxRules || !editor_->assetRows_.contains(asset->path)
                || (asset->type != "Static" && asset->type != "Vegetation")) {
            event->ignore();
            return;
        }
        const auto point = event->position().toPoint();
        event->setDropAction(Qt::CopyAction);
        event->accept();
        if (event->type() == QEvent::Drop) {
            hovered_ = QModelIndex();
            editor_->addObject(asset->path, itemAt(point));
        } else {
            hovered_ = indexAt(point);
        }
        viewport()->update();
    }
    RegionObjectEditor *editor_;
    QPersistentModelIndex hovered_;
};

RegionObjectEditor::RegionObjectEditor(QWidget *parent) : QWidget(parent) {
    auto *layout = new QVBoxLayout(this);
    layout->setContentsMargins(0, 0, 0, 0);
    layout->setSpacing(5);
    auto *header = new QHBoxLayout;
    enabled_ = new QCheckBox(tr("Enable Objects"), this);
    enabled_->setObjectName("regionObjectsEnabled");
    enabled_->setToolTip(tr("Generate objects for this region. Off by default. Turning this off keeps the rules."));
    header->addWidget(enabled_);
    seed_ = new QSpinBox(this);
    seed_->setObjectName("regionObjectSeed");
    seed_->setAccessibleName(tr("Region seed"));
    seed_->setRange(std::numeric_limits<int>::min(), std::numeric_limits<int>::max());
    seed_->setKeyboardTracking(false);
    seed_->setToolTip(tr("Shared with Landscape Textures. Changing this integer changes both patterns. Zero is a fixed seed."));
    auto *seedTitle = new QLabel(tr("Seed"), this);
    seedTitle->setToolTip(seed_->toolTip());
    seedTitle->setBuddy(seed_);
    header->addWidget(seedTitle);
    header->addWidget(authoringSlider(seed_, this, {0, 1000, 1, 84}), 1);
    layout->addLayout(header);
    connect(enabled_, &QCheckBox::toggled, this, [this](bool on) {
        if (!loading_ && changed) changed("objects_enabled", on);
    });
    connect(seed_, &QSpinBox::valueChanged, this, [this](int value) {
        if (!loading_ && changed) changed("seed", value);
    });

    tree_ = new ObjectTree(this);
    tree_->setObjectName("regionObjects");
    tree_->setHeaderLabels({tr("Generated Objects"), tr("Density")});
    tree_->setAccessibleName(tr("Region object rules"));
    tree_->setToolTip(tr("Drop a Static or Vegetation record on a row to add a child, or on empty space to add a parent. "
                         "Adding a rule enables objects. Uncheck a rule to skip it and its children. Double-click to replace it. "
                         "Up to 32 rules per region."));
    tree_->setIndentation(14);
    tree_->setUniformRowHeights(true);
    tree_->setAlternatingRowColors(true);
    tree_->setExpandsOnDoubleClick(false);
    tree_->setContextMenuPolicy(Qt::CustomContextMenu);
    tree_->setMinimumHeight(116);
    tree_->setMaximumHeight(148);
    AuthoringTree::configure(tree_, {245, 90});
    layout->addWidget(tree_);
    auto *actions = new QHBoxLayout;
    actions->setSpacing(3);
    const auto button = [this, actions](const QString &title, const QString &id, const QString &tip) {
        auto *control = new QPushButton(title, this);
        control->setObjectName("regionObject" + id);
        control->setAutoDefault(false);
        control->setToolTip(tip);
        control->setFixedWidth(control->fontMetrics().horizontalAdvance(title) + 16);
        actions->addWidget(control);
        return control;
    };
    addParent_ = button(tr("Add Parent"), "AddParent", tr("Choose a published object to place independently across the region."));
    addChild_ = button(tr("Add Child"), "AddChild", tr("Place a new object near instances of the selected rule. Children can have their own children."));
    actions->addStretch();
    up_ = button(tr("Up"), "Up", tr("Move this rule and its children before the previous sibling in generation order."));
    down_ = button(tr("Down"), "Down", tr("Move this rule and its children after the next sibling in generation order."));
    remove_ = button(tr("Remove"), "Remove", tr("Remove the selected rule and its children from this region."));
    layout->addLayout(actions);
    connect(addParent_, &QPushButton::clicked, this, [this] { pickObject(Pick::Root); });
    connect(addChild_, &QPushButton::clicked, this, [this] { pickObject(Pick::Child); });
    connect(up_, &QPushButton::clicked, this, [this] { moveObject(-1); });
    connect(down_, &QPushButton::clicked, this, [this] { moveObject(1); });
    connect(remove_, &QPushButton::clicked, this, &RegionObjectEditor::removeObject);
    connect(tree_, &QTreeWidget::currentItemChanged, this, [this] { updateDetails(); });
    connect(tree_, &QTreeWidget::itemDoubleClicked, this, [this] { pickObject(Pick::Replace); });
    connect(tree_, &QTreeWidget::customContextMenuRequested, this, &RegionObjectEditor::showMenu);
    connect(tree_, &QTreeWidget::itemChanged, this, [this](QTreeWidgetItem *item, int column) {
        if (!loading_ && column == 0) {
            const int index = item->data(0, orderRole).toInt();
            auto rule = rows_.at(index).toObject();
            const bool enabled = item->checkState(0) == Qt::Checked;
            if (enabled != rule.value("enabled").toBool(true)) {
                rule.insert("enabled", enabled);
                rows_.replace(index, rule);
                if (changed) changed("objects", rows_);
            }
        }
    });

    details_ = new QGroupBox(tr("Selected Object"), this);
    auto *body = new QVBoxLayout(details_);
    body->setContentsMargins(8, 6, 8, 8);
    body->setSpacing(5);
    layout->addWidget(details_);
    auto *assetRow = new QHBoxLayout;
    asset_ = new QLineEdit(details_);
    asset_->setObjectName("regionObjectReference");
    asset_->setAccessibleName(tr("Object path"));
    asset_->setReadOnly(true);
    asset_->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Fixed);
    assetRow->addWidget(asset_, 1);
    replace_ = new QPushButton(tr("Replace…"), details_);
    replace_->setObjectName("regionObjectReplace");
    replace_->setToolTip(tr("Choose another published model. All settings and child rules stay in place."));
    replace_->setAutoDefault(false);
    assetRow->addWidget(replace_);
    body->addLayout(assetRow);
    connect(replace_, &QPushButton::clicked, this, [this] { pickObject(Pick::Replace); });
    AssetReferenceDrop::install(asset_, [this](const auto &ref) {
        return (ref.type == "Static" || ref.type == "Vegetation") && assetRows_.contains(ref.path);
    }, [this](const auto &ref) { edit("asset", ref.path); });

    const auto form = [](QVBoxLayout *box) {
        auto *layout = new QFormLayout;
        layout->setVerticalSpacing(4);
        layout->setHorizontalSpacing(7);
        layout->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
        box->addLayout(layout);
        return layout;
    };
    mainFields_ = form(body);
    parent_ = compactCombo(details_, "regionObjectParent",
            tr("Choose the rule this object grows around, or No parent for independent placement. Moving a rule keeps its children."));
    addField(mainFields_, tr("Parent"), parent_);
    connect(parent_, &QComboBox::activated, this, [this] { reparent(parent_->currentData().toInt()); });


    const auto number = [this](QFormLayout *fields, const QString &title, const QString &key,
            const QString &name, const QString &tip, const QString &suffix, double lo, double hi) {
        auto *input = new AuthoringNumberBox(details_);
        input->setObjectName("regionObject" + name);
        input->setProperty("key", key);
        input->setAccessibleName(title);
        input->setToolTip(tip);
        input->setSuffix(suffix);
        input->setDecimals(2);
        input->setRange(lo, hi);
        input->setSingleStep(0.1);
        input->setKeyboardTracking(false);
        numbers_.append(input);
        AuthoringSliderRange range{lo, hi, 0.1, 84};
        if (key.startsWith("height_")) {
            range = {-500, 3000, 1, 106};
        } else if (key.endsWith("radius")) {
            range.scale = AuthoringSliderRange::Scale::Logarithmic;
            range.step = 0.01;
        }
        auto *slider = authoringSlider(input, details_, range);
        addField(fields, title, slider);
        connect(input, &QDoubleSpinBox::valueChanged, this, [this, key](double value) { edit(key, value); });
        return slider;
    };
    number(mainFields_, tr("Density"), "density", "Density",
           tr("Percentage of placement attempts to keep before terrain and spacing checks. Default 30%. Zero places none."), " %", 0, 100);
    number(mainFields_, tr("Radius"), "radius", "Radius",
           tr("Space reserved around each object in metres. Larger radii leave more space between objects. Default 4 m."), " m", 0.1, 128);
    nearParent_ = number(mainFields_, tr("Parent radius"), "parent_radius", "ParentRadius",
           tr("Distance in metres within which a child can grow around its parent. Default 6 m."), " m", 0.1, 256);

    const auto section = [this, body, form](const QString &name, const QString &title, const QString &tip) {
        auto *panel = new QWidget(details_);
        auto *box = new QVBoxLayout(panel);
        box->setContentsMargins(0, 0, 0, 0);
        body->addWidget(authoringSection(panel, "regionObject" + name, title, tip), 0, Qt::AlignLeft);
        body->addWidget(panel);
        return form(box);
    };
    const auto texture = [this](QFormLayout *fields, const QString &title, const QString &key,
            const QString &name, const QString &tip) {
        auto *combo = compactCombo(details_, "regionObject" + name, tip);
        combo->setEditable(true);
        combo->setInsertPolicy(QComboBox::NoInsert);
        combo->completer()->setCaseSensitivity(Qt::CaseInsensitive);
        combo->completer()->setFilterMode(Qt::MatchContains);
        combo->lineEdit()->setClearButtonEnabled(true);
        combo->lineEdit()->setAcceptDrops(false);
        addField(fields, title, combo);
        connect(combo, &QComboBox::currentIndexChanged, this, [this, key, combo](int index) {
            if (index >= 0) edit(key, combo->itemData(index).toString());
        });
        connect(combo->lineEdit(), &QLineEdit::editingFinished, this, [this, combo] {
            if (loading_ || combo->currentText() == combo->itemText(combo->currentIndex())) return;
            const auto text = combo->currentText().trimmed();
            const int index = text.isEmpty() ? 0 : combo->findText(text, Qt::MatchFixedString);
            if (index >= 0) combo->setCurrentIndex(index);
            if (combo->currentIndex() < 0) updateDetails();
            else combo->setEditText(combo->itemText(combo->currentIndex()));
        });
        AssetReferenceDrop::install(combo, [this](const auto &ref) {
            return ref.type == "Texture Set" && materialRows_.contains(ref.path);
        }, [combo](const auto &ref) { combo->setCurrentIndex(combo->findData(ref.path)); });
        return combo;
    };
    surface_ = texture(mainFields_, tr("On surface"), "surface", "Surface",
            tr("Choose or drop the generated landscape Texture Set required for placement. This region’s textures come first. "
               "Overlapping regions can supply others. Any surface removes the filter."));
    auto *limits = section("Limits", tr("Slope, Height and Clustering"),
            tr("Limit placements to suitable terrain and control how objects group together."));
    number(limits, tr("Min slope"), "slope_min", "SlopeMin", tr("Minimum slope in degrees. Zero includes level ground."), "°", 0, 90);
    number(limits, tr("Max slope"), "slope_max", "SlopeMax", tr("Maximum slope in degrees. Default 90° includes cliffs."), "°", 0, 90);
    number(limits, tr("Min height"), "height_min", "HeightMin",
           tr("Minimum ground elevation in metres. Enter −1000000 to include the lowest terrain."), " m", -1000000, 1000000);
    number(limits, tr("Max height"), "height_max", "HeightMax",
           tr("Maximum ground elevation in metres. Enter 1000000 to include the highest terrain."), " m", -1000000, 1000000);
    number(limits, tr("Clustering"), "clustering", "Clustering",
           tr("Percentage of grouping into patches. Zero adds no clustering."), " %", 0, 100);
    auto *variation = section("Variation", tr("Rotation, Size and Sink"),
            tr("Vary orientation, size and ground contact for each instance."));
    align_ = new QCheckBox(tr("Conform to slope"), details_);
    align_->setObjectName("regionObjectAlign");
    align_->setToolTip(tr("Tilt each object to follow the terrain. Off keeps it upright."));
    variation->addRow(align_);
    connect(align_, &QCheckBox::toggled, this, [this](bool on) { edit("align", on); });
    number(variation, tr("Yaw ±"), "yaw", "Yaw",
           tr("Random rotation in either direction in degrees. Zero keeps the original angle. Default ±180°."), "°", 0, 180);
    number(variation, tr("Size ±"), "scale_variance", "ScaleVariance",
           tr("Random change to uniform scale as a percentage of the original. Default ±15%. Zero preserves size."), " %", 0, 90);
    number(variation, tr("Sink"), "sink", "Sink",
           tr("Lower the model into the terrain in metres. Negative values lift it. Zero keeps the original pivot at ground level."), " m", -50, 50);
    number(variation, tr("Sink ±"), "sink_variance", "SinkVariance",
           tr("Random variation above and below Sink in metres. Zero keeps the same offset for every instance."), " m", 0, 50);
    auto *footprint = section("Footprint", tr("Ground Texture"),
            tr("Paint a Texture Set beneath generated objects."));
    ground_ = texture(footprint, tr("Texture Set"), "ground", "Ground",
            tr("Choose or drop a Texture Set to paint around each placed object. None leaves the terrain unchanged."));
    groundRadius_ = number(footprint, tr("Paint radius"), "ground_radius", "GroundRadius",
            tr("Radius of the painted patch under each object in metres. Default 1 m."), " m", 0.1, 64);
    layout->addStretch();
    updateMaterials(true);
    updateDetails();
}

void RegionObjectEditor::setAssets(const QJsonArray &assets) {
    if (assets == assets_) return;
    assets_ = assets;
    assetRows_.clear();
    for (int i = 0; i < assets_.size(); ++i)
        assetRows_.insert(assets_.at(i).toObject().value("path").toString(), i);
    const QSignalBlocker block(tree_);
    for (QTreeWidgetItemIterator it(tree_); *it; ++it) updateLabel(*it);
    AuthoringTree::applySort(tree_);
    tree_->viewport()->update();
    updateDetails();
}

void RegionObjectEditor::setTextureSets(const QJsonArray &materials) {
    if (materials_ == materials) return;
    materials_ = materials;
    materialRows_.clear();
    for (int i = 0; i < materials_.size(); ++i)
        materialRows_.insert(materials_.at(i).toObject().value("path").toString(), i);
    updateMaterials(true);
    updateDetails();
}

void RegionObjectEditor::updateMaterials(bool catalogueChanged) {
    const QScopedValueRollback guard(loading_, true);
    QJsonArray surfaces{QJsonObject{{"path", ""}, {"name", tr("Any surface")}}};
    QSet<QString> local;
    for (const auto &path : std::as_const(surfacePaths_)) {
        if (materialRows_.contains(path) && !local.contains(path)) {
            local.insert(path);
            surfaces.append(materials_.at(materialRows_.value(path)));
        }
    }
    for (const auto &material : std::as_const(materials_)) {
        if (!local.contains(material.toObject().value("path").toString())) surfaces.append(material);
    }
    surface_->setModel(new TextureSetListModel(surfaces, surface_));
    if (!catalogueChanged) return;
    auto ground = materials_;
    ground.prepend(QJsonObject{{"path", ""}, {"name", tr("None")}});
    ground_->setModel(new TextureSetListModel(ground, ground_));
}

void RegionObjectEditor::setRegion(const QJsonObject &region) {
    const QScopedValueRollback guard(loading_, true);
    enabled_->setChecked(region.value("objects_enabled").toBool());
    seed_->setValue(region.value("seed").toInt());
    // The texture editor also sends changes on every slider movement. Only a
    // change of material references affects the ordering of this pick list.
    QStringList surfaces;
    const auto textures = region.value("textures").toArray();
    for (const auto &texture : textures)
        surfaces.append(texture.toObject().value("material").toString());
    const bool refreshMaterials = surfaces != surfacePaths_;
    if (refreshMaterials) {
        surfacePaths_ = surfaces;
        updateMaterials(false);
    }
    const auto rows = region.value("objects").toArray();
    const auto id = region.value("id").toString();
    if (rows == rows_ && id == regionId_) {
        if (refreshMaterials) updateDetails();
        return;
    }
    const QSignalBlocker block(tree_);
    const int current = id == regionId_ && tree_->currentItem() ? tree_->currentItem()->data(0, orderRole).toInt() : 0;
    rows_ = rows;
    regionId_ = id;
    tree_->clear();
    QList<QTreeWidgetItem *> items;
    for (int i = 0; i < rows_.size(); ++i) {
        const int parent = rows_.at(i).toObject().value("parent").toInt(-1);
        auto *item = new AuthoringTree::Item(items.value(parent, tree_->invisibleRootItem()));
        item->setData(0, orderRole, i);
        updateLabel(item);
        items.append(item);
    }
    AuthoringTree::applySort(tree_);
    tree_->expandAll();
    if (!items.isEmpty()) tree_->setCurrentItem(items.at(qMin<int>(current, items.size() - 1)));
    updateDetails();
}

void RegionObjectEditor::selectRule(int index) {
    for (QTreeWidgetItemIterator it(tree_); *it; ++it) {
        if ((*it)->data(0, orderRole).toInt() == index) {
            tree_->setCurrentItem(*it);
            tree_->scrollToItem(*it);
            tree_->setFocus();
            const auto row = rows_.at(index).toObject();
            if (row.value("slope_min").toDouble() > row.value("slope_max").toDouble(90) ||
                    row.value("height_min").toDouble(-1000000) > row.value("height_max").toDouble(1000000)) {
                findChild<QToolButton *>("regionObjectLimits")->setChecked(true);
            }
            return;
        }
    }
}

void RegionObjectEditor::updateLabel(QTreeWidgetItem *item) {
    const auto row = rows_.at(item->data(0, orderRole).toInt()).toObject();
    const auto path = row.value("asset").toString();
    const int index = assetRows_.value(path, -1);
    const auto asset = assets_.at(index).toObject();
    const auto name = index < 0 ? tr("Missing · %1").arg(QFileInfo(path).fileName()) : asset.value("name").toString();
    const double density = row.value("density").toDouble(30);
    item->setText(0, name);
    item->setIcon(0, Appearance::recordIcon(asset.value("type").toString() == "FoliageType" ? "Plant" : "Static"));
    item->setToolTip(0, path + "\n" + tr("Drop an object here to add a child. Right-click for actions."));
    item->setCheckState(0, row.value("enabled").toBool(true) ? Qt::Checked : Qt::Unchecked);
    item->setText(1, QString::number(density, 'g', 6) + " %");
    item->setData(1, AuthoringTree::numericRole, density);
}

void RegionObjectEditor::updateDetails() {
    const QScopedValueRollback guard(loading_, true);
    auto *item = tree_->currentItem();
    details_->setVisible(item != nullptr);
    const bool add = !assetRows_.isEmpty() && rows_.size() < maxRules;
    addParent_->setEnabled(add);
    addChild_->setEnabled(add && item);
    remove_->setEnabled(item != nullptr);
    replace_->setEnabled(item && !assetRows_.isEmpty());
    up_->setEnabled(false);
    down_->setEnabled(false);
    if (!item) return;
    const int index = item->data(0, orderRole).toInt();
    const auto row = rows_.at(index).toObject();
    const auto path = row.value("asset").toString();
    asset_->setText(path);
    asset_->setCursorPosition(path.size());
    asset_->setToolTip(path + "\n" + tr("Drop a Static or Vegetation record here to replace the object and keep the rule."));
    const int parent = row.value("parent").toInt(-1);
    parent_->clear();
    parent_->addItem(tr("No parent"), -1);
    QSet<int> descendants{index};
    for (int i = 0; i < rows_.size(); ++i) {
        const auto candidate = rows_.at(i).toObject();
        const int from = candidate.value("parent").toInt(-1);
        if (descendants.contains(from)) descendants.insert(i);
        if (descendants.contains(i)) continue;
        if (from == parent) (i < index ? up_ : down_)->setEnabled(true);
        const auto reference = candidate.value("asset").toString();
        const auto asset = assets_.at(assetRows_.value(reference, -1)).toObject();
        parent_->addItem(tr("%1 · %2").arg(i + 1).arg(asset.value("name").toString(QFileInfo(reference).fileName())), i);
        parent_->setItemData(parent_->count() - 1, reference, Qt::ToolTipRole);
    }
    parent_->setCurrentIndex(parent_->findData(parent));
    mainFields_->setRowVisible(nearParent_, parent >= 0);
    const auto initial = defaults();
    for (auto *input : std::as_const(numbers_)) {
        const auto key = input->property("key").toString();
        input->setValue(row.value(key).toDouble(initial.value(key).toDouble()));
    }
    align_->setChecked(row.value("align").toBool());
    const auto showTexture = [](QComboBox *combo, const QString &path) {
        const int index = path.isEmpty() ? 0 : combo->findData(path);
        combo->setCurrentIndex(index);
        combo->setEditText(index < 0 ? tr("Missing · %1").arg(QFileInfo(path).fileName()) : combo->itemText(index));
    };
    showTexture(surface_, row.value("surface").toString());
    showTexture(ground_, row.value("ground").toString());
    groundRadius_->setEnabled(ground_->currentIndex() > 0);
}

void RegionObjectEditor::edit(const QString &key, const QJsonValue &value) {
    auto *item = tree_->currentItem();
    if (loading_ || !item) return;
    const int index = item->data(0, orderRole).toInt();
    auto row = rows_.at(index).toObject();
    if (row.value(key) == value) return;
    row.insert(key, value);
    rows_.replace(index, row);
    if (key == "asset" || key == "density") {
        const QSignalBlocker block(tree_);
        updateLabel(item);
        if (tree_->header()->sortIndicatorSection() == (key == "asset" ? 0 : 1)) AuthoringTree::applySort(tree_);
        if (key == "asset") updateDetails();
    }
    if (key == "ground") groundRadius_->setEnabled(!value.toString().isEmpty());
    if (changed) changed("objects", rows_);
}

// Each structural change returns to generation order first. Walk the new
// hierarchy once, remapping all parent indices before publishing one undo step.
void RegionObjectEditor::publishTree(bool adding) {
    QJsonArray next;
    for (QTreeWidgetItemIterator it(tree_); *it; ++it) {
        auto *item = *it;
        auto rule = rows_.at(item->data(0, orderRole).toInt()).toObject();
        rule.insert("parent", item->parent() ? item->parent()->data(0, orderRole).toInt() : -1);
        item->setData(0, orderRole, int(next.size()));
        next.append(rule);
    }
    rows_ = next;
    const QSignalBlocker block(enabled_);
    if (adding || rows_.isEmpty()) enabled_->setChecked(adding);
    updateDetails();
    if (changed) changed("object_rules", QJsonObject{{"objects", rows_}, {"objects_enabled", enabled_->isChecked()}});
}

void RegionObjectEditor::addObject(const QString &path, QTreeWidgetItem *parent) {
    if (rows_.size() >= maxRules || !assetRows_.contains(path)) return;
    const QSignalBlocker block(tree_);
    AuthoringTree::clearSort(tree_);
    auto *item = new AuthoringTree::Item(parent ? parent : tree_->invisibleRootItem());
    auto rule = defaults();
    rule.insert("asset", path);
    item->setData(0, orderRole, int(rows_.size()));
    rows_.append(rule);
    updateLabel(item);
    if (parent) parent->setExpanded(true);
    tree_->setCurrentItem(item);
    tree_->scrollToItem(item);
    publishTree(true);
}

void RegionObjectEditor::moveObject(int offset) {
    auto *item = tree_->currentItem();
    if (!item) return;
    const QSignalBlocker block(tree_);
    AuthoringTree::clearSort(tree_);
    auto *parent = item->parent() ? item->parent() : tree_->invisibleRootItem();
    const int index = parent->indexOfChild(item);
    if (index + offset < 0 || index + offset >= parent->childCount()) return;
    const bool expanded = item->isExpanded();
    parent->insertChild(index + offset, parent->takeChild(index));
    item->setExpanded(expanded);
    tree_->setCurrentItem(item);
    publishTree();
}

void RegionObjectEditor::reparent(int parentIndex) {
    auto *item = tree_->currentItem();
    if (!item || loading_ || parent_->findData(parentIndex) < 0) return;
    QTreeWidgetItem *parent = nullptr;
    for (QTreeWidgetItemIterator it(tree_); *it; ++it) {
        if ((*it)->data(0, orderRole).toInt() == parentIndex) parent = *it;
    }
    if (parent == item->parent()) return;
    const QSignalBlocker block(tree_);
    AuthoringTree::clearSort(tree_);
    auto *old = item->parent() ? item->parent() : tree_->invisibleRootItem();
    auto *target = parent ? parent : tree_->invisibleRootItem();
    target->addChild(old->takeChild(old->indexOfChild(item)));
    target->setExpanded(true);
    item->setExpanded(true);
    tree_->setCurrentItem(item);
    tree_->scrollToItem(item);
    publishTree();
}

void RegionObjectEditor::removeObject() {
    auto *item = tree_->currentItem();
    if (!item) return;
    if (item->childCount() && QMessageBox::question(this, tr("Remove Object"),
            tr("Remove “%1” and all its children from the region rules?").arg(item->text(0)),
            QMessageBox::Yes | QMessageBox::No, QMessageBox::No) != QMessageBox::Yes) return;
    const QSignalBlocker block(tree_);
    AuthoringTree::clearSort(tree_);
    auto *parent = item->parent() ? item->parent() : tree_->invisibleRootItem();
    const int index = parent->indexOfChild(item);
    delete parent->takeChild(index);
    tree_->setCurrentItem(parent->childCount() ? parent->child(qMin(index, parent->childCount() - 1)) :
                          parent == tree_->invisibleRootItem() ? nullptr : parent);
    publishTree();
}

void RegionObjectEditor::showMenu(const QPoint &position) {
    auto *item = tree_->itemAt(position);
    if (item) tree_->setCurrentItem(item);
    auto *menu = new QMenu(this);
    menu->setObjectName("regionObjectMenu");
    connect(menu, &QMenu::aboutToHide, menu, &QObject::deleteLater);
    const auto action = [menu](QPushButton *button) {
        auto *command = menu->addAction(button->text(), button, &QPushButton::click);
        command->setEnabled(button->isEnabled());
        command->setToolTip(button->toolTip());
    };
    if (item) {
        action(replace_);
        action(addChild_);
    }
    action(addParent_);
    if (item) {
        menu->addSeparator();
        action(up_);
        action(down_);
        menu->addSeparator();
        action(remove_);
    }
    menu->popup(tree_->viewport()->mapToGlobal(position));
}

void RegionObjectEditor::pickObject(Pick action) {
    if (assets_.isEmpty() || (action != Pick::Root && !tree_->currentItem())) return;
    const QPersistentModelIndex target(tree_->currentIndex());
    auto *menu = new QMenu(this);
    menu->setObjectName("regionObjectPicker");
    connect(menu, &QMenu::aboutToHide, menu, &QObject::deleteLater);
    auto *panel = new QWidget(menu);
    auto *layout = new QVBoxLayout(panel);
    auto *search = new QLineEdit(panel);
    search->setObjectName("regionObjectSearch");
    search->setPlaceholderText(tr("Filter published objects by name or path"));
    search->setClearButtonEnabled(true);
    layout->addWidget(search);
    auto *choices = new QListView(panel);
    choices->setObjectName("regionObjectChoices");
    choices->setAccessibleName(tr("Published objects"));
    choices->setUniformItemSizes(true);
    choices->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    choices->setTextElideMode(Qt::ElideRight);
    layout->addWidget(choices);
    panel->setFixedWidth(qBound(300, width(), 470));
    auto *rows = new PickerRows(choices);
    rows->setFilterCaseSensitivity(Qt::CaseInsensitive);
    rows->setFilterRole(TextureSetListModel::searchRole);
    rows->setSourceModel(new TextureSetListModel(assets_, rows));
    choices->setModel(rows);
    choices->setCurrentIndex(rows->index(0, 0));
    choices->setFixedHeight(qBound(3, rows->rowCount(), 10) * choices->sizeHintForRow(0) + 2 * choices->frameWidth());
    connect(search, &QLineEdit::textChanged, choices, [choices, rows](const QString &text) {
        rows->setFilterFixedString(text);
        choices->setCurrentIndex(rows->index(0, 0));
    });
    for (int step : {-1, 1}) {
        auto *key = new QShortcut(step < 0 ? Qt::Key_Up : Qt::Key_Down, search);
        key->setContext(Qt::WidgetShortcut);
        connect(key, &QShortcut::activated, choices, [choices, rows, step] {
            const auto next = rows->index(choices->currentIndex().row() + step, 0);
            if (next.isValid()) choices->setCurrentIndex(next);
        });
    }
    const auto choose = [this, target, action, menu, id = regionId_](const QModelIndex &choice) {
        if (!choice.isValid() || !menu->isVisible()) return;
        const auto path = choice.data(Qt::UserRole).toString();
        menu->hide();
        if (id != regionId_ || !tree_->isEnabled() || !assetRows_.contains(path)) return;
        if (action == Pick::Root) addObject(path, nullptr);
        else if (target.isValid() && target == tree_->currentIndex()) {
            if (action == Pick::Child) addObject(path, tree_->currentItem());
            else edit("asset", path);
        }
    };
    connect(choices, &QListView::clicked, menu, choose);
    connect(choices, &QListView::activated, menu, choose);
    connect(search, &QLineEdit::returnPressed, menu, [choices, choose] { choose(choices->currentIndex()); });
    auto *container = new QWidgetAction(menu);
    container->setDefaultWidget(panel);
    menu->addAction(container);
    auto *anchor = action == Pick::Replace ? replace_ : action == Pick::Root ? addParent_ : addChild_;
    menu->popup(anchor->mapToGlobal(QPoint(0, anchor->height())));
    search->setFocus(Qt::PopupFocusReason);
}

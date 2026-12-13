#include "RegionObjectEditor.h"

#include "Appearance.h"
#include "AssetReferenceDrop.h"
#include "AuthoringNumberBox.h"
#include "AuthoringSection.h"
#include "AuthoringSlider.h"
#include "AuthoringTree.h"
#include "RegionRuleControls.h"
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
#include <QUuid>

#include <cmath>
#include <limits>
#include <utility>

namespace {
constexpr int maxRules = 32;
constexpr int orderRole = AuthoringTree::orderRole;
constexpr double directionalCoverage = 0.75;
constexpr double directionalVariation = 0.20;

QJsonObject defaults() {
    return {{"asset", ""}, {"parent", -1}, {"surface", ""}, {"ground", ""}, {"ground_radius", 1.0},
            {"ground_radius_variance", 0.0}, {"ground_opacity", 100.0}, {"ground_falloff", 100.0},
            {"ground_edge_noise", 0.0}, {"ground_noise_scale", 1.0}, {"ground_offset_variance", 0.0},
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
        if (!loading_) updatePlacementGuide(rows_.at(selectedRuleIndex()).toObject());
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
                updatePlacementGuide(rows_.at(selectedRuleIndex()).toObject());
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
    auto *previewRule = makeRegionRulePreviewButton(details_, "regionObjectPreviewRule",
            tr("Show the selected object rule on the terrain."));
    assetRow->addWidget(previewRule);
    connect(previewRule, &QToolButton::clicked, this, [this] {
        if (previewRuleRequested) previewRuleRequested(selectedRuleIndex());
    });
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
            const QString &name, const QString &tip, const QString &suffix, double lo, double hi,
            bool directional = false) {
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
        (directional ? directionalNumbers_ : numbers_).append(input);
        AuthoringSliderRange range{lo, hi, 0.1, 84};
        if (key.startsWith("height_")) {
            range = {-500, 3000, 1, 106};
        } else if (key.endsWith("radius") || key == "ground_noise_scale") {
            range.scale = AuthoringSliderRange::Scale::Logarithmic;
            range.step = 0.01;
        }
        auto *slider = authoringSlider(input, details_, range);
        addField(fields, title, slider);
        connect(input, &QDoubleSpinBox::valueChanged, this, [this, key, directional](double value) {
            if (directional) editDirectionalMaterial(key, value / 100.0);
            else edit(key, value);
        });
        return slider;
    };
    number(mainFields_, tr("Density"), "density", "Density",
           tr("Percentage of placement attempts to keep before terrain and spacing checks. Default 30%. Zero places none."), " %", 0, 100);
    number(mainFields_, tr("Radius"), "radius", "Radius",
           tr("Space reserved around each object in metres. This sets the spacing and affects the number of placement attempts. Default 4 m."), " m", 0.1, 128);
    nearParent_ = number(mainFields_, tr("Parent radius"), "parent_radius", "ParentRadius",
           tr("Maximum placement distance from the immediate parent in metres. Larger values increase attempts per accepted parent. Default 6 m."), " m", 0.1, 256);
    placementEstimate_ = new QLabel(details_);
    placementEstimate_->setObjectName("regionObjectPlacementEstimate");
    placementEstimate_->setWordWrap(true);
    placementEstimate_->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
    placementEstimate_->setToolTip(tr("Estimates before terrain and spacing checks. Size changes the reserved space of accepted instances."));
    mainFields_->addRow(placementEstimate_);

    const auto section = [this, body, form](const QString &name, const QString &title, const QString &tip) {
        auto *panel = new QWidget(details_);
        auto *box = new QVBoxLayout(panel);
        box->setContentsMargins(0, 0, 0, 0);
        body->addWidget(authoringSection(panel, "regionObject" + name, title, tip), 0, Qt::AlignLeft);
        body->addWidget(panel);
        return form(box);
    };
    const auto texture = [this](QFormLayout *fields, const QString &title, const QString &key,
            const QString &name, const QString &tip, bool directional = false) {
        auto *combo = compactCombo(details_, "regionObject" + name, tip);
        combo->setEditable(true);
        combo->setInsertPolicy(QComboBox::NoInsert);
        combo->completer()->setCaseSensitivity(Qt::CaseInsensitive);
        combo->completer()->setFilterMode(Qt::MatchContains);
        combo->lineEdit()->setClearButtonEnabled(true);
        combo->lineEdit()->setAcceptDrops(false);
        addField(fields, title, combo);
        connect(combo, &QComboBox::currentIndexChanged, this, [this, key, combo, directional](int index) {
            if (index < 0) return;
            const auto path = combo->itemData(index).toString();
            if (directional) editDirectionalMaterial(key, path);
            else edit(key, path);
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
    number(mainFields_, tr("Min slope"), "slope_min", "SlopeMin", tr("Minimum slope in degrees. Zero includes level ground."), "°", 0, 90);
    number(mainFields_, tr("Max slope"), "slope_max", "SlopeMax", tr("Maximum slope in degrees. Default 90° includes cliffs."), "°", 0, 90);
    limits_ = section("Limits", tr("Height and Clustering"),
            tr("Limit placements by height and control legacy clustering."));
    number(limits_, tr("Min height"), "height_min", "HeightMin",
           tr("Minimum ground elevation in metres. Enter −1000000 to include the lowest terrain."), " m", -1000000, 1000000);
    number(limits_, tr("Max height"), "height_max", "HeightMax",
           tr("Maximum ground elevation in metres. Enter 1000000 to include the highest terrain."), " m", -1000000, 1000000);
    legacyClustering_ = number(limits_, tr("Clustering"), "clustering", "Clustering",
           tr("Group plants into patches with open ground between them. Strong clustering can reduce the total count at high density. Children group near their parent."), " %", 0, 100);
    ruleControls_ = new RegionRuleControls(details_, true);
    body->addWidget(ruleControls_);
    ruleControls_->changed = [this](const QString &field, const QJsonValue &value) {
        if (field == "objects") {
            rows_ = value.toArray();
            const int index = selectedRuleIndex();
            ruleControls_->setRule(rows_.at(index).toObject(), rows_, index, regionId_);
            if (changed) changed("objects", rows_);
        } else {
            edit(field, value);
        }
    };
    ruleControls_->previewOpened = [this](QComboBox *modes, QLabel *status) {
        if (previewOpened) previewOpened(modes, status);
    };
    ruleControls_->previewChanged = [this](const QString &field, const QJsonValue &value, int term) {
        if (conditionPreviewChanged) conditionPreviewChanged(selectedRuleIndex(), field, value, term);
    };
    ruleControls_->saveAllRequested = [this] { if (saveAllRequested) saveAllRequested(); };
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
           tr("Random change to model scale and reserved radius as a percentage of the original. Default ±15%. Zero preserves size."), " %", 0, 90);
    number(variation, tr("Sink"), "sink", "Sink",
           tr("Lower the model into the terrain in metres. Negative values lift it. Zero keeps the original pivot at ground level."), " m", -50, 50);
    number(variation, tr("Sink ±"), "sink_variance", "SinkVariance",
           tr("Random variation above and below Sink in metres. Zero keeps the same offset for every instance."), " m", 0, 50);
    directional_ = section("Directional", tr("Directional Material"),
            tr("Project a permanent coating onto objects placed by this rule."));
    directionalTexture_ = texture(directional_, tr("Texture Set"), "texture_set", "DirectionalTexture",
            tr("Choose or drop a saved Texture Set to generate the coating. None turns the coating off."), true);
    directionalProfile_ = compactCombo(details_, "regionObjectDirectionalProfile",
            tr("Choose how the coating settles on the model. The selected Texture Set supplies its surface maps."));
    directionalProfile_->addItem(tr("Snow"), "snow");
    directionalProfile_->addItem(tr("Ice"), "ice");
    directionalProfile_->addItem(tr("Sand"), "sand");
    directionalProfile_->addItem(tr("Moss"), "moss");
    directionalProfile_->addItem(tr("Ash"), "ash");
    addField(directional_, tr("Profile"), directionalProfile_);
    connect(directionalProfile_, &QComboBox::currentIndexChanged, this, [this](int index) {
        if (index >= 0) editDirectionalMaterial("profile", directionalProfile_->itemData(index).toString());
    });
    number(directional_, tr("Coverage"), "coverage", "DirectionalCoverage",
            tr("Amount of coating applied to outward-facing surfaces in the profile direction. Default 75%."),
            " %", 0, 100, true);
    number(directional_, tr("Variation ±"), "variation", "DirectionalVariation",
            tr("Vary coverage by this many percentage points in either direction. Default ±20 points. The region seed reproduces the variation."),
            " %", 0, 100, true);
    footprint_ = section("Footprint", tr("Ground Texture"),
            tr("Paint a Texture Set beneath generated objects."));
    ground_ = texture(footprint_, tr("Texture Set"), "ground", "Ground",
            tr("Choose or drop a Texture Set to paint around each placed object. None leaves the terrain unchanged."));
    footprintFields_.append(number(footprint_, tr("Paint radius"), "ground_radius", "GroundRadius",
            tr("Distance from the centre to the edge of each patch in metres. Default 1 m."), " m", 0.1, 64));
    footprintFields_.append(number(footprint_, tr("Radius Variation"), "ground_radius_variance", "GroundRadiusVariance",
            tr("Vary the radius per object by up to this percentage in either direction. Default 0% keeps one size."), " %", 0, 100));
    diameter_ = new QLabel(details_);
    diameter_->setObjectName("regionObjectGroundDiameter");
    diameter_->setToolTip(tr("Diameter in metres before Edge Noise and clipping. Patches can overlap and hide individual outlines. "
                             "Reduce Paint radius or increase object spacing to separate them."));
    addField(footprint_, tr("Patch diameter"), diameter_);
    footprintFields_.append(number(footprint_, tr("Opacity"), "ground_opacity", "GroundOpacity",
            tr("Ground Texture coverage at the centre of each patch. Default 100% covers the surface. At 0% only the object remains."), " %", 0, 100));
    footprintFields_.append(number(footprint_, tr("Falloff"), "ground_falloff", "GroundFalloff",
            tr("Percentage of the radius that fades to the edge. Default 100% fades from the centre. Zero gives a hard edge."), " %", 0, 100));
    footprintFields_.append(number(footprint_, tr("Edge Noise"), "ground_edge_noise", "GroundEdgeNoise",
            tr("Break up the outline. Default 0% gives a circle. At 100% the edge can move by half the radius."), " %", 0, 100));
    noiseScale_ = number(footprint_, tr("Noise Scale"), "ground_noise_scale", "GroundNoiseScale",
            tr("Set Edge Noise above 0% to use this control. Size of edge details in metres (0.1–64 m, default 1 m). "
               "Increase it for broader shapes or decrease it for finer details."), " m", 0.1, 64);
    footprintFields_.append(number(footprint_, tr("Offset Variation"), "ground_offset_variance", "GroundOffsetVariance",
            tr("Move each patch by up to this percentage of its radius. Default 0% keeps it centred under the object."), " %", 0, 100));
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
    ruleControls_->setTextureSets(materials);
    if (materials_ == materials) return;
    materials_ = materials;
    materialRows_.clear();
    for (int i = 0; i < materials_.size(); ++i)
        materialRows_.insert(materials_.at(i).toObject().value("path").toString(), i);
    updateMaterials(true);
    updateDetails();
}

void RegionObjectEditor::setConditionCatalog(const QJsonArray &catalog) {
    ruleControls_->setCatalog(catalog);
}

void RegionObjectEditor::setConditionRegions(const QJsonArray &regions) {
    ruleControls_->setRegions(regions);
}

void RegionObjectEditor::setProbeValue(double raw) {
    ruleControls_->setProbeValue(raw);
}

bool RegionObjectEditor::acceptConditionEdit() {
    return ruleControls_->acceptEdit();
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
    directionalTexture_->setModel(new TextureSetListModel(ground, directionalTexture_));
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
        else updatePlacementGuide(rows_.at(selectedRuleIndex()).toObject());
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

int RegionObjectEditor::selectedRuleIndex() const {
    const auto *item = tree_->currentItem();
    return item ? item->data(0, orderRole).toInt() : -1;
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
    if (!item) {
        ruleControls_->setRule({}, rows_, -1, regionId_);
        updatePlacementGuide({});
        if (!tree_->signalsBlocked() && ruleSelected) ruleSelected(-1);
        return;
    }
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
    const auto coating = row.value("directional_material").toObject();
    showTexture(directionalTexture_, coating.value("texture_set").toString());
    updateDirectionalControls(coating);
    updateFootprint(row);
    limits_->setRowVisible(legacyClustering_, row.value("distribution").toObject().value("mode").toString().isEmpty());
    ruleControls_->setRule(row, rows_, index, regionId_);
    updatePlacementGuide(row);
    if (!tree_->signalsBlocked() && ruleSelected) ruleSelected(index);
}

void RegionObjectEditor::updatePlacementGuide(const QJsonObject &row) {
    const int index = selectedRuleIndex();
    const double radius = row.value("radius").toDouble(4.0);
    const double pitch = 2.0 * radius;
    const bool child = row.value("parent").toInt(-1) >= 0;
    const double reach = child ? row.value("parent_radius").toDouble(6.0) : 0.0;
    const double size = row.value("scale_variance").toDouble(15.0) * 0.01;
    const double density = row.value("density").toDouble(30.0) * 0.01;
    bool enabled = enabled_->isChecked() && row.value("enabled").toBool(true);
    for (int from = row.value("parent").toInt(-1), remaining = rows_.size();
            enabled && from >= 0 && from < rows_.size() && remaining-- > 0;) {
        const auto ancestor = rows_.at(from).toObject();
        enabled = ancestor.value("enabled").toBool(true) && ancestor.value("density").toDouble(30.0) > 0.0;
        from = ancestor.value("parent").toInt(-1);
    }
    const auto number = [](double value) { return QString::number(value, 'g', 4); };
    if (child) {
        constexpr double pi = 3.14159265358979323846;
        const auto attempts = enabled && density > 0.0 ? qMax<qint64>(1, qRound64(pi * reach * reach / (pitch * pitch))) : 0;
        placementEstimate_->setText(tr("%L1 attempts per accepted parent · ~%2 after Density")
                                            .arg(attempts).arg(number(attempts * density)));
    } else {
        const double proposals = enabled ? 100.0 * density / (pitch * pitch) : 0.0;
        placementEstimate_->setText(tr("~%1 proposals per 100 m² before filters").arg(number(proposals)));
    }
    if (placementGuideChanged) {
        placementGuideChanged(index, radius, reach, radius * (1.0 - size), radius * (1.0 + size));
    }
}

void RegionObjectEditor::updateFootprint(const QJsonObject &row) {
    const bool active = ground_->currentIndex() > 0;
    const auto enableField = [this](QWidget *field, bool enabled) {
        field->setEnabled(enabled);
        footprint_->labelForField(field)->setEnabled(enabled);
    };
    for (auto *field : std::as_const(footprintFields_)) enableField(field, active);
    enableField(noiseScale_, active && row.value("ground_edge_noise").toDouble() > 0);
    footprint_->setRowVisible(diameter_, active);
    if (active) {
        const double diameter = 2.0 * row.value("ground_radius").toDouble(1.0);
        const double variation = row.value("ground_radius_variance").toDouble() * 0.01;
        const auto metres = [](double value) { return QString::number(value, 'g', 4); };
        diameter_->setText(variation > 0.0 ?
                tr("%1–%2 m").arg(metres(diameter * (1.0 - variation)), metres(diameter * (1.0 + variation))) :
                tr("%1 m").arg(metres(diameter)));
    }
}

void RegionObjectEditor::updateDirectionalControls(const QJsonObject &coating) {
    const QScopedValueRollback guard(loading_, true);
    const bool active = directionalTexture_->currentIndex() > 0;
    for (int i = 1; i < directional_->rowCount(); ++i) {
        directional_->itemAt(i, QFormLayout::LabelRole)->widget()->setEnabled(active);
        directional_->itemAt(i, QFormLayout::FieldRole)->widget()->setEnabled(active);
    }
    directionalProfile_->setCurrentIndex(directionalProfile_->findData(coating.value("profile").toString("snow")));
    for (auto *input : std::as_const(directionalNumbers_)) {
        const auto key = input->property("key").toString();
        const double defaultValue = key == "coverage" ? directionalCoverage : directionalVariation;
        input->setValue(100.0 * coating.value(key).toDouble(defaultValue));
    }
}

void RegionObjectEditor::edit(const QString &key, const QJsonValue &value) {
    auto *item = tree_->currentItem();
    if (loading_ || !item) return;
    const int index = item->data(0, orderRole).toInt();
    auto row = rows_.at(index).toObject();
    if (row.value(key) == value) return;
    if (value.isUndefined()) row.remove(key);
    else row.insert(key, value);
    rows_.replace(index, row);
    if (key == "asset" || key == "density") {
        const QSignalBlocker block(tree_);
        updateLabel(item);
        if (tree_->header()->sortIndicatorSection() == (key == "asset" ? 0 : 1)) AuthoringTree::applySort(tree_);
        if (key == "asset") updateDetails();
    }
    if (key == "ground" || key == "ground_edge_noise" || key == "ground_radius" || key == "ground_radius_variance") {
        updateFootprint(row);
    }
    if (key == "directional_material") updateDirectionalControls(value.toObject());
    if (key == "density" || key == "radius" || key == "parent_radius" || key == "scale_variance") {
        updatePlacementGuide(row);
    }
    if (key == "distribution") {
        limits_->setRowVisible(legacyClustering_, value.toObject().value("mode").toString().isEmpty());
    }
    ruleControls_->setRule(row, rows_, index, regionId_);
    if (changed) changed("objects", rows_);
    if (conditionPreviewChanged && (key.startsWith("slope_") || key.startsWith("height_"))) {
        conditionPreviewChanged(index, {}, {}, key.startsWith("slope_") ? -1 : -3);
    }
}

void RegionObjectEditor::editDirectionalMaterial(const QString &key, const QJsonValue &value) {
    const int index = selectedRuleIndex();
    if (loading_ || index < 0) return;
    if (key == "texture_set" && value.toString().isEmpty()) {
        edit("directional_material", QJsonValue(QJsonValue::Undefined));
        return;
    }
    auto coating = rows_.at(index).toObject().value("directional_material").toObject();
    if (coating.isEmpty()) {
        if (key != "texture_set") return;
        coating = {{"profile", "snow"}, {"coverage", directionalCoverage}, {"variation", directionalVariation}};
    }
    coating.insert(key, value);
    edit("directional_material", coating);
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
    rule.insert("rule_id", QUuid::createUuid().toString(QUuid::WithoutBraces));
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

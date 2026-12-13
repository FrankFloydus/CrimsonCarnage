#include "RegionTextureEditor.h"

#include "AssetReferenceDrop.h"
#include "AuthoringNumberBox.h"
#include "AuthoringSection.h"
#include "AuthoringSlider.h"
#include "AuthoringTree.h"
#include "ImagePreview.h"
#include "MaterialThumbnails.h"
#include "RegionRuleControls.h"
#include "TextureSetListModel.h"

#include <QCheckBox>
#include <QComboBox>
#include <QCompleter>
#include <QFileInfo>
#include <QFormLayout>
#include <QGridLayout>
#include <QGroupBox>
#include <QHBoxLayout>
#include <QHeaderView>
#include <QLabel>
#include <QLineEdit>
#include <QListView>
#include <QMenu>
#include <QMessageBox>
#include <QMouseEvent>
#include <QPainter>
#include <QPersistentModelIndex>
#include <QPushButton>
#include <QScopedValueRollback>
#include <QSet>
#include <QShortcut>
#include <QSignalBlocker>
#include <QSortFilterProxyModel>
#include <QSpinBox>
#include <QStyleOptionViewItem>
#include <QTimer>
#include <QTreeWidget>
#include <QTreeWidgetItemIterator>
#include <QVBoxLayout>
#include <QUuid>
#include <QWidgetAction>

#include <limits>
#include <utility>

namespace {

constexpr int maxRules = 16;
constexpr int indexRole = AuthoringTree::orderRole;
constexpr int assetRole = Qt::UserRole + 1;
constexpr int iconSide = 28;
class PickerRows final : public QSortFilterProxyModel {
public:
    explicit PickerRows(QObject *parent) : QSortFilterProxyModel(parent) {
        setFilterCaseSensitivity(Qt::CaseInsensitive);
        setFilterRole(TextureSetListModel::searchRole);
    }

    QVariant data(const QModelIndex &index, int role) const override {
        return QSortFilterProxyModel::data(index, role == Qt::DisplayRole ? TextureSetListModel::searchRole : role);
    }

protected:
    bool filterAcceptsRow(int row, const QModelIndex &parent) const override {
        return row > 0 && QSortFilterProxyModel::filterAcceptsRow(row, parent);
    }
};

QJsonObject materialMetadata(const QJsonObject &asset) {
    if (asset.contains("albedo") || asset.contains("albedo_color")) {
        return asset;
    }
    return MaterialThumbnails::instance().lookup(asset.value("path").toString());
}

QJsonObject ruleOf(const QTreeWidgetItem *item) {
    return item ? item->data(0, Qt::UserRole).toJsonObject() : QJsonObject{};
}

}

// The catalogue can contain many thousands of materials. Only visible rules
// ask the shared worker for a texture and only explicit clicks open a full image.
class RegionTextureEditor::RuleTree final : public QTreeWidget {
public:
    explicit RuleTree(QWidget *parent) : QTreeWidget(parent) {
        setIconSize(QSize(iconSide, iconSide));
        setMouseTracking(true);
        auto &service = MaterialThumbnails::instance();
        connect(&service, &MaterialThumbnails::ready, this, [this](const QString &path) {
            if (waiting_.isValid() && path == waitingPath_) {
                const auto asset = waiting_.data(assetRole).toJsonObject();
                if (asset.value("path") == path && isVisible()) {
                    openPreview(waiting_);
                }
                waiting_ = QPersistentModelIndex{};
            }
            if (visible_.contains(path)) {
                refresh();
            }
        });
        connect(&service, &MaterialThumbnails::iconReady, this, [this](const QString &path) {
            if (visible_.contains(path)) {
                refresh();
            }
        });
        connect(&service, &MaterialThumbnails::invalidated, this, [this] { refresh(); });
    }

    void setProject(const QString &project) {
        project_ = project;
        refresh();
    }

    void updateIcon(QTreeWidgetItem *item, const QIcon &icon = {}) {
        if (placeholder_.isNull()) {
            QPixmap pixels(iconSize());
            pixels.fill(palette().alternateBase().color());
            QPainter painter(&pixels);
            painter.setPen(palette().mid().color());
            painter.drawRect(pixels.rect().adjusted(0, 0, -1, -1));
            painter.drawLine(6, iconSide / 2, iconSide - 6, iconSide / 2);
            painter.end();
            placeholder_ = QIcon(pixels);
        }
        const auto &next = icon.isNull() ? placeholder_ : icon;
        if (next.cacheKey() != item->icon(0).cacheKey()) {
            item->setIcon(0, next);
        }
    }

    void refresh() {
        if (!queued_ && isVisible()) {
            queued_ = true;
            QTimer::singleShot(0, this, &RuleTree::requestVisible);
        }
    }

protected:
    void changeEvent(QEvent *event) override {
        QTreeWidget::changeEvent(event);
        if (event->type() == QEvent::PaletteChange) {
            placeholder_ = {};
            refresh();
        }
    }

    void paintEvent(QPaintEvent *event) override {
        QTreeWidget::paintEvent(event);
        refresh();
    }

    void hideEvent(QHideEvent *event) override {
        MaterialThumbnails::instance().setVisiblePaths(this, {});
        waiting_ = QPersistentModelIndex{};
        visible_.clear();
        QTreeWidget::hideEvent(event);
    }

    void mouseMoveEvent(QMouseEvent *event) override {
        QTreeWidget::mouseMoveEvent(event);
        if (thumbnailAt(event->pos()).isValid()) {
            viewport()->setCursor(Qt::PointingHandCursor);
        } else {
            viewport()->unsetCursor();
        }
    }

    void mousePressEvent(QMouseEvent *event) override {
        pressed_ = event->button() == Qt::LeftButton ? thumbnailAt(event->pos()) : QModelIndex{};
        QTreeWidget::mousePressEvent(event);
    }

    void mouseDoubleClickEvent(QMouseEvent *event) override {
        if (event->button() == Qt::LeftButton && thumbnailAt(event->pos()).isValid()) {
            event->accept();
            return;
        }
        QTreeWidget::mouseDoubleClickEvent(event);
    }

    void mouseReleaseEvent(QMouseEvent *event) override {
        QTreeWidget::mouseReleaseEvent(event);
        const auto target = std::exchange(pressed_, QPersistentModelIndex{});
        if (event->button() != Qt::LeftButton || !target.isValid() || target != thumbnailAt(event->pos())) {
            return;
        }
        waiting_ = QPersistentModelIndex{};
        openPreview(target);
    }

private:
    QModelIndex thumbnailAt(const QPoint &point) const {
        const auto index = indexAt(point);
        if (index.column() != 0 || index.data(assetRole).toJsonObject().isEmpty()) {
            return {};
        }
        QStyleOptionViewItem option;
        initViewItemOption(&option);
        option.rect = visualRect(index);
        option.features |= QStyleOptionViewItem::HasDecoration;
        option.decorationSize = iconSize();
        const auto rect = style()->subElementRect(QStyle::SE_ItemViewItemDecoration, &option, this);
        return rect.contains(point) ? index : QModelIndex{};
    }

    void requestVisible() {
        queued_ = false;
        if (!isVisible()) {
            return;
        }
        QStringList materials;
        visible_.clear();
        auto &service = MaterialThumbnails::instance();
        for (QTreeWidgetItemIterator it(this); *it; ++it) {
            if (!visualItemRect(*it).intersects(viewport()->rect())) {
                continue;
            }
            const auto asset = (*it)->data(0, assetRole).toJsonObject();
            const auto path = asset.value("path").toString();
            const auto metadata = materialMetadata(asset);
            if (!path.isEmpty() && metadata.isEmpty()) {
                materials.append(path);
                visible_.insert(path);
            }
            visible_.insert(metadata.value("albedo").toString());
            updateIcon(*it, service.icon(metadata));
        }
        service.setVisiblePaths(this, materials);
    }

    void openPreview(const QModelIndex &target) {
        const auto asset = target.data(assetRole).toJsonObject();
        const auto metadata = materialMetadata(asset);
        auto &service = MaterialThumbnails::instance();
        if (metadata.isEmpty() && service.configured()) {
            waiting_ = target;
            waitingPath_ = asset.value("path").toString();
            service.request(waitingPath_);
            return;
        }
        ImagePreview::openWindow(this, tr("%1 - Albedo").arg(target.data().toString()), project_,
                                 metadata.value("albedo").toString(), service.baseColor(metadata.value("albedo_color").toArray()));
    }

    QString project_;
    bool queued_ = false;
    QSet<QString> visible_;
    QIcon placeholder_;
    QString waitingPath_;
    QPersistentModelIndex waiting_;
    QPersistentModelIndex pressed_;
};

RegionTextureEditor::RegionTextureEditor(QWidget *parent) : QWidget(parent) {
    auto *layout = new QVBoxLayout(this);
    layout->setContentsMargins(0, 0, 0, 0);
    enabled_ = new QCheckBox(tr("Enable Landscape Textures"), this);
    enabled_->setObjectName(QStringLiteral("regionTerrainEnabled"));
    enabled_->setToolTip(tr("Apply these rules to the region in the terrain preview and on the generated landscape. Turn off to keep the rules inactive."));
    auto *region = new QHBoxLayout;
    region->setSpacing(8);
    layout->addLayout(region);
    region->addWidget(enabled_);
    region->addSpacing(4);
    seed_ = new QSpinBox(this);
    seed_->setObjectName(QStringLiteral("regionSeed"));
    seed_->setRange(std::numeric_limits<int>::min(), std::numeric_limits<int>::max());
    seed_->setAccessibleName(tr("Seed"));
    seed_->setToolTip(tr("Repeatable pattern for the entire region. Change the integer to move patches. Zero is a fixed seed."));
    auto *seedSlider = authoringSlider(seed_, this, {0, 1000, 1, 84});
    auto *seedLabel = new QLabel(tr("Seed"), this);
    seedLabel->setBuddy(seed_);
    seedLabel->setToolTip(seed_->toolTip());
    region->addWidget(seedLabel);
    region->addWidget(seedSlider, 1);
    seedLabel->setEnabled(false);
    seedSlider->setEnabled(false);
    connect(enabled_, &QCheckBox::toggled, seedLabel, &QWidget::setEnabled);
    connect(enabled_, &QCheckBox::toggled, seedSlider, &QWidget::setEnabled);

    rules_ = new QWidget(this);
    auto *rules = new QVBoxLayout(rules_);
    rules->setContentsMargins(0, 0, 0, 0);
    rules->setSpacing(4);
    layout->addWidget(rules_);
    tree_ = new RuleTree(rules_);
    tree_->setObjectName(QStringLiteral("regionTextures"));
    tree_->setHeaderLabels({tr("Texture Set"), tr("Density")});
    tree_->setIndentation(16);
    tree_->setUniformRowHeights(true);
    tree_->setExpandsOnDoubleClick(false);
    tree_->setContextMenuPolicy(Qt::CustomContextMenu);
    tree_->setAccessibleName(tr("Landscape texture rules"));
    tree_->setMinimumHeight(118);
    tree_->setMaximumHeight(148);
    AuthoringTree::configure(tree_, {242, 95});
    tree_->setToolTip(tr("Click a thumbnail to preview the albedo. Double-click a name to open its Texture Set. Right-click to replace it or edit the tree. Sorting changes only this view. Up to 16 rules per region."));
    rules->addWidget(tree_);
    auto *actions = new QHBoxLayout;
    actions->setSpacing(3);
    const auto button = [this, actions](const QString &label, const QString &name, const QString &tip) {
        auto *control = new QPushButton(label, rules_);
        control->setObjectName(name);
        control->setAutoDefault(false);
        control->setToolTip(tip);
        control->setFixedWidth(control->fontMetrics().horizontalAdvance(label) + 18);
        actions->addWidget(control);
        return control;
    };
    addParent_ = button(tr("Add Parent"), "regionAddParent", tr("Append a base texture rule. The first eligible parent fills gaps when its density is above zero."));
    addChild_ = button(tr("Add Child"), "regionAddChild", tr("Add a texture inside the selected parent. If a child is selected, add another child under the same parent."));
    actions->addStretch(1);
    up_ = button(tr("Up"), "regionTextureUp", tr("Move this rule before the previous sibling. Moving a parent moves all its children."));
    down_ = button(tr("Down"), "regionTextureDown", tr("Move this rule after the next sibling. Later parents take coverage first."));
    remove_ = button(tr("Remove"), "regionTextureRemove", tr("Remove the selected rule. Removing a parent also removes its children."));
    rules->addLayout(actions);
    rules->addSpacing(3);
    details_ = new QGroupBox(tr("Selected Rule"), rules_);
    details_->setObjectName("regionRuleDetails");
    auto *body = new QVBoxLayout(details_);
    body->setContentsMargins(8, 6, 8, 8);
    body->setSpacing(5);
    auto *details = new QFormLayout;
    detailFields_ = details;
    details->setVerticalSpacing(4);
    details->setHorizontalSpacing(8);
    details->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    body->addLayout(details);
    rules->addWidget(details_);

    material_ = new QComboBox(details_);
    material_->setObjectName(QStringLiteral("regionTextureMaterial"));
    material_->setEditable(true);
    material_->setInsertPolicy(QComboBox::NoInsert);
    material_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    material_->setMinimumContentsLength(8);
    material_->completer()->setCaseSensitivity(Qt::CaseInsensitive);
    material_->completer()->setFilterMode(Qt::MatchContains);
    material_->lineEdit()->setClearButtonEnabled(true);
    material_->lineEdit()->setAcceptDrops(false);
    material_->setToolTip(tr("Choose a saved Texture Set or drop one here from the Object Window. Each rule needs a texture."));
    auto *resource = new QHBoxLayout;
    resource->setSpacing(5);
    resource->addWidget(material_, 1);
    open_ = new QPushButton(tr("Open"), details_);
    open_->setObjectName("regionOpenTextureSet");
    open_->setAutoDefault(false);
    open_->setToolTip(tr("Open this shared Texture Set in the material editor."));
    open_->setFixedWidth(open_->fontMetrics().horizontalAdvance(open_->text()) + 20);
    resource->addWidget(open_);
    auto *previewRule = makeRegionRulePreviewButton(details_, "regionTexturePreviewRule",
            tr("Show the selected landscape texture rule on the terrain."));
    resource->addWidget(previewRule);
    connect(previewRule, &QToolButton::clicked, this, [this] {
        if (previewRuleRequested) previewRuleRequested(selectedRuleIndex());
    });
    auto *materialLabel = new QLabel(tr("Texture Set"), details_);
    materialLabel->setToolTip(material_->toolTip());
    materialLabel->setBuddy(material_);
    details->addRow(materialLabel, resource);
    reference_ = new QLineEdit(details_);
    reference_->setObjectName("regionTextureReference");
    reference_->setReadOnly(true);
    reference_->setFrame(false);
    reference_->setAccessibleName(tr("Texture Set path"));
    reference_->setPlaceholderText(tr("Choose a Texture Set or drop one here."));
    reference_->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Fixed);
    reference_->setAcceptDrops(false);
    details->addRow(reference_);
    connect(open_, &QPushButton::clicked, this, &RegionTextureEditor::openRule);
    connect(tree_, &QTreeWidget::itemDoubleClicked, this, [this](QTreeWidgetItem *item, int) {
        tree_->setCurrentItem(item);
        if (open_->isEnabled()) {
            openRule();
        } else {
            showTexturePicker();
        }
    });
    connect(tree_, &QTreeWidget::customContextMenuRequested, this, &RegionTextureEditor::showRuleMenu);
    for (QWidget *target : {static_cast<QWidget *>(material_), static_cast<QWidget *>(reference_)}) {
        AssetReferenceDrop::install(target, [this](const AssetReferenceDrop::Asset &asset) {
            return asset.type == QStringLiteral("Texture Set") && materialRows_.value(asset.path) > 0;
        }, [this](const AssetReferenceDrop::Asset &asset) { material_->setCurrentIndex(materialRows_.value(asset.path)); });
    }
    connect(material_->lineEdit(), &QLineEdit::editingFinished, this, [this] {
        if (material_->currentText() != material_->itemText(material_->currentIndex())) {
            const int index = material_->findText(material_->currentText(), Qt::MatchFixedString);
            if (index >= 0) {
                material_->setCurrentIndex(index);
            }
            material_->setEditText(material_->itemText(material_->currentIndex()));
        }
    });
    connect(material_, &QComboBox::currentIndexChanged, this, [this](int index) {
        if (index >= 0) {
            editRule("material", material_->currentData().toString());
        }
    });
    const auto number = [this](QWidget *parent, const QString &label, const QString &key, const QString &name,
                               const QString &tip, const QString &suffix, double low, double high) {
        auto *field = new AuthoringNumberBox(parent);
        field->setObjectName("regionTexture" + name);
        field->setAccessibleName(label);
        field->setToolTip(tip);
        field->setSuffix(suffix);
        field->setDecimals(2);
        field->setRange(low, high);
        values_.append(field);
        field->setProperty("key", key);
        const auto range = low < 0 ? AuthoringSliderRange{-500, 3000, 1, 90} :
                           key == "height_falloff" ? AuthoringSliderRange{0, 100, 0.1, 74} :
                                                    AuthoringSliderRange{low, high, 0.1, 74};
        auto *slider = authoringSlider(field, parent, range);
        connect(field, &QDoubleSpinBox::valueChanged, this, [this, key](double value) { editRule(key, value); });
        return slider;
    };
    auto *density = number(details_, tr("Density"), "density", "Density",
            tr("Share of eligible ground in percent. Zero skips the rule. The first parent fills eligible gaps. A child replaces only its parent."), " %", 0, 100);
    auto *clustering = number(details_, tr("Clustering"), "clustering", "Clustering",
            tr("Higher percentages group the texture into distinct patches. Zero spreads it evenly."), " %", 0, 100);
    legacyClustering_ = clustering;
    details->addRow(tr("Density"), density);
    details->addRow(tr("Clustering"), clustering);
    details->labelForField(density)->setToolTip(density->toolTip());
    details->labelForField(clustering)->setToolTip(clustering->toolTip());
    auto *edgeSoftness = number(details_, tr("Edge Softness"), "edge_softness", "EdgeSoftness",
            tr("Spatial smoothing radius in metres. Zero keeps the generated edge. Inside falloff limits still apply."),
            " m", 0, 10);
    details->addRow(tr("Edge Softness"), edgeSoftness);
    details->labelForField(edgeSoftness)->setToolTip(edgeSoftness->toolTip());

    limits_ = new QWidget(details_);
    body->addWidget(authoringSection(limits_, "regionTextureLimits", tr("Slope and Height"),
            tr("Set the terrain limits of this rule. Hidden limits still apply."), true), 0, Qt::AlignLeft);
    body->addWidget(limits_);
    auto *ranges = new QGridLayout(limits_);
    ranges->setContentsMargins(0, 0, 0, 0);
    ranges->setHorizontalSpacing(6);
    ranges->setVerticalSpacing(4);
    ranges->setColumnStretch(1, 1);
    ranges->setColumnStretch(2, 1);
    ranges->addWidget(new QLabel(tr("Minimum"), limits_), 0, 1, Qt::AlignHCenter);
    ranges->addWidget(new QLabel(tr("Maximum"), limits_), 0, 2, Qt::AlignHCenter);
    ranges->addWidget(new QLabel(tr("Slope"), limits_), 1, 0);
    ranges->addWidget(number(limits_, tr("Min Slope"), "slope_min", "SlopeMin",
            tr("Shallowest eligible slope in degrees. Zero includes flat terrain."), "°", 0, 90), 1, 1);
    ranges->addWidget(number(limits_, tr("Max Slope"), "slope_max", "SlopeMax",
            tr("Steepest eligible slope in degrees. 90 includes vertical slopes."), "°", 0, 90), 1, 2);
    ranges->addWidget(new QLabel(tr("Height"), limits_), 2, 0);
    ranges->addWidget(number(limits_, tr("Min Height"), "height_min", "HeightMin",
            tr("Lowest eligible elevation in world metres. The initial minimum includes all terrain."), " m", -1000000, 1000000), 2, 1);
    ranges->addWidget(number(limits_, tr("Max Height"), "height_max", "HeightMax",
            tr("Highest eligible elevation in world metres. The initial maximum includes all terrain."), " m", -1000000, 1000000), 2, 2);
    auto *falloffs = new QFormLayout;
    falloffs->setContentsMargins(0, 0, 0, 0);
    falloffs->setSpacing(4);
    const auto falloffField = [&](const QString &label, const QString &name, const QString &key,
                                  const QString &tip, const QString &unit, double maximum) {
        auto *controls = new QWidget(limits_);
        auto *line = new QHBoxLayout(controls);
        line->setContentsMargins(0, 0, 0, 0);
        line->setSpacing(5);
        auto *width = number(controls, label, key, name, tip, unit, 0, maximum);
        auto *mode = makeRegionFalloffMode(controls, tr("%1 Mode").arg(label));
        mode->setObjectName("regionTexture" + name + "Mode");
        const auto modeKey = key + "_mode";
        mode->setProperty("key", modeKey);
        falloffModes_.append(mode);
        line->addWidget(width, 1);
        line->addWidget(mode);
        controls->setFocusProxy(width);
        falloffs->addRow(label, controls);
        falloffs->labelForField(controls)->setToolTip(tip);
        connect(mode, &QComboBox::currentIndexChanged, this, [this, mode, modeKey] {
            editRule(modeKey, mode->currentData().toString());
        });
    };
    falloffField(tr("Slope Falloff"), "SlopeFalloff", "slope_falloff",
            tr("Transition width in degrees. Zero keeps a hard edge. Minimum 0 and maximum 90 stay open."), "°", 90);
    falloffField(tr("Height Falloff"), "HeightFalloff", "height_falloff",
            tr("Transition width in metres. Zero keeps a hard edge. Default elevation limits stay open."), " m", 2000000);
    ranges->addLayout(falloffs, 3, 0, 1, 3);

    ruleControls_ = new RegionRuleControls(details_, false);
    body->addWidget(ruleControls_);
    ruleControls_->changed = [this](const QString &field, const QJsonValue &value) { editRule(field, value); };
    ruleControls_->previewOpened = [this](QComboBox *modes, QLabel *status) {
        if (previewOpened) previewOpened(modes, status);
    };
    ruleControls_->previewChanged = [this](const QString &field, const QJsonValue &value, int term) {
        if (conditionPreviewChanged) conditionPreviewChanged(selectedRuleIndex(), field, value, term);
    };
    ruleControls_->saveAllRequested = [this] { if (saveAllRequested) saveAllRequested(); };

    connect(enabled_, &QCheckBox::toggled, this, [this](bool on) {
        rules_->setEnabled(on);
        if (!populating_ && changed) {
            changed("terrain_enabled", on);
        }
    });
    connect(seed_, &QSpinBox::valueChanged, this, [this](int seed) {
        if (!populating_ && changed) {
            changed("seed", seed);
        }
    });
    connect(tree_, &QTreeWidget::currentItemChanged, this, &RegionTextureEditor::updateControls);
    connect(addParent_, &QPushButton::clicked, this, [this] { addRule(false); });
    connect(addChild_, &QPushButton::clicked, this, [this] { addRule(true); });
    connect(up_, &QPushButton::clicked, this, [this] { moveRule(-1); });
    connect(down_, &QPushButton::clicked, this, [this] { moveRule(1); });
    connect(remove_, &QPushButton::clicked, this, &RegionTextureEditor::removeRule);
    setTextureSets({});
    setRegion({});
}

void RegionTextureEditor::setProjectPath(const QString &project) {
    tree_->setProject(project);
}

void RegionTextureEditor::setTextureSets(const QJsonArray &materials) {
    ruleControls_->setTextureSets(materials);
    tree_->refresh();
    if (material_->count() && materials == materials_) {
        return;
    }
    materials_ = materials;
    const QSignalBlocker block(material_);
    materialRows_.clear();
    materialRows_.reserve(materials.size());
    for (int i = 0; i < materials.size(); ++i) {
        materialRows_.insert(materials.at(i).toObject().value("path").toString(), i + 1);
    }
    material_->setModel(new TextureSetListModel(materials, material_, true));
    if (auto *list = qobject_cast<QListView *>(material_->view())) {
        list->setUniformItemSizes(true);
    }
    const QSignalBlocker treeSignals(tree_);
    for (QTreeWidgetItemIterator it(tree_); *it; ++it) {
        updateLabel(*it, 0);
    }
    AuthoringTree::applySort(tree_);
    updateControls();
}

void RegionTextureEditor::setConditionCatalog(const QJsonArray &catalog) {
    ruleControls_->setCatalog(catalog);
}

void RegionTextureEditor::setConditionRegions(const QJsonArray &regions) {
    ruleControls_->setRegions(regions);
}

void RegionTextureEditor::setProbeValue(double raw) {
    ruleControls_->setProbeValue(raw);
}

bool RegionTextureEditor::acceptConditionEdit() {
    return ruleControls_->acceptEdit();
}

void RegionTextureEditor::setRegion(const QJsonObject &region) {
    const QScopedValueRollback guard(populating_, true);
    const QSignalBlocker block(tree_);
    enabled_->setChecked(region.value("terrain_enabled").toBool());
    rules_->setEnabled(enabled_->isChecked());
    const int seed = region.value("seed").toInt();
    if (seed_->value() != seed) {
        seed_->setValue(seed);
    }
    const auto id = region.value("id").toString();
    const auto rows = region.value("textures").toArray();
    const bool sameRegion = !id.isEmpty() && id == regionId_;
    if (sameRegion && rows == rows_) {
        return;
    }
    // A save can normalize the numbers. Keep the recipe index even when
    // sorting puts the selected rule under a different visual row.
    const auto *selected = tree_->currentItem();
    const int index = sameRegion && selected ? selected->data(0, indexRole).toInt() : 0;
    regionId_ = id;
    rows_ = rows;
    tree_->clear();
    QList<QTreeWidgetItem *> items;
    for (const auto &value : std::as_const(rows_)) {
        const auto row = value.toObject();
        const int parent = row.value("parent").toInt(-1);
        auto *item = new AuthoringTree::Item(items.value(parent, tree_->invisibleRootItem()));
        item->setData(0, Qt::UserRole, row);
        item->setData(0, indexRole, items.size());
        updateLabel(item);
        items.append(item);
    }
    tree_->expandAll();
    AuthoringTree::applySort(tree_);
    tree_->setCurrentItem(items.value(index, items.value(0)));
    updateControls();
}

void RegionTextureEditor::selectRule(int index) {
    for (QTreeWidgetItemIterator it(tree_); *it; ++it) {
        if ((*it)->data(0, indexRole).toInt() == index) {
            tree_->setCurrentItem(*it);
            tree_->scrollToItem(*it);
            return;
        }
    }
}

int RegionTextureEditor::selectedRuleIndex() const {
    const auto *item = tree_->currentItem();
    return item ? item->data(0, indexRole).toInt() : -1;
}

void RegionTextureEditor::updateLabel(QTreeWidgetItem *item, int column) {
    const auto row = ruleOf(item);
    if (column <= 0) {
        const auto path = row.value("material").toString();
        const int index = materialRows_.value(path);
        item->setData(0, assetRole, index > 0 ? materials_.at(index - 1).toObject() : QJsonObject{});
        tree_->updateIcon(item);
        item->setToolTip(0, index > 0 ? path + tr("\nClick the thumbnail to preview. Double-click the name to edit. Right-click for more actions.") :
                                      (path + tr("\nDouble-click to choose a Texture Set.")).trimmed());
        item->setText(0, path.isEmpty() ? tr("Choose a Texture Set…") :
                      index > 0 ? material_->itemText(index) : tr("Missing · %1").arg(QFileInfo(path).completeBaseName()));
        const auto metrics = tree_->fontMetrics();
        item->setSizeHint(0, QSize(metrics.horizontalAdvance(item->text(0)) + iconSide + 10, qMax(iconSide, metrics.height()) + 4));
    }
    if (column < 0 || column == 1) {
        const auto density = row.value("density").toDouble();
        item->setText(1, QString::number(density) + " %");
        item->setData(1, AuthoringTree::numericRole, density);
    }
}

void RegionTextureEditor::updateControls() {
    const QScopedValueRollback guard(populating_, true);
    auto *item = tree_->currentItem();
    auto *group = item && item->parent() ? item->parent() : tree_->invisibleRootItem();
    int index = 0;
    for (int i = 0; item && i < group->childCount(); ++i) {
        if (group->child(i)->data(0, indexRole).toInt() < item->data(0, indexRole).toInt()) {
            ++index;
        }
    }
    const bool canAdd = rows_.size() < maxRules && material_->count() > 1;
    addParent_->setEnabled(canAdd);
    addChild_->setEnabled(item && canAdd);
    remove_->setEnabled(item != nullptr);
    up_->setEnabled(index > 0);
    down_->setEnabled(item && index + 1 < group->childCount());
    details_->setEnabled(item != nullptr);
    details_->setTitle(!item ? tr("Selected Rule") : item->parent() ? tr("Child Rule") : tr("Parent Rule"));
    const auto row = ruleOf(item);
    const auto path = row.value("material").toString();
    material_->setCurrentIndex(materialRows_.value(path));
    material_->setEditText(item && !path.isEmpty() ? item->text(0) : material_->itemText(0));
    updateReference();
    for (auto *number : std::as_const(values_)) {
        number->setValue(row.value(number->property("key").toString()).toDouble());
    }
    for (auto *mode : std::as_const(falloffModes_)) {
        const auto value = row.value(mode->property("key").toString()).toString("centered");
        const int index = mode->findData(value);
        mode->setCurrentIndex(index < 0 ? mode->findData("centered") : index);
    }
    detailFields_->setRowVisible(legacyClustering_, row.value("distribution").toObject().value("mode").toString().isEmpty());
    ruleControls_->setRule(row, rows_, selectedRuleIndex(), regionId_);
    if (!tree_->signalsBlocked() && ruleSelected) ruleSelected(selectedRuleIndex());
}

void RegionTextureEditor::updateReference() {
    const auto path = ruleOf(tree_->currentItem()).value("material").toString();
    reference_->setText(path);
    reference_->setCursorPosition(path.size());
    reference_->setToolTip(path.isEmpty() ? material_->toolTip() : path);
    open_->setEnabled(!path.isEmpty() && material_->currentData().toString() == path);
}

void RegionTextureEditor::openRule() {
    if (open_->isEnabled() && openTextureSet) {
        openTextureSet(reference_->text());
    }
}

void RegionTextureEditor::showRuleMenu(const QPoint &point) {
    auto *item = tree_->itemAt(point);
    if (!item || !tree_->isEnabled()) {
        return;
    }
    tree_->setCurrentItem(item);
    const QPersistentModelIndex target(tree_->currentIndex());
    auto *menu = new QMenu(tree_);
    menu->setObjectName("regionRuleMenu");
    connect(menu, &QMenu::aboutToHide, menu, &QObject::deleteLater);
    const auto action = [this, menu, target](const QString &name, const QString &label, bool enabled, auto trigger) {
        auto *entry = menu->addAction(label);
        entry->setObjectName(name);
        entry->setEnabled(enabled);
        connect(entry, &QAction::triggered, this, [this, target, trigger] {
            if (target.isValid() && target == tree_->currentIndex() && tree_->isEnabled()) {
                trigger();
            }
        });
    };
    action("regionRuleOpen", tr("Open Texture Set"), open_->isEnabled(), [this] { openRule(); });
    action("regionRuleReplace", tr("Replace Texture Set…"), material_->count() > 1, [this] { showTexturePicker(); });
    menu->addSeparator();
    action("regionRuleUp", tr("Move Up"), up_->isEnabled(), [this] { moveRule(-1); });
    action("regionRuleDown", tr("Move Down"), down_->isEnabled(), [this] { moveRule(1); });
    menu->addSeparator();
    action("regionRuleRemove", tr("Remove Rule"), remove_->isEnabled(), [this] { removeRule(); });
    menu->popup(tree_->viewport()->mapToGlobal(point));
}

void RegionTextureEditor::showTexturePicker() {
    if (!tree_->currentItem() || material_->count() < 2) {
        return;
    }
    const QPersistentModelIndex target(tree_->currentIndex());
    auto *menu = new QMenu(this);
    menu->setObjectName("regionTexturePicker");
    connect(menu, &QMenu::aboutToHide, menu, &QObject::deleteLater);
    auto *panel = new QWidget(menu);
    auto *layout = new QVBoxLayout(panel);
    auto *search = new QLineEdit(panel);
    search->setObjectName("regionTextureSearch");
    search->setPlaceholderText(tr("Filter Texture Sets by name or path"));
    search->setClearButtonEnabled(true);
    layout->addWidget(search);
    auto *choices = new QListView(panel);
    choices->setObjectName("regionTextureChoices");
    choices->setAccessibleName(tr("Texture Sets"));
    choices->setUniformItemSizes(true);
    choices->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    choices->setTextElideMode(Qt::ElideRight);
    layout->addWidget(choices);
    panel->setFixedWidth(qBound(300, width(), 470));
    auto *rows = new PickerRows(choices);
    rows->setSourceModel(material_->model());
    choices->setModel(rows);
    choices->setCurrentIndex(rows->index(qMax(0, material_->currentIndex() - 1), 0));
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
            if (next.isValid()) {
                choices->setCurrentIndex(next);
            }
        });
    }
    const auto choose = [this, target, menu](const QModelIndex &choice) {
        if (!choice.isValid() || !menu->isVisible()) {
            return;
        }
        const int index = materialRows_.value(choice.data(Qt::UserRole).toString());
        menu->hide();
        if (index > 0 && target.isValid() && target == tree_->currentIndex() && tree_->isEnabled()) {
            material_->setCurrentIndex(index);
        }
    };
    connect(choices, &QListView::clicked, menu, choose);
    connect(choices, &QListView::activated, menu, choose);
    connect(search, &QLineEdit::returnPressed, menu, [choices, choose] { choose(choices->currentIndex()); });
    auto *container = new QWidgetAction(menu);
    container->setDefaultWidget(panel);
    menu->addAction(container);
    menu->popup(material_->mapToGlobal(QPoint(0, material_->height())));
    search->setFocus(Qt::PopupFocusReason);
}

void RegionTextureEditor::addRule(bool child) {
    AuthoringTree::clearSort(tree_);
    auto *parent = tree_->invisibleRootItem();
    if (child) {
        auto *current = tree_->currentItem();
        parent = current->parent() ? current->parent() : current;
    }
    auto *item = new AuthoringTree::Item(parent);
    item->setData(0, Qt::UserRole, QJsonObject{
        {"material", QString{}}, {"density", child ? 25 : 100}, {"clustering", 0},
        {"rule_id", QUuid::createUuid().toString(QUuid::WithoutBraces)},
        {"slope_min", 0}, {"slope_max", 90}, {"height_min", -1000000}, {"height_max", 1000000},
        {"slope_falloff", 0}, {"height_falloff", 0}
    });
    updateLabel(item);
    if (child) {
        parent->setExpanded(true);
    }
    tree_->setCurrentItem(item);
    publishRules();
    updateControls();
    material_->setFocus(Qt::OtherFocusReason);
    material_->lineEdit()->selectAll();
}

void RegionTextureEditor::removeRule() {
    auto *item = tree_->currentItem();
    if (!item) {
        return;
    }
    if (item->childCount() && QMessageBox::question(this, tr("Remove Texture Rules"),
            tr("Remove this parent and its %1 child rule(s)?").arg(item->childCount()),
            QMessageBox::Yes | QMessageBox::Cancel, QMessageBox::Cancel) != QMessageBox::Yes) {
        return;
    }
    AuthoringTree::clearSort(tree_);
    delete item;
    publishRules();
    updateControls();
}

void RegionTextureEditor::moveRule(int offset) {
    AuthoringTree::clearSort(tree_);
    auto *item = tree_->currentItem();
    auto *parent = item->parent() ? item->parent() : tree_->invisibleRootItem();
    const int index = parent->indexOfChild(item);
    const bool expanded = item->isExpanded();
    {
        const QSignalBlocker block(tree_);
        parent->insertChild(index + offset, parent->takeChild(index));
        item->setExpanded(expanded);
        tree_->setCurrentItem(item);
    }
    publishRules();
    updateControls();
}

void RegionTextureEditor::editRule(const QString &key, const QJsonValue &value) {
    auto *item = tree_->currentItem();
    if (!item || populating_) {
        return;
    }
    auto row = ruleOf(item);
    if (row.value(key) != value) {
        row.insert(key, value);
        item->setData(0, Qt::UserRole, row);
        // Editing in a sorted view changes the original rule without changing its position in the recipe.
        rows_.replace(item->data(0, indexRole).toInt(), row);
        if (key == "material" || key == "density") {
            const int column = key == "material" ? 0 : 1;
            updateLabel(item, column);
            if (column == 0) {
                updateReference();
            }
            if (tree_->header()->sortIndicatorSection() == column) {
                AuthoringTree::applySort(tree_);
            }
        }
        if (key == "distribution") {
            detailFields_->setRowVisible(legacyClustering_, value.toObject().value("mode").toString().isEmpty());
        }
        const int index = selectedRuleIndex();
        ruleControls_->setRule(row, rows_, index, regionId_);
        if (changed) {
            changed("textures", rows_);
        }
        if (conditionPreviewChanged && (key.startsWith("slope_") || key.startsWith("height_"))) {
            conditionPreviewChanged(index, {}, {}, key.startsWith("slope_") ? -1 : -3);
        }
    }
}

void RegionTextureEditor::publishRules() {
    // Recompute absolute parent indices after a move or deletion. Collapsed children still participate.
    QJsonArray rows;
    for (QTreeWidgetItemIterator it(tree_); *it; ++it) {
        auto *item = *it;
        auto row = ruleOf(item);
        item->setData(0, indexRole, rows.size());
        row.insert("parent", item->parent() ? item->parent()->data(0, indexRole).toInt() : -1);
        item->setData(0, Qt::UserRole, row);
        rows.append(row);
    }
    rows_ = rows;
    if (changed) {
        changed("textures", rows_);
    }
}

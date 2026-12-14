#include "MaterialEditorDialog.h"
#include "GeneratorDialog.h"
#include "Appearance.h"
#include "MaterialStackPane.h"
#include <QStackedWidget>
#include <QTabBar>
#include <QMessageBox>

#include "AssetReferenceDrop.h"
#include "AxisLink.h"
#include "AuthoringNumberBox.h"
#include "AuthoringSlider.h"
#include <QGridLayout>
#include "AuthoringSection.h"
#include "ImagePreview.h"
#include "MaterialPreviewPane.h"
#include "ProjectImageReader.h"

#include <QButtonGroup>
#include <QCheckBox>
#include <QCloseEvent>
#include <QColorDialog>
#include <QComboBox>
#include <QDialogButtonBox>
#include <QDir>
#include <QFileInfo>
#include <QFileDialog>
#include <QFormLayout>
#include <QFutureWatcher>
#include <QHeaderView>
#include <QHBoxLayout>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QPromise>
#include <QPushButton>
#include <QRunnable>
#include <QRegularExpression>
#include <QScrollArea>
#include <QSet>
#include <QSignalBlocker>
#include <QSlider>
#include <QSplitter>
#include <QTabWidget>
#include <QThreadPool>
#include <QToolButton>
#include <QTreeWidget>
#include <QVBoxLayout>

#include <algorithm>
#include <array>
#include <cmath>
#include <memory>
#include <utility>

namespace {

constexpr int OWNER_PATH_ROLE = Qt::UserRole;
constexpr int OWNER_MODEL_ROLE = Qt::UserRole + 1;
constexpr int TERRAIN_OWNER_ROLE = Qt::UserRole + 2;

struct DecodedMap {
    QImage thumbnail;
    QImage source;
};

QThreadPool &textureThumbPool() {
    static const auto pool = [] {
        auto threads = std::make_unique<QThreadPool>();
        threads->setMaxThreadCount(2);
        return threads;
    }();
    return *pool;
}

QString materialSlug(const QString &name) {
    static const QRegularExpression invalid(QStringLiteral("[^a-z0-9]+"));
    static const QRegularExpression trim(QStringLiteral("^_+|_+$"));
    QString result = name.trimmed().toLower();
    result.replace(invalid, QStringLiteral("_"));
    return result.remove(trim);
}

bool isProjectResource(const QString &path) {
    if (!path.startsWith(QStringLiteral("res://"))) {
        return false;
    }
    const QString relative = path.sliced(6);
    return !relative.isEmpty() && !relative.contains(u'\\') && relative != QStringLiteral("..") &&
            !relative.startsWith(QStringLiteral("../")) && QDir::cleanPath(relative) == relative;
}

double component(const QJsonValue &value, int axis, double fallback) {
    const QJsonArray array = value.toArray();
    return axis < array.size() ? array.at(axis).toDouble(fallback) : fallback;
}

QColor displayColor(const QJsonValue &value) {
    return QColor::fromRgbF(std::clamp(component(value, 0, 1.0), 0.0, 1.0), std::clamp(component(value, 1, 1.0), 0.0, 1.0),
            std::clamp(component(value, 2, 1.0), 0.0, 1.0), std::clamp(component(value, 3, 1.0), 0.0, 1.0));
}

void showColor(QPushButton &button, const QColor &color) {
    QPixmap swatch(48, 16);
    swatch.fill(color);
    button.setIcon(QIcon(swatch));
    button.setIconSize(swatch.size());
    button.setText(color.name(QColor::HexRgb).toUpper());
}

int decimalsFor(double step) {
    for (int decimals = 0; decimals < 6; ++decimals) {
        const double scaled = step * std::pow(10.0, decimals);
        if (std::abs(scaled - std::round(scaled)) < 0.000001 && scaled > 0.0) {
            return decimals;
        }
    }
    return 6;
}

AuthoringNumberBox *numberBox(QWidget *parent, double minimum, double maximum, double step, double value,
        const QString &tooltip) {
    auto *box = new AuthoringNumberBox(parent);
    box->setDecimals(std::max(2, decimalsFor(step)));
    box->setRange(minimum, maximum);
    box->setSingleStep(step);
    box->setValue(value);
    box->setKeyboardTracking(false);
    box->setToolTip(tooltip);
    box->setMinimumWidth(75);
    return box;
}

}

MaterialEditorDialog::MaterialEditorDialog(const WorkspacePaths &paths, QStringList textures, const QString &materialPath,
        const QString &albedoPath, QWidget *parent) :
        QDialog(parent), paths_(paths), textures_(std::move(textures)), path_(materialPath) {
    setObjectName(QStringLiteral("materialEditorDialog"));
    setWindowTitle(path_.isEmpty() ? tr("New Material") : tr("Edit Material"));
    setWindowFlag(Qt::WindowMinMaxButtonsHint);
    setMinimumSize(740, 455);
    resize(1000, 620);

    auto *outer = new QVBoxLayout(this);
    basePage_ = new QWidget(this);
    outer->addWidget(basePage_);
    auto *layout = new QVBoxLayout(basePage_);
    layout->setContentsMargins(0, 0, 0, 0);
    auto *identity = baseIdentity_ = new QFormLayout;
    baseSurface_ = new QComboBox(basePage_);
    baseSurface_->setObjectName("materialBaseSurface");
    baseSurface_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    baseSurface_->setToolTip(tr("Choose the shared material to edit. This does not change layer targets."));
    identity->addRow(tr("&Surface"), baseSurface_);
    identity->setRowVisible(baseSurface_, false);
    connect(baseSurface_, &QComboBox::currentIndexChanged, this, [this] {
        switchBaseSurface(baseSurface_->currentData().toString());
    });
    name_ = new QLineEdit(this);
    name_->setObjectName(QStringLiteral("materialName"));
    name_->setEnabled(false);
    name_->setToolTip(tr("Display name in the Object Window and Godot Inspector."));
    identity->addRow(tr("&Name"), name_);
    fileName_ = new QLineEdit(this);
    fileName_->setObjectName(QStringLiteral("materialFileName"));
    fileName_->setEnabled(false);
    fileName_->setToolTip(tr("Base name for a new material saved in the project materials folder. Existing material paths stay fixed."));
    fileName_->setReadOnly(!path_.isEmpty());
    identity->addRow(tr("&File name"), fileName_);
    type_ = new QComboBox(this);
    type_->setObjectName(QStringLiteral("materialType"));
    type_->setEnabled(false);
    type_->setToolTip(tr("Choose a material type to show the parameters used by its renderer."));
    identity->addRow(tr("Material &type"), type_);
    shaderRow_ = new QWidget(this);
    auto *shaderLayout = new QHBoxLayout(shaderRow_);
    shaderLayout->setContentsMargins(0, 0, 0, 0);
    shaderPath_ = new QLabel(shaderRow_);
    shaderPath_->setTextFormat(Qt::PlainText);
    shaderPath_->setWordWrap(true);
    chooseShader_ = new QPushButton(tr("Choose Shader"), shaderRow_);
    chooseShader_->setToolTip(tr("Select a spatial shader saved within the project."));
    shaderLayout->addWidget(shaderPath_, 1);
    shaderLayout->addWidget(chooseShader_);
    identity->addRow(shaderRow_);
    shaderRow_->hide();
    weatherSupport_ = new QLabel(this);
    weatherSupport_->setWordWrap(true);
    identity->addRow(weatherSupport_);
    weatherSupport_->hide();
    connect(type_, &QComboBox::currentTextChanged, this, [this](const QString &type) {
        if (type != currentType_) {
            selectSurface(type, {});
        }
    });
    connect(chooseShader_, &QPushButton::clicked, this, &MaterialEditorDialog::browseShader);
    identity->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    terrainLabel_ = new QLabel(this);
    terrainLabel_->setObjectName(QStringLiteral("terrainMaterialContext"));
    terrainLabel_->setTextFormat(Qt::PlainText);
    terrainLabel_->setToolTip(tr("The draft affects every visible cell using this target. Save updates the shared material in every level. Close discards unsaved changes."));
    terrainLabel_->hide();
    layout->addWidget(terrainLabel_);
    terrainDelay_.setSingleShot(true);
    terrainDelay_.setInterval(130);
    connect(&terrainDelay_, &QTimer::timeout, this, [this] { previewTerrain(false); });

    auto *splitter = new QSplitter(this);
    splitter->setChildrenCollapsible(false);
    properties_ = new QStackedWidget(splitter);
    auto *scroll = new QScrollArea(properties_);
    scroll->setObjectName(QStringLiteral("materialProperties"));
    scroll->setMinimumWidth(310);
    scroll->setWidgetResizable(true);
    scroll->setFrameShape(QFrame::NoFrame);
    auto *properties = new QWidget(scroll);
    auto *propertyLayout = new QVBoxLayout(properties);
    propertyLayout->setContentsMargins(0, 0, 5, 0);
    propertyLayout->addLayout(identity);
    auto *maps = new QWidget(properties);
    propertyLayout->addWidget(authoringSection(maps, QStringLiteral("materialMapsSection"), tr("Texture Maps"),
            tr("Show or hide texture slots. Select a thumbnail to inspect its image."), true), 0, Qt::AlignLeft);
    mapsLayout_ = new QVBoxLayout(maps);
    mapsLayout_->setContentsMargins(8, 0, 0, 0);
    mapsLayout_->setSpacing(4);
    propertyLayout->addWidget(maps);
    mapSelection_ = new QButtonGroup(this);

    auto *parameters = new QWidget(properties);
    surfaceSection_ = authoringSection(parameters, QStringLiteral("materialSurfaceSection"), tr("Surface Properties"),
            tr("Show or hide the surface settings available for this material."), true);
    propertyLayout->addWidget(surfaceSection_, 0, Qt::AlignLeft);
    surfaceSection_->hide();
    fieldsLayout_ = new QFormLayout(parameters);
    fieldsLayout_->setContentsMargins(8, 0, 0, 0);
    fieldsLayout_->setRowWrapPolicy(QFormLayout::WrapLongRows);
    fieldsLayout_->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    propertyLayout->addWidget(parameters);
    parameters->hide();
    propertyLayout->addStretch();
    scroll->setWidget(properties);
    properties_->addWidget(scroll);
    generatorControls_ = new QScrollArea(properties_);
    generatorControls_->setWidgetResizable(true);
    generatorControls_->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    generatorControls_->setFrameShape(QFrame::NoFrame);
    properties_->addWidget(generatorControls_);
    splitter->addWidget(properties_);

    previews_ = new QTabWidget(splitter);
    previews_->setObjectName(QStringLiteral("materialPreviews"));
    auto *depositRow = new QHBoxLayout;
    previewDeposit_ = new QComboBox(this);
    previewDeposit_->addItems({tr("Preview Weather"), tr("Snow"), tr("Dust"), tr("No Deposit")});
    previewDeposit_->setToolTip(tr("Override accumulation in the material preview without changing saved weather settings."));
    previewAmount_ = new QSlider(Qt::Horizontal, this);
    previewAmount_->setRange(0, 100);
    previewAmount_->setValue(50);
    previewAmount_->setToolTip(tr("Amount of the selected deposit to show in the 3D preview."));
    previewAmount_->setEnabled(false);
    depositRow->addWidget(previewDeposit_);
    depositRow->addWidget(previewAmount_, 1);
    connect(previewDeposit_, &QComboBox::currentIndexChanged, this, [this](int index) {
        previewAmount_->setEnabled(index == 1 || index == 2);
        previews_->setCurrentWidget(studio_);
        updateMaterialPreview();
    });
    connect(previewAmount_, &QSlider::valueChanged, this, &MaterialEditorDialog::updateMaterialPreview);
    layout->addLayout(depositRow);
    texturePage_ = new QWidget(previews_);
    auto *textureLayout = new QVBoxLayout(texturePage_);
    textureName_ = new QLabel(tr("Select a texture slot."), texturePage_);
    textureName_->setTextFormat(Qt::PlainText);
    textureName_->setWordWrap(true);
    textureLayout->addWidget(textureName_);
    texturePreview_ = new ImagePreview(texturePage_, ImagePreview::Mode::MaterialMap);
    texturePreview_->setObjectName(QStringLiteral("selectedTexturePreview"));
    textureLayout->addWidget(texturePreview_, 1);
    previews_->addTab(texturePage_, tr("Texture"));
    connect(previews_, &QTabWidget::currentChanged, this, [this] { updateTexturePreview(); });
    studio_ = new QSplitter(Qt::Vertical, previews_);
    materialPreview_ = new MaterialPreviewPane(paths_, studio_);
    generated_ = new ImagePreview(studio_, ImagePreview::Mode::MaterialMap);
    generated_->setObjectName("generatedMapPreview");
    studio_->addWidget(materialPreview_);
    studio_->addWidget(generated_);
    generated_->hide();
    studio_->setChildrenCollapsible(false);
    previews_->addTab(studio_, tr("3D Preview"));
    connect(materialPreview_, &MaterialPreviewPane::thumbnailsReady, this, &MaterialEditorDialog::applyNativeThumbnails);

    auto *usagePage = new QWidget(previews_);
    usagePage->setObjectName(QStringLiteral("materialUsedBy"));
    auto *usage = new QVBoxLayout(usagePage);
    auto *usageHeader = new QHBoxLayout;
    usageStatus_ = new QLabel(path_.isEmpty() ? tr("Save this material to see its references.") :
                                              tr("Reading saved references…"), usagePage);
    usageStatus_->setObjectName(QStringLiteral("materialUsedByStatus"));
    usageStatus_->setTextFormat(Qt::PlainText);
    usageStatus_->setWordWrap(true);
    usageHeader->addWidget(usageStatus_, 1);
    refreshUsage_ = new QPushButton(tr("Refresh"), usagePage);
    refreshUsage_->setObjectName(QStringLiteral("materialRefreshUsage"));
    refreshUsage_->setAutoDefault(false);
    refreshUsage_->setEnabled(false);
    refreshUsage_->setToolTip(tr("Check the saved project files for current references to this material."));
    usageHeader->addWidget(refreshUsage_);
    usage->addLayout(usageHeader);
    usageTable_ = new QTreeWidget(usagePage);
    usageTable_->setObjectName(QStringLiteral("materialUsedByOwners"));
    usageTable_->setHeaderLabels({tr("Owner"), tr("Reference")});
    usageTable_->setAlternatingRowColors(true);
    usageTable_->setSelectionMode(QAbstractItemView::SingleSelection);
    usageTable_->setUniformRowHeights(true);
    usageTable_->setHorizontalScrollMode(QAbstractItemView::ScrollPerPixel);
    usageTable_->header()->setStretchLastSection(false);
    usageTable_->header()->setSectionResizeMode(QHeaderView::Interactive);
    usageTable_->header()->setSectionsClickable(true);
    usageTable_->setColumnWidth(0, 190);
    usageTable_->setColumnWidth(1, 295);
    usageTable_->sortByColumn(0, Qt::AscendingOrder);
    usageTable_->setSortingEnabled(true);
    usage->addWidget(usageTable_, 1);
    auto *usageFooter = new QHBoxLayout;
    usagePath_ = new QLineEdit(usagePage);
    usagePath_->setReadOnly(true);
    usagePath_->setPlaceholderText(tr("Selected owner path"));
    usagePath_->setToolTip(tr("Copy the full project path of the selected reference."));
    usageFooter->addWidget(usagePath_, 1);
    previewOwner_ = new QPushButton(tr("Preview Model"), usagePage);
    previewOwner_->setObjectName(QStringLiteral("materialPreviewUsedModel"));
    previewOwner_->setAutoDefault(false);
    previewOwner_->setEnabled(false);
    previewOwner_->setToolTip(tr("Show the selected published model with the current material draft."));
    usageFooter->addWidget(previewOwner_);
    usage->addLayout(usageFooter);
    connect(refreshUsage_, &QPushButton::clicked, this, &MaterialEditorDialog::refreshOwners);
    connect(previewOwner_, &QPushButton::clicked, this, &MaterialEditorDialog::previewSelectedOwner);
    connect(usageTable_, &QTreeWidget::itemActivated, this, &MaterialEditorDialog::previewSelectedOwner);
    connect(usageTable_, &QTreeWidget::currentItemChanged, this, [this](QTreeWidgetItem *item) {
        usagePath_->setText(item ? item->data(0, OWNER_PATH_ROLE).toString() : QString{});
        const bool terrain = item && item->data(0, TERRAIN_OWNER_ROLE).isValid();
        previewOwner_->setText(terrain ? tr("Open Cell") : tr("Preview Model"));
        previewOwner_->setToolTip(terrain ? tr("Open the selected terrain cell and preview this material on its target when editable.") :
                                           tr("Show the selected published model with the current material draft."));
        previewOwner_->setEnabled(terrain || (item && item->data(0, OWNER_MODEL_ROLE).toBool()));
    });
    previews_->addTab(usagePage, tr("Used By"));
    splitter->addWidget(previews_);
    splitter->setStretchFactor(0, 0);
    splitter->setStretchFactor(1, 1);
    splitter->setSizes({405, 575});
    layout->addWidget(splitter, 1);
    status_ = new QLabel(tr("Reading material…"), this);
    status_->setObjectName(QStringLiteral("materialSaveStatus"));
    status_->setTextFormat(Qt::PlainText);
    status_->setWordWrap(true);
    footer_ = new QWidget(basePage_);
    auto *footer = new QHBoxLayout(footer_);
    footer->setContentsMargins(0, 0, 0, 0);
    footer->addWidget(status_, 1);

    auto *buttons = new QDialogButtonBox(QDialogButtonBox::Save | QDialogButtonBox::Close, this);
    save_ = buttons->button(QDialogButtonBox::Save);
    close_ = buttons->button(QDialogButtonBox::Close);
    save_->setObjectName(QStringLiteral("materialSave"));
    save_->setToolTip(tr("Update the shared material in every level and model using it. Keep this editor open."));
    close_->setToolTip(tr("Close the editor and discard unsaved changes, including terrain previews."));
    save_->setEnabled(false);
    footer->addWidget(buttons);
    layout->addWidget(footer_);
    connect(buttons, &QDialogButtonBox::accepted, this, &MaterialEditorDialog::saveWorkspace);
    connect(buttons, &QDialogButtonBox::rejected, this, &MaterialEditorDialog::reject);
    connect(name_, &QLineEdit::textChanged, this, [this](const QString &name) {
        if (!fileName_->isReadOnly() && !fileName_->isModified()) {
            fileName_->setText(materialSlug(name));
        }
    });
    readingBase_ = true;
    QTimer::singleShot(0, this, [this, albedoPath] {
        if (procedural_ && path_.isEmpty()) { readingBase_ = false; return; }
        QJsonObject request{{QStringLiteral("action"), QStringLiteral("material_read")}, {QStringLiteral("path"), path_}};
        if (!albedoPath.isEmpty()) {
            request.insert(QStringLiteral("albedo"), albedoPath);
        }
        bridge_.submit(paths_, request, [this](const QJsonObject &response) {
            showRecord(response);
            if (procedural_ && materialPages_->currentWidget() == basePage_) {
                switchBaseSurface(procedural_->focusedMaterialSurface());
            }
        });
    });
}

void MaterialEditorDialog::showRecord(const QJsonObject &response) {
    readingBase_ = false;
    baseSurface_->setEnabled(true);
    if (!response.value(QStringLiteral("ok")).toBool()) {
        status_->setText(response.value(QStringLiteral("error")).toString(tr("Godot could not read this material.")));
        return;
    }
    surfaceDrafts_.clear();
    path_ = response.value(QStringLiteral("path")).toString(path_);
    revision_ = response.value(QStringLiteral("revision")).toString();
    const QJsonObject data = response.value(QStringLiteral("data")).toObject();
    maps_ = savedMaps_ = data.value("map_settings").toObject();
    uvRotation_ = data.value("uv_rotation").toDouble();
    triplanar_ = data.value("uv_triplanar").toBool() && uvRotation_ == 0;
    const auto offset = data.value("uv_offset");
    uvOffset_ = {component(offset, 0, 0), component(offset, triplanar_ ? 2 : 1, 0)};
    const QString name = data.value(QStringLiteral("name")).toString();
    name_->setEnabled(true);
    fileName_->setEnabled(true);
    name_->setText(name);
    fileName_->setReadOnly(!path_.isEmpty());
    if (!path_.isEmpty()) {
        fileName_->setText(QFileInfo(path_).completeBaseName());
        if (!procedural_) setWindowTitle(tr("Edit Material — %1").arg(name));
    }
    {
        const QSignalBlocker blocker(type_);
        type_->clear();
        for (const auto &kind : data.value(QStringLiteral("material_types")).toArray()) {
            type_->addItem(kind.toString());
        }
    }
    originalName_ = name_->text().trimmed();
    originalFileName_ = fileName_->text().trimmed();
    originalType_ = data.value(QStringLiteral("material_type")).toString();
    originalShader_ = data.value(QStringLiteral("shader")).toString();
    showSurface(data);
    refreshOwners();
    name_->setFocus();
}

void MaterialEditorDialog::showSurface(const QJsonObject &data, const QJsonObject &edits) {
    materialReady_ = false;
    currentType_ = data.value(QStringLiteral("material_type")).toString();
    currentShader_ = data.value(QStringLiteral("shader")).toString();
    {
        const QSignalBlocker blocker(type_);
        type_->setCurrentText(currentType_);
    }
    type_->setEnabled(true);
    shaderPath_->setText(currentShader_.isEmpty() ? tr("Embedded shader") : currentShader_);
    chooseShader_->setVisible(currentType_ == QStringLiteral("Custom Shader") || currentType_ == QStringLiteral("Custom Surface"));
    chooseShader_->setEnabled(true);
    shaderRow_->setVisible(data.value(QStringLiteral("type")).toString() == QStringLiteral("ShaderMaterial"));
    const bool allowsWeather = data.value(QStringLiteral("weather_supported")).toBool();
    weatherSupport_->setText(allowsWeather ? tr("This shader supports weather deposits.") :
            tr("This shader does not support weather deposits."));
    weatherSupport_->setVisible(!shaderRow_->isHidden());
    fields_.clear();
    mapViews_.clear();
    selectedMap_.clear();
    displayedMap_.clear();
    while (auto *item = mapsLayout_->takeAt(0)) {
        delete item->widget();
        delete item;
    }
    while (fieldsLayout_->rowCount() > 0) {
        fieldsLayout_->removeRow(0);
    }
    fieldsLayout_->parentWidget()->hide();
    surfaceSection_->hide();
    QString lastGroup;
    bool selectedAssignedTexture = false;
    for (const QJsonValue &value : data.value(QStringLiteral("fields")).toArray()) {
        QJsonObject definition = value.toObject();
        const QString key = definition.value(QStringLiteral("key")).toString();
        const auto initial = definition.value(QStringLiteral("value"));
        if (edits.contains(key) && edits.value(key).type() == initial.type()) {
            definition.insert(QStringLiteral("value"), edits.value(key));
        }
        Field field{key, initial, {}};
        if (auto *widget = createField(definition, field); widget && !field.key.isEmpty()) {
            widget->setObjectName(field.key);
            if (field.texture) {
                mapsLayout_->addWidget(widget);
                const bool assigned = field.initial.isNull() || !field.initial.toString().isEmpty();
                if (selectedMap_.isEmpty() || (assigned && !selectedAssignedTexture)) {
                    selectedMap_ = field.key;
                    selectedAssignedTexture = assigned;
                    mapViews_[field.key].button->setChecked(true);
                }
            } else {
                const QString group = definition.value(QStringLiteral("group")).toString();
                if (group != lastGroup) {
                    if (!group.isEmpty()) {
                        auto *heading = new QLabel(group, this);
                        auto font = heading->font();
                        font.setBold(true);
                        heading->setFont(font);
                        fieldsLayout_->addRow(heading);
                    }
                    lastGroup = group;
                }
                const QString label = definition.value(QStringLiteral("label")).toString(field.key);
                auto *caption = new QLabel(label, this);
                caption->setBuddy(widget);
                caption->setToolTip(widget->toolTip());
                fieldsLayout_->addRow(caption, widget);
                surfaceSection_->show();
                fieldsLayout_->parentWidget()->setVisible(surfaceSection_->isChecked());
            }
            fields_.append(std::move(field));
        }
    }
    if (mapViews_.isEmpty()) {
        mapsLayout_->addWidget(new QLabel(tr("This material exposes no editable texture maps."), this));
    }
    materialReady_ = true;
    updateMapLabels();
    if (!previewModel_.isEmpty() || !shaderRow_->isHidden() || selectedMap_.isEmpty() || currentType_ != originalType_) {
        previews_->setCurrentWidget(studio_);
    } else {
        showTexturePreview();
    }
    updateMaterialPreview();
    status_->setText(fields_.isEmpty() ? tr("This material has no map or surface properties exposed in the Creation Kit.") :
                                        tr("Use project textures for the maps you want to assign."));
    save_->setEnabled(true);
}

void MaterialEditorDialog::setupStackEditor() {
    auto *stack = procedural_->materialStack();
    auto *split = new QSplitter(Qt::Horizontal, this);
    split->setChildrenCollapsible(false);
    static_cast<QVBoxLayout *>(layout())->addWidget(split, 1);
    layout()->addWidget(footer_);
    split->addWidget(materialPages_);
    auto *dock = new QWidget(split);
    dock->setMinimumWidth(356);
    auto *side = new QVBoxLayout(dock);
    side->setContentsMargins(0, 0, 0, 0);
    stackHeader_ = stack->detachStack();
    side->addWidget(stackHeader_);
    auto *panels = new QStackedWidget(dock);
    side->addWidget(panels, 1);
    panels->addWidget(procedural_->takeInspector());
    panels->addWidget(properties_);
    split->addWidget(dock);
    split->setStretchFactor(0, 1);
    split->setSizes({860, 375});
    procedural_->setMinimumSize(380, 330);
    materialPages_->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Expanding);
    connect(materialPages_, &QTabWidget::currentChanged, panels, [stack, panels](int index) {
        panels->setCurrentIndex(index);
        stack->showBaseSelection(index == 1);
    });
    stack->layerSelected = [this] { materialPages_->setCurrentWidget(procedural_); };
    procedural_->surfaceFocused = [this](const QString &id) {
        if (materialPages_->currentWidget() == basePage_ && id != baseId_ && !readingBase_) {
            if (baseSurface_->findData(id) < 0) materialPages_->setCurrentWidget(procedural_);
            else switchBaseSurface(id);
        }
    };
    stack->mapsAvailable = [this, stack] {
        return !readingBase_ && !saving_ && baseId_ == stack->slot() && mapViews_.contains("albedo_texture");
    };
    stack->recipeMaps = [this] { return maps_; };
    stack->applyRecipeMaps = [this](const QJsonObject &maps) {
        maps_ = maps;
        updateMapLabels();
        updateMaterialPreview();
    };
    save_->setToolTip(tr("Save the shared base material and publish the model's layers."));
    save_->setText(tr("Save Material"));
}

void MaterialEditorDialog::saveWorkspace() {
    if (!procedural_) {
        saveMaterial();
        return;
    }
    saveChanges([this](bool ok, const QString &error) {
        status_->setText(ok ? tr("Material saved.") : error);
    });
}

bool MaterialEditorDialog::hasUnsavedChanges() const {
    return baseDirty() || (procedural_ && procedural_->hasUnsavedChanges());
}

void MaterialEditorDialog::saveChanges(SaveResult done) {
    if (!procedural_) {
        saveBase(std::move(done));
        return;
    }
    if (rebuilding_) {
        workspaceResults_.append(std::move(done));
        return;
    }
    if (readingBase_ || procedural_->isSaving() || !editingMap_.isEmpty()) {
        done(false, editingMap_.isEmpty() ? tr("Wait for the material to finish loading or saving.") :
                tr("Apply or cancel the map preview before saving."));
        return;
    }
    procedural_->flushPaint();
    auto *stack = procedural_->materialStack();
    const bool publish = stack->dirty() || stack->needsPublication() || (baseDirty() && stack->hasGroups());
    workspaceResults_.append(std::move(done));
    rebuilding_ = true;
    stackHeader_->setEnabled(false);
    properties_->setEnabled(false);
    procedural_->takeInspector()->setEnabled(false);
    saveBase([this, publish](bool ok, const QString &error) {
        auto finish = [this](bool success, const QString &message) {
            stackHeader_->setEnabled(true);
            properties_->setEnabled(true);
            procedural_->takeInspector()->setEnabled(true);
            rebuilding_ = false;
            const auto callbacks = std::exchange(workspaceResults_, {});
            for (const auto &callback : callbacks) callback(success, message);
        };
        if (ok && publish) procedural_->publishLayers(finish);
        else finish(ok, error);
    });
}

void MaterialEditorDialog::updateMapLabels() {
    for (const Field &field : std::as_const(fields_)) {
        if (field.texture) updateMapThumbnail(field.key, field.get());
    }
    for (auto *button : properties_->findChildren<QToolButton *>()) {
        if (!button->objectName().startsWith("regenerate_")) continue;
        const auto key = button->objectName().mid(11);
        button->setCheckable(true);
        button->setChecked(maps_.contains(key));
        button->setToolTip(maps_.contains(key) ? tr("Edit generated %1 or restore the original").arg(key) :
                tr("Generate %1 from albedo").arg(key));
    }
}

void MaterialEditorDialog::editMap(const QString &key) {
    if (isSaving() || readingBase_ || !editingMap_.isEmpty() || !type_->isEnabled()) return;
    if (mapViews_.contains("albedo_texture") && mapViews_["albedo_texture"].value == QJsonValue(QString{})) {
        status_->setText(tr("Choose an albedo texture first."));
        updateMapLabels();
        return;
    }
    mapBefore_ = maps_;
    editingMap_ = key;
    if (!maps_.contains(key)) maps_.insert(key, QJsonObject{});
    if (stackHeader_) stackHeader_->setEnabled(false);
    close_->setText(tr("Cancel Preview"));
    save_->setEnabled(false);
    previews_->setCurrentWidget(studio_);
    generated_->setMessage(tr("Generating %1...").arg(key));
    generated_->show();
    studio_->setSizes({360, 260});
    showMapControls();
    properties_->setCurrentWidget(generatorControls_);
    status_->setText(tr("Previewing %1 from albedo. Apply keeps the draft until you save.").arg(key));
    updateMaterialPreview();
}

void MaterialEditorDialog::showMapControls() {
    if (auto *old = generatorControls_->takeWidget()) old->deleteLater();
    auto *panel = new QWidget;
    auto *layout = new QVBoxLayout(panel);
    layout->setContentsMargins(6, 4, 8, 4);
    const auto key = editingMap_;
    auto *heading = new QLabel(tr("Generate %1").arg(key), panel);
    auto font = heading->font();
    font.setBold(true);
    heading->setFont(font);
    layout->addWidget(heading);
    auto *buttons = new QDialogButtonBox(QDialogButtonBox::Apply | QDialogButtonBox::Cancel | QDialogButtonBox::Reset, panel);
    buttons->button(QDialogButtonBox::Apply)->setObjectName("applyGeneratedMap");
    connect(buttons->button(QDialogButtonBox::Apply), &QPushButton::clicked, this, [this] { finishMap(true); });
    connect(buttons, &QDialogButtonBox::rejected, this, [this] { finishMap(false); });
    connect(buttons->button(QDialogButtonBox::Reset), &QPushButton::clicked, this, [this, key] {
        maps_.insert(key, QJsonObject{});
        showMapControls();
        updateMaterialPreview();
    });
    layout->addWidget(buttons);
    auto *form = new QFormLayout;
    form->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    form->setRowWrapPolicy(QFormLayout::WrapLongRows);
    layout->addLayout(form);
    const auto settings = maps_.value(key).toObject();
    auto change = [this, key](const QString &parameter, QJsonValue value) {
        if (key != editingMap_) return;
        auto map = maps_.value(key).toObject();
        map.insert(parameter, value);
        maps_.insert(key, map);
        updateMaterialPreview();
    };
    auto slider = [&](const QString &id, const QString &label, double low, double high, double initial, double step = 0.01) {
        auto *box = numberBox(panel, low, high, step, settings.value(id).toDouble(initial), label);
        box->setObjectName("generate_" + id);
        box->setAccessibleName(label);
        form->addRow(label, new TuningControl(box, 80));
        connect(box, &QDoubleSpinBox::valueChanged, panel, [change, id](double v) { change(id, v); });
    };
    auto check = [&](const QString &id, const QString &label) {
        auto *toggle = new QCheckBox(label, panel);
        toggle->setChecked(settings.value(id).toBool());
        form->addRow(toggle);
        connect(toggle, &QCheckBox::toggled, panel, [change, id](bool v) { change(id, v); });
    };
    if (key == "metallic") {
        slider("value", tr("Metallic"), 0, 1, 0);
        check("from_luma", tr("Use luminance"));
    } else if (key == "albedo") {
        slider("saturation", tr("Saturation"), 0, 2, 1);
        slider("temperature", tr("Temperature"), -1, 1, 0);
    } else if (key == "normal") {
        slider("strength", tr("Strength"), 0, 16, 1, .05);
        check("flip_y", tr("Flip Y"));
    } else if (key == "ao") {
        slider("strength", tr("Strength"), 0, 4, 1);
        slider("radius", tr("Radius"), 1, 16, 4, 1);
    } else if (key == "opacity") {
        slider("threshold", tr("Threshold"), 0, 1, .5);
        slider("feather", tr("Feather"), 0, 1, .1);
        slider("grow", tr("Grow"), -4, 4, 0, 1);
    }
    slider("black", tr("Black point"), 0, 1, 0);
    slider("white", tr("White point"), 0, 1, 1);
    slider("contrast", tr("Contrast"), 0, 4, 1);
    slider("gamma", tr("Gamma"), .1, 4, 1);
    slider("detail", tr("Detail"), -1, 2, 0);
    slider("blur", tr("Blur"), 0, 8, 0, 1);
    check("invert", tr("Invert"));
    auto *restore = new QPushButton(tr("Use original map"), panel);
    restore->setAutoDefault(false);
    restore->setToolTip(tr("Remove the generator and return to the assigned texture."));
    connect(restore, &QPushButton::clicked, this, [this, key] {
        maps_.remove(key);
        finishMap(true);
    });
    layout->addWidget(restore);
    layout->addStretch();
    generatorControls_->setWidget(panel);
}

void MaterialEditorDialog::finishMap(bool apply) {
    if (apply && maps_.contains(editingMap_)) {
        const auto params = maps_.value(editingMap_).toObject();
        if (params.value("black").toDouble() >= params.value("white").toDouble(1)) {
            status_->setText(tr("White point must be above black point."));
            return;
        }
    }
    if (!apply) maps_ = mapBefore_;
    editingMap_.clear();
    mapBefore_ = QJsonObject{};
    generated_->hide();
    properties_->setCurrentIndex(0);
    save_->setEnabled(true);
    if (stackHeader_) stackHeader_->setEnabled(true);
    close_->setText(tr("Close"));
    updateMapLabels();
    status_->setText(apply ? tr("Map updated in the draft.") : tr("Map changes cancelled."));
    updateMaterialPreview();
}

void MaterialEditorDialog::syncBaseSurface() {
    const QSignalBlocker block(baseSurface_);
    const int index = baseSurface_->findData(baseId_);
    baseSurface_->setCurrentIndex(index);
    const auto title = index < 0 ? tr("Base Material") :
            tr("Base Material (%1)").arg(fontMetrics().elidedText(baseSurface_->itemText(index), Qt::ElideMiddle, 200));
    materialPages_->setTabText(1, title);
    materialPages_->setTabToolTip(1, path_);
    setWindowTitle(tr("Material Editor \u2014 %1 \u00b7 %2").arg(path_.isEmpty() ? tr("Embedded") :
            QFileInfo(path_).completeBaseName(), QFileInfo(surfaceModel_).completeBaseName()));
}

void MaterialEditorDialog::switchBaseSurface(const QString &id) {
    const int index = baseSurface_->findData(id);
    syncBaseSurface();
    if (index < 0 || readingBase_ || rebuilding_) return;
    const auto path = baseSurface_->itemData(index, Qt::ToolTipRole).toString();
    if (path == path_) {
        baseId_ = id;
        syncBaseSurface();
        procedural_->focusMaterialSurface(id);
        return;
    }
    if (saving_ || (materialReady_ && !type_->isEnabled())) {
        procedural_->focusMaterialSurface(baseId_);
        return;
    }
    if (baseDirty()) {
        const auto answer = QMessageBox::question(this, tr("Change Surface"),
                tr("Save changes to %1 before switching surfaces?").arg(name_->text()),
                QMessageBox::Save | QMessageBox::Discard | QMessageBox::Cancel, QMessageBox::Cancel);
        if (answer == QMessageBox::Cancel) {
            procedural_->focusMaterialSurface(baseId_);
            return;
        }
        if (answer == QMessageBox::Save) {
            saveBase([this, id](bool ok, const QString &) {
                if (ok && !baseDirty()) switchBaseSurface(id);
                else procedural_->focusMaterialSurface(baseId_);
            });
            return;
        }
    }
    readingBase_ = true;
    basePage_->setEnabled(false);
    properties_->setEnabled(false);
    footer_->setEnabled(false);
    materialPages_->setTabEnabled(0, false);
    status_->setText(tr("Reading %1").arg(path));
    bridge_.submit(paths_, {{"action", "material_read"}, {"path", path}}, [this, id, path](const QJsonObject &response) {
        finishBaseSwitch(id, path, response);
    });
}

void MaterialEditorDialog::finishBaseSwitch(const QString &id, const QString &path, const QJsonObject &response) {
    readingBase_ = false;
    basePage_->setEnabled(true);
    properties_->setEnabled(true);
    footer_->setEnabled(true);
    materialPages_->setTabEnabled(0, true);
    if (!response.value("ok").toBool() || response.value("path").toString() != path) {
        status_->setText(response.value("error").toString(tr("Could not read %1").arg(path)));
        procedural_->focusMaterialSurface(baseId_);
        return;
    }
    baseId_ = id;
    procedural_->focusMaterialSurface(id);
    previewOnModel(surfaceModel_);
    showRecord(response);
    syncBaseSurface();
}

GeneratorDialog *MaterialEditorDialog::openSurface(const QString &model, const QString &kind, const QString &surface) {
    if (!procedural_) {
        surfaceModel_ = model;
        layout()->removeWidget(basePage_);
        materialPages_ = new QTabWidget(this);
        materialPages_->setObjectName("materialEditorPages");
        materialPages_->tabBar()->hide();
        procedural_ = new GeneratorDialog(paths_, kind, materialPages_, model, surface);
        procedural_->setObjectName("materialProceduralPage");
        procedural_->setProperty("savedByMaterialEditor", true);
        procedural_->setMinimumSize(680, 410);
        procedural_->inspectAsset(kind, model, QFileInfo(model).completeBaseName());
        materialPages_->addTab(procedural_, tr("Procedural Masks"));
        baseId_ = surface;
        materialPages_->addTab(basePage_, tr("Base Material"));
        materialPages_->setTabVisible(1, !path_.isEmpty());
        baseSurface_->setEnabled(!readingBase_);
        procedural_->materialSlotsChanged = [this] {
            const QSignalBlocker block(baseSurface_);
            procedural_->listBaseSurfaces(*baseSurface_);
            if (path_.isEmpty()) save_->setEnabled(true);
            if (!procedural_->materialStack()->hasGroups() && !path_.isEmpty() && !baseId_.isEmpty())
                materialPages_->setCurrentWidget(basePage_);
            syncBaseSurface();
        };
        connect(materialPages_, &QTabWidget::currentChanged, this, [this](int index) {
            if (index == 1) switchBaseSurface(procedural_->focusedMaterialSurface());
        });
        procedural_->openMaterial = [this](const QJsonObject &, const QString &, const QString &) {
            materialPages_->setCurrentWidget(basePage_);
            procedural_->materialStack()->showBaseSelection(true);
        };
        connect(this, &MaterialEditorDialog::materialSaved, this, [this, model] {
            if (!rebuilding_ || !procedural_->materialStack()->hasGroups()) procedural_->refreshModel(model);
        });
        if (!path_.isEmpty()) previewOnModel(model);
        setWindowTitle(tr("Material Editor — %1 · %2").arg(path_.isEmpty() ? tr("Embedded") :
                QFileInfo(path_).completeBaseName(), QFileInfo(model).completeBaseName()));
        setupStackEditor();
        resize(1260, 820);
    } else if (!readingBase_) {
        procedural_->focusMaterialSurface(surface);
    }
    if (editingMap_.isEmpty()) materialPages_->setCurrentWidget(procedural_);
    return procedural_;
}

void MaterialEditorDialog::previewOnModel(const QString &path) {
    previewModel_ = path;
    materialPreview_->setPreviewModel(path, QFileInfo(path).completeBaseName());
    previews_->setCurrentWidget(studio_);
}

void MaterialEditorDialog::browseShader() {
    const QString root = QDir(paths_.project).canonicalPath();
    const QString chosen = QFileDialog::getOpenFileName(this, tr("Choose Spatial Shader"), root, tr("Godot shaders (*.gdshader)"));
    if (chosen.isEmpty()) {
        return;
    }
    const QString relative = QDir::fromNativeSeparators(QDir(root).relativeFilePath(QFileInfo(chosen).canonicalFilePath()));
    if (root.isEmpty() || relative.startsWith(QStringLiteral("../")) || QDir::isAbsolutePath(relative)) {
        status_->setText(tr("Choose a shader within this project."));
        return;
    }
    selectSurface(type_->currentText(), QStringLiteral("res://") + relative);
}

void MaterialEditorDialog::selectSurface(const QString &type, const QString &shader) {
    if (!materialReady_ || saving_ || !type_->isEnabled()) {
        return;
    }
    type_->setEnabled(false);
    chooseShader_->setEnabled(false);
    save_->setEnabled(false);
    terrainDelay_.stop();
    QJsonObject edits;
    for (const Field &field : fields_) {
        if (field.get() != field.initial || path_.isEmpty()) {
            edits.insert(field.key, field.get());
        }
    }
    surfaceDrafts_.insert(currentType_ + QLatin1Char('|') + currentShader_, edits);
    const QJsonObject surface{{QStringLiteral("material_type"), type}, {QStringLiteral("shader"), shader}};
    bridge_.submit(paths_, {{QStringLiteral("action"), QStringLiteral("material_read")}, {QStringLiteral("path"), path_},
            {QStringLiteral("surface"), surface}}, [this, edits](const QJsonObject &response) {
        type_->setEnabled(true);
        chooseShader_->setEnabled(true);
        save_->setEnabled(true);
        if (!response.value(QStringLiteral("ok")).toBool() ||
                response.value(QStringLiteral("revision")).toString() != revision_) {
            const QSignalBlocker blocker(type_);
            type_->setCurrentText(currentType_);
            status_->setText(response.value(QStringLiteral("error")).toString(tr("The material changed on disk. Reopen it before changing its type.")));
            return;
        }
        const QJsonObject data = response.value(QStringLiteral("data")).toObject();
        const QString key = data.value(QStringLiteral("material_type")).toString() + QLatin1Char('|') +
                data.value(QStringLiteral("shader")).toString();
        showSurface(data, surfaceDrafts_.value(key, edits));
    });
}

QJsonObject MaterialEditorDialog::surfaceDraft() const {
    return {{QStringLiteral("material_type"), currentType_}, {QStringLiteral("shader"), currentShader_}};
}

void MaterialEditorDialog::refreshOwners() {
    if (path_.isEmpty()) {
        usageStatus_->setText(tr("Save this material to see its references."));
        return;
    }
    if (readingUsage_) {
        usageRefreshPending_ = true;
        return;
    }
    readingUsage_ = true;
    const QString path = path_;
    refreshUsage_->setEnabled(false);
    usageStatus_->setText(tr("Reading saved references…"));
    usageBridge_.submit(paths_, {{QStringLiteral("action"), QStringLiteral("use_info")}, {QStringLiteral("path"), path}},
            [this, path](const QJsonObject &response) {
        readingUsage_ = false;
        if (usageRefreshPending_ || path_ != path) {
            usageRefreshPending_ = false;
            refreshOwners();
            return;
        }
        refreshUsage_->setEnabled(true);
        showOwners(response);
    });
}

void MaterialEditorDialog::showOwners(const QJsonObject &response) {
    if (!response.value(QStringLiteral("ok")).toBool()) {
        usageStatus_->setText(response.value(QStringLiteral("error")).toString(tr("Godot could not read this material's references.")));
        return;
    }

    const QString selectedPath = usagePath_->text();
    const auto *selected = usageTable_->currentItem();
    const auto selectedTerrain = selected ? selected->data(0, TERRAIN_OWNER_ROLE).toJsonObject() : terrainContext_;
    // Populate complete items before sorting so owner paths and cell actions
    // are attached before Qt moves a row to the user's chosen order.
    usageTable_->setSortingEnabled(false);
    usageTable_->clear();
    QTreeWidgetItem *retained = nullptr;
    auto addOwner = [this, &retained, &selectedPath](QTreeWidgetItem *group, const QString &name,
                            const QString &path, bool model) {
        auto *item = new QTreeWidgetItem(group, {name, path});
        item->setData(0, OWNER_PATH_ROLE, path);
        item->setData(0, OWNER_MODEL_ROLE, model);
        item->setToolTip(0, path);
        item->setToolTip(1, path);
        if (!selectedPath.isEmpty() && path == selectedPath) {
            retained = item;
        }
    };

    auto addGroup = [this](const QString &title) {
        auto *header = new QTreeWidgetItem(usageTable_, {title});
        header->setFlags(header->flags() & ~Qt::ItemIsSelectable);
        header->setFirstColumnSpanned(true);
        return header;
    };

    QSet<QString> models;
    QTreeWidgetItem *published = nullptr;
    for (const QJsonValue &value : response.value(QStringLiteral("model_owners")).toArray()) {
        const QJsonObject model = value.toObject();
        const QString path = model.value(QStringLiteral("path")).toString();
        if (!isProjectResource(path) || models.contains(path)) {
            continue;
        }
        if (!published) {
            published = addGroup(tr("Published models"));
        }
        models.insert(path);
        addOwner(published, model.value(QStringLiteral("name")).toString(QFileInfo(path).completeBaseName()), path, true);
    }
    if (published) {
        published->setExpanded(true);
    }

    QSet<QString> levels;
    const auto terrainOwners = response.value(QStringLiteral("terrain_owners")).toArray();
    if (!terrainOwners.isEmpty()) {
        auto *cells = addGroup(tr("Terrain cells"));
        cells->setExpanded(true);
        for (const auto &value : terrainOwners) {
            const auto context = value.toObject();
            const auto level = context.value(QStringLiteral("level")).toString();
            levels.insert(level);
            const auto location = tr("%1 [%2, %3]").arg(context.value(QStringLiteral("level_name")).toString())
                    .arg(context.value(QStringLiteral("x")).toInt()).arg(context.value(QStringLiteral("z")).toInt());
            const auto detail = tr("%1 (%2)").arg(context.value(QStringLiteral("target")).toString(),
                                                  context.value(QStringLiteral("kind")).toString());
            auto *item = new QTreeWidgetItem(cells, {location, detail});
            item->setData(0, OWNER_PATH_ROLE, level);
            item->setData(0, TERRAIN_OWNER_ROLE, context);
            item->setToolTip(0, location);
            item->setToolTip(1, context.value(QStringLiteral("editable")).toBool() ?
                    tr("Open this cell to see the current draft on its terrain target.") :
                    tr("Open the cell to inspect this read-only assignment."));
            if (context == selectedTerrain) {
                retained = item;
            }
        }
    }

    QTreeWidgetItem *references = nullptr;
    QSet<QString> direct;
    for (const QJsonValue &value : response.value(QStringLiteral("owners")).toArray()) {
        const QString path = value.toString();
        if (path.isEmpty() || direct.contains(path)) {
            continue;
        }
        direct.insert(path);
        if (models.contains(path) || levels.contains(path)) {
            continue;
        }
        if (!references) {
            references = addGroup(tr("Other direct references"));
        }
        addOwner(references, QFileInfo(path).completeBaseName(), path, false);
    }
    if (references) {
        references->setExpanded(true);
    }
    usageTable_->setSortingEnabled(true);
    if (retained) {
        usageTable_->setCurrentItem(retained);
        usageTable_->scrollToItem(retained);
    }

    if (!terrainOwners.isEmpty()) {
        usageStatus_->setText(tr("Terrain uses  %1  |  Levels  %2  |  Double-click a cell to open its target.")
                              .arg(terrainOwners.size()).arg(levels.size()));
    } else if (models.isEmpty()) {
        usageStatus_->setText(direct.isEmpty() ? tr("No published models or saved references use this material.") :
                tr("No published model uses this material. %n direct reference(s) found.", nullptr, direct.size()));
    } else {
        usageStatus_->setText(tr("%n published model(s) use this material.", nullptr, models.size()));
    }
}

void MaterialEditorDialog::previewSelectedOwner() {
    const auto *item = usageTable_->currentItem();
    if (item && item->data(0, TERRAIN_OWNER_ROLE).isValid()) {
        emit terrainCellRequested(item->data(0, TERRAIN_OWNER_ROLE).toJsonObject());
    } else if (item && item->data(0, OWNER_MODEL_ROLE).toBool()) {
        materialPreview_->setPreviewModel(item->data(0, OWNER_PATH_ROLE).toString(), item->text(0));
        previews_->setCurrentWidget(studio_);
    }
}

QWidget *MaterialEditorDialog::createField(const QJsonObject &definition, Field &field) {
    const QString kind = definition.value(QStringLiteral("kind")).toString();
    const QString tooltip = definition.value(QStringLiteral("tooltip")).toString();
    const QJsonValue initial = definition.value(QStringLiteral("value"));
    if (kind == QStringLiteral("texture")) {
        return createTexturePicker(initial, definition.value(QStringLiteral("label")).toString(field.key), tooltip, field);
    }
    if (kind == QStringLiteral("color")) {
        auto *button = new QPushButton(this);
        button->setAutoDefault(false);
        button->setToolTip(tooltip);
        auto current = std::make_shared<QJsonValue>(initial);
        showColor(*button, displayColor(initial));
        connect(button, &QPushButton::clicked, this, [this, button, current] {
            if (auto *opened = button->findChild<QColorDialog *>()) {
                opened->raise();
                opened->activateWindow();
                return;
            }
            const QJsonValue openingValue = *current;
            auto *dialog = new QColorDialog(displayColor(openingValue), button);
            dialog->setWindowTitle(tr("Choose Material Color"));
            dialog->setWindowModality(Qt::NonModal);
            dialog->setOption(QColorDialog::DontUseNativeDialog);
            dialog->setOption(QColorDialog::ShowAlphaChannel);
            dialog->setAttribute(Qt::WA_DeleteOnClose);
            connect(dialog, &QColorDialog::currentColorChanged, this, [this, button, current](const QColor &selected) {
                if (selected.isValid()) {
                    *current = QJsonArray{selected.redF(), selected.greenF(), selected.blueF(), selected.alphaF()};
                    showColor(*button, selected);
                    updateMaterialPreview();
                }
            });
            connect(dialog, &QDialog::rejected, this, [this, button, current, openingValue] {
                *current = openingValue;
                showColor(*button, displayColor(openingValue));
                updateMaterialPreview();
            });
            dialog->show();
        });
        field.get = [current] { return *current; };
        return button;
    }
    if (kind == QStringLiteral("bool")) {
        auto *toggle = new QCheckBox(this);
        toggle->setChecked(initial.toBool());
        toggle->setToolTip(tooltip);
        connect(toggle, &QCheckBox::toggled, this, &MaterialEditorDialog::updateMaterialPreview);
        field.get = [toggle] { return QJsonValue(toggle->isChecked()); };
        return toggle;
    }
    const int vector = kind.startsWith(QStringLiteral("vector")) ? kind.right(1).toInt() : 0;
    const double minimum = definition.value(QStringLiteral("min")).toDouble(vector ? -1.0e6 : -100.0);
    const double maximum = definition.value(QStringLiteral("max")).toDouble(vector ? 1.0e6 : 100.0);
    const double step = std::max(0.000001, definition.value(QStringLiteral("step")).toDouble(vector ? 0.0001 : 0.01));
    if (kind == QStringLiteral("number")) {
        auto *box = numberBox(this, minimum, maximum, step, initial.toDouble(), tooltip);
        box->setAccessibleName(definition.value(QStringLiteral("label")).toString());
        const double shownValue = box->value();
        auto *holder = new TuningControl(box, 88);
        connect(box, &QDoubleSpinBox::valueChanged, this, &MaterialEditorDialog::updateMaterialPreview);
        field.get = [box, shownValue, initial] {
            return box->value() == shownValue ? initial : QJsonValue(box->value());
        };
        return holder;
    }
    if (vector) {
        auto *holder = new QWidget(this);
        holder->setToolTip(tooltip);
        auto *row = new QGridLayout(holder);
        row->setContentsMargins(0, 0, 0, 0);
        row->setSpacing(3);
        std::array<AuthoringNumberBox *, 4> boxes{};
        std::array<double, 4> shown{};
        const QStringList labels{QStringLiteral("X"), QStringLiteral("Y"), QStringLiteral("Z"), QStringLiteral("W")};
        for (int i = 0; i < vector; ++i) {
            auto *label = new QLabel(labels[i], holder);
            boxes[i] = numberBox(holder, minimum, maximum, step, component(initial, i, 1.0), tooltip);
            boxes[i]->setMinimumWidth(boxes[i]->fontMetrics().horizontalAdvance("-0.0001") + 22);
            boxes[i]->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Fixed);
            shown[i] = boxes[i]->value();
            label->setBuddy(boxes[i]);
            boxes[i]->setAccessibleName(field.key + " " + labels[i]);
            row->addWidget(label, i, 0);
            row->addWidget(new TuningControl(boxes[i], 88), i, 1);
        }
        const auto editedTogether = std::make_shared<bool>(false);
        if (vector == 3 && field.key == QStringLiteral("uv1_scale")) {
            row->addWidget(AxisLink::create({boxes[0], boxes[1], boxes[2]}, holder, [this, editedTogether](bool linkedEdit) {
                *editedTogether |= linkedEdit;
                updateMaterialPreview();
            }), 0, 2, vector, 1);
        } else {
            for (int index = 0; index < vector; ++index) {
                connect(boxes[index], &QDoubleSpinBox::valueChanged, this, &MaterialEditorDialog::updateMaterialPreview);
            }
        }
        holder->setFocusProxy(boxes[0]);
        field.get = [boxes, shown, initial, editedTogether, vector] {
            QJsonArray result;
            for (int i = 0; i < vector; ++i) {
                result.append(!*editedTogether && boxes[i]->value() == shown[i] ?
                        component(initial, i, 1.0) : boxes[i]->value());
            }
            return QJsonValue(result);
        };
        return holder;
    }
    return nullptr;
}

QWidget *MaterialEditorDialog::createTexturePicker(const QJsonValue &value, const QString &label, const QString &tooltip,
        Field &field) {
    field.texture = true;
    const QString key = field.key;
    const QString none = tr("None");
    const QString embedded = tr("Embedded texture");
    auto *holder = new QWidget(this);
    holder->setToolTip(tooltip);
    auto *row = new QHBoxLayout(holder);
    row->setContentsMargins(0, 0, 0, 0);
    auto *thumbnail = new QToolButton(holder);
    thumbnail->setObjectName(QStringLiteral("textureThumbnail_") + key);
    thumbnail->setToolButtonStyle(Qt::ToolButtonIconOnly);
    thumbnail->setFixedSize(56, 49);
    thumbnail->setIconSize(QSize(50, 43));
    thumbnail->setCheckable(true);
    thumbnail->setAccessibleName(label + tr(" preview"));
    thumbnail->setText(tr("Empty"));
    thumbnail->setToolTip(tr("Show the %1 map in the Texture tab.").arg(label));
    row->addWidget(thumbnail);
    mapSelection_->addButton(thumbnail);
    mapViews_.insert(key, MapView{thumbnail, label});
    connect(thumbnail, &QToolButton::clicked, this, [this, key] {
        selectedMap_ = key;
        showTexturePreview();
    });

    auto *controls = new QVBoxLayout;
    controls->setSpacing(2);
    auto *caption = new QLabel(label, holder);
    caption->setObjectName("textureLabel_" + key);
    caption->setToolTip(tooltip);
    controls->addWidget(caption);
    auto *pathRow = new QHBoxLayout;
    pathRow->setSpacing(4);
    auto *path = new QLineEdit(holder);
    path->setReadOnly(true);
    path->setObjectName(QStringLiteral("texturePath_") + key);
    path->setAccessibleName(label + tr(" texture"));
    path->setMinimumWidth(112);
    caption->setBuddy(path);
    auto *choose = new QToolButton(holder);
    choose->setObjectName(QStringLiteral("textureChoose_") + key);
    Appearance::iconButton(choose, "Open", tr("Choose %1 texture").arg(label));
    pathRow->addWidget(path, 1);
    pathRow->addWidget(choose);
    controls->addLayout(pathRow);
    row->addLayout(controls, 1);
    holder->setFocusProxy(choose);
    const auto channel = key == "heightmap_texture" ? QString("height") : key.section('_', 0, 0);
    if (QStringList{"albedo", "normal", "roughness", "metallic", "ao", "height"}.contains(channel)
            && key.endsWith("_texture") && shaderRow_->isHidden()) {
        auto addGenerator = [&](const QString &map, const QString &icon, const QString &title) {
            auto *tool = new QToolButton(holder);
            tool->setObjectName("regenerate_" + map);
            Appearance::iconButton(tool, icon, title);
            connect(tool, &QToolButton::clicked, this, [this, map] { editMap(map); });
            pathRow->addWidget(tool);
        };
        addGenerator(channel, "Refresh", tr("Regenerate %1 from albedo").arg(label));
        if (channel == "albedo") addGenerator("opacity", "MaskReset", tr("Refine opacity from albedo alpha"));
    }

    const auto selected = std::make_shared<QJsonValue>(value);
    field.get = [selected] { return *selected; };
    const auto showPath = [path, none, embedded, tooltip](const QJsonValue &texture) {
        const QString resource = texture.toString();
        path->setText(texture.isNull() ? embedded : (resource.isEmpty() ? none : QFileInfo(resource).fileName()));
        path->setCursorPosition(path->text().size());
        path->setToolTip(resource.isEmpty() ? tooltip : resource);
    };
    showPath(value);
    const auto assign = [this, key, selected, showPath](const QJsonValue &texture) {
        if (*selected != texture) {
            *selected = texture;
            if (key != "albedo_texture") maps_.remove(key == "heightmap_texture" ? QString("height") : key.section('_', 0, 0));
            updateMapLabels();
            showPath(texture);
            updateMaterialPreview();
        }
    };
    connect(choose, &QToolButton::clicked, this, [this, label, value, selected, assign, none, embedded] {
        QDialog dialog(this);
        dialog.setWindowModality(Qt::WindowModal);
        dialog.setObjectName(QStringLiteral("textureAssetPicker"));
        dialog.setWindowTitle(tr("Choose %1 Texture").arg(label));
        dialog.resize(495, 480);
        auto *layout = new QVBoxLayout(&dialog);
        auto *search = new QLineEdit(&dialog);
        search->setObjectName(QStringLiteral("textureAssetSearch"));
        search->setPlaceholderText(tr("Search textures"));
        search->setClearButtonEnabled(true);
        layout->addWidget(search);
        auto *list = new QListWidget(&dialog);
        list->setObjectName(QStringLiteral("textureAssetResults"));
        layout->addWidget(list, 1);
        const auto add = [list, selected](const QString &text, const QJsonValue &texture) {
            auto *item = new QListWidgetItem(text, list);
            item->setData(Qt::UserRole, texture);
            item->setToolTip(text);
            if (texture == *selected) {
                list->setCurrentItem(item);
            }
        };
        add(none, QString{});
        if (value.isNull()) {
            add(embedded, QJsonValue(QJsonValue::Null));
        } else if (const QString current = value.toString(); !current.isEmpty() && !textures_.contains(current)) {
            add(current, value);
        }
        for (const QString &resource : textures_) {
            add(resource, resource);
        }
        auto *buttons = new QDialogButtonBox(QDialogButtonBox::Ok | QDialogButtonBox::Cancel, &dialog);
        auto *accept = buttons->button(QDialogButtonBox::Ok);
        layout->addWidget(buttons);
        accept->setEnabled(list->currentItem() != nullptr);
        connect(search, &QLineEdit::textChanged, list, [list](const QString &query) {
            for (int i = 0; i < list->count(); ++i) {
                auto *item = list->item(i);
                item->setHidden(!item->text().contains(query, Qt::CaseInsensitive));
            }
            if (list->currentItem() && list->currentItem()->isHidden()) {
                list->setCurrentItem(nullptr);
            }
        });
        connect(list, &QListWidget::currentItemChanged, accept, [accept](QListWidgetItem *item) {
            accept->setEnabled(item && !item->isHidden());
        });
        connect(list, &QListWidget::itemActivated, &dialog, [&dialog](QListWidgetItem *item) {
            if (item && !item->isHidden()) {
                dialog.accept();
            }
        });
        connect(buttons, &QDialogButtonBox::accepted, &dialog, &QDialog::accept);
        connect(buttons, &QDialogButtonBox::rejected, &dialog, &QDialog::reject);
        search->setFocus();
        if (dialog.exec() == QDialog::Accepted && list->currentItem() && !list->currentItem()->isHidden()) {
            assign(list->currentItem()->data(Qt::UserRole).value<QJsonValue>());
        }
    });
    const auto canDrop = [this](const AssetReferenceDrop::Asset &asset) {
        return asset.type == QStringLiteral("Texture") && textures_.contains(asset.path);
    };
    const auto drop = [assign](const AssetReferenceDrop::Asset &asset) { assign(asset.path); };
    for (QWidget *target : {holder, static_cast<QWidget *>(thumbnail), static_cast<QWidget *>(path)}) {
        AssetReferenceDrop::install(target, canDrop, drop);
    }
    return holder;
}

void MaterialEditorDialog::updateMapThumbnail(const QString &key, const QJsonValue &value) {
    MapView &map = mapViews_[key];
    const auto channel = key == "heightmap_texture" ? QString("height") : key.section('_', 0, 0);
    const bool generated = key.endsWith("_texture") && (maps_.contains(channel) ||
            (key == "albedo_texture" && maps_.contains("opacity")));
    if (map.value == value && map.generated == generated && !generated) {
        return;
    }
    map.value = value;
    map.nativePending = false;
    map.nativePreview = false;
    map.generated = generated;
    if (auto *caption = properties_->findChild<QLabel *>("textureLabel_" + key))
        caption->setText(generated ? tr("%1 (generated)").arg(map.label) : map.label);
    if (generated) {
        map.nativePending = true;
        setMapThumbnail(key, {}, tr("Generating map..."));
        return;
    }
    const QString path = value.toString();
    if (value.isNull()) {
        map.nativePending = true;
        setMapThumbnail(key, {}, tr("Embedded texture"));
        return;
    }
    if (path.isEmpty()) {
        setMapThumbnail(key, {}, tr("No texture assigned"));
        return;
    }
    if (!isProjectResource(path)) {
        setMapThumbnail(key, {}, tr("Select a project texture"));
        return;
    }
    const QString file = ImagePreview::projectImagePath(paths_.project, path);
    if (file.isEmpty()) {
        setMapThumbnail(key, {}, tr("Texture unavailable"));
        return;
    }
    setMapThumbnail(key, {}, tr("Loading texture…"));
    auto job = std::make_shared<QPromise<DecodedMap>>();
    auto *watcher = new QFutureWatcher<DecodedMap>(this);
    connect(watcher, &QFutureWatcher<DecodedMap>::finished, this, [this, watcher, key, value] {
        const auto decoded = watcher->result();
        watcher->deleteLater();
        if (!mapViews_.contains(key) || mapViews_[key].value != value || mapViews_[key].generated) {
            return;
        }
        if (decoded.thumbnail.isNull()) {
            mapViews_[key].nativePending = true;
            setMapThumbnail(key, {}, tr("Loading Godot texture…"));
            updateMaterialPreview();
        } else {
            setMapThumbnail(key, decoded.thumbnail, {}, decoded.source);
        }
    });
    job->start();
    watcher->setFuture(job->future());
    // Decode the visible map once. Keep only a small thumbnail for the other slots.
    const bool visible = selectedMap_ == key && previews_->currentWidget() == texturePage_;
    textureThumbPool().start(QRunnable::create([job, file, visible] {
        DecodedMap decoded;
        if (visible) {
            decoded.source = ProjectImageReader::read(file);
        }
        const QSize size(128, 128);
        decoded.thumbnail = decoded.source.isNull() ? ProjectImageReader::read(file, size) :
                decoded.source.scaled(size, Qt::KeepAspectRatio, Qt::SmoothTransformation);
        job->addResult(std::move(decoded));
        job->finish();
    }));
}

void MaterialEditorDialog::setMapThumbnail(const QString &key, const QImage &image, const QString &placeholder,
        const QImage &source) {
    MapView &map = mapViews_[key];
    map.image = image;
    map.placeholder = placeholder;
    if (image.isNull()) {
        map.button->setIcon({});
        map.button->setToolButtonStyle(Qt::ToolButtonTextOnly);
        map.button->setText(map.value.toString().isEmpty() && !map.value.isNull() ? tr("Empty") : QStringLiteral("—"));
    } else {
        map.button->setIcon(QIcon(QPixmap::fromImage(image)));
        map.button->setToolButtonStyle(Qt::ToolButtonIconOnly);
    }
    if (selectedMap_ == key) {
        displayedMap_.clear();
        updateTexturePreview(source);
    }
}

void MaterialEditorDialog::updateTexturePreview(const QImage &source) {
    if (previews_->currentWidget() != texturePage_ || selectedMap_ == displayedMap_) {
        return;
    }
    const auto map = mapViews_.constFind(selectedMap_);
    if (map == mapViews_.cend()) {
        return;
    }
    displayedMap_ = selectedMap_;
    const QString filename = QFileInfo(map->value.toString()).fileName();
    const auto title = map->generated ? tr("%1 (generated)").arg(map->label) : filename.isEmpty() ? map->label : tr("%1 · %2").arg(map->label, filename);
    textureName_->setText(triplanar_ ? tr("%1 · Top (X/Z)").arg(title) : title);
    textureName_->setToolTip(map->value.toString());
    if (map->image.isNull()) {
        texturePreview_->setMessage(map->placeholder);
    } else if (map->nativePreview) {
        texturePreview_->setImage(map->image, tr("Godot preview"));
    } else if (!source.isNull()) {
        texturePreview_->setImage(source, QFileInfo(filename).suffix().toUpper());
    } else {
        texturePreview_->loadImage(paths_.project, map->value.toString(), map->image);
    }
}

void MaterialEditorDialog::showTexturePreview() {
    if (!selectedMap_.isEmpty()) {
        previews_->setCurrentWidget(texturePage_);
        updateTexturePreview();
    }
}

void MaterialEditorDialog::applyNativeThumbnails(const QJsonObject &thumbnails) {
    if (!editingMap_.isEmpty() && thumbnails.contains("generated_map")) {
        const auto image = QImage::fromData(QByteArray::fromBase64(thumbnails.value("generated_map").toString().toLatin1()), "PNG");
        generated_->setImage(image, editingMap_);
    }
    for (auto map = mapViews_.begin(); map != mapViews_.end(); ++map) {
        if (!map->nativePending) {
            continue;
        }
        map->nativePending = false;
        map->nativePreview = true;
        const QByteArray png = QByteArray::fromBase64(thumbnails.value(map.key()).toString().toLatin1());
        const QImage image = QImage::fromData(png, "PNG");
        setMapThumbnail(map.key(), image, map->value.isNull() ? tr("Embedded texture preview unavailable") : tr("Texture preview unavailable"));
    }
}

QJsonArray MaterialEditorDialog::editedFields(QString *invalidKey) const {
    QJsonArray result;
    for (const Field &field : fields_) {
        const QJsonValue value = field.get();
        if (value == field.initial && !path_.isEmpty()) {
            continue;
        }
        if (field.texture && !value.toString().isEmpty() && !isProjectResource(value.toString())) {
            if (invalidKey) {
                *invalidKey = field.key;
            }
            return {};
        }
        result.append(QJsonObject{{QStringLiteral("key"), field.key}, {QStringLiteral("value"), value}});
    }
    return result;
}

void MaterialEditorDialog::updateMaterialPreview() {
    if (!materialReady_) {
        return;
    }
    // UV1 uses X/Y on a regular mesh and X/Z on the terrain's upward triplanar face.
    for (const auto &field : std::as_const(fields_)) {
        if (field.key == QStringLiteral("uv1_scale") && !field.texture) {
            const auto scale = field.get();
            texturePreview_->setUvTransform({component(scale, 0, 1), component(scale, triplanar_ ? 2 : 1, 1)},
                                            uvOffset_, uvRotation_);
            break;
        }
    }
    QStringList thumbnails;
    for (auto map = mapViews_.cbegin(); map != mapViews_.cend(); ++map) {
        if (map->nativePending) {
            thumbnails.append(map.key());
        }
    }
    thumbnails.sort();
    QString invalid;
    const QJsonArray fields = editedFields(&invalid);
    if (invalid.isEmpty()) {
        auto draft = surfaceDraft();
        draft.insert(QStringLiteral("fields"), fields);
        if (!maps_.isEmpty() || !savedMaps_.isEmpty()) draft.insert("map_settings", shaderRow_->isHidden() ? maps_ : QJsonObject{});
        if (!editingMap_.isEmpty()) {
            draft.insert("preview_map", editingMap_);
            thumbnails.append("generated_map");
        }
        draft.insert(QStringLiteral("deposit_kind"), previewDeposit_->currentIndex());
        draft.insert(QStringLiteral("deposit_amount"), previewAmount_->value() / 100.0);
        materialPreview_->setMaterial(path_, revision_, draft, thumbnails);
        if (procedural_ && editingMap_.isEmpty()) {
            procedural_->setBaseDraft(baseDirty() ? QJsonObject{{"path", path_}, {"data", draft}} : QJsonObject{});
        }
        if (!saving_ && !terrainContext_.isEmpty()) {
            terrainDelay_.start();
        }
    }
}

void MaterialEditorDialog::setTerrainContext(const QJsonObject &context) {
    terrainDelay_.stop();
    terrainContext_ = context;
    terrainLabel_->setVisible(!context.isEmpty());
    if (context.isEmpty()) {
        return;
    }
    terrainLabel_->setText(tr("3D Render Window  |  %1 [%2, %3]  |  %4")
                           .arg(context.value(QStringLiteral("level_name")).toString())
                           .arg(context.value(QStringLiteral("x")).toInt()).arg(context.value(QStringLiteral("z")).toInt())
                           .arg(context.value(QStringLiteral("target")).toString()));
    previewTerrain(false);
}

void MaterialEditorDialog::previewTerrain(bool saved) {
    terrainDelay_.stop();
    if (!materialReady_ || terrainContext_.isEmpty()) {
        return;
    }
    QString invalid;
    const auto fields = editedFields(&invalid);
    if (saved) {
        emit terrainPreviewRequested(terrainContext_, path_, revision_, {}, true);
        // A field may have changed while the submitted edit was being saved.
        if (invalid.isEmpty() && !fields.isEmpty()) {
            terrainDelay_.start();
        }
    } else if (invalid.isEmpty() && currentType_ == originalType_ && currentShader_ == originalShader_) {
        emit terrainPreviewRequested(terrainContext_, path_, revision_, fields, false);
    }
}

bool MaterialEditorDialog::baseDirty() const {
    if (!materialReady_) {
        return false;
    }
    // A new Material can be prefilled from an image. Serialize all its
    // fields on explicit creation, but do not publish an untouched template.
    if (maps_ != savedMaps_ || !editingMap_.isEmpty() || currentType_ != originalType_ || currentShader_ != originalShader_ ||
            name_->text().trimmed() != originalName_ ||
            (path_.isEmpty() && fileName_->text().trimmed() != originalFileName_)) {
        return true;
    }
    return std::any_of(fields_.cbegin(), fields_.cend(), [](const Field &field) {
        return field.get() != field.initial;
    });
}

void MaterialEditorDialog::saveBase(SaveResult done) {
    if (saving_) {
        saveResults_.append(std::move(done));
    } else if (!baseDirty()) {
        done(true, {});
    } else if (!save_->isEnabled()) {
        done(false, tr("The material is not ready to save."));
    } else {
        saveResults_.append(std::move(done));
        saveMaterial();
    }
}

void MaterialEditorDialog::discardChanges() {
    if (!isSaving()) {
        if (procedural_) procedural_->discardChanges();
        terrainDelay_.stop();
        materialReady_ = false;
    }
}

void MaterialEditorDialog::completeSave(const QString &error) {
    if (!error.isEmpty()) {
        status_->setText(error);
    } else if (baseDirty()) {
        status_->setText(tr("Saved the submitted material. Newer changes are still open."));
    }
    // Report the submitted snapshot. Save All rechecks dirty editors after
    // the queue and honors a second Ctrl+S pressed while this write ran.
    const auto results = std::exchange(saveResults_, {});
    for (const auto &done : results) {
        done(error.isEmpty(), error);
    }
}

void MaterialEditorDialog::saveMaterial() {
    const QString name = name_->text().trimmed();
    const QString fileName = fileName_->text().trimmed();
    if (saving_ || !save_->isEnabled()) {
        return;
    }
    if (name.isEmpty()) {
        completeSave(tr("Enter a material name."));
        return;
    }
    if (path_.isEmpty() && !fileName.isEmpty() &&
            !QRegularExpression(QStringLiteral("^[a-z0-9][a-z0-9_-]*$")).match(fileName).hasMatch()) {
        completeSave(tr("Use lowercase letters, digits, underscores or hyphens in the file name."));
        return;
    }
    QString invalid;
    const QJsonArray fields = editedFields(&invalid);
    if (!invalid.isEmpty()) {
        completeSave(tr("Select an existing project texture for %1.").arg(mapViews_.value(invalid).label));
        return;
    }
    saving_ = true;
    fileName_->setEnabled(false);
    type_->setEnabled(false);
    chooseShader_->setEnabled(false);
    terrainDelay_.stop();
    save_->setEnabled(false);
    close_->setEnabled(false);
    status_->setText(tr("Saving material…"));
    auto data = surfaceDraft();
    if (!maps_.isEmpty() || !savedMaps_.isEmpty()) data.insert("map_settings", shaderRow_->isHidden() ? maps_ : QJsonObject{});
    data.insert(QStringLiteral("name"), name);
    data.insert(QStringLiteral("file_name"), fileName);
    data.insert(QStringLiteral("fields"), fields);
    bridge_.submit(paths_, {
        {QStringLiteral("action"), QStringLiteral("material_save")},
        {QStringLiteral("path"), path_},
        {QStringLiteral("revision"), revision_},
        {QStringLiteral("data"), data},
    }, [this, name, fields, maps = data.value("map_settings").toObject()](const QJsonObject &response) {
        saving_ = false;
        fileName_->setEnabled(true);
        type_->setEnabled(true);
        chooseShader_->setEnabled(true);
        save_->setEnabled(true);
        close_->setEnabled(true);
        const auto path = response.value(QStringLiteral("path")).toString();
        const auto revision = response.value(QStringLiteral("revision")).toString();
        if (!response.value(QStringLiteral("ok")).toBool() || path.isEmpty() || revision.isEmpty() ||
                (!path_.isEmpty() && path_ != path)) {
            updateMaterialPreview();
            const auto error = response.value(QStringLiteral("error")).toString();
            completeSave(error.isEmpty() ? tr("Godot did not confirm the saved material and its revision.") : error);
            return;
        }
        path_ = path;
        const auto before = revision_;
        revision_ = revision;
        originalName_ = name;
        if (!shaderRow_->isHidden()) maps_ = QJsonObject{};
        savedMaps_ = maps;
        originalType_ = currentType_;
        originalShader_ = currentShader_;
        surfaceDrafts_.clear();
        for (const QJsonValue &submitted : fields) {
            const QJsonObject entry = submitted.toObject();
            for (Field &field : fields_) {
                if (field.key == entry.value(QStringLiteral("key")).toString()) {
                    field.initial = entry.value(QStringLiteral("value"));
                    break;
                }
            }
        }
        fileName_->setText(QFileInfo(path_).completeBaseName());
        fileName_->setReadOnly(true);
        if (!procedural_) setWindowTitle(tr("Edit Material — %1").arg(name));
        status_->setText(tr("Saved %1").arg(path_));
        updateMaterialPreview();
        previewTerrain(true);
        refreshOwners();
        emit materialSaved(path_, before);
        completeSave();
    });
}

void MaterialEditorDialog::reject() {
    if (saving_ || rebuilding_) return;
    if (!editingMap_.isEmpty()) { finishMap(false); return; }
    if (procedural_) {
        procedural_->flushPaint();
        if (procedural_->isSaving()) return;
        if (hasUnsavedChanges() &&
                QMessageBox::question(this, windowTitle(), tr("Discard unsaved material and mask edits?"),
                        QMessageBox::Discard | QMessageBox::Cancel, QMessageBox::Cancel) != QMessageBox::Discard) return;
    }
    QDialog::reject();
}

void MaterialEditorDialog::closeEvent(QCloseEvent *event) {
    if (saving_ || rebuilding_) {
        event->ignore();
    } else {
        QDialog::closeEvent(event);
    }
}

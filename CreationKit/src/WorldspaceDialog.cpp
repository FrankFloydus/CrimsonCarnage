#include "WorldspaceDialog.h"

#include "EnvironmentDialog.h"
#include <QPointer>
#include "AuthoringSection.h"
#include "AuthoringSlider.h"
#include "Appearance.h"
#include "ImagePreview.h"
#include "MaterialThumbnails.h"
#include "TextureSetListModel.h"

#include <QCheckBox>
#include <QComboBox>
#include <QCompleter>
#include <QFileInfo>
#include <QFormLayout>
#include <QGridLayout>
#include <QGroupBox>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QLocale>
#include <QMenu>
#include <QMessageBox>
#include <QProgressBar>
#include <QPushButton>
#include <QRegularExpression>
#include <QSignalBlocker>
#include <QSpinBox>
#include <QVBoxLayout>

namespace {

QString estimate(qint64 bytes) {
    constexpr double mib = 1024.0 * 1024.0;
    return bytes >= mib * 1024 ? QObject::tr("%1 GiB").arg(bytes / mib / 1024, 0, 'g', 3)
                               : QObject::tr("%1 MiB").arg(bytes / mib, 0, 'g', 3);
}

QSpinBox *integerField(QFormLayout *layout, const QString &name, const QString &label, const QString &tip,
                       int minimum, int maximum, int value) {
    auto *box = new QSpinBox(layout->parentWidget());
    box->setObjectName(name);
    box->setAccessibleName(label);
    box->setLocale(QLocale::c());
    box->setRange(minimum, maximum);
    box->setValue(value);
    box->setToolTip(tip);
    const auto control = authoringSlider(box, layout->parentWidget(), {double(minimum), double(maximum), 1.0, 85});
    layout->addRow(label, control);
    layout->labelForField(control)->setToolTip(tip);
    return box;
}

QComboBox *resolutionField(QFormLayout *layout, const QString &name, const QString &label, const QString &tip,
                           std::initializer_list<int> values, int initial) {
    auto *box = new QComboBox(layout->parentWidget());
    box->setObjectName(name);
    box->setToolTip(tip);
    for (int n : values) {
        box->addItem(QObject::tr("%1 × %1").arg(n), n);
    }
    box->setCurrentIndex(box->findData(initial));
    layout->addRow(label, box);
    return box;
}

}

WorldspaceDialog::WorldspaceDialog(const WorkspacePaths &paths, const QJsonArray &levels,
                                   const QJsonArray &materials, QWidget *parent)
    : QDialog(parent, Qt::Window), paths_(paths) {
    paths_.bridge = QFileInfo(paths_.bridge).absolutePath() + QStringLiteral("/region_store.gd");
    setObjectName(QStringLiteral("worldspaceManager"));
    setWindowTitle(levels.isEmpty() ? tr("New Worldspace") : tr("Worldspaces"));
    auto *outer = new QVBoxLayout(this);
    form_ = new QWidget(this);
    auto *body = new QHBoxLayout(form_);
    body->setContentsMargins(0, 0, 0, 0);
    if (!levels.isEmpty()) {
        auto *saved = new QGroupBox(tr("Worldspaces"), form_);
        auto *savedLayout = new QVBoxLayout(saved);
        auto *filter = new QLineEdit(saved);
        filter->setPlaceholderText(tr("Filter worldspaces"));
        filter->setClearButtonEnabled(true);
        filter->setToolTip(tr("Find a saved worldspace by name. Leave blank to list all worlds."));
        auto *worlds = new QListWidget(saved);
        worlds->setObjectName(QStringLiteral("savedWorldspaces"));
        worlds->setToolTip(tr("Double-click a saved worldspace to open its map in Cell View."));
        worlds->setMinimumWidth(140);
        for (const auto &item : levels) {
            const auto entry = item.toObject();
            auto *world = new QListWidgetItem(entry.value(QStringLiteral("name")).toString(), worlds);
            world->setData(Qt::UserRole, entry.value(QStringLiteral("path")).toString());
        }
        worlds->setCurrentRow(0);
        auto *open = new QPushButton(tr("Open Cell View"), saved);
        open->setAutoDefault(false);
        open->setToolTip(worlds->toolTip());
        savedLayout->addWidget(filter);
        savedLayout->addWidget(worlds);
        savedLayout->addWidget(open);
        connect(filter, &QLineEdit::textChanged, this, [worlds, open](const QString &text) {
            int first = -1;
            for (int i = 0; i < worlds->count(); ++i) {
                auto *item = worlds->item(i);
                item->setHidden(!item->text().contains(text.trimmed(), Qt::CaseInsensitive));
                if (!item->isHidden() && first < 0) {
                    first = i;
                }
            }
            worlds->setCurrentRow(first);
            open->setEnabled(first >= 0);
        });
        connect(worlds, &QListWidget::itemActivated, open, &QPushButton::click);
        connect(open, &QPushButton::clicked, this, [this, worlds] {
            if (worlds->currentItem() && openWorld) {
                openWorld(worlds->currentItem()->data(Qt::UserRole).toString());
            }
        });
        body->addWidget(saved, 1);
    }

    auto *layout = new QGridLayout;
    body->addLayout(layout, 4);
    auto *identity = new QGroupBox(tr("New Worldspace"), form_);
    auto *identityForm = new QFormLayout(identity);
    name_ = new QLineEdit(identity);
    name_->setObjectName(QStringLiteral("worldName"));
    name_->setMaxLength(128);
    name_->setPlaceholderText(tr("Enter a world name"));
    name_->setToolTip(tr("Display name in the worldspace list and Cell View. Required, up to 128 characters."));
    id_ = new QLineEdit(identity);
    id_->setObjectName(QStringLiteral("worldId"));
    id_->setMaxLength(48);
    id_->setPlaceholderText(tr("Generated from the name"));
    id_->setToolTip(tr("Unique scene and storage ID. Start with a lowercase letter, then use lowercase letters, digits or underscores. Maximum 48 characters."));
    identityForm->addRow(tr("Name"), name_);
    identityForm->addRow(tr("Worldspace ID"), id_);
    auto *skyRow = new QHBoxLayout;
    environment_ = new QComboBox(identity);
    environment_->setObjectName("worldEnvironment");
    environment_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    environment_->setMinimumContentsLength(10);
    environment_->setToolTip(tr("Choose a shared sky, lighting, clock and climate profile. World Default uses the original clear sky at 11:00."));
    auto *editSky = new QPushButton(tr("Edit…"), identity);
    auto *newSky = new QPushButton(tr("New…"), identity);
    editSky->setAutoDefault(false);
    newSky->setAutoDefault(false);
    editSky->setEnabled(false);
    editSky->setToolTip(tr("Edit the selected shared Environment. Saving it also changes other worlds using that profile."));
    newSky->setToolTip(tr("Create an Environment and select it for the new world."));
    connect(environment_, &QComboBox::currentIndexChanged, this, [editSky](int index) { editSky->setEnabled(index > 0); });
    const auto openSky = [this, paths](const QString &path) {
        if (environmentEditor_ && !environmentEditor_->close()) return;
        auto *dialog = new EnvironmentDialog(paths, path, this);
        environmentEditor_ = dialog;
        dialog->assignmentFinished = assignmentFinished;
        dialog->setAttribute(Qt::WA_DeleteOnClose);
        dialog->canAssign = canAssign;
        dialog->published = [owner = QPointer<WorldspaceDialog>(this), dialog, refresh = environmentSaved](const QString &saved) {
            if (owner && !owner->publishing()) {
                auto *box = owner->environment_;
                int i = box->findData(saved);
                if (i < 0) {
                    i = box->count();
                    box->addItem(dialog->recordName(), saved);
                } else {
                    box->setItemText(i, dialog->recordName());
                }
                box->setCurrentIndex(i);
            }
            if (refresh) refresh(saved);
        };
        dialog->show();
    };
    connect(editSky, &QPushButton::clicked, this, [this, openSky] { openSky(environment_->currentData().toString()); });
    connect(newSky, &QPushButton::clicked, this, [openSky] { openSky({}); });
    skyRow->addWidget(environment_, 1);
    skyRow->addWidget(editSky);
    skyRow->addWidget(newSky);
    identityForm->addRow(tr("Environment"), skyRow);
    setEnvironments({});
    layout->addWidget(identity, 0, 0, 1, 2);

    auto *geometry = new QWidget(form_);
    auto *geometryLayout = new QVBoxLayout(geometry);
    geometryLayout->setContentsMargins(0, 0, 4, 0);
    auto *grid = new QGroupBox(tr("Cell Coordinates"), geometry);
    auto *fields = new QFormLayout(grid);
    auto *extent = new QComboBox(grid);
    extent->setObjectName(QStringLiteral("worldExtent"));
    extent->addItems({tr("2 × 2 cells"), tr("8 × 8 cells"), tr("64 × 56 cells"), tr("Custom")});
    extent->setToolTip(tr("Choose a cell count. The default 2 × 2 grid creates four cells. Custom keeps your current values."));
    fields->addRow(tr("Grid"), extent);
    cellsX_ = integerField(fields, QStringLiteral("worldCellsX"), tr("Cells X"),
            tr("Whole cells from west to east. The default is two. A world supports up to 16,384 cells in 256 regions."), 1, 2048, 2);
    cellsZ_ = integerField(fields, QStringLiteral("worldCellsZ"), tr("Cells Z"),
            tr("Whole cells from north to south. The default is two. A world supports up to 16,384 cells in 256 regions."), 1, 2048, 2);
    cellSize_ = integerField(fields, QStringLiteral("worldCellSize"), tr("Cell size (m)"),
            tr("Width and depth of one cell in metres. The default 125 m gives eight cells per kilometre."), 8, 2048, 125);
    auto *advanced = new QWidget(grid);
    auto *advancedFields = new QFormLayout(advanced);
    advancedFields->setContentsMargins(6, 0, 0, 0);
    advancedFields->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    regionSize_ = integerField(advancedFields, QStringLiteral("worldRegionSize"), tr("Region edge"),
            tr("Cells per side of a streaming region. The default groups up to 8 × 8 cells and trims edge regions to fit."), 1, 8, 8);
    center_ = new QCheckBox(tr("Center grid on world origin"), advanced);
    center_->setChecked(true);
    center_->setToolTip(tr("Set the first cell corner to center the world on X/Z zero, rounded to whole metres. Clear for a manual origin."));
    advancedFields->addRow(center_);
    originX_ = integerField(advancedFields, QStringLiteral("worldOriginX"), tr("Origin X (m)"),
            tr("Western edge in metres. Clear Center grid to edit this value."), -1000000, 1000000, 0);
    originZ_ = integerField(advancedFields, QStringLiteral("worldOriginZ"), tr("Origin Z (m)"),
            tr("Northern edge in metres. Clear Center grid to edit this value."), -1000000, 1000000, 0);
    dimensions_ = new QLabel(grid);
    dimensions_->setTextFormat(Qt::PlainText);
    dimensions_->setWordWrap(true);
    fields->addRow(dimensions_);
    fields->addRow(authoringSection(advanced, "worldGridOptions", tr("Origin and streaming"),
            tr("Set the first cell's position and how many cells load together. The default grid is centered.")));
    fields->addRow(advanced);
    geometryLayout->addWidget(grid);
    layout->setColumnStretch(0, 1);
    layout->setColumnStretch(1, 1);

    auto *quality = new QGroupBox(tr("Terrain Quality"), geometry);
    auto *precision = new QFormLayout(quality);
    auto *preset = new QComboBox(quality);
    preset->setObjectName(QStringLiteral("worldQuality"));
    preset->addItems({tr("Draft"), tr("Standard"), tr("High"), tr("Ultra Paint"), tr("Custom")});
    preset->setCurrentIndex(2);
    preset->setToolTip(tr("Choose sculpt and paint resolution per cell. High starts with 510 segments and 1,024 paint samples. Custom keeps the current settings."));
    precision->addRow(tr("Preset"), preset);
    sculpt_ = resolutionField(precision, QStringLiteral("worldSculpt"), tr("Sculpt"),
            tr("Height segments per side of a cell. The default 510 gives 511 vertices along each side."), {63, 127, 254, 255, 510}, 510);
    paint_ = resolutionField(precision, QStringLiteral("worldPaint"), tr("Paint"),
            tr("Paint mask intervals per side of a cell. The default 1,024 controls material edges independently of the mesh."), {128, 256, 512, 1024, 2048}, 1024);
    density_ = new QLabel(quality);
    density_->setWordWrap(true);
    precision->addRow(density_);
    geometryLayout->addWidget(quality);
    geometryLayout->addStretch();
    auto *geometryScroll = authoringScrollArea(geometry);
    geometryScroll->setObjectName("worldGridScroll");
    geometryScroll->setMinimumSize(293, 240);
    layout->addWidget(geometryScroll, 1, 0);

    auto *palette = new QGroupBox(tr("Landscape Materials"), form_);
    auto *paletteLayout = new QVBoxLayout(palette);
    auto *layers = new QFormLayout;
    layers->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    paletteLayout->addLayout(layers);
    base_ = new QComboBox(palette);
    base_->setObjectName(QStringLiteral("worldBaseMaterial"));
    base_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    base_->setMinimumContentsLength(12);
    base_->setEditable(true);
    base_->setInsertPolicy(QComboBox::NoInsert);
    base_->completer()->setCaseSensitivity(Qt::CaseInsensitive);
    base_->completer()->setFilterMode(Qt::MatchContains);
    base_->lineEdit()->setClearButtonEnabled(true);
    base_->setToolTip(tr("Choose the base Texture Set for all cells. Click the image icon to inspect its albedo."));
    previewBase_ = base_->lineEdit()->addAction(Appearance::recordIcon("Image"), QLineEdit::TrailingPosition);
    previewBase_->setObjectName("worldPreviewBase");
    previewBase_->setText(tr("Preview Base Albedo"));
    previewBase_->setToolTip(tr("Preview the base texture without changing the worldspace."));
    connect(previewBase_, &QAction::triggered, this, [this] {
        previewTexture(base_->findData(baseMaterial()));
    });
    connect(&MaterialThumbnails::instance(), &MaterialThumbnails::ready, this, [this](const QString &path) {
        if (pendingPreview_ == path && isVisible()) {
            previewTexture(base_->findData(path));
        }
    });
    paintFilter_ = new QLineEdit(palette);
    paintFilter_->setObjectName(QStringLiteral("worldPaintFilter"));
    paintFilter_->setPlaceholderText(tr("Filter paint materials"));
    paintFilter_->setClearButtonEnabled(true);
    paintFilter_->setToolTip(tr("Find paint materials by name. Clearing the filter shows all layers and keeps the selected materials."));
    materials_ = new QListWidget(palette);
    materials_->setObjectName(QStringLiteral("worldPaintMaterials"));
    materials_->setToolTip(tr("Check up to three paint textures. Leave all unchecked to use just the base. Right-click a row to preview its albedo."));
    materials_->setContextMenuPolicy(Qt::CustomContextMenu);
    connect(materials_, &QListWidget::customContextMenuRequested, this, [this](const QPoint &point) {
        const auto *item = materials_->itemAt(point);
        if (!item) {
            return;
        }
        const auto path = item->data(Qt::UserRole).toString();
        auto *menu = new QMenu(materials_);
        connect(menu, &QMenu::aboutToHide, menu, &QObject::deleteLater);
        auto *preview = menu->addAction(Appearance::recordIcon("Image"), tr("Preview Albedo"));
        preview->setObjectName("worldPreviewPaint");
        connect(preview, &QAction::triggered, this, [this, path] { previewTexture(base_->findData(path)); });
        menu->popup(materials_->viewport()->mapToGlobal(point));
    });
    materials_->setSizePolicy(QSizePolicy::Expanding, QSizePolicy::Expanding);
    materials_->setUniformItemSizes(true);
    layers->addRow(tr("Base Texture Set"), base_);
    paintCount_ = new QLabel(palette);
    paintCount_->setBuddy(paintFilter_);
    paintCount_->setToolTip(materials_->toolTip());
    layers->addRow(paintCount_, paintFilter_);
    paletteLayout->addWidget(materials_, 1);
    layout->addWidget(palette, 1, 1);
    layout->setRowStretch(1, 1);
    outer->addWidget(form_, 1);

    progress_ = new QProgressBar(this);
    progress_->setRange(0, 0);
    progress_->hide();
    outer->addWidget(progress_);
    auto *actions = new QHBoxLayout;
    status_ = new QLabel(this);
    status_->setObjectName("worldStatus");
    status_->setTextFormat(Qt::PlainText);
    status_->setWordWrap(true);
    status_->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
    actions->addWidget(status_, 1);
    create_ = new QPushButton(tr("Create Worldspace"), this);
    create_->setObjectName(QStringLiteral("createWorldspace"));
    create_->setAutoDefault(false);
    create_->setToolTip(tr("Save the scene and bake terrain partitions, then open the new grid in Cell View. The first world supplies a missing game launch scene."));
    cancel_ = new QPushButton(tr("Close"), this);
    cancel_->setAutoDefault(false);
    actions->addWidget(create_);
    actions->addWidget(cancel_);
    outer->addLayout(actions);

    connect(name_, &QLineEdit::textChanged, this, [this](const QString &text) {
        if (!id_->isModified() || id_->text().isEmpty()) {
            auto id = text.trimmed().toLower().normalized(QString::NormalizationForm_D);
            id.remove(QRegularExpression(QStringLiteral("\\p{Mn}")));
            id.replace(QRegularExpression(QStringLiteral("[^a-z0-9]+")), QStringLiteral("_"));
            id.remove(QRegularExpression(QStringLiteral("^[^a-z]+|_$")));
            id_->setText(id.left(48));
        }
        updateSummary();
    });
    connect(id_, &QLineEdit::textChanged, this, &WorldspaceDialog::updateSummary);
    connect(extent, &QComboBox::activated, this, [this](int index) {
        if (index >= 0 && index < 3) {
            constexpr int counts[][2] = {{2, 2}, {8, 8}, {64, 56}};
            cellsX_->setValue(counts[index][0]);
            cellsZ_->setValue(counts[index][1]);
        }
    });
    for (auto *axis : {cellsX_, cellsZ_}) {
        connect(axis, &QSpinBox::valueChanged, this, [this, extent] {
            const int x = cellsX_->value();
            const int z = cellsZ_->value();
            extent->setCurrentIndex(x == 2 && z == 2 ? 0 : x == 8 && z == 8 ? 1 : x == 64 && z == 56 ? 2 : 3);
            updateSummary();
        });
    }
    for (auto *box : {cellSize_, regionSize_}) {
        connect(box, &QSpinBox::valueChanged, this, &WorldspaceDialog::updateSummary);
    }
    for (auto *origin : {originX_, originZ_}) {
        connect(origin, &QSpinBox::valueChanged, this, [this] {
            if (!center_->isChecked()) {
                updateSummary();
            }
        });
    }
    connect(center_, &QCheckBox::toggled, this, &WorldspaceDialog::updateSummary);
    connect(preset, &QComboBox::activated, this, [this, preset](int index) {
        if (index >= 0 && index < 4) {
            constexpr int resolutions[][2] = {{127, 256}, {254, 512}, {510, 1024}, {510, 2048}};
            sculpt_->setCurrentIndex(sculpt_->findData(resolutions[index][0]));
            paint_->setCurrentIndex(paint_->findData(resolutions[index][1]));
            preset->setCurrentIndex(index);
            updateSummary();
        }
    });
    for (auto *box : {sculpt_, paint_}) {
        connect(box, &QComboBox::activated, this, [this, preset] {
            preset->setCurrentIndex(4);
            updateSummary();
        });
    }
    connect(base_, &QComboBox::currentTextChanged, this, &WorldspaceDialog::syncMaterialChoices);
    connect(base_, &QComboBox::currentIndexChanged, this, &WorldspaceDialog::syncMaterialChoices);
    connect(materials_, &QListWidget::itemChanged, this, &WorldspaceDialog::updateSummary);
    connect(paintFilter_, &QLineEdit::textChanged, this, [this](const QString &text) {
        for (int i = 0; i < materials_->count(); ++i) {
            auto *item = materials_->item(i);
            item->setHidden(!item->text().contains(text.trimmed(), Qt::CaseInsensitive));
        }
    });
    connect(create_, &QPushButton::clicked, this, &WorldspaceDialog::createWorld);
    connect(cancel_, &QPushButton::clicked, this, &WorldspaceDialog::reject);
    setTextureSets(materials);
    resize(levels.isEmpty() ? 695 : 874, 590);
    name_->setFocus();
}

void WorldspaceDialog::setEnvironments(const QJsonArray &records) {
    const auto selection = environment_->currentData().toString();
    environment_->clear();
    environment_->addItem(tr("World Default"), QString{});
    for (const auto &value : records) {
        const auto row = value.toObject();
        environment_->addItem(row.value("name").toString(), row.value("path").toString());
    }
    environment_->setCurrentIndex(qMax(0, environment_->findData(selection)));
}

void WorldspaceDialog::setTextureSets(const QJsonArray &materials) {
    const auto selected = baseMaterial();
    const auto paint = paintMaterials();
    const auto filter = paintFilter_->text().trimmed();
    const QSignalBlocker blockBase(base_);
    const QSignalBlocker blockPaint(materials_);
    base_->setModel(new TextureSetListModel(materials, base_));
    if (auto *view = qobject_cast<QListView *>(base_->view())) {
        view->setUniformItemSizes(true);
    }
    baseRow_ = -1;
    materials_->clear();
    for (const auto &value : materials) {
        const auto row = value.toObject();
        const auto name = row.value("name").toString();
        const auto path = row.value("path").toString();
        auto *item = new QListWidgetItem(name);
        item->setData(Qt::UserRole, path);
        item->setCheckState(paint.contains(path) ? Qt::Checked : Qt::Unchecked);
        materials_->addItem(item);
        if (!filter.isEmpty()) {
            item->setHidden(!name.contains(filter, Qt::CaseInsensitive));
        }
    }
    base_->setCurrentIndex(selected.isEmpty() ? -1 : base_->findData(selected));
    base_->lineEdit()->setPlaceholderText(materials.isEmpty() ? tr("No Texture Sets available") : tr("Choose a Texture Set…"));
    base_->setEnabled(!materials.isEmpty());
    paintFilter_->setEnabled(!materials.isEmpty());
    materials_->setEnabled(!materials.isEmpty());
    const int rowHeight = qMax(materials_->fontMetrics().height(), materials_->sizeHintForRow(0));
    materials_->setMinimumHeight(6 * rowHeight + 2 * materials_->frameWidth());
    syncMaterialChoices();
}

QString WorldspaceDialog::baseMaterial() const {
    // Typing in the search field can leave a stale current index.
    const int selected = base_->currentIndex();
    if (selected >= 0 && base_->itemText(selected) == base_->currentText()) {
        return base_->currentData().toString();
    }
    return base_->itemData(base_->findText(base_->currentText(), Qt::MatchFixedString)).toString();
}

void WorldspaceDialog::previewTexture(int index) {
    pendingPreview_.clear();
    if (index < 0) {
        return;
    }
    const auto path = base_->itemData(index).toString();
    auto &service = MaterialThumbnails::instance();
    const auto material = service.lookup(path);
    if (material.isEmpty() && service.configured()) {
        pendingPreview_ = path;
        service.request(path);
        return;
    }
    ImagePreview::openWindow(this, tr("%1 - Albedo").arg(base_->itemText(index)), paths_.project,
                             material.value("albedo").toString(), service.baseColor(material.value("albedo_color").toArray()));
}

void WorldspaceDialog::syncMaterialChoices() {
    const QString effectiveBase = baseMaterial();
    previewBase_->setVisible(!effectiveBase.isEmpty());
    const QSignalBlocker block(materials_);
    const int next = effectiveBase.isEmpty() ? -1 : base_->currentData() == effectiveBase ?
                     base_->currentIndex() : base_->findData(effectiveBase);
    if (next != baseRow_) {
        if (auto *prior = materials_->item(baseRow_)) {
            prior->setFlags(prior->flags() | Qt::ItemIsEnabled);
            prior->setToolTip({});
        }
        baseRow_ = next;
        if (auto *item = materials_->item(baseRow_)) {
            item->setFlags(item->flags() & ~Qt::ItemIsEnabled);
            item->setToolTip(tr("This texture set already covers the entire terrain as the base."));
            item->setCheckState(Qt::Unchecked);
        }
    }
    updateSummary();
}

QJsonArray WorldspaceDialog::paintMaterials() const {
    QJsonArray rows;
    for (int i = 0; i < materials_->count(); ++i) {
        const auto *item = materials_->item(i);
        if (item->checkState() == Qt::Checked) {
            rows.append(item->data(Qt::UserRole).toString());
        }
    }
    return rows;
}

void WorldspaceDialog::updateSummary() {
    const int x = cellsX_->value();
    const int z = cellsZ_->value();
    const int edge = regionSize_->value();
    const int regions = ((x + edge - 1) / edge) * ((z + edge - 1) / edge);
    const int width = x * cellSize_->value();
    const int depth = z * cellSize_->value();
    const int sculpt = sculpt_->currentData().toInt();
    const int paint = paint_->currentData().toInt();
    const auto masks = paintMaterials();
    const bool automatic = center_->isChecked();
    for (auto *origin : {originX_, originZ_}) {
        origin->parentWidget()->setEnabled(!automatic);
    }
    if (automatic) {
        originX_->setValue(-width / 2);
        originZ_->setValue(-depth / 2);
    }
    dimensions_->setText(tr("%1 × %2 km   ·   %3 km²\nCells   %4   ·   Streaming regions   %5")
            .arg(width / 1000.0).arg(depth / 1000.0).arg(double(width) * depth / 1000000.0)
            .arg(x * z).arg(regions));
    density_->setText(tr("Sculpt every %1 cm   ·   Paint every %2 cm")
            .arg(cellSize_->value() * 100.0 / sculpt, 0, 'g', 4).arg(cellSize_->value() * 100.0 / paint, 0, 'g', 4));
    const auto samples = [](int cells, int intervals) { return qint64(cells) * intervals + 1; };
    const qint64 heightBytes = samples(x, sculpt) * samples(z, sculpt) * 4;
    const qint64 regionBytes = samples(qMin(edge, x), sculpt) * samples(qMin(edge, z), sculpt) * 4;
    const qint64 paintBytes = samples(x, paint) * samples(z, paint);
    dimensions_->setToolTip(tr("Estimated raw data before compression\nHeightfield   %1\nLargest region   %2\nOne full paint mask   %3")
            .arg(estimate(heightBytes), estimate(regionBytes), estimate(paintBytes)));
    paintCount_->setText(tr("Paint (%1/3)").arg(masks.size()));

    static const QRegularExpression validId(QStringLiteral("^[a-z][a-z0-9_]{0,47}$"));
    QString error;
    if (base_->count() == 0) {
        error = tr("Create and save a Texture Set in the Object Window first.");
    } else if (name_->text().trimmed().isEmpty()) {
        error = tr("Enter a world name.");
    } else if (!validId.match(id_->text()).hasMatch()) {
        error = tr("Use a unique ID starting with a lowercase letter, followed by lowercase letters, digits or underscores.");
    } else if (x * z > 16384 || regions > 256) {
        error = tr("Reduce the grid or increase the region edge. The maximum is 16,384 cells across 256 streaming regions.");
    } else if (originX_->value() + width > 1000000 || originZ_->value() + depth > 1000000) {
        error = tr("Keep the full world within one million metres of zero on each axis.");
    } else if (baseMaterial().isEmpty()) {
        error = tr("Choose a base Texture Set from the list.");
    } else if (masks.size() > 3) {
        error = tr("Check up to three paint materials in addition to the base.");
    }
    create_->setEnabled(!publishing_ && error.isEmpty());
    if (!publishing_) {
        status_->setText(error);
    }
}

void WorldspaceDialog::createWorld() {
    if (publishing() || !create_->isEnabled() || (environmentEditor_ && !environmentEditor_->close())) {
        return;
    }
    const QJsonObject request{
        {QStringLiteral("action"), QStringLiteral("create_worldspace")},
        {QStringLiteral("id"), id_->text()}, {QStringLiteral("name"), name_->text().trimmed()},
        {QStringLiteral("cells_x"), cellsX_->value()}, {QStringLiteral("cells_z"), cellsZ_->value()},
        {QStringLiteral("cell_size"), cellSize_->value()}, {QStringLiteral("region_size"), regionSize_->value()},
        {QStringLiteral("origin_x"), originX_->value()}, {QStringLiteral("origin_z"), originZ_->value()},
        {QStringLiteral("sculpt_resolution"), sculpt_->currentData().toInt()},
        {QStringLiteral("paint_resolution"), paint_->currentData().toInt()},
        {QStringLiteral("environment"), environment_->currentData().toString()},
        {QStringLiteral("material"), baseMaterial()},
        {QStringLiteral("materials"), paintMaterials()}
    };
    publishing_ = true;
    create_->setEnabled(false);
    cancel_->setEnabled(false);
    form_->setEnabled(false);
    status_->setText(tr("Baking %1…").arg(name_->text().trimmed()));
    progress_->show();
    bridge_.submit(paths_, request, [this](const QJsonObject &response) { finish(response); });
}

void WorldspaceDialog::finish(const QJsonObject &response) {
    publishing_ = false;
    progress_->hide();
    form_->setEnabled(true);
    cancel_->setEnabled(true);
    updateSummary();
    const auto level = response.value(QStringLiteral("level")).toString();
    if (!response.value(QStringLiteral("ok")).toBool() || level.isEmpty()) {
        status_->setText(response.value(QStringLiteral("error")).toString(tr("The world could not be created.")));
        return;
    }
    const auto warning = response.value(QStringLiteral("warning")).toString();
    if (!warning.isEmpty()) {
        QMessageBox::warning(this, tr("Worldspace Saved"), warning);
    }
    if (openWorld) {
        openWorld(level);
    }
    accept();
}

void WorldspaceDialog::reject() {
    if (!publishing() && (!environmentEditor_ || environmentEditor_->close())) {
        QDialog::reject();
    }
}

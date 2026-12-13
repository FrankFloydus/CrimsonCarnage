#include "CellView.h"

#include "AuthoringSection.h"

#include <QBitArray>
#include <QComboBox>
#include <QFileInfo>
#include <QHeaderView>
#include <QHBoxLayout>
#include <QInputDialog>
#include <QIntValidator>
#include <QJsonArray>
#include <QKeyEvent>
#include <QLabel>
#include <QLineEdit>
#include <QLocale>
#include <QMenu>
#include <QMouseEvent>
#include <QPolygonF>
#include <QPushButton>
#include <QSignalBlocker>
#include <QSplitter>
#include <QTabWidget>
#include <QTableWidget>
#include <QVBoxLayout>

#include <algorithm>
#include <limits>
#include <utility>

namespace {

enum CellColumn { Cell, Name, CentreX, CentreZ, Regions };
constexpr int cellIndexRole = Qt::UserRole;
constexpr int cellRectRole = Qt::UserRole + 2;
constexpr int cellSizeRole = Qt::UserRole + 1;
constexpr int hasRegionsRole = Qt::UserRole + 1;

class CellItem final : public QTableWidgetItem {
public:
    using QTableWidgetItem::QTableWidgetItem;
    bool operator<(const QTableWidgetItem &other) const override {
        const auto left = data(cellIndexRole).toPoint();
        const auto right = other.data(cellIndexRole).toPoint();
        return left.x() == right.x() ? left.y() < right.y() : left.x() < right.x();
    }
};

QTableWidget *makeTable(const QStringList &labels, const QStringList &tips, const QList<int> &widths, QWidget *parent) {
    auto *table = new QTableWidget(0, labels.size(), parent);
    table->setHorizontalHeaderLabels(labels);
    table->setSelectionBehavior(QAbstractItemView::SelectRows);
    table->setSelectionMode(QAbstractItemView::SingleSelection);
    table->setEditTriggers(QAbstractItemView::NoEditTriggers);
    table->setAlternatingRowColors(true);
    table->verticalHeader()->hide();
    table->verticalHeader()->setDefaultSectionSize(table->fontMetrics().height() + 4);
    table->setHorizontalScrollMode(QAbstractItemView::ScrollPerPixel);
    authoringColumns(table->horizontalHeader(), widths);
    table->setSortingEnabled(true);
    for (qsizetype column = 0; column < tips.size(); ++column) {
        table->horizontalHeaderItem(column)->setToolTip(tips.at(column));
    }
    return table;
}

void addRow(QTableWidget &table, const QVariantList &values, bool cell = false) {
    const int row = table.rowCount();
    table.insertRow(row);
    for (qsizetype column = 0; column < values.size(); ++column) {
        auto *item = cell && column == Cell ? new CellItem : new QTableWidgetItem;
        item->setData(Qt::DisplayRole, values.at(column));
        item->setToolTip(item->text());
        table.setItem(row, column, item);
    }
}

}

CellView::CellView(const WorkspacePaths &paths, QWidget *parent, const QString &level) : QDialog(parent, Qt::Window), paths_(paths) {
    paths_.bridge = QFileInfo(paths_.bridge).absolutePath() + QStringLiteral("/region_store.gd");
    setWindowTitle(tr("Cell View"));
    resize(1024, 600);
    auto *layout = new QVBoxLayout(this);
    auto *chooser = new QHBoxLayout;
    auto *label = new QLabel(tr("Worldspace"), this);
    level_ = new QComboBox(this);
    label->setBuddy(level_);
    level_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    level_->setMinimumContentsLength(12);
    level_->setToolTip(tr("Choose a worldspace to browse its terrain cells, textures and regions."));
    refresh_ = new QPushButton(tr("Refresh"), this);
    refresh_->setAutoDefault(false);
    refresh_->setToolTip(tr("Reload worldspaces, cells, relief, terrain layers and regions from the saved project."));
    chooser->addWidget(label);
    chooser->addWidget(level_, 1);
    auto *create = new QPushButton(tr("New Worldspace..."), this);
    create->setAutoDefault(false);
    create->setToolTip(tr("Create a new terrain grid with its own cell size, sculpting precision and material palette."));
    connect(create, &QPushButton::clicked, this, [this] {
        if (createWorld) {
            createWorld();
        }
    });
    chooser->addWidget(create);
    chooser->addWidget(refresh_);
    layout->addLayout(chooser);

    tabs_ = new QTabWidget(this);
    auto *cellPage = new QWidget(tabs_);
    auto *cellLayout = new QVBoxLayout(cellPage);
    auto *coordinates = new QHBoxLayout;
    const auto coordinateField = [cellPage, coordinates](const QString &labelText, const QString &name, const QString &help) {
        auto *label = new QLabel(labelText, cellPage);
        auto *input = new QLineEdit(cellPage);
        input->setObjectName(name);
        input->setToolTip(help);
        input->setMaximumWidth(105);
        auto *validator = new QIntValidator(std::numeric_limits<int>::min(), std::numeric_limits<int>::max(), input);
        QLocale locale = QLocale::c();
        locale.setNumberOptions(QLocale::RejectGroupSeparator);
        validator->setLocale(locale);
        input->setValidator(validator);
        label->setBuddy(input);
        label->setToolTip(help);
        coordinates->addWidget(label);
        coordinates->addWidget(input);
        return input;
    };
    cellX_ = coordinateField(tr("Cell X"), QStringLiteral("cellCoordinateX"),
            tr("X index from the Cell column. Use a whole number in the selected level's grid."));
    cellZ_ = coordinateField(tr("Cell Z"), QStringLiteral("cellCoordinateZ"),
            tr("Z index from the Cell column. Use a whole number in the selected level's grid."));
    go_ = new QPushButton(tr("Go To"), cellPage);
    go_->setObjectName(QStringLiteral("goToCell"));
    go_->setAutoDefault(false);
    go_->setToolTip(tr("Open the exact authored cell with these X/Z indices in the 3D Render Window."));
    go_->setEnabled(false);
    coordinates->addWidget(go_);
    coordinates->addStretch();
    selectionCount_ = new QLabel(cellPage);
    selectionCount_->setToolTip(tr("Selected cells in this worldspace. Double-click a cell to open it in 3D."));
    coordinates->addWidget(selectionCount_);
    auto *fit = new QPushButton(tr("Fit Map"), cellPage);
    fit->setAutoDefault(false);
    fit->setToolTip(tr("Show the full terrain grid and reset the zoom."));
    coordinates->addWidget(fit);
    cellLayout->addLayout(coordinates);
    auto *splitter = new QSplitter(Qt::Horizontal, cellPage);
    splitter->setChildrenCollapsible(false);
    map_ = new CellMap(splitter);
    map_->changeSelection = [this](CellSelection selection) { applySelection(std::move(selection)); };
    connect(fit, &QPushButton::clicked, map_, &CellMap::fitMap);
    // The map stores stable insertion indices. Sorting the table moves its rows.
    map_->choose = [this](int index, bool open) {
        const auto *cell = mapItems_.value(index);
        if (!cell) {
            return;
        }
        const int row = cell->row();
        selectRow(row);
        if (open) {
            focusCell(row);
        }
    };
    map_->context = [this](int index, const QPoint &global) {
        if (const auto *cell = mapItems_.value(index)) {
            showCellMenu(cell->row(), global);
        }
    };
    auto *details = new QSplitter(Qt::Vertical, splitter);
    details->setChildrenCollapsible(false);
    details->setMinimumWidth(330);
    cells_ = makeTable({tr("Cell"), tr("Name"), tr("X (m)"), tr("Z (m)"), tr("Regions")},
                       {tr("Streaming grid coordinates."), tr("Right-click to rename a cell on levels with a region map."), tr("World X coordinate of the cell centre in metres."),
                        tr("World Z coordinate of the cell centre in metres."), tr("Regions with at least one area intersecting this cell.")},
                       {70, 125, 70, 70, 145}, details);
    cells_->setObjectName(QStringLiteral("streamingCells"));
    cells_->setSelectionMode(QAbstractItemView::ExtendedSelection);
    map_->installEventFilter(this);
    cells_->installEventFilter(this);
    cells_->viewport()->installEventFilter(this);
    cells_->setContextMenuPolicy(Qt::CustomContextMenu);
    cells_->setToolTip(tr("Shift-click toggles a cell. Shift-drag adds and Alt-drag removes rows. "
                         "Ctrl+A selects all, Ctrl+I inverts and Esc clears. Press F to frame the selection or double-click to open one cell in 3D."));
    auto *layerPanel = new QWidget(details);
    auto *layerLayout = new QVBoxLayout(layerPanel);
    layerLayout->setContentsMargins(0, 4, 0, 0);
    layerStatus_ = new QLabel(tr("Select a cell to see its terrain layers."), layerPanel);
    layerStatus_->setTextFormat(Qt::PlainText);
    layerStatus_->setWordWrap(true);
    layers_ = makeTable({tr("Use"), tr("Target"), tr("Material")},
                       {tr("Base covers the ground. Generated comes from region rules. Painted has coverage here. Palette only has none."),
                        tr("Stable target key on this terrain."), tr("Shared material assigned to this target.")}, {110, 125, 245}, layerPanel);
    layers_->setObjectName(QStringLiteral("terrainLayers"));
    layerLayout->addWidget(layers_, 1);
    openMaterial_ = new QPushButton(tr("Open Material"), layerPanel);
    openMaterial_->setObjectName(QStringLiteral("openTerrainMaterial"));
    openMaterial_->setAutoDefault(false);
    openMaterial_->setEnabled(false);
    openMaterial_->setToolTip(tr("Edit the shared Texture Set on this target. Change generated assignments in Regions."));
    auto *materialActions = new QHBoxLayout;
    materialActions->addWidget(layerStatus_, 1);
    materialActions->addWidget(openMaterial_);
    layerLayout->addLayout(materialActions);
    details->setSizes({285, 185});
    splitter->setSizes({490, 510});
    cellLayout->addWidget(splitter);
    auto *regionPage = new QWidget(tabs_);
    auto *regionLayout = new QVBoxLayout(regionPage);
    regions_ = makeTable({tr("Region"), tr("Areas"), tr("Texture rules"), tr("Climate"), tr("Weather")},
                         {tr("Saved region name and color."), tr("Number of polygons sharing these settings."),
                          tr("Number of landscape texture rules enabled for generation."),
                          tr("Climate for local seasonal or monthly simulation."), tr("Fixed or fallback Weather preset.")},
                         {180, 78, 115, 160, 160}, regionPage);
    regions_->setObjectName("cellRegions");
    regions_->setToolTip(tr("Double-click a region to select it in the Regions map."));
    regionLayout->addWidget(regions_, 1);
    auto *openRegions = new QPushButton(tr("Edit Regions…"), regionPage);
    openRegions->setAutoDefault(false);
    openRegions->setToolTip(tr("Open this worldspace in Regions to create a region or edit the selected one."));
    regionLayout->addWidget(openRegions, 0, Qt::AlignRight);
    tabs_->addTab(cellPage, tr("Cells"));
    tabs_->addTab(regionPage, tr("Regions"));
    layout->addWidget(tabs_, 1);
    status_ = new QLabel(tr("Reading levels…"), this);
    status_->setWordWrap(true);
    layout->addWidget(status_);
    refresh_->setEnabled(false);

    connect(level_, &QComboBox::currentIndexChanged, this, [this] { readLevel(); });
    connect(refresh_, &QPushButton::clicked, this, [this] { reloadWorlds(level_->currentData().toString()); });
    layerDelay_.setSingleShot(true);
    layerDelay_.setInterval(120);
    connect(&layerDelay_, &QTimer::timeout, this, &CellView::readLayers);
    connect(cells_, &QTableWidget::itemSelectionChanged, this, &CellView::syncFromTable);
    connect(cells_, &QTableWidget::currentCellChanged, this, [this](int row, int, int previous) {
        // Ctrl+arrows move the keyboard cursor independently of row selection.
        // Only a selected cell can become the inspector's current cell.
        if (row != previous) {
            promoteSelectedRow(row);
        }
    });
    connect(layers_, &QTableWidget::currentCellChanged, this, [this] {
        openMaterial_->setEnabled(selectedLayer().value(QStringLiteral("editable")).toBool());
    });
    connect(layers_, &QTableWidget::cellActivated, this, &CellView::openLayer);
    connect(openMaterial_, &QPushButton::clicked, this, &CellView::openLayer);
    connect(cells_, &QTableWidget::cellDoubleClicked, this, [this](int row) { focusCell(row); });
    connect(go_, &QPushButton::clicked, this, &CellView::goToCell);
    connect(cellX_, &QLineEdit::returnPressed, go_, &QPushButton::click);
    connect(cellZ_, &QLineEdit::returnPressed, go_, &QPushButton::click);
    connect(cells_, &QTableWidget::customContextMenuRequested, this, [this](const QPoint &position) {
        const QTableWidgetItem *item = cells_->itemAt(position);
        if (!item) {
            return;
        }
        showCellMenu(item->row(), cells_->viewport()->mapToGlobal(position));
    });
    connect(regions_, &QTableWidget::cellActivated, openRegions, &QPushButton::click);
    connect(openRegions, &QPushButton::clicked, this, [this] {
        if (locateRegion) {
            const auto *item = regions_->item(regions_->currentRow(), 0);
            locateRegion(level_->currentData().toString(), item ? item->data(Qt::UserRole).toString() : QString{});
        }
    });
    for (auto *table : {cells_, layers_, regions_}) {
        restoreAuthoringColumns(table->objectName(), table->horizontalHeader());
    }
    reloadWorlds(level);
}

void CellView::hideEvent(QHideEvent *event) {
    for (auto *table : {cells_, layers_, regions_}) {
        saveAuthoringColumns(table->objectName(), table->horizontalHeader());
    }
    QDialog::hideEvent(event);
}

bool CellStreaming::apply(Command command, const QSet<QPoint> &cells) {
    if (command == Command::Automatic) {
        if (!isolated && pinned.isEmpty() && excluded.isEmpty()) {
            return false;
        }
        *this = {};
    } else if (command == Command::Isolate && isolated) {
        isolated.reset();
    } else if (cells.isEmpty()) {
        return false;
    } else if (command == Command::Isolate) {
        isolated = cells;
    } else if (isolated) {
        const auto count = isolated->size();
        if (command == Command::Load) {
            isolated->unite(cells);
        } else {
            isolated->subtract(cells);
        }
        return count != isolated->size();
    } else {
        const bool load = command == Command::Load;
        auto &target = load ? pinned : excluded;
        const auto count = target.size();
        (load ? excluded : pinned).subtract(cells);
        target.unite(cells);
        return count != target.size();
    }
    return true;
}

QSet<QPoint> CellStreaming::requested(QSet<QPoint> automatic) const {
    if (isolated) {
        return *isolated;
    }
    return automatic.subtract(excluded).unite(pinned);
}

void CellView::stream(CellStreaming::Command command) {
    const auto level = loadedLevel_;
    auto next = streaming_.value(level);
    if (applyStreaming && next.apply(command, map_->selection().cells) && applyStreaming(level, next)) {
        streaming_.insert(level, next);
    }
}

void CellView::focusSelection() {
    const auto &selection = map_->selection();
    if (selection.cells.isEmpty()) {
        return;
    }
    QRectF frame;
    if (selection.cells.size() > 1) {
        for (const auto &point : selection.cells) {
            frame |= mapItems_.at(map_->itemIndex(point))->data(cellRectRole).toRectF();
        }
    }
    focusCell(mapItems_.at(map_->itemIndex(selection.current))->row(), frame);
}

void CellView::selectWorld(bool invert) {
    const auto &previous = map_->selection();
    CellSelection next;
    next.current = previous.current;
    next.cells.reserve(mapItems_.size());
    for (const auto *cell : mapItems_) {
        const auto point = cell->data(cellIndexRole).toPoint();
        if (!invert || !previous.cells.contains(point)) {
            next.cells.insert(point);
        }
    }
    applySelection(std::move(next));
}

CellSelection CellView::expandedSelection() const {
    auto next = map_->selection();
    for (const auto &point : map_->selection().cells) {
        for (int z = -1; z <= 1; ++z) {
            for (int x = -1; x <= 1; ++x) {
                const auto neighbor = point + QPoint(x, z);
                if (map_->itemIndex(neighbor) >= 0) {
                    next.cells.insert(neighbor);
                }
            }
        }
    }
    return next;
}

void CellView::showCellMenu(int row, const QPoint &global) {
    selectRow(row, true);
    QMenu menu(this);
    menu.setToolTipsVisible(true);
    menu.addAction(tr("Open in 3D Render Window"), this, [this, row] { focusCell(row); })
        ->setToolTip(tr("Open the clicked cell in the 3D view."));
    menu.addAction(tr("Focus Selection\tF"), this, [this] { focusSelection(); })
        ->setToolTip(tr("Frame all selected cells in the 3D view."));
    menu.addSeparator();
    using Command = CellStreaming::Command;
    const auto policy = streaming_.value(loadedLevel_);
    const auto addCommand = [&](QString label, Command command, QString tip) {
        auto *action = menu.addAction(label, this, [this, command] { stream(command); });
        auto next = policy;
        action->setEnabled(applyStreaming && next.apply(command, map_->selection().cells));
        action->setToolTip(applyStreaming ? tip : tr("This preview does not support manual cell streaming."));
    };
    addCommand(tr("Load Selected Cells"), Command::Load, tr("Keep these cells loaded when moving away."));
    addCommand(tr("Unload Selected Cells"), Command::Unload, tr("Exclude these cells even near the camera."));
    addCommand(policy.isolated ? tr("Exit Isolation\tI") : tr("Isolate Selected Cells\tI"), Command::Isolate,
               policy.isolated ? tr("Restore the previous streaming mode and exceptions.") : tr("Load only the selected cells."));
    const auto expanded = expandedSelection();
    auto *expand = menu.addAction(tr("Expand Selection"), this, [this, expanded] { applySelection(expanded); });
    expand->setEnabled(expanded.cells.size() > map_->selection().cells.size());
    expand->setToolTip(tr("Add one ring of neighboring cells, including diagonals."));
    menu.addAction(tr("Invert Selection\tCtrl+I"), this, [this] { selectWorld(true); })
        ->setToolTip(tr("Select all unselected cells in this world and clear the others."));
    addCommand(tr("Restore Automatic Streaming"), Command::Automatic, tr("Clear all exceptions and follow the camera or orbit target."));
    if (map_->selection().cells.size() == 1 && level_->currentData(hasRegionsRole).toBool()) {
        menu.addSeparator();
        menu.addAction(tr("Rename Cell..."), this, [this, row] { renameCell(row); })
            ->setToolTip(tr("Change the name of this cell."));
    }
    menu.exec(global);
}

void CellView::setLoading(bool loading) {
    loading_ = loading;
    level_->setEnabled(!loading);
    refresh_->setEnabled(!loading);
    tabs_->setEnabled(!loading && level_->count() > 0);
    if (!loading && refreshPending_) {
        refreshPending_ = false;
        QTimer::singleShot(0, this, [this] {
            if (nextLevel_.isEmpty()) {
                refreshTerrain();
            } else {
                const auto next = nextLevel_;
                nextLevel_.clear();
                reloadWorlds(next);
            }
        });
    }
}

void CellView::refreshTerrain() {
    if (loading_) {
        refreshPending_ = true;
    } else {
        readLevel();
    }
}

void CellView::reloadWorlds(const QString &preferred) {
    if (loading_) {
        nextLevel_ = preferred;
        refreshPending_ = true;
        return;
    }
    if (!preferred.isEmpty() && preferred != loadedLevel_) {
        tabs_->setCurrentIndex(0);
    }
    setLoading(true);
    status_->setText(tr("Reading worldspaces…"));
    bridge_.submit(paths_, {{QStringLiteral("action"), QStringLiteral("cell_catalog")}}, [this, preferred](const QJsonObject &response) {
        if (!response.value(QStringLiteral("ok")).toBool()) {
            setLoading(false);
            status_->setText(response.value(QStringLiteral("error")).toString());
            return;
        }
        {
            const QSignalBlocker block(level_);
            level_->clear();
            for (const auto &value : response.value(QStringLiteral("levels")).toArray()) {
                const auto row = value.toObject();
                level_->addItem(row.value(QStringLiteral("name")).toString(), row.value(QStringLiteral("path")).toString());
                level_->setItemData(level_->count() - 1, row.value(QStringLiteral("has_regions")).toBool(), hasRegionsRole);
            }
            if (level_->count() > 0) {
                level_->setCurrentIndex(qMax(0, level_->findData(preferred)));
            }
        }
        readLevel();
    });
}

void CellView::readLevel() {
    const auto path = level_->currentData().toString();
    if (path != loadedLevel_ || path.isEmpty()) {
        const QSignalBlocker block(cells_);
        loadedLevel_.clear();
        tableAnchor_ = -1;
        selectionCount_->clear();
        mapItems_.clear();
        cells_->setRowCount(0);
        regions_->setRowCount(0);
        map_->setGrid({}, 0, {}, {}, {}, true);
        cellX_->clear();
        cellZ_->clear();
        selectCell();
        revision_.clear();
        go_->setEnabled(false);
    }
    if (path.isEmpty()) {
        setLoading(false);
        status_->setText(tr("Choose New Worldspace to create the first terrain."));
        return;
    }
    tabs_->setTabEnabled(1, level_->currentData(hasRegionsRole).toBool());
    cells_->setColumnHidden(Regions, !level_->currentData(hasRegionsRole).toBool());
    setLoading(true);
    status_->setText(tr("Reading cells…"));
    bridge_.submit(paths_, {{QStringLiteral("action"), QStringLiteral("cell_read")}, {QStringLiteral("level"), path}},
                   [this](const QJsonObject &response) {
        populate(response);
        setLoading(false);
    });
}

void CellView::populate(const QJsonObject &response) {
    if (!response.value(QStringLiteral("ok")).toBool()) {
        go_->setEnabled(cells_->rowCount() > 0);
        status_->setText(response.value(QStringLiteral("error")).toString());
        return;
    }
    revision_ = response.value(QStringLiteral("revision")).toString();
    const QSignalBlocker block(cells_);
    tableAnchor_ = -1;
    mapItems_.clear();
    cells_->setSortingEnabled(false);
    regions_->setSortingEnabled(false);
    cells_->setRowCount(0);
    regions_->setRowCount(0);
    QHash<QPoint, int> rows;
    QHash<QPoint, QString> names;
    for (const QJsonValue &value : response.value(QStringLiteral("cell_names")).toArray()) {
        const QJsonObject entry = value.toObject();
        names.insert({entry.value(QStringLiteral("x")).toInt(), entry.value(QStringLiteral("z")).toInt()}, entry.value(QStringLiteral("name")).toString());
    }
    struct Area {
        QRectF bounds;
        QPolygonF outline;
    };
    struct Boundary {
        QString name;
        QList<Area> areas;
    };
    QList<Boundary> boundaries;
    const bool unified = response.contains("unified_regions");
    const auto records = response.value(unified ? "unified_regions" : "regions").toArray();
    for (const auto &value : records) {
        const auto region = value.toObject();
        const auto name = region.value(QStringLiteral("name")).toString();
        const bool active = region.value("enabled").toBool(true);
        const bool climate = active && region.value("climate_enabled").toBool(!unified);
        const auto ruleCount = active && region.value("terrain_enabled").toBool() ? region.value("textures").toArray().size() : 0;
        auto areas = region.value("areas").toArray();
        areas.prepend(region.value("points"));
        addRow(*regions_, {active ? name : tr("%1 (off)").arg(name), int(areas.size()), int(ruleCount),
                          climate ? QFileInfo(region.value("climate").toString()).completeBaseName() : QString{},
                          climate ? QFileInfo(region.value("weather").toString()).completeBaseName() : QString{}});
        auto *item = regions_->item(regions_->rowCount() - 1, 0);
        item->setData(Qt::UserRole, region.value("id").toString());
        const QColor color(region.value("color").toString());
        if (color.isValid()) {
            item->setData(Qt::DecorationRole, color);
        }
        Boundary boundary{active ? name : item->text(), {}};
        for (const auto &area : std::as_const(areas)) {
            QPolygonF polygon;
            for (const auto &point : area.toArray()) {
                const auto pair = point.toArray();
                polygon.append({pair.at(0).toDouble(), pair.at(1).toDouble()});
            }
            if (polygon.size() >= 3) {
                boundary.areas.append({polygon.boundingRect(), polygon});
            }
        }
        boundaries.append(boundary);
    }
    regions_->setSortingEnabled(true);

    const auto grid = response.value(QStringLiteral("grid")).toObject();
    const auto origin = grid.value(QStringLiteral("origin")).toArray();
    const auto extent = grid.value(QStringLiteral("extent")).toArray();
    const auto size = grid.value(QStringLiteral("cell_size")).toInt();
    if (origin.size() != 2 || extent.size() != 2 || size <= 0) {
        cells_->setSortingEnabled(true);
        selectionCount_->clear();
        go_->setEnabled(false);
        map_->setGrid({}, 0, {}, {}, {}, true);
        selectCell();
        status_->setText(tr("This level exposes no valid streaming grid."));
        return;
    }
    for (const auto &value : grid.value(QStringLiteral("authored_cells")).toArray()) {
        const auto cell = value.toArray();
        const int x = cell.at(0).toInt();
        const int z = cell.at(1).toInt();
        const int width = qMin(size, extent.at(0).toInt() - x * size);
        const int height = qMin(size, extent.at(1).toInt() - z * size);
        if (width <= 0 || height <= 0) {
            continue;
        }
        const QRectF rect(origin.at(0).toDouble() + x * size, origin.at(1).toDouble() + z * size, width, height);
        QStringList found;
        QPolygonF cellPolygon;
        for (const auto &boundary : boundaries) {
            for (const auto &area : boundary.areas) {
                if (!area.bounds.intersects(rect)) {
                    continue;
                }
                if (cellPolygon.isEmpty()) {
                    cellPolygon = QPolygonF(rect);
                }
                if (area.outline.intersects(cellPolygon)) {
                    found.append(boundary.name);
                    break;
                }
            }
        }
        const QString name = names.value({x, z});
        addRow(*cells_, {tr("%1, %2").arg(x).arg(z), name.isEmpty() ? QStringLiteral("—") : name, qFloor(rect.center().x()),
                         qFloor(rect.center().y()), found.join(QStringLiteral(", "))}, true);
        const int row = cells_->rowCount() - 1;
        auto *cellItem = cells_->item(row, Cell);
        mapItems_.append(cellItem);
        cellItem->setData(cellSizeRole, size);
        cellItem->setData(cellRectRole, rect);
        cellItem->setData(cellIndexRole, QPoint(x, z));
        cells_->item(row, Name)->setData(Qt::UserRole, name);
        rows.insert(QPoint(x, z), row);
    }
    cells_->setSortingEnabled(true);
    go_->setEnabled(cells_->rowCount() > 0);
    const auto path = level_->currentData().toString();
    const auto png = QByteArray::fromBase64(grid.value(QStringLiteral("map_png")).toString().toLatin1());
    const QSize counts((extent.at(0).toInt() + size - 1) / size, (extent.at(1).toInt() + size - 1) / size);
    map_->setGrid(counts, grid.value(QStringLiteral("region_size")).toInt(), png.isEmpty() ? QImage() : QImage::fromData(png, "PNG"),
                  rows, names, loadedLevel_ != path);
    loadedLevel_ = path;
    auto selection = worldSelections_.value(path);
    if (!worldSelections_.contains(path) && !mapItems_.isEmpty()) {
        selection.current = mapItems_.first()->data(cellIndexRole).toPoint();
        selection.cells.insert(selection.current);
    }
    applySelection(std::move(selection), SelectionSource::Refresh);
    status_->setText(tr("%1 × %2 cells   |   %3 m per cell   |   %4 km²   |   %5 regions")
            .arg(counts.width()).arg(counts.height()).arg(size)
            .arg(extent.at(0).toDouble() * extent.at(1).toDouble() / 1e6, 0, 'g', 6).arg(regions_->rowCount()));
}

void CellView::applySelection(CellSelection selection, SelectionSource source) {
    // Keep world coordinates across sorts and refreshes. Resolve display rows only
    // when synchronizing the view, once per gesture rather than once per cell.
    const QSignalBlocker block(cells_);
    if (source == SelectionSource::Refresh) {
        selection.cells.removeIf([this](QPoint p) { return map_->itemIndex(p) < 0; });
    }
    if (!selection.cells.contains(selection.current)) {
        if (selection.cells.isEmpty()) {
            selection.current = {-1, -1};
        } else {
            selection.current = *std::min_element(selection.cells.cbegin(), selection.cells.cend(), [](QPoint a, QPoint b) {
                return a.y() == b.y() ? a.x() < b.x() : a.y() < b.y();
            });
        }
    }
    if (source != SelectionSource::Table) {
        // Resolve stable item identities into a compact mask in display order.
        QBitArray rows(cells_->rowCount());
        for (const auto &point : std::as_const(selection.cells)) {
            rows.setBit(mapItems_.at(map_->itemIndex(point))->row());
        }
        QItemSelection ranges;
        for (int i = 0; i < rows.size();) {
            if (!rows.testBit(i)) {
                ++i;
                continue;
            }
            const int start = i++;
            while (i < rows.size() && rows.testBit(i)) {
                ++i;
            }
            ranges.select(cells_->model()->index(start, Cell), cells_->model()->index(i - 1, cells_->columnCount() - 1));
        }
        cells_->selectionModel()->select(ranges, QItemSelectionModel::ClearAndSelect);
    }
    const auto *current = mapItems_.value(map_->itemIndex(selection.current));
    if (current) {
        if (cells_->currentRow() != current->row()) {
            cells_->setCurrentCell(current->row(), Cell, QItemSelectionModel::NoUpdate);
        }
        if (source != SelectionSource::Table) {
            cells_->scrollToItem(current);
        }
    } else {
        cells_->selectionModel()->clearCurrentIndex();
    }
    const bool changed = selection.current != map_->selection().current;
    worldSelections_.insert(loadedLevel_, selection);
    map_->setSelection(selection, source == SelectionSource::Table || source == SelectionSource::Navigate);
    selectionCount_->setText(tr("%1 / %2 selected").arg(selection.cells.size()).arg(mapItems_.size()));
    if (changed || source == SelectionSource::Refresh) {
        selectCell();
    }
}

void CellView::selectRow(int row, bool preserve) {
    const auto *item = cells_->item(row, Cell);
    if (!item) {
        return;
    }
    const auto point = item->data(cellIndexRole).toPoint();
    if (preserve && map_->selection().cells.contains(point)) {
        return;
    }
    applySelection({{point}, point}, SelectionSource::Navigate);
}

void CellView::promoteSelectedRow(int row) {
    const auto *item = cells_->item(row, Cell);
    if (!item) {
        return;
    }
    const auto point = item->data(cellIndexRole).toPoint();
    const auto &selection = map_->selection();
    if (selection.cells.contains(point) && (selection.current != point || cells_->currentRow() != row)) {
        applySelection({selection.cells, point}, SelectionSource::Table);
    }
}

void CellView::syncFromTable() {
    CellSelection next;
    if (const auto *current = cells_->item(cells_->currentRow(), Cell)) {
        next.current = current->data(cellIndexRole).toPoint();
    }
    const auto ranges = cells_->selectionModel()->selection();
    for (const auto &range : ranges) {
        if (range.left() == Cell) {
            for (int row = range.top(); row <= range.bottom(); ++row) {
                next.cells.insert(cells_->item(row, Cell)->data(cellIndexRole).toPoint());
            }
        }
    }
    applySelection(std::move(next), SelectionSource::Table);
}

bool CellView::eventFilter(QObject *watched, QEvent *event) {
    if ((watched == map_ || watched == cells_) && event->type() == QEvent::KeyPress) {
        const auto *key = static_cast<QKeyEvent *>(event);
        if (key->modifiers() == Qt::NoModifier && (key->key() == Qt::Key_F || key->key() == Qt::Key_I)) {
            if (!key->isAutoRepeat()) {
                if (key->key() == Qt::Key_F) {
                    focusSelection();
                } else {
                    stream(CellStreaming::Command::Isolate);
                }
            }
            return true;
        }
        if (key->key() == Qt::Key_Escape && key->modifiers() == Qt::NoModifier) {
            tableAnchor_ = -1;
            applySelection({});
            return true;
        }
        if (key->modifiers() == Qt::ControlModifier && (key->key() == Qt::Key_A || key->key() == Qt::Key_I)) {
            selectWorld(key->key() == Qt::Key_I);
            return true;
        }
    }
    if (watched != cells_->viewport()) {
        return QDialog::eventFilter(watched, event);
    }
    // Native ExtendedSelection uses Shift for a range from the previous click.
    // Match the map instead, preserving native scrolling and unmodified drags.
    if (event->type() == QEvent::MouseButtonPress) {
        const auto *mouse = static_cast<QMouseEvent *>(event);
        const int row = cells_->rowAt(mouse->pos().y());
        if (row >= 0 && mouse->button() == Qt::RightButton) {
            selectRow(row, true);
            return true;
        }
        if (row >= 0 && mouse->button() == Qt::LeftButton && (mouse->modifiers() & (Qt::ShiftModifier | Qt::AltModifier))) {
            tableAnchor_ = row;
            tableModifiers_ = mouse->modifiers();
            return true;
        }
    } else if (tableAnchor_ >= 0 && event->type() == QEvent::MouseMove) {
        return true;
    } else if (tableAnchor_ >= 0 && event->type() == QEvent::MouseButtonRelease) {
        const auto *mouse = static_cast<QMouseEvent *>(event);
        const int anchor = std::exchange(tableAnchor_, -1);
        const int end = cells_->rowAt(qBound(0, mouse->pos().y(), cells_->viewport()->height() - 1));
        if (end >= 0 && mouse->button() == Qt::LeftButton) {
            auto next = map_->selection();
            for (int row = qMin(anchor, end); row <= qMax(anchor, end); ++row) {
                const auto point = cells_->item(row, Cell)->data(cellIndexRole).toPoint();
                if (tableModifiers_.testFlag(Qt::AltModifier) || (anchor == end && next.cells.contains(point))) {
                    next.cells.remove(point);
                } else {
                    next.cells.insert(point);
                    if (row == end) {
                        next.current = point;
                    }
                }
            }
            applySelection(std::move(next), SelectionSource::Navigate);
        }
        return true;
    }
    return QDialog::eventFilter(watched, event);
}

void CellView::selectCell() {
    ++selectionRevision_;
    layerDelay_.stop();
    layers_->setRowCount(0);
    openMaterial_->setEnabled(false);
    const auto index = map_->selection().current;
    if (!map_->selection().cells.contains(index)) {
        cellX_->clear();
        cellZ_->clear();
        layerStatus_->setText(tr("Select a cell to see its terrain layers."));
        return;
    }
    cellX_->setText(QString::number(index.x()));
    cellZ_->setText(QString::number(index.y()));
    layerStatus_->setText(tr("Reading terrain layers for cell %1, %2…").arg(index.x()).arg(index.y()));
    layerDelay_.start();
}

void CellView::readLayers() {
    const auto index = map_->selection().current;
    if (!map_->selection().cells.contains(index) || readingLayers_) {
        return;
    }
    readingLayers_ = true;
    layerBridge_.submit(paths_, {{QStringLiteral("action"), QStringLiteral("cell_layers")},
                                 {QStringLiteral("level"), level_->currentData().toString()},
                                 {QStringLiteral("x"), index.x()}, {QStringLiteral("z"), index.y()}},
            [this, index, request = selectionRevision_](const QJsonObject &response) {
        readingLayers_ = false;
        if (request != selectionRevision_) {
            if (!layerDelay_.isActive()) {
                readLayers();
            }
            return;
        }
        if (!response.value(QStringLiteral("ok")).toBool()) {
            layerStatus_->setText(response.value(QStringLiteral("error")).toString());
            return;
        }
        layers_->setSortingEnabled(false);
        for (const auto &value : response.value(QStringLiteral("layers")).toArray()) {
            const auto layer = value.toObject();
            const QString kind = layer.value(QStringLiteral("kind")).toString();
            const QString usage = kind == QStringLiteral("base") ? tr("Base") :
                    kind == QStringLiteral("generated") ? tr("Generated") :
                    kind == QStringLiteral("automatic") ? tr("Automatic") :
                    kind == QStringLiteral("painted") ? tr("Painted") : tr("Palette only");
            addRow(*layers_, {usage, layer.value(QStringLiteral("target")).toString(), layer.value(QStringLiteral("name")).toString()});
            auto *item = layers_->item(layers_->rowCount() - 1, 0);
            item->setData(Qt::UserRole, layer);
            item->setToolTip(layers_->horizontalHeaderItem(0)->toolTip());
        }
        layers_->setSortingEnabled(true);
        layerStatus_->setText((layers_->rowCount() ? tr("Terrain layers for cell %1, %2") : tr("No materials in cell %1, %2."))
                              .arg(index.x()).arg(index.y()));
    });
}

QJsonObject CellView::selectedLayer() const {
    const auto *layer = layers_->item(layers_->currentRow(), 0);
    return layer ? layer->data(Qt::UserRole).toJsonObject() : QJsonObject{};
}

void CellView::openLayer() {
    const auto context = selectedLayer();
    if (openMaterial && context.value(QStringLiteral("editable")).toBool()) {
        openMaterial(context);
    }
}

void CellView::focusCell(int row, const QRectF &frame) {
    const QTableWidgetItem *cell = cells_->item(row, Cell);
    if (cell && locateCell) {
        promoteSelectedRow(row);
        const QPoint index = cell->data(cellIndexRole).toPoint();
        cellX_->setText(QString::number(index.x()));
        cellZ_->setText(QString::number(index.y()));
        status_->setText(tr("Selected cell %1, %2 in %3.").arg(index.x()).arg(index.y()).arg(level_->currentText()));
        locateCell(level_->currentData().toString(), cells_->item(row, CentreX)->text().toInt(),
                   cells_->item(row, CentreZ)->text().toInt(), cell->data(cellSizeRole).toDouble(),
                   cells_->item(row, Name)->data(Qt::UserRole).toString(), frame);
    }
}

void CellView::goToCell() {
    if (!go_->isEnabled()) {
        return;
    }
    bool validX = false;
    bool validZ = false;
    const int x = cellX_->text().toInt(&validX);
    const int z = cellZ_->text().toInt(&validZ);
    if (!validX || !validZ) {
        status_->setText(tr("Enter a whole number for both cell coordinates."));
        return;
    }
    const QPoint target(x, z);
    for (int row = 0; row < cells_->rowCount(); ++row) {
        const auto *cell = cells_->item(row, Cell);
        if (cell->data(cellIndexRole).toPoint() == target) {
            selectRow(row);
            focusCell(row);
            return;
        }
    }
    status_->setText(tr("%1 has no authored cell at %2, %3.").arg(level_->currentText()).arg(x).arg(z));
}

void CellView::renameCell(int row) {
    const QTableWidgetItem *cell = cells_->item(row, Cell);
    if (!cell) {
        return;
    }
    const QPoint coordinate = cell->data(cellIndexRole).toPoint();
    const QString previous = cells_->item(row, Name)->data(Qt::UserRole).toString();
    bool accepted = false;
    const QString name = QInputDialog::getText(this, tr("Rename Cell"), tr("Name for cell %1. Leave blank to clear it.").arg(cell->text()),
                                              QLineEdit::Normal, previous, &accepted).trimmed();
    if (!accepted || previous == name) {
        return;
    }
    setLoading(true);
    status_->setText(tr("Saving cell name…"));
    bridge_.submit(paths_, {{QStringLiteral("action"), QStringLiteral("rename_cell")},
                            {QStringLiteral("level"), level_->currentData().toString()},
                            {QStringLiteral("revision"), revision_},
                            {QStringLiteral("x"), coordinate.x()}, {QStringLiteral("z"), coordinate.y()},
                            {QStringLiteral("name"), name}}, [this](const QJsonObject &response) {
        populate(response);
        setLoading(false);
    });
}

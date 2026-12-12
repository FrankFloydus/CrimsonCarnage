#include "CellView.h"

#include <QComboBox>
#include <QFileInfo>
#include <QHeaderView>
#include <QHBoxLayout>
#include <QInputDialog>
#include <QIntValidator>
#include <QJsonArray>
#include <QLabel>
#include <QLineEdit>
#include <QLocale>
#include <QMap>
#include <QMenu>
#include <QPolygonF>
#include <QPushButton>
#include <QSignalBlocker>
#include <QTabWidget>
#include <QTableWidget>
#include <QVBoxLayout>

#include <limits>

namespace {

enum CellColumn { Cell, Name, CentreX, CentreZ, ClimateRegions };
constexpr int cellIndexRole = Qt::UserRole;
constexpr int cellSizeRole = Qt::UserRole + 1;

QTableWidget *makeTable(const QStringList &labels, const QStringList &tips, QWidget *parent) {
    auto *table = new QTableWidget(0, labels.size(), parent);
    table->setHorizontalHeaderLabels(labels);
    table->setSelectionBehavior(QAbstractItemView::SelectRows);
    table->setSelectionMode(QAbstractItemView::SingleSelection);
    table->setEditTriggers(QAbstractItemView::NoEditTriggers);
    table->setAlternatingRowColors(true);
    table->verticalHeader()->hide();
    table->verticalHeader()->setDefaultSectionSize(table->fontMetrics().height() + 4);
    table->horizontalHeader()->setStretchLastSection(true);
    for (qsizetype column = 0; column < tips.size(); ++column) {
        table->horizontalHeaderItem(column)->setToolTip(tips.at(column));
    }
    return table;
}

void addRow(QTableWidget &table, const QStringList &values) {
    const int row = table.rowCount();
    table.insertRow(row);
    for (qsizetype column = 0; column < values.size(); ++column) {
        auto *item = new QTableWidgetItem(values.at(column));
        item->setToolTip(item->text());
        table.setItem(row, column, item);
    }
}

}

CellView::CellView(const WorkspacePaths &paths, QWidget *parent) : QDialog(parent, Qt::Window), paths_(paths) {
    paths_.bridge = QFileInfo(paths_.bridge).absolutePath() + QStringLiteral("/region_store.gd");
    setWindowTitle(tr("Cell View"));
    resize(710, 400);
    auto *layout = new QVBoxLayout(this);
    auto *chooser = new QHBoxLayout;
    auto *label = new QLabel(tr("Level"), this);
    level_ = new QComboBox(this);
    label->setBuddy(level_);
    level_->setToolTip(tr("Choose an authored level with a native streaming grid and climate region map."));
    refresh_ = new QPushButton(tr("Refresh"), this);
    refresh_->setToolTip(tr("Reload cells and climate boundaries from the saved project."));
    chooser->addWidget(label);
    chooser->addWidget(level_, 1);
    chooser->addWidget(refresh_);
    layout->addLayout(chooser);

    auto *tabs = new QTabWidget(this);
    auto *cellPage = new QWidget(tabs);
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
    cellLayout->addLayout(coordinates);
    cells_ = makeTable({tr("Cell"), tr("Name"), tr("X (m)"), tr("Z (m)"), tr("Climate regions")},
                       {tr("Streaming grid coordinates."), tr("Optional name saved with this level. Right-click a cell to rename."), tr("World X coordinate of the cell centre in metres."),
                        tr("World Z coordinate of the cell centre in metres."), tr("Saved weather-region boundaries intersecting this cell.")}, cellPage);
    cells_->setObjectName(QStringLiteral("streamingCells"));
    cells_->setColumnWidth(Cell, 65);
    cells_->setColumnWidth(Name, 180);
    cells_->setColumnWidth(CentreX, 65);
    cells_->setColumnWidth(CentreZ, 65);
    cells_->setContextMenuPolicy(Qt::CustomContextMenu);
    cells_->setToolTip(tr("Double-click an authored cell to open its terrain in the 3D Render Window."));
    cellLayout->addWidget(cells_);
    regions_ = makeTable({tr("Region"), tr("Climate"), tr("Weather")},
                         {tr("Saved name of the zone."), tr("Climate defining the zone's local seasonal or monthly simulation."),
                          tr("Fixed or fallback Weather preset assigned to the zone.")}, tabs);
    regions_->setToolTip(tr("Double-click a region to select it in the Regions map."));
    tabs->addTab(cellPage, tr("Cells"));
    tabs->addTab(regions_, tr("Climate Regions"));
    layout->addWidget(tabs, 1);
    status_ = new QLabel(tr("Reading levels…"), this);
    status_->setWordWrap(true);
    layout->addWidget(status_);
    refresh_->setEnabled(false);

    connect(level_, &QComboBox::currentIndexChanged, this, [this] { readLevel(); });
    connect(refresh_, &QPushButton::clicked, this, &CellView::readLevel);
    connect(cells_, &QTableWidget::cellDoubleClicked, this, &CellView::focusCell);
    connect(go_, &QPushButton::clicked, this, &CellView::goToCell);
    connect(cellX_, &QLineEdit::returnPressed, go_, &QPushButton::click);
    connect(cellZ_, &QLineEdit::returnPressed, go_, &QPushButton::click);
    connect(cells_, &QTableWidget::customContextMenuRequested, this, [this](const QPoint &position) {
        const QTableWidgetItem *item = cells_->itemAt(position);
        if (!item) {
            return;
        }
        const int row = item->row();
        cells_->setCurrentCell(row, Cell);
        QMenu menu(cells_);
        menu.addAction(tr("Open in 3D Render Window"), this, [this, row] { focusCell(row); });
        menu.addAction(tr("Rename Cell..."), this, [this, row] { renameCell(row); });
        menu.exec(cells_->viewport()->mapToGlobal(position));
    });
    connect(regions_, &QTableWidget::cellDoubleClicked, this, [this](int row) {
        if (locateRegion) {
            locateRegion(level_->currentData().toString(), regions_->item(row, 0)->data(Qt::UserRole).toString());
        }
    });
    bridge_.submit(paths_, {{QStringLiteral("action"), QStringLiteral("catalog")}}, [this](const QJsonObject &response) {
        if (!response.value(QStringLiteral("ok")).toBool()) {
            status_->setText(response.value(QStringLiteral("error")).toString());
            return;
        }
        {
            const QSignalBlocker block(level_);
            for (const auto &value : response.value(QStringLiteral("levels")).toArray()) {
                const auto row = value.toObject();
                level_->addItem(row.value(QStringLiteral("name")).toString(), row.value(QStringLiteral("path")).toString());
            }
        }
        if (level_->count() == 0) {
            status_->setText(tr("No level has a climate region map."));
        } else {
            readLevel();
        }
    });
}

void CellView::readLevel() {
    const auto path = level_->currentData().toString();
    if (path.isEmpty()) {
        return;
    }
    cells_->setRowCount(0);
    regions_->setRowCount(0);
    revision_.clear();
    go_->setEnabled(false);
    refresh_->setEnabled(false);
    level_->setEnabled(false);
    status_->setText(tr("Reading cells…"));
    bridge_.submit(paths_, {{QStringLiteral("action"), QStringLiteral("read")}, {QStringLiteral("level"), path}},
                   [this](const QJsonObject &response) {
        refresh_->setEnabled(true);
        level_->setEnabled(true);
        populate(response);
    });
}

void CellView::populate(const QJsonObject &response) {
    if (!response.value(QStringLiteral("ok")).toBool()) {
        go_->setEnabled(cells_->rowCount() > 0);
        status_->setText(response.value(QStringLiteral("error")).toString());
        return;
    }
    revision_ = response.value(QStringLiteral("revision")).toString();
    const QTableWidgetItem *selected = cells_->item(cells_->currentRow(), Cell);
    const QVariant selectedCell = selected ? selected->data(cellIndexRole) : QVariant();
    cells_->setRowCount(0);
    regions_->setRowCount(0);
    QMap<QPair<int, int>, QString> names;
    for (const QJsonValue &value : response.value(QStringLiteral("cell_names")).toArray()) {
        const QJsonObject entry = value.toObject();
        names.insert({entry.value(QStringLiteral("x")).toInt(), entry.value(QStringLiteral("z")).toInt()}, entry.value(QStringLiteral("name")).toString());
    }
    struct Boundary {
        QString name;
        QPolygonF points;
    };
    QList<Boundary> boundaries;
    for (const auto &value : response.value(QStringLiteral("regions")).toArray()) {
        const auto region = value.toObject();
        const auto name = region.value(QStringLiteral("name")).toString();
        const auto climate = region.value(QStringLiteral("climate")).toString();
        const auto weather = region.value(QStringLiteral("weather")).toString();
        addRow(*regions_, {name, QFileInfo(climate).completeBaseName(), QFileInfo(weather).completeBaseName()});
        regions_->item(regions_->rowCount() - 1, 0)->setData(Qt::UserRole, region.value(QStringLiteral("id")).toString());
        QPolygonF polygon;
        for (const auto &point : region.value(QStringLiteral("points")).toArray()) {
            const auto pair = point.toArray();
            polygon.append({pair.at(0).toDouble(), pair.at(1).toDouble()});
        }
        boundaries.append({name, polygon});
    }

    const auto grid = response.value(QStringLiteral("grid")).toObject();
    const auto origin = grid.value(QStringLiteral("origin")).toArray();
    const auto extent = grid.value(QStringLiteral("extent")).toArray();
    const auto size = grid.value(QStringLiteral("cell_size")).toInt();
    if (origin.size() != 2 || extent.size() != 2 || size <= 0) {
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
        const QRect rect(origin.at(0).toInt() + x * size, origin.at(1).toInt() + z * size, width, height);
        QStringList found;
        for (const auto &boundary : boundaries) {
            if (boundary.points.intersects(QPolygonF(QRectF(rect)))) {
                found.append(boundary.name);
            }
        }
        const QString name = names.value({x, z});
        addRow(*cells_, {tr("%1, %2").arg(x).arg(z), name.isEmpty() ? QStringLiteral("—") : name, QString::number(rect.x() + width / 2),
                         QString::number(rect.y() + height / 2), found.join(QStringLiteral(", "))});
        const int row = cells_->rowCount() - 1;
        auto *cellItem = cells_->item(row, Cell);
        cellItem->setData(cellSizeRole, size);
        cellItem->setData(cellIndexRole, QPoint(x, z));
        cells_->item(row, Name)->setData(Qt::UserRole, name);
        if (selectedCell.isValid() && selectedCell.toPoint() == QPoint(x, z)) {
            cells_->setCurrentCell(row, Cell);
        }
    }
    go_->setEnabled(cells_->rowCount() > 0);
    status_->setText(tr("%1 authored cells  |  %2 regions").arg(cells_->rowCount()).arg(regions_->rowCount()));
}

void CellView::focusCell(int row) {
    const QTableWidgetItem *cell = cells_->item(row, Cell);
    if (cell && locateCell) {
        const QPoint index = cell->data(cellIndexRole).toPoint();
        cellX_->setText(QString::number(index.x()));
        cellZ_->setText(QString::number(index.y()));
        status_->setText(tr("Selected cell %1, %2 in %3.").arg(index.x()).arg(index.y()).arg(level_->currentText()));
        locateCell(level_->currentData().toString(), cells_->item(row, CentreX)->text().toInt(),
                   cells_->item(row, CentreZ)->text().toInt(), cell->data(cellSizeRole).toDouble(),
                   cells_->item(row, Name)->data(Qt::UserRole).toString());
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
            cells_->setCurrentCell(row, Cell);
            cells_->scrollToItem(cell);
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
    cells_->setEnabled(false);
    go_->setEnabled(false);
    level_->setEnabled(false);
    refresh_->setEnabled(false);
    status_->setText(tr("Saving cell name…"));
    bridge_.submit(paths_, {{QStringLiteral("action"), QStringLiteral("rename_cell")},
                            {QStringLiteral("level"), level_->currentData().toString()},
                            {QStringLiteral("revision"), revision_},
                            {QStringLiteral("x"), coordinate.x()}, {QStringLiteral("z"), coordinate.y()},
                            {QStringLiteral("name"), name}}, [this](const QJsonObject &response) {
        cells_->setEnabled(true);
        level_->setEnabled(true);
        refresh_->setEnabled(true);
        populate(response);
    });
}

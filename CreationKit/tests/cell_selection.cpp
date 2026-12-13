// Standalone Qt Widgets + Qt Test check. Link the Kit objects except main.cpp
// and compile this test with -fno-access-control for in-memory Cell View data.
#include "CellMap.h"
#include "CellView.h"

#include <QAction>
#include <QApplication>
#include <QComboBox>
#include <QJsonArray>
#include <QLabel>
#include <QLineEdit>
#include <QMenu>
#include <QPushButton>
#include <QSettings>
#include <QTableWidget>
#include <QTemporaryDir>
#include <QWheelEvent>
#include <QtTest/QTest>

#define REQUIRE(c) do { if (!(c)) { qCritical() << "FAIL" << __LINE__ << #c; return false; } } while (false)

namespace {

QJsonObject grid(int side, int count) {
    QJsonArray cells;
    for (int i = 0; i < count; ++i) {
        cells.append(QJsonArray{i % side, i / side});
    }
    return {{"ok", true}, {"grid", QJsonObject{{"origin", QJsonArray{0, 0}}, {"cell_size", 10},
            {"extent", QJsonArray{10 * side, 10 * side}}, {"authored_cells", cells}, {"region_size", 8}}}};
}

QSet<QPoint> selectedRows(QTableWidget *table) {
    QSet<QPoint> result;
    for (const auto &index : table->selectionModel()->selectedRows()) {
        result.insert(index.data(Qt::UserRole).toPoint());
    }
    return result;
}

bool checkSelection() {
    CellView view({});
    const QSignalBlocker block(view.level_);
    view.level_->addItem("Test", "res://levels/fixture.tscn");
    view.level_->addItem("Other", "res://levels/other.tscn");
    const auto world = grid(60, 3600);
    view.populate(world);
    view.setLoading(false);
    view.show();
    QApplication::processEvents();
    auto *map = view.map_;
    auto *table = view.cells_;
    int opened = 0;
    QPoint location;
    QRectF frame;
    view.locateCell = [&](const QString &, int x, int z, double, const QString &, const QRectF &bounds) {
        frame = bounds;
        ++opened;
        location = {x, z};
    };
    const auto inspecting = [&](QPoint cell) {
        return map->selection().current == cell && view.cellX_->text() == QString::number(cell.x()) &&
                view.cellZ_->text() == QString::number(cell.y());
    };
    const auto centre = [map](QPoint cell) {
        return (map->topLeft() + (QPointF(cell) + QPointF(0.5, 0.5)) * map->pitch()).toPoint();
    };
    const auto drag = [&](QPoint from, QPoint to, Qt::KeyboardModifiers modifiers = {}) {
        QTest::mousePress(map, Qt::LeftButton, modifiers, centre(from));
        QTest::mouseMove(map, centre(to));
        QTest::mouseRelease(map, Qt::LeftButton, modifiers, centre(to));
    };
    const QSet<QPoint> square{{29, 29}, {29, 30}, {30, 29}, {30, 30}};
    const auto matches = [&](const QSet<QPoint> &cells) {
        return selectedRows(table) == cells && map->selection().cells == cells &&
                (cells.isEmpty() ? table->currentRow() < 0 :
                 cells.contains(map->selection().current) &&
                 table->item(table->currentRow(), 0)->data(Qt::UserRole).toPoint() == map->selection().current);
    };
    for (int pass = 0; pass < 2; ++pass) {
        if (pass) {
            table->sortItems(3, Qt::DescendingOrder);
            const auto anchor = map->rect().center();
            QWheelEvent wheel(anchor, map->mapToGlobal(anchor), {}, {0, 960}, {}, {}, Qt::NoScrollPhase, false);
            QApplication::sendEvent(map, &wheel);
            REQUIRE(map->zoom_ > 1.0);
            QTest::mousePress(map, Qt::MiddleButton, {}, anchor);
            QTest::mouseMove(map, anchor + QPoint(12, 14));
            QTest::mouseRelease(map, Qt::MiddleButton, {}, anchor + QPoint(12, 14));
            REQUIRE(!map->pan_.isNull());
        }
        const auto revision = view.selectionRevision_;
        drag({30, 30}, {29, 29});
        REQUIRE(matches(square));
        REQUIRE(view.selectionRevision_ <= revision + 1);
        QTest::mouseClick(map, Qt::LeftButton, Qt::ShiftModifier, centre({30, 29}));
        REQUIRE(matches(square - QSet<QPoint>{{30, 29}}));
        QTest::mouseClick(map, Qt::LeftButton, Qt::ShiftModifier, centre({30, 29}));
        REQUIRE(matches(square));
        drag({30, 29}, {31, 30}, Qt::ShiftModifier);
        REQUIRE(matches(square + QSet<QPoint>{{31, 29}, {31, 30}}));
        drag({31, 30}, {31, 29}, Qt::AltModifier);
        REQUIRE(matches(square));
        const auto before = view.selectionRevision_;
        QTest::keyClick(map, Qt::Key_I, Qt::ControlModifier);
        REQUIRE(selectedRows(table).size() == 3596);
        REQUIRE((selectedRows(table) & square).isEmpty());
        QTest::keyClick(table, Qt::Key_I, Qt::ControlModifier);
        REQUIRE(matches(square));
        REQUIRE(view.selectionRevision_ <= before + 2);
        table->sortItems(2, pass ? Qt::AscendingOrder : Qt::DescendingOrder);
        REQUIRE(matches(square));
        view.populate(world);
        REQUIRE(matches(square));
    }
    QTest::keyClick(map, Qt::Key_Home);
    REQUIRE(map->zoom_ == 1.0 && map->pan_.isNull());
    const auto menuCommand = [&](QString label, bool enabled = true) {
        bool found = false;
        QTimer::singleShot(0, &view, [&] {
            if (auto *menu = qobject_cast<QMenu *>(QApplication::activePopupWidget())) {
                for (auto *action : menu->actions()) {
                    if (action->text().section('\t', 0, 0) == label && action->isEnabled() == enabled) {
                        found = true;
                        if (enabled) {
                            action->trigger();
                        }
                        break;
                    }
                }
                menu->close();
            }
        });
        view.showCellMenu(table->currentRow(), table->mapToGlobal(QPoint()));
        return found;
    };
    REQUIRE(menuCommand("Load Selected Cells", false));
    REQUIRE(menuCommand("Unload Selected Cells", false));
    REQUIRE(menuCommand("Isolate Selected Cells", false));
    REQUIRE(menuCommand("Restore Automatic Streaming", false));
    REQUIRE(menuCommand("Expand Selection"));
    REQUIRE(map->selection().cells.size() == 16 && map->selection().cells.contains({28, 31}));
    REQUIRE(matches(map->selection().cells));
    view.applySelection({square, {29, 29}});
    view.applyStreaming = [](const QString &, const CellStreaming &) { return false; };
    QTest::keyClick(map, Qt::Key_I);
    REQUIRE(!view.streaming_.value(view.loadedLevel_).isolated);
    CellStreaming policy;
    int changes = 0;
    view.applyStreaming = [&](const QString &, const CellStreaming &next) {
        ++changes;
        policy = next;
        return true;
    };
    const QSet<QPoint> farAway{{0, 0}, {0, 1}};
    QTest::keyClick(map, Qt::Key_I);
    REQUIRE(policy.isolated && policy.requested(farAway) == square);
    QTest::keyClick(table, Qt::Key_Escape);
    QTest::keyClick(table, Qt::Key_I);
    REQUIRE(matches({}) && !policy.isolated && policy.requested(farAway) == farAway);
    view.applySelection({square, {29, 29}});
    REQUIRE(menuCommand("Load Selected Cells"));
    REQUIRE(menuCommand("Load Selected Cells", false));
    REQUIRE(policy.requested(farAway) == (square | farAway));
    REQUIRE(menuCommand("Invert Selection"));
    REQUIRE(map->selection().cells.size() == 3596 && menuCommand("Unload Selected Cells"));
    REQUIRE(policy.requested(farAway) == square && policy.requested(square) == square);
    view.applySelection({farAway, {0, 0}});
    REQUIRE(menuCommand("Isolate Selected Cells"));
    REQUIRE(policy.requested(square) == farAway);
    REQUIRE(menuCommand("Unload Selected Cells"));
    REQUIRE(policy.isolated && policy.requested(square).isEmpty());
    REQUIRE(menuCommand("Load Selected Cells"));
    REQUIRE(policy.requested(square) == farAway);
    QTest::keyClick(map, Qt::Key_Escape);
    QTest::keyClick(map, Qt::Key_I);
    REQUIRE(!policy.isolated && policy.requested(farAway) == square && matches({}));
    view.applySelection({square, {29, 29}});
    REQUIRE(menuCommand("Unload Selected Cells") && policy.requested(square).isEmpty());
    REQUIRE(menuCommand("Load Selected Cells") && policy.requested(farAway) == square);
    REQUIRE(menuCommand("Restore Automatic Streaming"));
    REQUIRE(policy.requested(farAway) == farAway && policy.requested(square) == square);
    QTest::keyClick(map, Qt::Key_I);
    REQUIRE(policy.isolated);
    REQUIRE(menuCommand("Restore Automatic Streaming") && !policy.isolated);
    const int before = changes;
    QTest::keyClick(view.cellX_, Qt::Key_I);
    REQUIRE(changes == before && opened == 0);
    view.applyStreaming = {};
    QTest::keyClick(map, Qt::Key_I);
    REQUIRE(!view.streaming_.value(view.loadedLevel_).isolated);
    bool menuShown = false;
    QTimer::singleShot(0, &view, [&] {
        if (auto *menu = qobject_cast<QMenu *>(QApplication::activePopupWidget())) {
            menuShown = true;
            menu->close();
        }
    });
    QTest::mouseClick(map, Qt::RightButton, {}, centre({30, 30}));
    REQUIRE(menuShown && matches(square));
    const auto row = table->visualItemRect(table->item(table->currentRow(), 0)).center();
    QTest::mouseClick(table->viewport(), Qt::RightButton, {}, row);
    REQUIRE(matches(square));
    QTest::mouseClick(table->viewport(), Qt::LeftButton, Qt::ShiftModifier, row);
    REQUIRE(selectedRows(table).size() == 3);
    table->scrollToBottom();
    QApplication::processEvents();
    const int last = table->rowCount() - 1;
    const auto rowCentre = [&](int row) { return table->visualItemRect(table->item(row, 0)).center(); };
    const auto point = [&](int row) { return table->item(row, 0)->data(Qt::UserRole).toPoint(); };
    REQUIRE(table->viewport()->rect().contains(rowCentre(last)));
    QTest::mouseClick(table->viewport(), Qt::LeftButton, {}, rowCentre(last));
    REQUIRE(matches({point(last)}));
    for (auto modifier : {Qt::ShiftModifier, Qt::AltModifier}) {
        QTest::mousePress(table->viewport(), Qt::LeftButton, modifier, rowCentre(last - 1));
        QTest::mouseMove(table->viewport(), rowCentre(last - 2));
        QTest::mouseRelease(table->viewport(), Qt::LeftButton, modifier, rowCentre(last - 2));
        if (modifier == Qt::ShiftModifier) {
            REQUIRE(matches({point(last), point(last - 1), point(last - 2)}));
            const auto revision = view.selectionRevision_;
            QTest::keyClick(table, Qt::Key_Down, Qt::ControlModifier);
            REQUIRE(inspecting(point(last - 1)) && view.selectionRevision_ == revision + 1);
            REQUIRE(matches({point(last), point(last - 1), point(last - 2)}));
            QTest::keyClick(table, Qt::Key_Up, Qt::ControlModifier);
            QTest::keyClick(table, Qt::Key_Up, Qt::ControlModifier);
            REQUIRE(table->currentRow() == last - 3);
            REQUIRE(inspecting(point(last - 2)) && view.selectionRevision_ == revision + 2);
            QTest::keyClick(table, Qt::Key_Down, Qt::ControlModifier);
            REQUIRE(matches({point(last), point(last - 1), point(last - 2)}));
        } else {
            REQUIRE(matches({point(last)}));
        }
    }
    QTest::keyClick(table, Qt::Key_A, Qt::ControlModifier);
    REQUIRE(selectedRows(table).size() == 3600);
    QTest::keyClick(view.cellX_, Qt::Key_A, Qt::ControlModifier);
    REQUIRE(view.cellX_->hasSelectedText());
    QTest::keyClick(table, Qt::Key_Escape);
    REQUIRE(view.isVisible() && matches({}));
    QTest::keyClick(view.cellX_, Qt::Key_I, Qt::ControlModifier);
    REQUIRE(matches({}));
    view.populate(world);
    REQUIRE(matches({}));
    QTest::mouseClick(map, Qt::LeftButton, {}, centre({58, 59}));
    REQUIRE(matches({{58, 59}}));
    view.level_->setCurrentIndex(1);
    view.populate(grid(1, 1));
    REQUIRE(matches({{0, 0}}));
    QTest::keyClick(map, Qt::Key_I, Qt::ControlModifier);
    REQUIRE(matches({}));
    QTest::keyClick(map, Qt::Key_A, Qt::ControlModifier);
    REQUIRE(matches({{0, 0}}));
    view.populate(grid(2, 3));
    QTest::keyClick(map, Qt::Key_A, Qt::ControlModifier);
    REQUIRE(matches({{0, 0}, {1, 0}, {0, 1}}));
    view.applySelection({{{0, 0}}, {0, 0}});
    REQUIRE(menuCommand("Expand Selection") && matches({{0, 0}, {1, 0}, {0, 1}}));
    REQUIRE(menuCommand("Expand Selection", false));
    view.populate(grid(2, 2));
    REQUIRE(matches({{0, 0}, {1, 0}}));
    view.level_->setCurrentIndex(0);
    view.populate(world);
    REQUIRE(matches({{58, 59}}));
    REQUIRE(opened == 0);
    QTest::mouseDClick(map, Qt::LeftButton, {}, centre({48, 47}));
    REQUIRE(opened == 1 && matches({{48, 47}}));
    view.cellX_->setText("10");
    view.cellZ_->setText("23");
    view.go_->click();
    REQUIRE(opened == 2 && matches({{10, 23}}));
    QTest::mouseClick(map, Qt::LeftButton, Qt::ShiftModifier, centre({14, 27}));
    REQUIRE(inspecting({14, 27}) && matches({{10, 23}, {14, 27}}));
    const auto beforeOpen = view.selectionRevision_;
    QTimer::singleShot(0, &view, [] {
        if (auto *menu = qobject_cast<QMenu *>(QApplication::activePopupWidget())) {
            menu->actions().first()->trigger();
            menu->close();
        }
    });
    QTest::mouseClick(map, Qt::RightButton, {}, centre({10, 23}));
    REQUIRE(opened == 3 && location == QPoint(105, 235));
    REQUIRE(matches({{10, 23}, {14, 27}}) && inspecting({10, 23}));
    REQUIRE(view.selectionRevision_ == beforeOpen + 1);
    QTest::keyClick(table, Qt::Key_F);
    REQUIRE(opened == 4 && frame == QRectF(100, 230, 50, 50));
    REQUIRE(matches({{10, 23}, {14, 27}}) && inspecting({10, 23}));
    QTest::keyClick(map, Qt::Key_Escape);
    QTest::keyClick(map, Qt::Key_F);
    REQUIRE(opened == 4 && matches({}));
    return true;
}

}

int main(int argc, char **argv) {
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QApplication app(argc, argv);
    app.setOrganizationName("IsolatedPreview");
    app.setApplicationName("CellSelectionTest");
    QTemporaryDir preferences;
    QSettings::setDefaultFormat(QSettings::IniFormat);
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, preferences.path());
    if (!preferences.isValid() || !QSettings().fileName().startsWith(preferences.path()) || !checkSelection()) {
        return 1;
    }
    qInfo() << "Cell View passed: 4 / 3596 / 4, zoom, sort, refresh, sparse grids, focus, manual streaming and isolation";
    return 0;
}

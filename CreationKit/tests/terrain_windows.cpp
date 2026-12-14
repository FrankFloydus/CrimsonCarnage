// Standalone Qt Widgets + Qt Test check. Link the Kit objects except main.cpp
// and compile this file with MinGW -fno-access-control for in-memory Cell View data.
#include "CellMap.h"
#include "CellView.h"
#include "LandscapeToolOptions.h"
#include "TerrainLayerPanel.h"
#include "WorldObjectPanel.h"

#include <QApplication>
#include <QComboBox>
#include <QDoubleSpinBox>
#include <QFontDatabase>
#include <QHeaderView>
#include <QPushButton>
#include <QScrollArea>
#include <QScrollBar>
#include <QSettings>
#include <QTabWidget>
#include <QTableWidget>
#include <QTemporaryDir>
#include <QToolButton>
#include <QTreeWidget>
#include <QtTest/QTest>

#define REQUIRE(c) do { if (!(c)) { qCritical() << "FAIL" << __LINE__ << #c; return false; } } while (false)

namespace {

void capture(QWidget &widget, const QString &name) {
    if (!qEnvironmentVariableIsSet("DREAD_CAPTURE_PANELS")) return;
    const auto size = widget.size();
    for (int w : {365, 580}) {
        widget.resize(w, 460);
        QApplication::processEvents();
        const auto prefix = qEnvironmentVariable("DREAD_CAPTURE_PANELS") + qEnvironmentVariable("QT_SCALE_FACTOR");
        widget.grab().save(prefix + "-" + name + "-" + QString::number(w) + ".png");
    }
    widget.resize(size);
    QApplication::processEvents();
}

void clickColumn(QHeaderView *header, int column) {
    const int x = header->sectionViewportPosition(column) + header->sectionSize(column) / 2;
    QTest::mouseClick(header->viewport(), Qt::LeftButton, Qt::NoModifier, QPoint(x, header->height() / 2));
    QApplication::processEvents();
}

bool fits(QScrollArea *area) {
    QApplication::processEvents();
    if (area->horizontalScrollBar()->maximum() > 0) {
        qCritical() << "Clipped" << area->widget()->size() << "viewport" << area->viewport()->size();
        return false;
    }
    return true;
}

bool cellMap() {
    CellView view({});
    const QString level = "res://levels/fixture.tscn";
    {
        const QSignalBlocker block(view.level_);
        view.level_->addItem("Test", level);
    }
    const QJsonArray left{QJsonArray{2, 1}, QJsonArray{2, 8}, QJsonArray{8, 3}};
    const QJsonArray right{QJsonArray{102, 1}, QJsonArray{102, 8}, QJsonArray{108, 3}};
    const QJsonArray regions{QJsonObject{{"name", "Coast"}, {"id", "coast"}, {"points", left},
                                         {"areas", QJsonArray{right}}, {"terrain_enabled", true},
                                         {"textures", QJsonArray{QJsonObject{{"material", "sand"}}}}}};
    const QJsonObject grid{{"extent", QJsonArray{110, 10}}, {"origin", QJsonArray{0, 0}}, {"cell_size", 10},
                           {"authored_cells", QJsonArray{QJsonArray{10, 0}, QJsonArray{0, 0}, QJsonArray{2, 0}}}};
    const QJsonObject fixture{{"ok", true}, {"grid", grid}, {"unified_regions", regions}};
    view.populate(fixture);
    view.setLoading(false);
    view.resize(680, 420);
    view.show();
    QApplication::processEvents();
    REQUIRE(view.regions_->rowCount() == 1 && view.regions_->item(0, 1)->text() == "2");
    auto *cells = view.cells_;
    auto *header = cells->horizontalHeader();
    REQUIRE(cells->rowCount() == 3 && header->sectionResizeMode(4) == QHeaderView::Interactive);
    clickColumn(header, 0);
    REQUIRE(cells->item(0, 0)->text() == "0, 0" && cells->item(2, 0)->text() == "10, 0");
    REQUIRE(cells->item(0, 4)->text() == "Coast" && cells->item(1, 4)->text().isEmpty());
    REQUIRE(cells->item(2, 4)->text() == "Coast");
    int opened = -1;
    view.locateCell = [&](const QString &, int x, int, double, const QString &, const QRectF &) { opened = x; };
    view.map_->choose(0, true);
    REQUIRE(opened == 105 && cells->currentRow() == 2);
    clickColumn(header, 2);
    REQUIRE(cells->item(1, 2)->text() == "25"); // Numeric, not lexicographic.
    view.populate(fixture);
    REQUIRE(cells->item(cells->currentRow(), 0)->text() == "10, 0");
    view.map_->choose(1, true);
    REQUIRE(opened == 5);
    REQUIRE(cells->horizontalScrollBar()->maximum() == 0);
    header->resizeSection(1, 84);
    view.hide();
    CellView reopened({});
    auto *restored = reopened.cells_->horizontalHeader();
    REQUIRE(restored->sectionSize(1) == 84 && restored->sortIndicatorSection() == 2);
    reopened.populate(fixture);
    REQUIRE(reopened.cells_->item(1, 2)->text() == "25");
    return true;
}

bool layerStack() {
    TerrainLayerPanel panel(nullptr);
    QJsonObject request;
    QObject::connect(&panel, &TerrainLayerPanel::commandRequested, [&](const QJsonObject &r) { request = r; });
    const QJsonArray targets{QJsonObject{{"name", "Snow"}, {"key", "base"}},
                             QJsonObject{{"name", "Ash"}, {"key", "overlay"}, {"blend_mode", 2}}};
    const QJsonArray stack{QJsonObject{{"id", 1}, {"name", "Ash"}, {"visible", true}},
                           QJsonObject{{"id", 2}, {"name", "Snow"}, {"visible", true}}};
    panel.setState({{"palette", QJsonObject{{"targets", targets}}}, {"targets", targets},
                    {"layers", QJsonObject{{"enabled", true}, {"active", 2}, {"layers", stack}}}});
    panel.resize(panel.minimumWidth(), 265);
    panel.show();
    QApplication::processEvents();
    auto *tabs = panel.findChild<QTabWidget *>("terrainLayerTabs");
    auto *palette = panel.findChild<QTreeWidget *>("paletteTargets");
    auto *rows = panel.findChild<QTreeWidget *>("editLayerStack");
    REQUIRE(tabs && palette && rows && palette->header()->sectionResizeMode(1) == QHeaderView::Interactive);
    clickColumn(palette->header(), 0);
    REQUIRE(request.isEmpty() && palette->topLevelItem(0)->data(0, Qt::UserRole) == "overlay");
    palette->setCurrentItem(palette->topLevelItem(0));
    panel.findChild<QToolButton *>("paletteBlendOptions")->click();
    REQUIRE(fits(qobject_cast<QScrollArea *>(tabs->currentWidget())));
    REQUIRE(panel.findChild<QComboBox *>("paletteBlendMode")->currentIndex() == 2);
    auto *up = panel.findChild<QToolButton *>("paletteUp");
    REQUIRE(up && !up->icon().isNull() && up->autoRaise() && !up->accessibleName().isEmpty());
    REQUIRE(panel.findChild<QToolButton *>("paletteCandidate") && panel.findChild<QToolButton *>("paletteThumbnail"));
    QString paintKey;
    QObject::connect(&panel, &TerrainLayerPanel::paintTargetRequested, [&](const QString &key) { paintKey = key; });
    panel.findChild<QToolButton *>("paletteUseForPaint")->click();
    REQUIRE(paintKey == "overlay" && request.isEmpty());
    capture(panel, "materials");
    up->click();
    REQUIRE(request["op"] == "move" && request["key"] == "overlay" && request["index"] == 0);
    request = {};
    tabs->setCurrentIndex(1);
    panel.findChild<QToolButton *>("editLayerBlendOptions")->click();
    REQUIRE(fits(qobject_cast<QScrollArea *>(tabs->currentWidget())));
    clickColumn(rows->header(), 0);
    REQUIRE(request.isEmpty() && rows->topLevelItem(0)->text(0) == "Ash");
    rows->setCurrentItem(rows->topLevelItem(0));
    REQUIRE(request["op"] == "select" && request["layer_id"] == 1);
    panel.findChild<QToolButton *>("editLayerUp")->click();
    REQUIRE(request["op"] == "move" && request["layer_id"] == 1 && request["index"] == 1);
    clickColumn(rows->header(), 0);
    capture(panel, "layers");
    rows->header()->resizeSection(2, 88);
    panel.hide();
    TerrainLayerPanel reopened(nullptr);
    auto *restored = reopened.findChild<QTreeWidget *>("editLayerStack");
    reopened.setState({{"layers", QJsonObject{{"enabled", true}, {"active", 2}, {"layers", stack}}}});
    REQUIRE(restored->header()->sectionSize(2) == 88 && restored->header()->sortIndicatorSection() == 0);
    REQUIRE(restored->topLevelItem(0)->text(0) == "Ash");
    panel.show();
    tabs->setCurrentIndex(0);
    auto locked = stack;
    locked[1] = QJsonObject{{"id", 2}, {"name", "Snow"}, {"visible", true}, {"locked", true}};
    panel.setState({{"palette", QJsonObject{{"targets", targets}}},
                    {"layers", QJsonObject{{"enabled", true}, {"active", 2}, {"layers", locked}}}});
    auto *jump = panel.findChild<QToolButton *>("paletteShowLayer");
    REQUIRE(jump && jump->isVisible() && palette->isEnabled());
    request = {};
    auto *overlay = palette->findItems("Ash", Qt::MatchStartsWith).value(0);
    REQUIRE(overlay);
    palette->setCurrentItem(overlay);
    REQUIRE(!up->isEnabled() && !panel.findChild<QToolButton *>("paletteRemove")->isEnabled());
    jump->click();
    REQUIRE(request.isEmpty() && tabs->currentIndex() == 1 && rows->currentItem()->text(0) == "Snow");
    panel.setState({{"palette", QJsonObject{{"targets", targets}}},
                    {"layers", QJsonObject{{"enabled", true}, {"active", 2}, {"layers", stack}}}});
    tabs->setCurrentIndex(0);
    REQUIRE(up->isEnabled() && !jump->isVisible());
    return true;
}

bool brushAndProps() {
    LandscapeToolOptions paint(true, nullptr);
    paint.show();
    auto *advanced = paint.findChild<QToolButton *>("landscapePaintOptions");
    auto *gamma = paint.findChild<QDoubleSpinBox *>("landscapePaint_paint_gamma");
    REQUIRE(advanced && gamma && !gamma->isVisible());
    advanced->click();
    REQUIRE(gamma->isVisible());
    gamma->setValue(1.7);
    const auto settings = paint.settings();
    advanced->click();
    REQUIRE(settings["gamma"] == 1.7 && paint.settings() == settings);
    REQUIRE(paint.setTool("smooth") && paint.setTool("paint") && paint.settings() == settings);

    QJsonObject request;
    WorldObjectPanel props(nullptr, [&](const QJsonObject &r) { request = r; });
    QJsonObject selection{{"writable", true}, {"selected", "prop1"},
                          {"selection", QJsonArray{"prop1"}}, {"reference", QJsonObject{{"x", 5}}},
                          {"gizmo_available", false}};
    props.apply(selection);
    props.show();
    auto *exact = props.findChild<QToolButton *>("propTransformFields");
    auto *x = props.findChild<QDoubleSpinBox *>("prop_x");
    REQUIRE(exact && x && !x->isVisible() && !x->isEnabled());
    selection["gizmo_available"] = true;
    props.apply(selection);
    REQUIRE(x->isEnabled());
    exact->click();
    x->setValue(7.5);
    capture(props, "objects");
    exact->click();
    REQUIRE(props.dirty() && !x->isVisible());
    exact->click();
    props.findChild<QPushButton *>("propApplyTransform")->click();
    REQUIRE(request["prop_id"] == "prop1" && request["fields"].toObject()["x"] == 7.5);
    return true;
}

} // namespace

int main(int argc, char **argv) {
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QApplication app(argc, argv);
    app.setStyle("windows");
    app.setOrganizationName("IsolatedPreview");
    app.setApplicationName("TerrainWindowsTest");
    QTemporaryDir preferences;
    QSettings::setDefaultFormat(QSettings::IniFormat);
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, preferences.path());
    if (!preferences.isValid() || !QSettings().fileName().startsWith(preferences.path())) {
        return 1;
    }
#ifdef Q_OS_WIN
    QFontDatabase::addApplicationFont(qEnvironmentVariable("SystemRoot") + "/Fonts/segoeui.ttf");
    app.setFont(QFont("Segoe UI", 9));
#endif
    if (!cellMap() || !layerStack() || !brushAndProps()) {
        return 1;
    }
    qInfo() << "Cell map, multiple areas, sortable palette and layers, brush and object sections passed";
    return 0;
}

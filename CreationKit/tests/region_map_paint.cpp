// Link Kit objects except main.cpp, compile this test with -fno-access-control.
// Arguments: <DreadOrigin project directory> <DreadEngine.exe>. No scene is read or saved.
#include "RegionDialog.h"
#include "RegionMap.h"

#include <QApplication>
#include <QComboBox>
#include <QDir>
#include <QDoubleSpinBox>
#include <QFileInfo>
#include <QLabel>
#include <QSettings>
#include <QSignalBlocker>
#include <QTemporaryDir>
#include <QToolButton>
#include <QtTest/QTest>

#define REQUIRE(c) do { if (!(c)) { qCritical() << "FAIL" << __LINE__ << #c; return 1; } } while (false)

int main(int argc, char **argv) {
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QApplication app(argc, argv);
    const auto args = app.arguments();
    REQUIRE(args.size() == 3 && app.platformName() == "offscreen");
    const QDir project(args.at(1));
    const WorkspacePaths paths{project.absolutePath(), QFileInfo(args.at(2)).absoluteFilePath(),
                               project.filePath("CreationKit/bridge/content_bridge.gd")};
    REQUIRE(project.exists("project.godot") && project.exists("CreationKit/bridge/region_map_brush.gd"));
    REQUIRE(QFileInfo(paths.godot).isFile());
    QTemporaryDir preferences;
    REQUIRE(preferences.isValid());
    app.setOrganizationName("IsolatedPreview");
    app.setApplicationName("RegionMapPaintTest");
    QSettings::setDefaultFormat(QSettings::IniFormat);
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, preferences.path());

    // Inject only the catalogue reply. The actual headless brush receives every click.
    RegionDialog editor(paths, nullptr, RegionDialog::Mode::RegionMap);
    QCoreApplication::removePostedEvents(&editor, QEvent::MetaCall);
    const QString level = "res://scenes/levels/region_map_paint_fixture.tscn";
    const QJsonObject grid{{"origin", QJsonArray{-125, -125}}, {"extent", QJsonArray{250, 250}}, {"cell_size", 125}};
    const QJsonObject sand{{"id", "sand"}, {"name", "Sand"}, {"enabled", true}, {"priority", 0}, {"falloff", 0},
        {"points", QJsonArray{QJsonArray{-120, -120}, QJsonArray{120, -120}, QJsonArray{120, 120}, QJsonArray{-120, 120}}},
        {"areas", QJsonArray{}}};
    const QJsonObject ice{{"id", "ice"}, {"name", "Ice"}, {"enabled", true}, {"priority", 10}, {"falloff", 0},
        {"points", QJsonArray{QJsonArray{-100, -60}, QJsonArray{-60, -60}, QJsonArray{-60, -20}, QJsonArray{-100, -20}}},
        {"areas", QJsonArray{}}};
    const QJsonArray initial{sand, ice};
    {
        const QSignalBlocker block(editor.level_);
        editor.level_->addItem("Map fixture", level);
    }
    const auto load = [&](const QJsonArray &records) {
        editor.receiveLevel({{"ok", true}, {"level", level}, {"grid", grid}, {"revision", "fixture"},
                             {"unified_regions", records}, {"texture_sets", QJsonArray{}}}, false);
    };
    load(initial);
    editor.show();
    editor.activateWindow();
    auto *map = editor.regionMap_;
    REQUIRE(QTest::qWaitFor([&] { return map->isVisible() && editor.isActiveWindow(); }));
    REQUIRE(editor.boundaryKey() == "sand" && !editor.dirty_ && !editor.mapPaint_->isChecked());
    const auto point = [map](int x) { return map->worldToScreen({double(x), -40.0}).toPoint(); };
    const auto click = [&](int x, Qt::KeyboardModifiers mods = Qt::NoModifier) {
        QTest::mouseClick(map, Qt::LeftButton, mods, point(x), 0);
    };
    const auto iceAt = [map](int x) { return map->sampleRegion({double(x), -40.0}).startsWith("ice/"); };
    const auto pick = [&](int x) {
        QTest::mouseClick(map, Qt::RightButton, Qt::ControlModifier, point(x));
    };
    const auto snow = [&] { return editor.regions_.at(1).toObject(); };
    const auto completed = [&](const QJsonArray &groups, int selected = 0) {
        const bool idle = QTest::qWaitFor([&] { return !editor.hasPendingStroke(); }, 20000);
        const auto row = snow();
        int contours = 0;
        for (const auto &count : groups) {
            contours += count.toInt();
        }
        const bool grouped = contours > groups.size();
        const bool ok = idle && map->pendingStrokes_.isEmpty() && editor.boundaryKey() == "ice" &&
                editor.area_->count() == groups.size() && editor.area_->currentIndex() == selected &&
                row["areas"].toArray().size() + 1 == contours &&
                (grouped ? row["area_groups"].toArray() == groups : !row.contains("area_groups")) &&
                editor.regions_.at(0).toObject() == sand;
        if (!ok) {
            qCritical() << "Expected groups" << groups << "selection" << selected << "got" << row["area_groups"]
                        << "contours" << row["areas"].toArray().size() + 1 << "combo" << editor.area_->count()
                        << editor.area_->currentIndex() << editor.status_->text();
        }
        return ok;
    };

    // The overlapping higher priority polygon must win, even with no 3D session.
    pick(-80);
    REQUIRE(editor.selectedAreaId() == "ice/0" && editor.mapPaint_->isChecked() && !editor.dirty_);
    editor.regionRadius_->setValue(8);
    click(0, Qt::ShiftModifier);
    REQUIRE(completed({1}) && editor.regions_ == initial && !editor.undoBoundary_->isEnabled());

    // A stroke on the boundary grows the selected polygon. An interior cut
    // needs two simple contours, but is still one selectable area.
    REQUIRE(!iceAt(-50));
    QTest::mousePress(map, Qt::LeftButton, Qt::NoModifier, point(-61));
    QTest::mouseRelease(map, Qt::LeftButton, Qt::NoModifier, point(-54));
    REQUIRE(completed({1}) && iceAt(-50) && iceAt(-80));
    const auto extended = editor.regions_;
    click(-80, Qt::ShiftModifier);
    REQUIRE(completed({2}) && !iceAt(-80) && iceAt(-93) && iceAt(-67) && iceAt(-50));
    REQUIRE(snow()["points"] != snow()["areas"].toArray().first());
    const auto cut = editor.regions_;
    editor.undoBoundary_->click();
    REQUIRE(completed({1}) && editor.regions_ == extended);
    editor.redoBoundary_->click();
    REQUIRE(completed({2}) && editor.regions_ == cut);
    editor.undoBoundary_->click();
    editor.undoBoundary_->click();
    REQUIRE(completed({1}) && editor.regions_ == initial && !editor.dirty_);

    // Detached stamps add contours to the same area, including rapid clicks
    // while the headless worker is still processing the preceding stamp.
    click(-30);
    REQUIRE(completed({2}) && iceAt(-80) && iceAt(-30) && !iceAt(-50));
    REQUIRE(editor.dirty_ && editor.undoBoundary_->isEnabled());
    const auto oneStamp = editor.regions_;
    click(0);
    click(32);
    click(64);
    REQUIRE(completed({5}) && iceAt(-30) && iceAt(0) && iceAt(32) && iceAt(64));
    const auto allStamps = editor.regions_;
    QTest::keyClick(map, Qt::Key_Z, Qt::ControlModifier);
    REQUIRE(QTest::qWaitFor([&] { return !iceAt(64); }));
    REQUIRE(completed({4}) && iceAt(32) && editor.redoBoundary_->isEnabled());
    QTest::keyClick(map, Qt::Key_Y, Qt::ControlModifier);
    REQUIRE(QTest::qWaitFor([&] { return editor.regions_ == allStamps; }));
    REQUIRE(completed({5}));

    editor.regionRadius_->setValue(11);
    click(32, Qt::ShiftModifier);
    REQUIRE(completed({4}) && !iceAt(32) && iceAt(0) && iceAt(64) && iceAt(-80));
    editor.undoBoundary_->click();
    REQUIRE(editor.regions_ == allStamps);
    for (int i = 0; i < 3; ++i) {
        editor.undoBoundary_->click();
    }
    REQUIRE(editor.regions_ == oneStamp);
    editor.undoBoundary_->click();
    REQUIRE(!editor.dirty_ && editor.regions_ == initial && editor.savedRegions_ == initial);

    // A second manually created area is an independent edit target. Erasing
    // over it while the first area is active must leave both records intact.
    const QJsonArray manual{QJsonArray{40, -60}, QJsonArray{80, -60}, QJsonArray{80, -20}, QJsonArray{40, -20}};
    auto twoAreas = ice;
    twoAreas["areas"] = QJsonArray{manual};
    const QJsonArray saved{sand, twoAreas};
    load(saved);
    pick(-80);
    editor.regionRadius_->setValue(8);
    REQUIRE(completed({1, 1}) && editor.mapPaint_->isChecked() && iceAt(60));
    click(60, Qt::ShiftModifier);
    REQUIRE(completed({1, 1}) && editor.regions_ == saved && !editor.undoBoundary_->isEnabled());
    click(-30);
    REQUIRE(completed({2, 1}) && snow()["areas"].toArray().last().toArray() == manual);
    const auto firstExtended = editor.regions_;

    // Re-picking a contour after the flat indices shifted must select its
    // owning logical area. Check that subsequent edits preserve its neighbour.
    pick(60);
    REQUIRE(completed({2, 1}, 1) && editor.mapPaint_->isChecked());
    click(100);
    REQUIRE(completed({2, 2}, 1) && iceAt(100) && iceAt(60));
    REQUIRE(snow()["points"] == ice["points"] &&
            snow()["areas"].toArray().first() == firstExtended.at(1)["areas"].toArray().first());
    const auto bothExtended = editor.regions_;
    pick(-30);
    REQUIRE(completed({2, 2}) && editor.mapPaint_->isChecked());
    click(-80, Qt::ShiftModifier);
    REQUIRE(completed({3, 2}) && !iceAt(-80) && iceAt(-30));
    REQUIRE(snow()["areas"].toArray().at(2).toArray() == manual &&
            snow()["areas"].toArray().last() == bothExtended.at(1)["areas"].toArray().last());
    editor.undoBoundary_->click();
    REQUIRE(editor.regions_ == bothExtended);
    editor.undoBoundary_->click();
    REQUIRE(editor.regions_ == firstExtended);
    editor.undoBoundary_->click();
    REQUIRE(!editor.dirty_ && editor.regions_ == saved && editor.savedRegions_ == saved);
    REQUIRE(!editor.saving_ && !editor.saveAfterStroke_);
    qInfo() << "Region map worker passed: selected area, edge, cut, queued islands, undo/redo and manual neighbours";
    return 0;
}

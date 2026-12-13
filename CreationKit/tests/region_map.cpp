// Standalone Qt Widgets + Qt Test check. The map only receives in-memory bridge data.
#include "RegionMap.h"

#include <QApplication>
#include <QBuffer>
#include <QDebug>
#include <QFontDatabase>
#include <QImage>
#include <QJsonArray>
#include <QJsonObject>
#include <QLineF>
#include <QMap>
#include <QMouseEvent>
#include <QPixmap>
#include <QWheelEvent>
#include <QtTest/QTest>

namespace {

#define CHECK(condition) \
    do { \
        if (!(condition)) { \
            qCritical() << "Region map check failed at line" << __LINE__ << #condition; \
            return false; \
        } \
    } while (false)

QJsonObject grid() {
    // Offset from the origin to catch viewport-centred or unsigned world coordinates.
    QImage relief(64, 64, QImage::Format_RGB32);
    relief.fill(QColor(48, 155, 72));
    QBuffer png;
    png.open(QIODevice::WriteOnly);
    relief.save(&png, "PNG");
    return {{"origin", QJsonArray{-75, -145}}, {"extent", QJsonArray{200, 200}},
            {"cell_size", 100}, {"region_size", 1},
            {"authored_cells", QJsonArray{QJsonArray{0, 0}, QJsonArray{1, 0}, QJsonArray{0, 1}, QJsonArray{1, 1}}},
            {"map_png", QString::fromLatin1(png.data().toBase64())}};
}

bool reliefVisible(const QImage &frame) {
    // Sample the painted terrain itself. An exposed window background, a black
    // viewport or an overlay drawn without the relief must fail this check.
    int green = 0;
    for (int y = 0; y < frame.height(); y += 4) {
        for (int x = 0; x < frame.width(); x += 4) {
            const QColor c = frame.pixelColor(x, y);
            green += c.alpha() > 200 && c.green() > 95 && c.green() > qMax(c.red(), c.blue()) + 25;
        }
    }
    return green * 16 > frame.width() * frame.height() / 8;
}

QPointF point(const QJsonArray &points, int index) {
    const auto xy = points.at(index).toArray();
    return {xy.at(0).toDouble(), xy.at(1).toDouble()};
}

bool exercise() {
    RegionMap map(nullptr);
    QString selection;
    QString status;
    QJsonArray committed;
    int commits = 0;
    map.selected = [&](const QString &id) { selection = id; };
    map.statusChanged = [&](const QString &message) { status = message; };
    map.finished = [&](const QJsonArray &points) {
        committed = points;
        ++commits;
    };
    map.resize(720, 540);
    CHECK(map.setGrid(grid(), true));
    const QJsonArray overflow{QJsonArray{0,0},QJsonArray{150,0},QJsonArray{150,80},QJsonArray{0,80}};
    const auto fit = map.fitToTerrain(QJsonArray{overflow});
    const QJsonArray terrainCorner{125,55};
    CHECK(fit.size()==1 && fit.first().toArray().contains(terrainCorner));
    CHECK(map.fitToTerrain(fit)==fit);
    map.show();
    const auto frame = [&] {
        QApplication::processEvents();
        return map.grab().toImage();
    };
    const auto screen = [&](QPointF world) { return map.worldToScreen(world).toPoint(); };
    const auto click = [&](QPointF world) { QTest::mouseClick(&map, Qt::LeftButton, Qt::NoModifier, screen(world)); };
    const auto drag = [&](Qt::MouseButton button, QPoint from, QPoint to) {
        QTest::mousePress(&map, button, Qt::NoModifier, from);
        QTest::mouseMove(&map, to);
        QTest::mouseRelease(&map, button, Qt::NoModifier, to);
    };
    const QPointF a(-45, -105), b(85, -105), c(85, 15), d(-45, 15);
    const QImage original = frame();
    CHECK(reliefVisible(original));
    CHECK(screen(a).x() < screen(b).x() && screen(b).y() < screen(c).y());
    CHECK(QLineF(map.screenToWorld(map.worldToScreen(a)), a).length() < 0.001);

    const float vertices[] = {-45,15,-45,15,85,15,85,15,85,-105,85,-105,-45,-105,-45,-105};
    const auto refs = QByteArray(reinterpret_cast<const char *>(vertices),sizeof(vertices)).toBase64();
    const float perimeter[] = {-45,15,85,15,85,15,85,-105,85,-105,-45,-105,-45,-105,-45,15};
    const auto outline = QByteArray(reinterpret_cast<const char *>(perimeter),sizeof(perimeter)).toBase64();
    const QJsonObject guideData{{"outline",QString::fromLatin1(outline)},{"function","GetDistanceToRegionCorner"},{"reference","Test · Fixed"},
        {"low",20},{"high",105},{"op","influence"},{"origin",QJsonArray{-45,15}},
        {"caption","Start 20m (100%) → End 105m (0%)"},{"refs",QString::fromLatin1(refs)}};
    QByteArray pixels(200*200,0);
    for (int z=0;z<200;++z) for (int x=0;x<200;++x) {
        const double distance = QLineF(d,QPointF(x-75,z-145)).length();
        pixels[z*200+x] = char(qBound(0,qRound(255*(105-distance)/85),255));
    }
    const QJsonObject field{{"bounds",QJsonArray{-75,-145,200,200}},{"w",200},{"h",200},
            {"values",QString::fromLatin1(pixels.toBase64())},{"guide",guideData}};
    map.setDiagnostics({field},"selected",1.0);
    CHECK(map.cornerPoints().size() == 4 && map.cornerPoints().first() == a);
    QPointF chosen;
    map.cornerPicked = [&](QPointF source) { chosen = source; };
    QTest::mouseClick(&map,Qt::LeftButton,Qt::ShiftModifier,screen(c));
    CHECK(chosen == c && commits == 0);
    QTest::mouseMove(&map,screen(QPointF(5,-30)));
    const auto path = qEnvironmentVariable("KIT_GUIDE_CAPTURE");
    if (!path.isEmpty()) CHECK(frame().save(path));
    map.setDiagnostics({}, {}, 0);
    map.beginDraft("ridge", {});
    click(a);
    // Hover shows a straight guide from the last vertex, without adding one.
    const auto single = frame();
    QMouseEvent hover(QEvent::MouseMove, screen(b), map.mapToGlobal(screen(b)), Qt::NoButton, Qt::NoButton, Qt::NoModifier);
    QApplication::sendEvent(&map, &hover);
    const auto guide = frame();
    const auto middle = (screen(a) + screen(b)) / 2 * guide.devicePixelRatio();
    const QRect sample(middle - QPoint(24, 4), QSize(48, 9));
    CHECK(single.copy(sample) != guide.copy(sample));
    click(b);
    const QImage partial = frame();
    CHECK(reliefVisible(partial) && original != partial);
    map.resize(590, 425);
    map.hide();
    QApplication::processEvents();
    map.show();
    CHECK(reliefVisible(frame()) && map.isDrawing());
    click(d);
    map.undoPoint();
    click(c);
    click(d);
    click(a);
    CHECK(!map.isDrawing() && commits == 1 && committed.size() == 4);
    CHECK(QLineF(point(committed, 0), a).length() < 1 && QLineF(point(committed, 2), c).length() < 1);

    // A redraw keeps a saved polygon selectable and honors its region color.
    const QImage bare = frame();
    QJsonObject terrain{{"id", "ridge"}, {"name", "Ridge"},
                              {"points", committed}, {"falloff", 8.0}, {"priority", 5}};
    map.setRegions({terrain}, {});
    const QImage overlay = frame();
    CHECK(reliefVisible(overlay) && overlay != bare);
    terrain.insert("color", RegionMap::defaultColor("ridge").name());
    map.setRegions({terrain}, {});
    CHECK(frame() == overlay);
    terrain.insert("color", "invalid");
    map.setRegions({terrain}, {});
    CHECK(frame() == overlay);
    terrain.insert("color", "#ff0000");
    map.setRegions({terrain}, {});
    const auto inside = screen({0, -70}) * overlay.devicePixelRatio();
    const auto red = frame().pixelColor(inside);
    terrain.insert("color", "#0000FF");
    map.setRegions({terrain}, {});
    const auto blue = frame().pixelColor(inside);
    CHECK(red.red() > blue.red() + 50 && blue.blue() > red.blue() + 50);
    click({0, -70});
    CHECK(selection == "ridge");
    map.setRegions({terrain}, selection);
    CHECK(frame() != overlay);
    click({110, 40});
    CHECK(selection.isEmpty());
    const QJsonObject climate{{"id", "mist"}, {"name", "Mist"}, {"enabled", true},
                              {"climate", "mist.tres"}, {"points", committed}, {"falloff", 3.0}};
    map.setRegions({climate}, {});
    click({0, -70});
    CHECK(selection == "mist");

    map.beginDraft("mist", committed);
    const QPointF moved(-35, -90);
    drag(Qt::LeftButton, screen(point(committed, 0)), screen(moved));
    map.finishDraft();
    CHECK(commits == 2 && committed.size() == 4 && QLineF(point(committed, 0), moved).length() < 1);
    map.beginDraft("mist", {});
    for (const auto p : {a, c, b, d}) {
        click(p);
    }
    status.clear();
    map.finishDraft();
    CHECK(commits == 2 && map.isDrawing() && !status.isEmpty());
    map.clearDraft();
    // A long drag on blank terrain contributes just its press point.
    drag(Qt::LeftButton, screen(a), screen(b));
    click(c);
    map.finishDraft();
    CHECK(commits == 2 && map.isDrawing());
    click(d);
    QTest::mouseClick(&map, Qt::RightButton, Qt::NoModifier, screen(b));
    CHECK(commits == 3 && !map.isDrawing() && committed.size() == 3);
    CHECK(QLineF(point(committed, 0), a).length() < 1 && QLineF(point(committed, 2), d).length() < 1);

    // A double-click includes the last corner exactly once.
    map.beginDraft("mist", {});
    click(a);
    click(b);
    click(c);
    QTest::mouseDClick(&map, Qt::LeftButton, Qt::NoModifier, screen(c));
    CHECK(commits == 4 && !map.isDrawing() && committed.size() == 3);
    CHECK(QLineF(point(committed, 2), c).length() < 1);

    map.beginDraft("mist", {});
    click(a);
    click(b);
    click(c);
    // Moving the first handle and panning with the right button must not close.
    drag(Qt::LeftButton, screen(a), screen(moved));
    CHECK(map.isDrawing());
    const auto beforePan = screen(c);
    drag(Qt::RightButton, screen(c), screen(c) + QPoint(38, 21));
    CHECK(map.isDrawing() && commits == 4 && screen(c) != beforePan);
    map.finishDraft();
    CHECK(commits == 5 && committed.size() == 3 && QLineF(point(committed, 0), moved).length() < 1);
    map.fitMap();
    map.beginDraft("mist", {});
    click(a);
    map.cancelDraft();
    CHECK(!map.isDrawing() && commits == 5 && reliefVisible(frame()));

    // Zoom towards a fixed world point, pan the enlarged map, then fit it again.
    const QPoint anchor = screen({0, -65});
    const auto fixed = map.screenToWorld(anchor);
    const auto initial = map.worldToScreen(a);
    const auto span = QLineF(initial, map.worldToScreen(b)).length();
    QWheelEvent wheel(anchor, map.mapToGlobal(anchor), {}, QPoint(0, 120), Qt::NoButton,
                      Qt::NoModifier, Qt::NoScrollPhase, false);
    QApplication::sendEvent(&map, &wheel);
    CHECK(QLineF(map.worldToScreen(a), map.worldToScreen(b)).length() > span);
    CHECK(QLineF(map.screenToWorld(anchor), fixed).length() < 1);
    drag(Qt::MiddleButton, anchor, anchor + QPoint(8, 12));
    CHECK(QLineF(map.screenToWorld(anchor), fixed).length() > 1);
    map.fitMap();
    CHECK(QLineF(initial, map.worldToScreen(a)).length() < 1 && reliefVisible(frame()));

    // Closed drafts change only the requested vertex. A drag with several
    // samples is one undo operation, even when it snaps to both world edges.
    const QJsonArray rectangle{QJsonArray{a.x(), a.y()}, QJsonArray{b.x(), b.y()},
                               QJsonArray{c.x(), c.y()}, QJsonArray{d.x(), d.y()}};
    int revisions = 0;
    map.draftChanged = [&] { ++revisions; };
    map.beginDraft("mist", rectangle);
    CHECK(!map.draftModified() && !map.canUndoPoint() && !map.canRedoPoint());
    const QPointF corner(-75, -145);
    const QPoint nearCorner = screen(corner) + QPoint(3, 4);
    QTest::mousePress(&map, Qt::LeftButton, Qt::NoModifier, screen(a));
    QTest::mouseMove(&map, screen(a) - QPoint(14, 14));
    QTest::mouseMove(&map, nearCorner);
    QTest::mouseRelease(&map, Qt::LeftButton, Qt::NoModifier, nearCorner);
    CHECK(map.draftModified() && revisions == 2 && map.canUndoPoint());
    map.undoPoint();
    CHECK(!map.draftModified() && !map.canUndoPoint() && map.canRedoPoint());
    map.redoPoint();
    CHECK(map.draftModified() && !map.canRedoPoint());
    map.finishDraft();
    CHECK(point(committed, 0) == corner && point(committed, 1) == b && point(committed, 2) == c && point(committed, 3) == d);
    CHECK(!map.canUndoPoint() && !map.canRedoPoint() && !map.draftModified());
    map.beginDraft("mist", rectangle);
    QTest::mousePress(&map, Qt::LeftButton, Qt::AltModifier, screen(a));
    QTest::mouseRelease(&map, Qt::LeftButton, Qt::AltModifier, nearCorner);
    map.finishDraft();
    CHECK(point(committed, 0) != corner && point(committed, 0) == map.screenToWorld(nearCorner));

    map.beginDraft("mist", rectangle);
    QTest::mousePress(&map, Qt::LeftButton, Qt::AltModifier, screen(a));
    QTest::mouseRelease(&map, Qt::LeftButton, Qt::AltModifier, screen(corner)-QPoint(15,15));
    map.finishDraft();
    CHECK(point(committed,0) == corner);

    // Insert and move on an edge, remove only that vertex, then recover the
    // complete shape after clearing. A new edit replaces the redo branch.
    map.beginDraft("mist", rectangle);
    const QPointF extra(20, -123);
    drag(Qt::LeftButton, screen((a + b) / 2), screen(extra));
    CHECK(map.draftModified() && map.canUndoPoint());
    map.undoPoint();
    CHECK(!map.draftModified() && !map.canUndoPoint());
    map.redoPoint();
    QTest::keyClick(&map, Qt::Key_Delete);
    CHECK(!map.draftModified());
    map.undoPoint();
    CHECK(map.canRedoPoint());
    map.clearDraft();
    CHECK(!map.canRedoPoint());
    map.undoPoint();
    map.finishDraft();
    CHECK(committed.size() == 5 && QLineF(point(committed, 1), extra).length() < 1);
    CHECK(point(committed, 0) == a && point(committed, 2) == b);

    // The geometry worker can represent one interior cut with two touching
    // polygons. Only their real perimeter and the cut should remain visible.
    map.setRegions({}, {});
    const auto emptyTerrain = frame();
    const QJsonArray left{QJsonArray{-45, -105}, QJsonArray{20, -105}, QJsonArray{20, -55},
                          QJsonArray{10, -55}, QJsonArray{10, -35}, QJsonArray{20, -35},
                          QJsonArray{20, 15}, QJsonArray{-45, 15}};
    const QJsonArray right{QJsonArray{20, -105}, QJsonArray{85, -105}, QJsonArray{85, 15},
                           QJsonArray{20, 15}, QJsonArray{20, -35}, QJsonArray{30, -35},
                           QJsonArray{30, -55}, QJsonArray{20, -55}, QJsonArray{20, -80}};
    QJsonObject west{{"id", "ridge/0"}, {"name", "Ridge · 1"}, {"points", rectangle},
                     {"falloff", 2.0}, {"color", "#3555cc"}};
    QJsonObject east{{"id", "ridge/1"}, {"name", "Ridge · 2"}, {"points", right},
                     {"falloff", 2.0}, {"color", "#3555cc"}};
    map.setRegions({west}, "ridge/0");
    const auto unsplit = frame();
    west.insert("points", left);
    map.setRegions({west, east}, "ridge/0");
    const auto divided = frame();
    const auto seam = QRect(screen({15, -90}) * divided.devicePixelRatio(),
                            screen({26, -70}) * divided.devicePixelRatio());
    const auto hole = screen({20, -41}) * divided.devicePixelRatio();
    CHECK(divided.copy(seam) == unsplit.copy(seam));
    CHECK(divided.pixelColor(hole) == emptyTerrain.pixelColor(hole));
    map.setRegions({west, east}, "ridge/1");
    CHECK(frame() == divided);
    click({-30, -70});
    CHECK(selection == "ridge/0");
    click({50, -70});
    CHECK(selection == "ridge/1");
    map.beginDraft("ridge/0", left);
    CHECK(frame().copy(seam) != divided.copy(seam));
    map.cancelDraft();
    east.insert("id", "other/0");
    map.setRegions({west, east}, "ridge/0");
    CHECK(frame().copy(seam) != divided.copy(seam));

    // Same physical polygons, now with explicit logical areas. Touching
    // areas retain their border and only the active one gets a falloff.
    east.insert("id", "ridge/1");
    west.insert("area_index", 0);
    east.insert("area_index", 1);
    map.setRegions({west, east}, "ridge/0");
    const auto separate = frame();
    CHECK(separate.copy(seam) != divided.copy(seam));
    map.setRegions({west, east}, "ridge/1");
    CHECK(frame() != separate);
    // Relabelling the same geometry must invalidate its cached outline.
    west.insert("area_index", 1);
    west.insert("name", "Ridge · 2");
    map.setRegions({west, east}, "ridge/0");
    const auto named = frame();
    CHECK(named.copy(seam) == divided.copy(seam));
    CHECK(named != divided); // keep the explicit area suffix on the merged badge
    map.setRegions({west, east}, "ridge/1");
    CHECK(frame() == named);
    map.setRegions({west, east}, {});
    const auto unselected = frame();

    // A disconnected piece of this logical area highlights together with
    // its siblings. Selection, sampling and editing still use physical IDs.
    auto island = east;
    island.insert("id", "ridge/2");
    island.insert("points", QJsonArray{QJsonArray{95, -90}, QJsonArray{119, -90},
                                       QJsonArray{119, -60}, QJsonArray{95, -60}});
    island.insert("falloff", 2.0);
    const QRect islandSide(screen({91, -91}) * divided.devicePixelRatio(),
                           screen({98, -65}) * divided.devicePixelRatio());
    const QRect mainSide(screen({-50, -90}) * divided.devicePixelRatio(),
                         screen({-39, -65}) * divided.devicePixelRatio());
    map.setRegions({west, east, island}, "ridge/0");
    const auto group = frame();
    map.setRegions({west, east, island}, "ridge/2");
    CHECK(frame() == group);
    CHECK(group.copy(mainSide) == named.copy(mainSide));
    CHECK(group.copy(mainSide) != unselected.copy(mainSide));
    click({109, -78});
    CHECK(selection == "ridge/2");
    QString sampled;
    map.picked = [&](const QString &id) { sampled = id; };
    QTest::mouseClick(&map, Qt::RightButton, Qt::ControlModifier, screen({109, -78}));
    CHECK(sampled == "ridge/2");
    map.beginDraft("ridge/2", island.value("points").toArray());
    drag(Qt::LeftButton, screen({95, -90}), screen({93, -96}));
    map.finishDraft();
    CHECK(committed.size() == 4 && QLineF(point(committed, 0), {93, -96}).length() < 1);
    island.insert("area_index", 2);
    map.setRegions({west, east, island}, "ridge/0");
    const auto independent = frame();
    CHECK(independent.copy(islandSide) != group.copy(islandSide));
    CHECK(independent.copy(mainSide) == named.copy(mainSide));
    map.setRegions({west, east, island}, "ridge/2");
    CHECK(frame().copy(mainSide) == unselected.copy(mainSide));
    island.insert("area_index", 1);
    island.insert("id", "neighbor/0");
    map.setRegions({west, east, island}, "ridge/0");
    CHECK(frame().copy(islandSide) == independent.copy(islandSide));

    // The scale and pointer readouts must leave the corners clear for handles.
    map.setRegions({}, {});
    map.beginDraft("ridge/0", {});
    const auto withoutBadges = frame();
    QTest::mouseMove(&map, screen(c));
    CHECK(frame() == withoutBadges && withoutBadges != emptyTerrain);
    map.cancelDraft();

    // Pick the strongest enabled area even before painting. The higher
    // priority polygon wins near its edge, but loses across the transition.
    terrain.insert("points", rectangle);
    terrain.insert("falloff", 20.0);
    auto ground = terrain;
    ground.insert("id", "ground");
    ground.insert("priority", 1);
    ground.insert("points", QJsonArray{QJsonArray{-70, -140}, QJsonArray{120, -140},
                                       QJsonArray{120, 45}, QJsonArray{-70, 45}});
    auto disabled = ground;
    disabled.insert("id", "disabled");
    disabled.insert("priority", 10);
    disabled.insert("enabled", false);
    map.setRegions({ground, disabled, terrain}, "ridge");
    QStringList picks;
    map.picked = [&](const QString &id) { picks.append(id); };
    const auto pick = [&](QPointF p) { QTest::mouseClick(&map, Qt::RightButton, Qt::ControlModifier, screen(p)); };
    pick({90, -70});
    pick({103, -70});
    CHECK(picks.size() == 2 && picks.first() == "ridge" && picks.last() == "ground");
    map.setRegions({terrain}, "ridge");
    pick({120, 50});
    CHECK(picks.size() == 2);
    map.setBrush(true, 7.5);
    pick({20, -70});
    CHECK(picks.size() == 3 && picks.last() == "ridge");
    QStringList commands;
    map.brushCommand = [&](const QString &command) { commands.append(command); };
    const auto scroll = [&](int delta, Qt::KeyboardModifiers modifiers) {
        QWheelEvent event(anchor, map.mapToGlobal(anchor), {}, QPoint(0, delta), Qt::NoButton,
                          modifiers, Qt::NoScrollPhase, false);
        QApplication::sendEvent(&map, &event);
    };
    scroll(120, Qt::ShiftModifier);
    scroll(-120, Qt::ShiftModifier);
    scroll(120, Qt::ControlModifier);
    scroll(-120, Qt::ControlModifier);
    CHECK(commands == QStringList({"radius_up", "radius_down", "falloff_up", "falloff_down"}));
    CHECK(QLineF(initial, map.worldToScreen(a)).length() < 1);
    scroll(120, Qt::NoModifier);
    CHECK(QLineF(initial, map.worldToScreen(a)).length() > 1);
    map.fitMap();

    int submissions = 0;
    QJsonArray stroke;
    double radius = 0;
    bool erase = false;
    map.painted = [&](const QJsonArray &path, double size, bool subtract) {
        ++submissions;
        stroke = path;
        radius = size;
        erase = subtract;
    };
    click(a);
    CHECK(submissions == 1 && !map.brushDragging() && radius == 7.5 && !erase && stroke.size() == 1);
    CHECK(QLineF(point(stroke, 0), a).length() < 1);
    const auto stamp = frame();
    map.clearBrushPreview();
    CHECK(frame() != stamp);
    const auto beforeStroke = frame();
    QTest::mousePress(&map, Qt::LeftButton, Qt::ShiftModifier, screen(a));
    CHECK(map.brushDragging());
    QTest::mouseMove(&map, screen(b));
    const auto sweeping = frame();
    const QPoint midpoint = screen((a + b) / 2) * sweeping.devicePixelRatio();
    CHECK(beforeStroke.pixelColor(midpoint) != sweeping.pixelColor(midpoint));
    map.setBrush(true, 11);
    QTest::mouseRelease(&map, Qt::LeftButton, Qt::ShiftModifier, screen(c));
    CHECK(submissions == 2 && radius == 7.5 && erase && stroke.size() == 3);
    CHECK(QLineF(point(stroke, 2), c).length() < 1);
    QTest::mousePress(&map, Qt::LeftButton, Qt::NoModifier, screen(d));
    map.clearBrushPreview();
    CHECK(map.brushDragging());
    QTest::keyClick(&map, Qt::Key_Escape);
    QTest::mouseRelease(&map, Qt::LeftButton, Qt::NoModifier, screen(d));
    CHECK(submissions == 2 && !map.brushDragging());
    drag(Qt::RightButton, screen(a), screen(a) + QPoint(35, 18));
    CHECK(submissions == 2 && QLineF(initial, map.worldToScreen(a)).length() > 1);
    map.fitMap();
    QTest::mousePress(&map, Qt::LeftButton, Qt::NoModifier, screen(d));
    map.setBrush(false, 11);
    QTest::mouseRelease(&map, Qt::LeftButton, Qt::NoModifier, screen(d));
    CHECK(submissions == 2 && !map.brushDragging());
    return true;
}

} // namespace

int main(int argc, char **argv) {
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QApplication app(argc, argv);
    app.setStyle("windows");
#ifdef Q_OS_WIN
    QFontDatabase::addApplicationFont(qEnvironmentVariable("SystemRoot") + "/Fonts/segoeui.ttf");
    app.setFont(QFont("Segoe UI", 9));
#endif
    if (!exercise()) {
        return 1;
    }
    qInfo() << "Region map PASS" << "relief, boundary edits, snapping, undo/redo, sampling, brush strokes, cancel, zoom and pan";
    return 0;
}

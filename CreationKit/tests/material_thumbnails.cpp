// Standalone Qt test, same sources as region_texture_actions.cpp.
// Arguments: project directory, engine executable, material res:// path, expected albedo res:// path.
#include "ContentBridge.h"
#include "MaterialThumbnails.h"
#include "RegionTextureEditor.h"
#include "TerrainTextureThumbnail.h"

#include <QApplication>
#include <QComboBox>
#include <QElapsedTimer>
#include <QSignalSpy>
#include <QTreeWidget>
#include <QtTest/QTest>

#define REQUIRE(c) do { if (!(c)) { qCritical() << "FAIL" << __LINE__ << #c; return 1; } } while (false)

int main(int argc, char **argv) {
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QApplication app(argc, argv);
    const auto args = app.arguments();
    REQUIRE(args.size() == 5);
    const QString material = args.at(3);
    const QString albedo = args.at(4);
    auto &service = MaterialThumbnails::instance();
    service.configure({args.at(1), args.at(2), {}});
    QSignalSpy resolved(&service, &MaterialThumbnails::ready);
    QSignalSpy decoded(&service, &MaterialThumbnails::iconReady);
    QJsonArray sets;
    for (int i = 0; i < 49999; ++i) {
        sets.append(QJsonObject{{"path", QString("res://materials/fixture_%1.tres").arg(i)},
                                {"name", QString("Fixture %1").arg(i)}});
    }
    sets.append(QJsonObject{{"path", material}, {"name", "Visible fixture"}});
    RegionTextureEditor editor(nullptr);
    editor.setProjectPath(args.at(1));
    QElapsedTimer timer;
    timer.start();
    editor.setTextureSets(sets);
    editor.setRegion({{"id", "sample"}, {"terrain_enabled", true},
                      {"textures", QJsonArray{QJsonObject{{"material", material}, {"density", 70}, {"parent", -1}}}}});
    qInfo() << "50,000 identities assigned in" << timer.elapsed() << "ms";
    auto *combo = editor.findChild<QComboBox *>("regionTextureMaterial");
    REQUIRE(combo && combo->count() == 50001 && combo->currentData() == material);
    TerrainTextureThumbnail palette(nullptr);
    palette.setProjectPath(args.at(1));
    palette.setMaterial("Shared", material);
    QTest::qWait(70);
    REQUIRE(resolved.isEmpty() && decoded.isEmpty());

    QWidget table;
    QStringList rows;
    for (int i = 0; i < 80; ++i) {
        rows.append(sets.at(i).toObject().value("path").toString());
    }
    service.setVisiblePaths(&table, rows);
    service.setVisiblePaths(&table, {material});
    editor.show();
    palette.show();
    REQUIRE(QTest::qWaitFor([&] { return !palette.icon().isNull(); }, 12000));
    REQUIRE(service.lookup(material).value("albedo") == albedo);
    REQUIRE(resolved.size() == 1 && decoded.size() == 1 && decoded.at(0).at(0) == albedo);
    for (int i = 0; i < 10; ++i) {
        service.request(material);
        REQUIRE(!service.icon(service.lookup(material)).isNull());
    }
    QTest::qWait(70);
    REQUIRE(resolved.size() == 1 && decoded.size() == 1);
    service.setVisiblePaths(&table, rows);
    REQUIRE(QTest::qWaitFor([&] { return resolved.size() == 81; }));
    REQUIRE(!service.lookup(rows.last()).isEmpty() && !service.lookup(rows.first()).isEmpty());
    service.invalidate(material);
    REQUIRE(QTest::qWaitFor([&] { return resolved.size() == 82 && decoded.size() == 2; }));
    editor.hide();
    palette.hide();
    service.setVisiblePaths(&table, {});
    service.invalidate();
    QTest::qWait(100);
    REQUIRE(resolved.size() == 82 && decoded.size() == 2);
    service.configure({});
    qInfo() << "Visibility, shared decode, scrolling, 64+16 batching, refresh and shutdown passed";
    return 0;
}

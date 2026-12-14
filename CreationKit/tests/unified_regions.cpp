// Standalone Qt Widgets + Qt Test check. Link the Kit objects except main.cpp
// and compile this file with MinGW -fno-access-control to inject bridge replies.
#include "Appearance.h"
#include "RegionDialog.h"
#include <QLineEdit>
#include <QLabel>
#include "RegionMap.h"
#include "RegionObjectEditor.h"
#include "RegionTextureEditor.h"
#include <QDir>
#include "RenderWindow.h"
#include "TerrainLayerPanel.h"

#include <QAction>
#include <QApplication>
#include <QFile>
#include <QHeaderView>
#include <QJsonDocument>
#include <QMessageBox>
#include <QMenu>
#include <QScrollArea>
#include <QScrollBar>
#include <QCheckBox>
#include <QComboBox>
#include <QDoubleSpinBox>
#include <QFontDatabase>
#include <QListWidget>
#include <QPushButton>
#include <QToolButton>
#include <QSettings>
#include <QSlider>
#include <QSpinBox>
#include <QTabBar>
#include <QTemporaryDir>
#include <QTreeWidget>
#include <QtTest/QTest>

#define REQUIRE(c) do { if (!(c)) { qCritical() << "FAIL" << __LINE__ << #c; return 1; } } while (false)

static QJsonObject readJson(const QString &path) {
    QFile f(path);
    return f.open(QIODevice::ReadOnly) ? QJsonDocument::fromJson(f.readAll()).object() : QJsonObject{};
}

static bool writeJson(const QString &path, const QJsonObject &obj) {
    QFile f(path);
    const QByteArray bytes = QJsonDocument(obj).toJson(QJsonDocument::Compact);
    return f.open(QIODevice::WriteOnly) && f.write(bytes) == bytes.size() && f.flush();
}

int main(int argc, char **argv) {
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QCoreApplication::setAttribute(Qt::AA_DontUseNativeDialogs);
    QApplication app(argc, argv);
    REQUIRE(app.platformName() == "offscreen");
    app.setStyle("windows");
    app.setOrganizationName("IsolatedPreview");
    app.setApplicationName("UnifiedRegionsTest");
    QTemporaryDir preferences;
    REQUIRE(preferences.isValid());
    QSettings::setDefaultFormat(QSettings::IniFormat);
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, preferences.path());
    REQUIRE(QSettings().fileName().startsWith(preferences.path()));
#ifdef Q_OS_WIN
    QFontDatabase::addApplicationFont(qEnvironmentVariable("SystemRoot") + "/Fonts/segoeui.ttf");
    app.setFont(QFont("Segoe UI", 9));
#endif

    if (qEnvironmentVariableIsEmpty("KIT_WINDOWS_LIGHT")) {
        Appearance::apply(app);
    }
    const auto screens = qEnvironmentVariable("KIT_REGIONS_SCREENS");
    // No executable, project or scheduled catalogue reads. Inject only in-memory fixtures.
    const WorkspacePaths paths{preferences.path(), {}, {}};
    RenderWindow render;
    RegionDialog scene(paths, nullptr, RegionDialog::Mode::Scene);
    RegionDialog editor(paths, nullptr, RegionDialog::Mode::RegionMap);
    for (auto *dialog : {&scene, &editor}) {
        QCoreApplication::removePostedEvents(dialog, QEvent::MetaCall);
    }
    auto *timing = scene.previewToolbar_->findChild<QComboBox *>("worldAccumulationTiming");
    REQUIRE(timing && timing->isEnabled() && timing->currentText() == "Fast");
    REQUIRE(!scene.previewEnvironment()["game_accumulation"].toBool(true));
    timing->setCurrentIndex(timing->findData(true));
    REQUIRE(scene.environmentDirty_ && scene.previewEnvironment()["game_accumulation"].toBool());
    REQUIRE(QSettings().value("previewWeather/gameAccumulation").toBool());
    scene.environmentSource_->setCurrentIndex(1);
    REQUIRE(scene.previewEnvironment()["game_accumulation"].toBool() && timing->isEnabled());
    if (!screens.isEmpty()) {
        auto *panel = scene.previewToolbar_;
        panel->show();
        for (int width : {panel->minimumSizeHint().width(), 480}) {
            panel->resize(width, panel->sizeHint().height());
            QApplication::processEvents();
            REQUIRE(panel->grab().save(QDir(screens).filePath(QString("accumulation-%1.png").arg(width))));
        }
        panel->hide();
    }
    timing->setCurrentIndex(timing->findData(false));
    scene.environmentSource_->setCurrentIndex(0);
    REQUIRE(!scene.previewEnvironment()["game_accumulation"].toBool(true) && timing->isEnabled());
    scene.environmentDelay_.stop();
    scene.environmentDirty_ = false;
    const QString level = "res://scenes/levels/offscreen.tscn";
    const QString sand = "res://materials/sand.tres";
    const QString shale = "res://materials/shale.tres";
    const QString salt = "res://materials/salt.tres";
    const QJsonArray sets{QJsonObject{{"path", sand}, {"name", "Sand"}},
                          QJsonObject{{"path", shale}, {"name", "Shale"}},
                          QJsonObject{{"path", salt}, {"name", "Salt"}}};
    const QJsonObject grid{{"origin", QJsonArray{-125, -125}}, {"extent", QJsonArray{250, 250}}, {"cell_size", 125}};
    QJsonObject fixture{{"ok", true}, {"level", level}, {"grid", grid}, {"revision", "mock"},
                        {"unified_regions", QJsonArray{}}, {"texture_sets", sets}, {"generated_paths", QJsonObject{}}};
    {
        const QSignalBlocker block(editor.level_);
        editor.level_->addItem("Offscreen", level);
    }
    editor.receiveLevel(fixture, false);
    editor.show();
    editor.activateWindow();
    QTest::qWait(35);
    REQUIRE(editor.list_->count() == 0 && !editor.dirty_);
    REQUIRE(editor.regionTabs_->count() == 4 && !editor.paintRegions3D_->isEnabled());

    auto oversized = fixture;
    auto outside = QJsonArray{QJsonArray{0,0},QJsonArray{132,0},QJsonArray{135,135},QJsonArray{0,138}};
    const auto input = qgetenv("KIT_OUTLINE_FIXTURE");
    if (!input.isEmpty()) outside = QJsonDocument::fromJson(input).array();
    oversized["unified_regions"] = QJsonArray{QJsonObject{{"name","Edge"},{"id","edge"},{"points",outside},{"areas",QJsonArray{}}}};
    editor.receiveLevel(oversized,false);
    auto *fitMenu = editor.draw_->menu();
    REQUIRE(fitMenu && QMetaObject::invokeMethod(fitMenu,"aboutToShow"));
    fitMenu->actions().first()->trigger();
    const auto trimmed = editor.regions_.at(0)["points"].toArray();
    REQUIRE(editor.dirty_ && trimmed.contains(QJsonArray({125,125})));
    for (const auto &vertex : trimmed)
        REQUIRE(qAbs(vertex[0].toDouble()) <= 125 && qAbs(vertex[1].toDouble()) <= 125);
    editor.undoBoundary_->click();
    REQUIRE(!editor.dirty_ && editor.regions_.at(0)["points"].toArray()==outside);
    qInfo() << "Fit Area to Terrain + undo PASS" << outside.size() << "->" << trimmed.size();
    editor.receiveLevel(fixture,false);

    auto many = fixture;
    many["max_regions"] = 512;
    QJsonArray rows;
    for (int i = 0; i < 300; ++i) {
        rows.append(QJsonObject{{"name", QStringLiteral("Region %1").arg(i)}, {"id", QString::number(i)},
                                 {"points", QJsonArray{QJsonArray{0, 0}, QJsonArray{1, 0}, QJsonArray{0, 1}}}});
    }
    many["unified_regions"] = rows;
    editor.receiveLevel(many, false);
    REQUIRE(editor.add_->isEnabled());
    editor.regionFilter_->setText("REGION 299");
    REQUIRE(editor.boundaryKey() == "299" && editor.list_->isRowHidden(0));
    editor.regionFilter_->setText("no match");
    REQUIRE(editor.boundaryKey().isEmpty() && !editor.remove_->isEnabled());
    editor.selectArea("133/0");
    REQUIRE(editor.regionFilter_->text().isEmpty() && editor.boundaryKey() == "133" && !editor.dirty_);
    editor.receiveLevel(fixture, false);

    // The paint palette requests the Landscape Textures page of the loaded world.
    bool opened = false;
    scene.regionsRequested = [&](const QString &path, bool textures) { opened = path == level && textures; };
    scene.loadedLevel_ = level;
    const QJsonArray targets{QJsonObject{{"name", "Sand"}, {"key", "base"}, {"material", sand}}};
    {
        const QSignalBlocker block(scene.layerPanel_); // Skip thumbnail bridge requests.
        scene.layerPanel_->setState({{"palette", QJsonObject{{"targets", targets}}}, {"catalog", sets}});
    }
    auto *regions = scene.layerPanel_->findChild<QPushButton *>("paletteRegions");
    scene.previewReady_ = true;
    scene.refreshActions();
    REQUIRE(regions && regions->isEnabled());
    regions->click();
    scene.previewReady_ = false;
    REQUIRE(opened);

    editor.add_->click();
    REQUIRE(editor.list_->count() == 1 && editor.area_->count() == 1);
    auto region = [&] { return editor.regions_.at(0).toObject(); };
    const QString id = region()["id"].toString();
    REQUIRE(!id.isEmpty() && region()["textures"].toArray().isEmpty());
    auto *map = editor.regionMap_;
    auto click = [map](int x, int z) {
        QTest::mouseClick(map, Qt::LeftButton, Qt::NoModifier, map->worldToScreen({double(x), double(z)}).toPoint());
    };
    editor.draw_->click();
    REQUIRE(map->isDrawing() && !editor.save_->isEnabled());
    click(-95, -75);
    click(-12, -79);
    click(-18, 50);
    QTest::keyClick(map, Qt::Key_Return);
    const auto first = region()["points"].toArray();
    REQUIRE(!map->isDrawing() && first.size() == 3 && editor.dirty_);
    editor.addArea_->click();
    REQUIRE(editor.area_->count() == 2 && editor.area_->currentIndex() == 1);
    editor.draw_->click();
    click(15, 25);
    click(30, -70);
    click(90, 50);
    editor.finish_->click();
    const auto extra = region()["areas"].toArray();
    REQUIRE(extra.size() == 1 && extra.at(0).toArray().size() == 3 && region()["points"].toArray() == first);
    editor.undoBoundary_->click();
    REQUIRE(region()["areas"].toArray() != extra && region()["points"].toArray() == first);
    editor.redoBoundary_->click();
    REQUIRE(region()["areas"].toArray() == extra && region()["points"].toArray() == first);

    editor.regionTabs_->setCurrentIndex(1);
    auto *terrain = editor.findChild<QCheckBox *>("regionTerrainEnabled");
    auto *tree = editor.findChild<QTreeWidget *>("regionTextures");
    auto *seed = editor.findChild<QSpinBox *>("regionSeed");
    auto *material = editor.findChild<QComboBox *>("regionTextureMaterial");
    auto *parent = editor.findChild<QPushButton *>("regionAddParent");
    auto *child = editor.findChild<QPushButton *>("regionAddChild");
    auto *up = editor.findChild<QPushButton *>("regionTextureUp");
    auto *density = editor.findChild<QDoubleSpinBox *>("regionTextureDensity");
    auto *slope = editor.findChild<QDoubleSpinBox *>("regionTextureSlopeMin");
    auto *slopeFalloff = editor.findChild<QDoubleSpinBox *>("regionTextureSlopeFalloff");
    auto *heightFalloff = editor.findChild<QDoubleSpinBox *>("regionTextureHeightFalloff");
    REQUIRE(slopeFalloff && heightFalloff && !slopeFalloff->toolTip().isEmpty() && !heightFalloff->toolTip().isEmpty());
    REQUIRE(terrain && tree && seed && material && parent && child && up && density && slope);
    terrain->setChecked(true);
    REQUIRE(parent->isEnabled() && !child->isEnabled() && tree->topLevelItemCount() == 0);
    seed->setValue(123);
    parent->click();
    material->setCurrentIndex(material->findData(sand));
    heightFalloff->setValue(8.25);
    child->click();
    REQUIRE(heightFalloff->value() == 0 && slopeFalloff->value() == 0);
    material->setCurrentIndex(material->findData(shale));
    density->setValue(35);
    slope->setValue(21.5);
    slopeFalloff->setValue(4);
    REQUIRE(tree->topLevelItemCount() == 1 && tree->topLevelItem(0)->childCount() == 1);
    parent->click();
    material->setCurrentIndex(material->findData(salt));
    tree->topLevelItem(0)->setExpanded(false);
    up->click();
    const auto rules = region()["textures"].toArray();
    REQUIRE(rules.size() == 3 && rules.at(0)["material"] == salt && rules.at(1)["material"] == sand);
    REQUIRE(rules.at(1)["parent"] == -1 && rules.at(2)["parent"] == 1 && rules.at(2)["material"] == shale);
    REQUIRE(rules.at(2)["density"] == 35 && rules.at(2)["slope_min"] == 21.5);
    REQUIRE(rules.at(1)["height_falloff"] == 8.25 && rules.at(2)["slope_falloff"] == 4);
    REQUIRE(region()["seed"] == 123 && region()["terrain_enabled"].toBool());

    // Both channels keep the same record, boundaries and rules even when toggled off.
    terrain->setChecked(false);
    REQUIRE(!tree->isEnabled() && region()["textures"].toArray() == rules);
    terrain->setChecked(true);
    editor.regionTabs_->setCurrentIndex(3);
    editor.climateEnabled_->setChecked(true);
    const QString climate = "res://climates/arid.tres";
    editor.climate_->addItem("Arid", climate);
    editor.climate_->setCurrentIndex(editor.climate_->findData(climate));
    REQUIRE(region()["climate_enabled"].toBool() && region()["climate"] == climate);
    REQUIRE(region()["id"] == id && region()["points"].toArray() == first && region()["areas"].toArray() == extra);
    REQUIRE(region()["textures"].toArray() == rules && editor.save_->isEnabled());
    fixture["unified_regions"] = editor.regions_;
    editor.receiveLevel(fixture, false);
    editor.regionTabs_->setCurrentIndex(1);
    REQUIRE(!editor.dirty_ && editor.save_->isEnabled() && editor.list_->count() == 1);
    REQUIRE(editor.area_->count() == 2 && editor.climate_->currentData() == climate);
    REQUIRE(tree->topLevelItemCount() == 2 && tree->topLevelItem(1)->childCount() == 1);
    tree->setCurrentItem(tree->topLevelItem(1)->child(0));
    REQUIRE(material->currentData() == shale && density->value() == 35 && slope->value() == 21.5);
    REQUIRE(slopeFalloff->value() == 4 && heightFalloff->value() == 0);
    REQUIRE(editor.regions_ == fixture["unified_regions"].toArray());
    qInfo() << "Unified region palette, two polygons, undo/redo, texture hierarchy, climate and reload passed";
    const auto headerClick = [](QTreeWidget *table, int column) {
        auto *header = table->header();
        const int x = header->sectionViewportPosition(column) + header->sectionSize(column) / 2;
        QTest::mouseClick(header->viewport(), Qt::LeftButton, Qt::NoModifier, QPoint(x, header->height() / 2));
        QCoreApplication::processEvents();
    };
    REQUIRE(editor.save_->isEnabled() && editor.save_->text() == "Save Regions" && !editor.findChild<QPushButton *>("regionGenerate"));
    tree->setCurrentItem(tree->topLevelItem(1));
    density->setValue(8);
    auto sortedRules = region()["textures"].toArray();
    REQUIRE(editor.isWindowModified() && !editor.unsaved_->isHidden() && sortedRules.at(1)["density"] == 8);
    REQUIRE(tree->header()->sortIndicatorSection() == -1);
    headerClick(tree, 1);
    REQUIRE(tree->topLevelItem(0)->text(0) == "Sand" && tree->topLevelItem(0)->childCount() == 1);
    REQUIRE(tree->header()->sectionResizeMode(0) == QHeaderView::Interactive && tree->header()->sectionResizeMode(1) == QHeaderView::Interactive);
    const int width = tree->columnWidth(1);
    tree->setColumnWidth(1, width + 15);
    REQUIRE(tree->columnWidth(1) == width + 15);
    tree->setColumnWidth(1, width);
    tree->setCurrentItem(tree->topLevelItem(0)->child(0));
    REQUIRE(density->keyboardTracking() && seed->keyboardTracking());
    auto echo = fixture;
    echo["unified_regions"] = editor.regions_;
    editor.receiveLevel(echo, true);
    REQUIRE(tree->currentItem() == tree->topLevelItem(0)->child(0) && material->currentData() == shale);
    REQUIRE(tree->header()->sortIndicatorSection() == 1);
    QString openedPath;
    editor.openTextureSet = [&](const QString &path) { openedPath = path; };
    editor.findChild<QPushButton *>("regionOpenTextureSet")->click();
    REQUIRE(openedPath == shale && !editor.dirty_);
    tree->setCurrentItem(tree->topLevelItem(0));
    density->setValue(9);
    auto changed = sortedRules[1].toObject();
    changed["density"] = 9;
    sortedRules[1] = changed;
    REQUIRE(region()["textures"].toArray() == sortedRules);
    headerClick(tree, 1);
    REQUIRE(tree->topLevelItem(0)->text(0) == "Salt" && tree->header()->sortIndicatorOrder() == Qt::DescendingOrder);
    headerClick(tree, 1);
    REQUIRE(tree->header()->sortIndicatorSection() == -1 && tree->topLevelItem(1)->text(0) == "Sand");
    headerClick(tree, 1);
    tree->setCurrentItem(tree->topLevelItem(0));
    REQUIRE(up->isEnabled());
    up->click();
    REQUIRE(tree->header()->sortIndicatorSection() == -1);
    REQUIRE(region()["textures"].toArray().at(0)["material"] == sand && region()["textures"].toArray().at(1)["parent"] == 0);
    REQUIRE(region()["textures"].toArray().at(2)["material"] == salt && tree->topLevelItem(0)->childCount() == 1);
    editor.receiveLevel(fixture, false);

    for (const auto size : {QSize(1160, 735), QSize(840, 510)}) {
        editor.resize(size);
        for (int page = 0; page < editor.regionTabs_->count(); ++page) {
            editor.regionTabs_->setCurrentIndex(page);
            QTest::qWait(15);
            if (!screens.isEmpty()) {
                REQUIRE(editor.grab().save(screens + QString("/regions-%1-%2.png").arg(size.width()).arg(page)));
            }
            auto *scroll = editor.findChild<QScrollArea *>();
            REQUIRE(scroll && !scroll->horizontalScrollBar()->maximum());
            REQUIRE(editor.rect().contains(editor.save_->mapTo(&editor, editor.save_->rect().bottomRight())));
            REQUIRE(editor.rect().contains(editor.paintRegions3D_->mapTo(&editor, editor.paintRegions3D_->rect().bottomRight())));
        }
    }
    qInfo() << "Texture sort, resize, third-click restore and authored order passed. Layout" << editor.size();

    scene.landscapeWindow_->show();
    QTest::qWait(15);
    REQUIRE(scene.landscapeModes_->currentIndex() == 0 && !scene.targets_->isVisible());
    scene.landscapeModes_->setCurrentIndex(1);
    REQUIRE(scene.targets_->isVisible());
    scene.landscapeModes_->setCurrentIndex(0);
    scene.landscapeWindow_->hide();
    scene.previewSession_ = std::make_unique<QTemporaryDir>();
    REQUIRE(scene.previewSession_->isValid());
    scene.previewReady_ = true;
    scene.previewRendering_ = false;
    scene.loading_ = false;
    scene.refreshActions();
    const QJsonArray props{QJsonObject{{"name", "Rock"}, {"id", "r"}, {"locked", false}},
                           QJsonObject{{"name", "Arch"}, {"id", "a"}, {"locked", true}}};
    auto *picker = scene.propPicker_;
    picker->window()->show();
    scene.applyPropState(1, {{"items", props}, {"selected", "a"}});
    QTest::qWait(15);
    headerClick(picker, 0);
    scene.refreshPropActions();
    REQUIRE(picker->topLevelItem(0)->text(0) == "Arch" && scene.propLock_->text() == "Unlock");
    for (int i = 0; i < picker->columnCount(); ++i) {
        REQUIRE(picker->header()->sectionResizeMode(i) == QHeaderView::Interactive);
    }
    headerClick(picker, 0);
    headerClick(picker, 0);
    REQUIRE(picker->topLevelItem(0)->text(0) == "Rock" && picker->currentItem()->text(0) == "Arch");
    picker->window()->hide();
    qInfo() << "Props sort retains lock/selection, Sculpt/Paint page switch passed";

    editor.hide();
    editor.linkRegionScene(&scene);
    scene.regionOverlayRequested = [&](const QString &path) { editor.toggleRegionOverlay(path); };
    const auto path = [&](const QString &file) { return scene.previewSession_->filePath(file + ".json"); };
    auto request = [&] { return readJson(path("request")); };
    auto ack = [&] {
        const auto req = request();
        if (scene.previewAction_.isEmpty() || req["action"] != scene.previewAction_ || req["id"].toInteger() != scene.requestId_) {
            return false;
        }
        if (!writeJson(path("response"), {{"ok", true}, {"id", scene.requestId_}, {"enabled", false}})) {
            return false;
        }
        scene.pollPreview();
        return true;
    };
    // A draft works with the color overlay off. Dragging sends the latest value
    // per time slice, and a late status from an earlier request cannot win.
    REQUIRE(!editor.showRegions3D_->isChecked());
    scene.environmentDelay_.stop();
    scene.environmentDirty_ = false;
    // A blocked request path must never tear down a working renderer.
    REQUIRE(QDir().mkdir(path("request")));
    REQUIRE(scene.requestPreview("release_input") && scene.previewReady_ && !scene.unsentPreview_.isEmpty());
    const auto retryId = scene.requestId_;
    scene.pollPreview();
    REQUIRE(scene.previewReady_ && !scene.unsentPreview_.isEmpty() && scene.requestId_ == retryId);
    REQUIRE(QDir().rmdir(path("request")));
    scene.pollPreview();
    REQUIRE(scene.unsentPreview_.isEmpty() && request()["id"] == retryId && ack());
    REQUIRE(scene.previewReady_ && scene.previewAction_.isEmpty());
    const auto originalSeed = seed->value();
    seed->setValue(originalSeed + 1);
    REQUIRE(editor.landscapeDirty_ && scene.regionDraftDelay_.isActive());
    seed->setValue(originalSeed + 2);
    QTest::qWait(130);
    REQUIRE(request()["action"] == "region_draft" && request()["active"].toBool());
    REQUIRE(request()["saved_regions"] == fixture["unified_regions"]);
    REQUIRE(request()["unified_regions"].toArray().at(0)["seed"].toInt() == originalSeed + 2);
    const auto firstId = request().value("id");
    seed->setValue(originalSeed + 4);
    QTest::qWait(100);
    REQUIRE(!scene.regionDraftDelay_.isActive() && request()["id"] == firstId);
    seed->setValue(originalSeed + 3);
    REQUIRE(!scene.regionDraftDelay_.isActive() && ack());
    REQUIRE(request()["action"] == "region_draft" && !request().contains("saved_regions"));
    REQUIRE(request()["base_id"] == firstId && !request().contains("unified_regions"));
    const auto changes = request()["region_changes"].toArray();
    REQUIRE(changes.size() == 1 && changes[0]["index"] == 0 && changes[0]["row"]["seed"] == originalSeed + 3);
    REQUIRE(request()["id"] != firstId && ack());
    auto *warning = editor.findChild<QLabel *>("regionPreviewWarning");
    REQUIRE(warning && warning->isHidden());
    REQUIRE(writeJson(path("region_draft_status"), {{"id", firstId}, {"ok", false}, {"message", "old"}}));
    scene.readRegionDraftStatus();
    REQUIRE(editor.status_->text() != "old" && warning->isHidden());
    REQUIRE(writeJson(path("region_draft_status"), {{"id", scene.requestId_}, {"message", "current"}}));
    scene.readRegionDraftStatus();
    REQUIRE(editor.status_->text() == "current");
    seed->setValue(originalSeed);
    REQUIRE(!editor.dirty_ && request()["action"] == "region_draft" && !request()["active"].toBool() && ack());
    editor.climateEnabled_->toggle();
    REQUIRE(editor.dirty_ && !editor.landscapeDirty_ && !scene.regionDraftDelay_.isActive());
    editor.climateEnabled_->toggle();
    REQUIRE(!editor.dirty_);
    editor.regionTabs_->setCurrentIndex(1);
    editor.textureEditor_->setConditionCatalog({QJsonObject{{"id","GetSlope"},{"type","number"},{"unit","°"},
            {"contexts",QJsonArray{"Terrain Generation"}}}});
    editor.textureEditor_->selectRuleIndex(0);
    const auto originalRows = editor.regions_;
    for (const bool influence : {false,true}) {
        auto *addItem = editor.textureEditor_->findChild<QToolButton *>(influence ? "regionAddInfluence" : "regionAddCondition");
        REQUIRE(addItem && addItem->isEnabled());
        addItem->click();
        auto *item = editor.textureEditor_->findChild<QDialog *>("regionConditionItem");
        REQUIRE(item);
        auto *mode = item->findChild<QComboBox *>("conditionPreviewMode");
        auto *function = item->findChild<QComboBox *>("conditionFunctions");
        REQUIRE(mode && function && mode->currentData() == "selected");
        function->setCurrentIndex(0);
        function->activated(0);
        auto *number = item->findChild<QDoubleSpinBox *>(influence ? "conditionHigh" : "conditionValue");
        REQUIRE(number);
        number->setValue(35);
        QTest::qWait(100);
        REQUIRE(!editor.dirty_ && editor.regions_ == originalRows && editor.ruleView_->currentIndex() == 1);
        const auto live = request();
        REQUIRE(live["action"] == "region_draft" && live["inspect"]["view"] == "selected" && live["inspect"]["term"] == 0);
        const auto term = live["unified_regions"][0]["textures"][0][influence ? "influences" : "conditions"][0];
        REQUIRE(term["function"] == "GetSlope" && term[influence ? "high" : "value"] == 35 && ack());
        const auto capture = qEnvironmentVariable("KIT_ITEM_CAPTURE");
        if (!capture.isEmpty()) REQUIRE(item->grab().save(capture + (influence ? "-influence.png" : "-condition.png")));
        mode->setCurrentIndex(2);
        mode->activated(2);
        QTest::qWait(100);
        REQUIRE(request()["inspect"].toObject()["view"] == "combined" && ack());
        auto *toggle = item->findChild<QCheckBox *>("conditionPreview");
        REQUIRE(toggle && toggle->isChecked());
        toggle->click();
        REQUIRE(!mode->isEnabled() && editor.ruleView_->currentIndex() == 0);
        REQUIRE(!request()["active"].toBool() && ack());
        number->setValue(36);
        QTest::qWait(100);
        REQUIRE(scene.previewAction_.isEmpty());
        toggle->click();
        REQUIRE(mode->isEnabled() && editor.ruleView_->currentIndex() == 2);
        QTest::qWait(100);
        REQUIRE(request()["active"].toBool() && ack());
        toggle->click();
        item->reject();
        QApplication::sendPostedEvents(nullptr,QEvent::DeferredDelete);
        REQUIRE(!editor.dirty_ && editor.regions_ == originalRows && editor.pendingField_.isEmpty());
        REQUIRE(!request()["active"].toBool() && ack());
    }
    editor.textureEditor_->setConditionCatalog({QJsonObject{{"id","GetDistanceToRegionCorner"},{"type","number"},{"unit","m"},
            {"contexts",QJsonArray{"Terrain Generation"}},{"parameters",QJsonArray{QJsonObject{{"id","region"},{"type","region"},{"label","Region"}}}}}});
    editor.textureEditor_->findChild<QToolButton *>("regionAddInfluence")->click();
    auto *cornerItem = editor.textureEditor_->findChild<QDialog *>("regionConditionItem");
    REQUIRE(cornerItem);
    auto *fn = cornerItem->findChild<QComboBox *>("conditionFunctions");
    fn->setCurrentIndex(0);
    fn->activated(0);
    auto *corners = cornerItem->findChild<QComboBox *>("conditionCorner");
    REQUIRE(corners && corners->currentData() == "first");
    QTest::qWait(100);
    REQUIRE(ack());
    const float points[] = {1,1,1,1,3,4,3,4};
    const auto encoded = QByteArray(reinterpret_cast<const char *>(points),sizeof(points)).toBase64();
    const QJsonObject geometry{{"function","GetDistanceToRegionCorner"},{"refs",QString::fromLatin1(encoded)}};
    const QJsonObject part{{"bounds",QJsonArray{0,0,10,10}},{"w",1},{"h",1},{"values","AA=="},{"guide",geometry}};
    editor.showRegionPreviewResult({{"diagnostics",QJsonArray{part}},{"ok",true},{"exact",true}});
    REQUIRE(corners->count()==4 && corners->currentIndex()==2);
    REQUIRE(writeJson(path("region_corner"), {{"id",scene.sentDraftId_-1},{"sequence",1},{"x",3},{"z",4}}));
    scene.readRegionDraftStatus();
    REQUIRE(corners->currentIndex()==2);
    REQUIRE(writeJson(path("region_corner"), {{"id",scene.sentDraftId_},{"sequence",2},{"x",3},{"z",4}}));
    scene.readRegionDraftStatus();
    REQUIRE(corners->currentIndex()==3);
    const QJsonArray picked{3,4};
    REQUIRE(editor.pendingValue_.toArray().at(0)["args"]["corner"].toArray()==picked);
    cornerItem->findChild<QDoubleSpinBox *>("conditionHigh")->setValue(40);
    REQUIRE(editor.pendingValue_.toArray().at(0)["args"]["corner"].toArray()==picked);
    const auto capturePath = qEnvironmentVariable("KIT_ITEM_CAPTURE");
    if (!capturePath.isEmpty()) REQUIRE(cornerItem->grab().save(capturePath + "-corner.png"));
    cornerItem->reject();
    REQUIRE(editor.ruleView_->currentIndex()==0);
    QApplication::sendPostedEvents(nullptr,QEvent::DeferredDelete);
    REQUIRE(ack() && editor.regions_ == originalRows && !editor.dirty_);
    qInfo() << "Fixed corner, live condition and influence before OK, cancel and blocked transport recovery passed";
    // A first drop enables scattering in the same undo step. Restore the
    // pristine draft and ensure a late response cannot resurrect its objects.
    const QJsonArray objectRules{QJsonObject{{"asset", "res://models/rock.tscn"}, {"parent", -1}, {"ground", shale}}};
    editor.editObjectRules("object_rules", QJsonObject{{"objects", objectRules}, {"objects_enabled", true}});
    editor.objectEditor_->setRegion(region());
    REQUIRE(editor.landscapeDirty_ && region()["objects"].toArray() == objectRules && region()["objects_enabled"].toBool());
    QTest::qWait(100);
    REQUIRE(request()["action"] == "region_draft" && request()["unified_regions"].toArray().at(0)["objects"].toArray() == objectRules && ack());
    // The limit applies to the ground texture, not placement. Verify the
    // real slider dispatch and each distinct result against the request ID.
    auto *paintRadius = editor.findChild<QSlider *>("regionObjectGroundRadius_slider");
    REQUIRE(paintRadius && paintRadius->isEnabled());
    paintRadius->setValue(paintRadius->maximum());
    QTest::qWait(100);
    REQUIRE(request()["region_changes"].toArray().at(0)["row"]["objects"].toArray().at(0)["ground_radius"] == 64 && ack());
    REQUIRE(writeJson(path("region_draft_status"), {{"id", scene.requestId_}, {"ok", false}, {"objects_updated", true},
                                                    {"message", "Reduce paint radius."}}));
    scene.readRegionDraftStatus();
    REQUIRE(!warning->isHidden() && warning->text().contains("Ground Texture") && warning->toolTip().contains("Reduce paint radius."));
    REQUIRE(editor.status_->text() == "Reduce paint radius." && editor.dirty_);
    editor.undoBoundary_->click();
    QTest::qWait(100);
    REQUIRE(region()["objects"].toArray() == objectRules && ack());
    REQUIRE(writeJson(path("region_draft_status"), {{"id", scene.requestId_}, {"ok", false}, {"restored", true},
                                                    {"message", "Could not apply the preview."}}));
    scene.readRegionDraftStatus();
    REQUIRE(!warning->isHidden() && warning->text().contains("Saved terrain restored"));
    editor.redoBoundary_->click();
    QTest::qWait(100);
    REQUIRE(ack() && writeJson(path("region_draft_status"), {{"id", scene.requestId_}, {"ok", true}, {"message", "Updated."}}));
    scene.readRegionDraftStatus();
    REQUIRE(warning->isHidden() && editor.status_->text() == "Updated.");
    editor.undoBoundary_->click();
    QTest::qWait(100);
    REQUIRE(scene.previewAction_ == "region_draft" && writeJson(path("response"), {{"id", scene.requestId_},
            {"ok", false}, {"error", "Could not start preview."}}));
    scene.pollPreview();
    REQUIRE(!warning->isHidden() && warning->text().contains("out of date"));
    editor.undoBoundary_->click();
    REQUIRE(!editor.dirty_ && warning->isHidden() && !region()["objects_enabled"].toBool() && !request()["active"].toBool() && ack());
    editor.redoBoundary_->click();
    REQUIRE(editor.landscapeDirty_ && region()["objects"].toArray() == objectRules);
    auto *seedDrag = editor.findChild<QSlider *>("regionObjectSeed_slider");
    REQUIRE(seedDrag);
    seedDrag->setSliderDown(true);
    seedDrag->setValue(originalSeed + 4);
    seedDrag->setValue(originalSeed + 6);
    seedDrag->setValue(originalSeed + 8);
    seedDrag->setSliderDown(false);
    REQUIRE(seed->value() == originalSeed + 8);
    editor.undoBoundary_->click();
    REQUIRE(seed->value() == originalSeed && region()["objects"].toArray() == objectRules);
    editor.undoBoundary_->click();
    REQUIRE(!editor.dirty_);
    scene.regionMaterialSaved(sand);
    REQUIRE(request()["action"] == "region_material_saved" && request()["paths"].toArray().contains(sand) && ack());
    int sequence = 0;
    auto event = [&](QString command, const QJsonArray &shape = {}) {
        return QJsonObject{{"id", id + "/1"}, {"level", level}, {"revision", scene.regionRevision_},
                           {"sequence", ++sequence}, {"points", shape}, {"command", command}};
    };
    auto stroke = [&](const QJsonObject &payload) {
        if (!writeJson(path("region_stroke"), payload)) {
            return false;
        }
        scene.readRegionStrokes();
        scene.dispatchOverlay();
        return true;
    };
    REQUIRE(writeJson(path("region_open"), {{"sequence", 1}, {"command", "toggle"}}));
    scene.readLandscapeState();
    REQUIRE(!editor.isVisible() && scene.regionOverlayAction_->isChecked());
    REQUIRE(request()["action"] == "region_overlay" && request()["visible"].toBool() && !request()["paint"].toBool());
    REQUIRE(request()["records"].toArray().size() == 2 && ack());
    REQUIRE(stroke(event("pick")));
    REQUIRE(editor.selectedAreaId() == id + "/1" && scene.regionPainting() && !editor.isVisible());
    REQUIRE(request()["paint"].toBool() && ack());
    REQUIRE(!scene.landscapeAction_->isEnabled());
    REQUIRE(scene.saveAction_->shortcut().isEmpty() && scene.saveRegionsAction_->shortcut().isEmpty());
    int saveAllCalls = 0;
    scene.saveAllRequested = [&] { ++saveAllCalls; };
    REQUIRE(stroke(event("save")));
    QApplication::processEvents();
    REQUIRE(saveAllCalls == 1);
    const QJsonArray fresh{QJsonArray{18, 30}, QJsonArray{32, -75}, QJsonArray{91, 48}};
    auto split = event({});
    const QJsonArray island{QJsonArray{91, 70}, QJsonArray{108, 75}, QJsonArray{96, 93}};
    split["area_polygons"] = QJsonArray{fresh, island};
    split["area_index"] = 1;
    split["selected"] = id + "/2";
    REQUIRE(stroke(split) && editor.selectedAreaId() == id + "/2" && region()["areas"].toArray().size() == 2);
    REQUIRE(editor.area_->count() == 2 && editor.area_->currentIndex() == 1 && editor.draw_->menu());
    REQUIRE(region()["area_groups"].toArray() == QJsonArray({1, 2}) && region()["points"].toArray() == first);
    const auto overlay = editor.areaRecords();
    REQUIRE(overlay.size() == 3 && overlay[0]["area_index"] == 0 && overlay[1]["area_index"] == 1 && overlay[2]["area_index"] == 1);
    REQUIRE(overlay[1]["name"] == overlay[2]["name"] && overlay[0]["name"] != overlay[1]["name"]);
    auto wrongArea = event({});
    wrongArea["id"] = id + "/2";
    wrongArea["area_index"] = 0;
    wrongArea["area_polygons"] = QJsonArray{island};
    wrongArea["selected"] = id + "/0";
    REQUIRE(stroke(wrongArea) && editor.areaRecords() == overlay);
    auto undoSplit = event("undo");
    undoSplit["id"] = id + "/2";
    REQUIRE(stroke(undoSplit) && editor.selectedAreaId() == id + "/1" && region()["areas"].toArray() == extra && ack());
    REQUIRE(!region().contains("area_groups") && editor.draw_->menu());
    REQUIRE(stroke(event({}, fresh)));
    REQUIRE(region()["areas"].toArray().at(0).toArray() == fresh && region()["points"].toArray() == first);
    REQUIRE(editor.dirty_ && !editor.unsaved_->isHidden() && scene.mapStatus_->property("regionsUnsaved").toBool() && scene.saveRegionsAction_->isEnabled());
    REQUIRE(stroke(event("undo")) && region()["areas"].toArray() == extra && ack());
    REQUIRE(!editor.dirty_ && !scene.mapStatus_->property("regionsUnsaved").toBool() && scene.saveRegionsAction_->isEnabled());
    REQUIRE(stroke(event("redo")) && region()["areas"].toArray().at(0).toArray() == fresh && ack());
    const auto radius = editor.regionRadius_->value();
    const auto slow = event("radius_up");
    const auto fast = event("radius_up");
    REQUIRE(stroke(slow) && stroke(fast) && editor.regionRadius_->value() > radius * 1.15 && ack() && ack());
    for (const int distance : {0, 10, 30, 100}) {
        REQUIRE(stroke(event("falloff_" + QString::number(distance))) && editor.falloff_->value() == distance && ack());
    }
    REQUIRE(stroke(event("falloff_down")) && editor.falloff_->value() < 100 && ack());
    auto stale = event({}, extra.at(0).toArray());
    stale["revision"] = 0;
    REQUIRE(stroke(stale) && region()["areas"].toArray().at(0).toArray() == fresh);
    REQUIRE(stroke(event("stop")) && !scene.regionPainting() && scene.landscapeAction_->isEnabled() && ack());
    REQUIRE(scene.saveRegionsAction_->shortcut().isEmpty() && scene.saveAction_->shortcut().isEmpty());
    REQUIRE(writeJson(path("save_shortcut"), {{"sequence", 1}}));
    scene.readSculptState();
    scene.readSculptState();
    QApplication::processEvents();
    REQUIRE(saveAllCalls == 2);
    // Servicing the queued shortcut can also dispatch the last coalesced draft.
    // Acknowledge it before checking the separate overlay visibility command.
    if (scene.previewAction_ == "region_draft") {
        REQUIRE(request()["action"] == "region_draft" && ack());
    }
    scene.regionOverlayAction_->trigger();
    REQUIRE(request()["action"] == "region_overlay" && !request()["visible"].toBool(true) && !editor.isVisible() && ack());

    bool prompted = false;
    QTimer::singleShot(30, &editor, [&] {
        if (auto *box = qobject_cast<QMessageBox *>(app.activeModalWidget())) {
            prompted = true;
            box->button(QMessageBox::Cancel)->click();
        }
    });
    const bool closed = editor.close();
    REQUIRE(!closed && prompted && editor.dirty_ && region()["areas"].toArray().at(0).toArray() == fresh);
    auto saved = fixture;
    saved["unified_regions"] = editor.regions_;
    if (scene.previewAction_ == "region_draft") {
        REQUIRE(ack());
    }
    REQUIRE(editor.landscapeDirty_);
    saved["generated"] = true;
    saved["generated_paths"] = QJsonObject{{"part", "res://generated.res"}};
    saved["generated_object_paths"] = QJsonObject{{"part", "res://object_example.res"}};
    editor.receiveLevel(saved, true);
    REQUIRE(editor.save_->isEnabled() && !editor.dirty_ && !editor.isWindowModified() && scene.saveRegionsAction_->isEnabled());
    REQUIRE(request()["action"] == "region_generated" && request()["generated_paths"] == saved["generated_paths"]);
    REQUIRE(request()["generated_object_paths"] == saved["generated_object_paths"] && ack());
    scene.stopPreview();
    REQUIRE(!editor.paintRegions3D_->isEnabled());
    editor.applyBrushAreas({fresh, island}, 1, false);
    const auto grouped = editor.regions_;
    saved["unified_regions"] = grouped;
    editor.receiveLevel(saved, false);
    REQUIRE(editor.area_->count() == 2 && editor.area_->currentIndex() == 1 && editor.selectedAreaId() == id + "/2");
    auto *contours = editor.draw_->menu();
    REQUIRE(contours && QMetaObject::invokeMethod(contours, "aboutToShow"));
    REQUIRE(contours->actions().size() == 4 && contours->actions().last()->isChecked());
    REQUIRE(contours->actions().first()->objectName() == "regionFitTerrain");
    contours->actions().at(2)->trigger();
    REQUIRE(map->isDrawing() && map->draftId_ == id + "/1" && !map->draftModified());
    REQUIRE(!editor.mergeAreas_->isEnabled());
    editor.cancelDrawing();
    editor.removeArea_->click();
    REQUIRE(editor.area_->count() == 1 && region()["areas"].toArray().isEmpty() && region()["points"].toArray() == first);
    REQUIRE(!editor.mergeAreas_->isEnabled());
    editor.undoBoundary_->click();
    REQUIRE(editor.regions_ == grouped && !editor.dirty_ && editor.area_->currentIndex() == 1);
    editor.addArea_->click();
    REQUIRE(editor.area_->count() == 3 && editor.area_->currentIndex() == 2 && region()["area_groups"].toArray() == QJsonArray({1, 2, 1}));
    REQUIRE(!editor.mergeAreas_->isEnabled());
    editor.undoBoundary_->click();
    REQUIRE(editor.regions_ == grouped && !editor.dirty_);

    // Keep the second contour of the active area selected across the merge and history.
    editor.show();
    editor.selectArea(id + "/2");
    REQUIRE(editor.mergeAreas_->isEnabled() && editor.area_->currentIndex() == 1);
    auto openMerge = [&] {
        QCoreApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
        editor.mergeAreas_->click();
        return editor.findChild<QDialog *>("regionMergeDialog");
    };
    auto *merge = openMerge();
    REQUIRE(merge && merge->isVisible());
    auto candidates = merge->findChildren<QCheckBox *>("regionMergeCandidate");
    REQUIRE(candidates.size() == 1 && candidates.first()->isChecked());
    REQUIRE(candidates.first()->property("areaIndex").isValid() && candidates.first()->property("areaIndex").toInt() == 0);
    merge->reject();
    REQUIRE(editor.regions_ == grouped && !editor.dirty_ && !editor.undoBoundary_->isEnabled());
    REQUIRE(editor.area_->currentIndex() == 1 && editor.selectedAreaId() == id + "/2");

    merge = openMerge();
    REQUIRE(merge && merge->isVisible());
    auto *applyMerge = merge->findChild<QPushButton *>("regionMergeApply");
    REQUIRE(applyMerge && applyMerge->isEnabled());
    applyMerge->click();
    const auto merged = editor.regions_;
    REQUIRE(editor.area_->count() == 1 && editor.area_->currentIndex() == 0 && editor.selectedAreaId() == id + "/2");
    REQUIRE(!editor.mergeAreas_->isEnabled() && editor.dirty_ && editor.isWindowModified());
    REQUIRE(region()["area_groups"].toArray() == QJsonArray({3}));
    REQUIRE(region()["points"].toArray() == first && region()["areas"].toArray() == QJsonArray({fresh, island}));
    editor.undoBoundary_->click();
    REQUIRE(editor.regions_ == grouped && !editor.dirty_ && editor.mergeAreas_->isEnabled());
    REQUIRE(editor.area_->currentIndex() == 1 && editor.selectedAreaId() == id + "/2");
    editor.redoBoundary_->click();
    REQUIRE(editor.regions_ == merged && editor.dirty_ && !editor.mergeAreas_->isEnabled());
    REQUIRE(editor.area_->currentIndex() == 0 && editor.selectedAreaId() == id + "/2");
    auto mergedReply = saved;
    mergedReply["unified_regions"] = merged;
    editor.receiveLevel(mergedReply, true);
    REQUIRE(!editor.dirty_ && !editor.isWindowModified() && editor.savedRegions_ == merged);
    editor.receiveLevel(mergedReply, false);
    REQUIRE(editor.regions_ == merged && editor.area_->count() == 1 && !editor.mergeAreas_->isEnabled());
    REQUIRE(editor.selectedAreaId() == id + "/2" && !editor.undoBoundary_->isEnabled());

    // Join areas 2 and 4 only. Area 1 stays first and area 3 follows the joined contours.
    const QJsonArray west{QJsonArray{-110, 85}, QJsonArray{-90, 85}, QJsonArray{-100, 100}};
    const QJsonArray south{QJsonArray{55, -100}, QJsonArray{80, -100}, QJsonArray{65, -90}};
    auto four = grouped.at(0).toObject();
    four["areas"] = QJsonArray{west, south, fresh, island};
    four["area_groups"] = QJsonArray{1, 1, 1, 2};
    auto fourReply = saved;
    fourReply["unified_regions"] = QJsonArray{four};
    editor.receiveLevel(fourReply, false);
    editor.selectArea(id + "/4");
    REQUIRE(editor.area_->count() == 4 && editor.area_->currentIndex() == 3 && editor.mergeAreas_->isEnabled());
    merge = openMerge();
    REQUIRE(merge && merge->isVisible());
    candidates = merge->findChildren<QCheckBox *>("regionMergeCandidate");
    applyMerge = merge->findChild<QPushButton *>("regionMergeApply");
    REQUIRE(candidates.size() == 3 && applyMerge && !applyMerge->isEnabled());
    for (auto *candidate : candidates) {
        REQUIRE(!candidate->isChecked() && candidate->property("areaIndex").toInt() < 3);
        if (candidate->property("areaIndex").toInt() == 1) {
            candidate->click();
        }
    }
    REQUIRE(applyMerge->isEnabled());
    applyMerge->click();
    REQUIRE(editor.area_->count() == 3 && editor.area_->currentIndex() == 1 && editor.selectedAreaId() == id + "/3");
    REQUIRE(region()["area_groups"].toArray() == QJsonArray({1, 3, 1}));
    REQUIRE(region()["points"].toArray() == first && region()["areas"].toArray() == QJsonArray({west, fresh, island, south}));
    editor.undoBoundary_->click();
    REQUIRE(region() == four && editor.area_->currentIndex() == 3 && editor.selectedAreaId() == id + "/4" && !editor.dirty_);

    merge = openMerge();
    REQUIRE(merge && merge->isVisible());
    auto *mergeAll = merge->findChild<QPushButton *>("regionMergeAll");
    applyMerge = merge->findChild<QPushButton *>("regionMergeApply");
    REQUIRE(mergeAll && applyMerge && !applyMerge->isEnabled());
    mergeAll->click();
    candidates = merge->findChildren<QCheckBox *>("regionMergeCandidate");
    REQUIRE(candidates.size() == 3 && applyMerge->isEnabled());
    for (auto *candidate : candidates) {
        REQUIRE(candidate->isChecked());
    }
    applyMerge->click();
    REQUIRE(editor.area_->count() == 1 && editor.selectedAreaId() == id + "/4" && !editor.mergeAreas_->isEnabled());
    REQUIRE(region()["points"].toArray() == first && region()["areas"].toArray() == four["areas"].toArray());
    REQUIRE(region()["area_groups"].toArray() == QJsonArray({5}));
    editor.undoBoundary_->click();
    REQUIRE(region() == four && !editor.dirty_ && editor.area_->currentIndex() == 3 && editor.selectedAreaId() == id + "/4");
    qInfo() << "Hidden R overlay, pick, brush, radial presets, area merges, undo/redo, close guard and generated-path notification passed";
    return 0;
}

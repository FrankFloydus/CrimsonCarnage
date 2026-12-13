// Qt Widgets, Test and Svg. Link RegionTextureEditor, ProjectImageReader, ImagePreview,
// Appearance, MaterialThumbnails and TextureCanvas (include both moc files). Windows also requires dwmapi.
#include "RegionTextureEditor.h"
#include "ContentBridge.h"
#include "MaterialThumbnails.h"

#include <QApplication>
#include <QComboBox>
#include <QDialog>
#include <QImage>
#include <QLabel>
#include <QFontDatabase>
#include <QHeaderView>
#include <QLineEdit>
#include <QListView>
#include <QMenu>
#include <QPushButton>
#include <QTemporaryDir>
#include <QToolButton>
#include <QDoubleSpinBox>
#include <QTreeWidget>
#include <QtTest/QTest>

#include <limits>

#define REQUIRE(c) do { if (!(c)) { qCritical() << "FAIL" << __LINE__ << #c; return 1; } } while (false)

int main(int argc, char **argv) {
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QApplication app(argc, argv);
    QFontDatabase::addApplicationFont(qEnvironmentVariable("SystemRoot") + "/Fonts/segoeui.ttf");
    app.setFont(QFont("Segoe UI", 9));
    const QString sand = "res://desert/sand.tres";
    const QString shale = "res://desert/shale.tres";
    const QString salt = "res://desert/salt.tres";
    const QString rock = "res://frozen/shale.tres";
    QTemporaryDir project;
    REQUIRE(project.isValid());
    const auto writeMap = [&](const QString &file, int width, Qt::GlobalColor color) {
        QImage image(width, 70, QImage::Format_RGB32);
        image.fill(color);
        return image.save(project.filePath(file));
    };
    REQUIRE(writeMap("rock.png", 160, Qt::green));
    REQUIRE(writeMap("shale.png", 120, Qt::blue));
    const QJsonArray sets{
        QJsonObject{{"name", "Sand"}, {"path", sand}, {"albedo_color", QJsonArray{1, 0, 0, 1}}},
        QJsonObject{{"name", "Shale"}, {"path", shale}, {"albedo", "res://shale.png"}, {"albedo_color", QJsonArray{1, 1, 0, 1}}},
        QJsonObject{{"name", "Salt"}, {"path", salt}, {"albedo", "res://missing.png"}},
        QJsonObject{{"name", "Shale"}, {"path", rock}, {"albedo", "res://rock.png"}}
    };
    const QJsonObject parent{{"parent", -1}, {"material", sand}, {"density", 90}};
    QJsonObject child{{"parent", 0}, {"material", shale}, {"density", 24}, {"clustering", 43},
                      {"slope_min", 15.5}, {"slope_max", 65}, {"height_min", -1000000}, {"height_max", 1000000}};
    const QJsonObject other{{"parent", -1}, {"material", salt}, {"density", 12}};
    QJsonObject region{{"id", "desert"}, {"terrain_enabled", true}, {"textures", QJsonArray{parent, child, other}}};
    RegionTextureEditor editor(nullptr);
    QStringList opened;
    int edits = 0;
    editor.changed = [&](const QString &field, const QJsonValue &value) { region[field] = value; ++edits; };
    editor.openTextureSet = [&](const QString &path) { opened.append(path); };
    MaterialThumbnails::instance().configure({project.path(), {}, {}});
    editor.setProjectPath(project.path());
    editor.setTextureSets(sets);
    editor.setRegion(region);
    editor.resize(380, editor.sizeHint().height());
    editor.show();
    QCoreApplication::processEvents();
    auto *tree = editor.findChild<QTreeWidget *>("regionTextures");
    auto *reference = editor.findChild<QLineEdit *>("regionTextureReference");
    auto *open = editor.findChild<QPushButton *>("regionOpenTextureSet");
    auto *material = editor.findChild<QComboBox *>("regionTextureMaterial");
    REQUIRE(tree && reference && open && material && reference->isReadOnly());
    REQUIRE(editor.minimumSizeHint().width() <= 350);
    for (int width : {350, 380, 470}) {
        editor.resize(width, editor.sizeHint().height());
        QCoreApplication::processEvents();
        QList<QRect> occupied;
        const auto controls = editor.findChildren<QPushButton *>();
        REQUIRE(controls.size() >= 6);
        for (auto *button : controls) {
            const QRect bounds(button->mapTo(&editor, QPoint()), button->size());
            REQUIRE(editor.rect().contains(bounds));
            REQUIRE(button->width() >= button->fontMetrics().horizontalAdvance(button->text()));
            for (const auto &otherButton : occupied) {
                REQUIRE(!bounds.intersects(otherButton));
            }
            occupied.append(bounds);
        }
    }
    tree->header()->setSortIndicator(1, Qt::AscendingOrder);
    editor.selectRule(1);
    auto *selected = tree->currentItem();
    REQUIRE(selected->parent() == tree->topLevelItem(1) && reference->text() == shale);
    const auto swatch = [](QTreeWidgetItem *item) {
        const auto image = item->icon(0).pixmap(QSize(28, 28)).toImage();
        return image.isNull() ? QColor{} : image.pixelColor(image.rect().center());
    };
    const auto iconCenter = [&](QTreeWidgetItem *item) {
        const auto row = tree->visualItemRect(item);
        return QPoint(row.left() + tree->iconSize().width() / 2, row.center().y());
    };
    const auto visibleSwatch = [&](QTreeWidgetItem *item) {
        const auto view = tree->viewport()->grab().toImage();
        return view.pixelColor(iconCenter(item) * view.devicePixelRatio());
    };
    const auto clickIcon = [&](QTreeWidgetItem *item) {
        tree->scrollToItem(item);
        QTest::mouseClick(tree->viewport(), Qt::LeftButton, Qt::NoModifier, iconCenter(item));
        QCoreApplication::processEvents();
    };
    REQUIRE(tree->iconSize().width() >= 24 && tree->iconSize().width() == tree->iconSize().height());
    REQUIRE(swatch(selected->parent()) == Qt::red && !tree->topLevelItem(0)->icon(0).isNull());
    REQUIRE(QTest::qWaitFor([&] { return swatch(selected) == Qt::blue; }));
    REQUIRE(visibleSwatch(selected) == Qt::blue);
    clickIcon(selected);
    auto *preview = editor.findChild<QDialog *>("imagePreviewDialog");
    REQUIRE(preview && preview->isVisible() && !preview->isModal() && preview->windowTitle().contains("Shale"));
    auto *dimensions = preview->findChild<QLabel *>("imageInspectorDimensions");
    REQUIRE(dimensions && QTest::qWaitFor([&] { return dimensions->text().contains("120"); }));
    clickIcon(selected->parent());
    REQUIRE(visibleSwatch(selected->parent()) == Qt::red);
    REQUIRE(preview->windowTitle().contains("Sand") && tree->currentItem() == selected->parent());
    REQUIRE(editor.findChildren<QDialog *>("imagePreviewDialog").size() == 1 && opened.isEmpty() && edits == 0);
    preview->close();
    QCoreApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
    editor.selectRule(1);
    REQUIRE(writeMap("shale.png", 800, Qt::magenta));
    MaterialThumbnails::instance().invalidate("res://shale.png");
    editor.setTextureSets(sets);
    REQUIRE(QTest::qWaitFor([&] { return swatch(selected) == Qt::magenta; }));
    open->click();
    const auto center = [&] { return tree->visualItemRect(tree->currentItem()).center(); };
    QTest::mouseClick(tree->viewport(), Qt::LeftButton, Qt::NoModifier, center());
    QTest::mouseDClick(tree->viewport(), Qt::LeftButton, Qt::NoModifier, center());
    REQUIRE(opened.size() == 2 && opened.last() == shale);
    const auto action = [&](const QString &name) {
        QCoreApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
        tree->customContextMenuRequested(center());
        auto *menu = editor.findChild<QMenu *>("regionRuleMenu");
        auto *entry = menu ? menu->findChild<QAction *>(name) : nullptr;
        if (!entry || !entry->isEnabled()) {
            return false;
        }
        QTest::mouseClick(menu, Qt::LeftButton, Qt::NoModifier, menu->actionGeometry(entry).center());
        QCoreApplication::processEvents();
        return true;
    };
    REQUIRE(action("regionRuleOpen") && opened.size() == 3 && opened.last() == shale && edits == 0);
    REQUIRE(action("regionRuleReplace"));
    auto *search = editor.findChild<QLineEdit *>("regionTextureSearch");
    auto *choices = editor.findChild<QListView *>("regionTextureChoices");
    REQUIRE(search && choices && choices->isVisible());
    QTest::keyClicks(search, "no results");
    QTest::keyClick(search, Qt::Key_Return);
    REQUIRE(!choices->currentIndex().isValid() && choices->isVisible() && edits == 0);
    search->clear();
    QTest::keyClicks(search, "FrOzEn");
    REQUIRE(choices->currentIndex().isValid() && choices->currentIndex().data(Qt::UserRole) == rock);
    QTest::keyClick(search, Qt::Key_Return);
    child["material"] = rock;
    REQUIRE(edits == 1 && region["textures"].toArray() == QJsonArray({parent, child, other}));
    REQUIRE(tree->header()->sortIndicatorSection() == 1 && tree->currentItem() == selected);
    REQUIRE(material->currentData() == rock && reference->text() == rock);
    REQUIRE(QTest::qWaitFor([&] { return swatch(selected) == Qt::green; }));
    editor.setRegion(region);
    REQUIRE(tree->currentItem() == selected);
    editor.selectRule(0);
    REQUIRE(action("regionRuleDown"));
    child["parent"] = 1;
    REQUIRE(edits == 2 && region["textures"].toArray() == QJsonArray({other, parent, child}));
    REQUIRE(reference->text() == sand && tree->currentItem() == selected->parent());
    editor.selectRule(2);
    REQUIRE(action("regionRuleRemove"));
    REQUIRE(edits == 3 && region["textures"].toArray() == QJsonArray({other, parent}));
    editor.selectRule(1);
    REQUIRE(action("regionRuleReplace"));
    search = editor.findChild<QLineEdit *>("regionTextureSearch");
    REQUIRE(search && search->isVisible());
    QTest::keyClicks(search, "frozen");
    region["id"] = "new_region";
    editor.setRegion(region);
    QTest::keyClick(search, Qt::Key_Return);
    REQUIRE(edits == 3 && reference->text() == salt);
    editor.setTextureSets(QJsonArray{sets.at(0)});
    REQUIRE(!open->isEnabled() && reference->text() == salt && edits == 3);

    editor.setConditionCatalog({QJsonObject{{"id", "GetTerrainHeight"}, {"type", "number"}, {"unit", "m"},
            {"aliases", "height elevation"}, {"contexts", QJsonArray{"Terrain Generation", "World Geometry"}}}});
    editor.selectRule(0);
    auto *addInfluence = editor.findChild<QToolButton *>("regionAddInfluence");
    REQUIRE(addInfluence && addInfluence->isEnabled());
    addInfluence->click();
    auto *item = editor.findChild<QDialog *>("regionConditionItem");
    auto *find = item ? item->findChild<QLineEdit *>("conditionFunctionSearch") : nullptr;
    REQUIRE(find);
    find->setText("height");
    find->returnPressed();
    auto *low = item->findChild<QDoubleSpinBox *>("conditionLow");
    auto *high = item->findChild<QDoubleSpinBox *>("conditionHigh");
    REQUIRE(low && high);
    low->setValue(30);
    REQUIRE(!editor.acceptConditionEdit() && edits == 3);
    high->setValue(60);
    auto *chart = item->findChild<QWidget *>("conditionInfluenceCurve");
    REQUIRE(chart && chart->accessibleName() == "Influence response curve");
    editor.setProbeValue(45);
    REQUIRE(chart->accessibleDescription().contains("45 m"));
    editor.setProbeValue(std::numeric_limits<double>::quiet_NaN());
    REQUIRE(!chart->accessibleDescription().contains("Inspected"));
    REQUIRE(editor.acceptConditionEdit() && edits == 4);
    const auto row = [&] { return region.value("textures").toArray().at(0).toObject(); };
    REQUIRE(row().value("influences").toArray().at(0).toObject().value("low") == 30);
    auto *mode = editor.findChild<QComboBox *>("regionRuleDistribution");
    auto *patch = editor.findChild<QDoubleSpinBox *>("regionRulePatchSize");
    REQUIRE(mode && patch && !patch->isVisible());
    mode->setCurrentIndex(mode->findData("patches"));
    REQUIRE(patch->isVisible() && row().value("distribution").toObject().value("scale") == 18);
    patch->setValue(36);
    REQUIRE(row().value("distribution").toObject().value("scale") == 36);
    mode->setCurrentIndex(mode->findData(""));
    REQUIRE(!patch->isVisible() && !row().contains("distribution") && row().contains("influences"));
    auto *slopeMode = editor.findChild<QComboBox *>("regionTextureSlopeFalloffMode");
    auto *heightMode = editor.findChild<QComboBox *>("regionTextureHeightFalloffMode");
    auto *softness = editor.findChild<QDoubleSpinBox *>("regionTextureEdgeSoftness");
    auto *slopeWidth = editor.findChild<QDoubleSpinBox *>("regionTextureSlopeFalloff");
    REQUIRE(slopeMode && heightMode && softness && slopeWidth);
    REQUIRE(slopeMode->currentData() == "centered" && heightMode->currentData() == "centered" && softness->value() == 0);
    slopeMode->setCurrentIndex(slopeMode->findData("outside"));
    heightMode->setCurrentIndex(heightMode->findData("inside"));
    softness->setValue(0.75);
    slopeWidth->setValue(4);
    REQUIRE(row()["slope_falloff_mode"] == "outside" && row()["height_falloff_mode"] == "inside");
    REQUIRE(row()["edge_softness"] == 0.75 && row()["slope_falloff"] == 4);
    const int falloffEdits = edits;
    editor.selectRule(1);
    REQUIRE(heightMode->currentData() == "centered" && softness->value() == 0);
    editor.selectRule(0);
    editor.setRegion(region);
    REQUIRE(edits == falloffEdits && slopeMode->currentData() == "outside" && heightMode->currentData() == "inside");
    REQUIRE(softness->value() == 0.75 && slopeWidth->value() == 4);

    auto *addCondition = editor.findChild<QToolButton *>("regionAddCondition");
    REQUIRE(addCondition && addCondition->isEnabled());
    for (const bool commit : {false, true}) {
        QCoreApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
        addCondition->click();
        auto *condition = editor.findChild<QDialog *>("regionConditionItem");
        REQUIRE(condition);
        auto *search = condition->findChild<QLineEdit *>("conditionFunctionSearch");
        REQUIRE(search);
        search->setText("height");
        search->returnPressed();
        auto *comparison = condition->findChild<QComboBox *>("conditionComparison");
        auto *falloff = condition->findChild<QDoubleSpinBox *>("conditionFalloff");
        auto *falloffMode = condition->findChild<QComboBox *>("conditionFalloffMode");
        REQUIRE(comparison && falloff && falloffMode && falloffMode->currentData() == "centered");
        falloff->setValue(0.5);
        falloffMode->setCurrentIndex(falloffMode->findData("inside"));
        comparison->setCurrentIndex(comparison->findData("=="));
        REQUIRE(!falloff->isVisible() && !falloffMode->isVisible());
        comparison->setCurrentIndex(comparison->findData("<="));
        REQUIRE(falloff->isVisible() && falloff->value() == 0.5 && falloffMode->currentData() == "inside");
        REQUIRE(edits == falloffEdits && !row().contains("conditions"));
        if (commit) {
            REQUIRE(editor.acceptConditionEdit() && edits == falloffEdits + 1);
            const auto term = row().value("conditions").toArray().at(0).toObject();
            REQUIRE(term["function"] == "GetTerrainHeight" && term["value"] == 0.0 && term["op"] == "<=");
            REQUIRE(term["falloff"] == 0.5 && term["falloff_mode"] == "inside");
        } else {
            condition->reject();
            REQUIRE(edits == falloffEdits && !row().contains("conditions"));
        }
    }
    qInfo() << "Region texture actions passed. Minimum size" << editor.minimumSizeHint();
    return 0;
}

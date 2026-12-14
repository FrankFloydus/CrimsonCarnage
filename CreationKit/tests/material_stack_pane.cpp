// Standalone Qt harness. Run with QT_QPA_PLATFORM=offscreen.
#include "MaterialStackPane.h"
#include "MaterialRecipes.h"
#include "GeneratorDialog.h"
#include "MaterialEditorDialog.h"
#include <QTabWidget>
#include <QTabBar>
#include <QFileDialog>
#include <QLineEdit>
#include <QTemporaryDir>
#include <QTimer>

#include <QApplication>
#include <QComboBox>
#include <QCheckBox>
#include <QDebug>
#include <QDir>
#include <QFontDatabase>
#include <QListWidget>
#include <QPushButton>
#include <QTest>
#include <QToolButton>
#include <QToolBar>
#include <QMenu>
#include <QVBoxLayout>
#include "Appearance.h"
#include <QDoubleSpinBox>
#include <QSlider>

#define CHECK(condition) do { if (!(condition)) { qCritical() << #condition; return __LINE__; } } while (false)

int main(int argc, char **argv) {
    QCoreApplication::setAttribute(Qt::AA_DontUseNativeDialogs);
    QApplication app(argc, argv);
    Appearance::apply(app);
    if (qEnvironmentVariableIsSet("DREAD_CAPTURE_PAINT")) {
        QFontDatabase::addApplicationFont("C:/Windows/Fonts/segoeui.ttf");
        app.setFont(QFont("Segoe UI", 9));
    }
    MaterialStackPane panel(QDir(QCoreApplication::applicationDirPath()).absoluteFilePath("../.."));
    const QJsonObject first{{"node", "Foliage"}, {QStringLiteral("id"), QStringLiteral("branches")}, {QStringLiteral("stack_editable"), true}};
    const QJsonObject second{{"node", "Wood and stems"}, {QStringLiteral("id"), QStringLiteral("trunk")}, {QStringLiteral("stack_editable"), true}};
    panel.setSlots(QStringLiteral("res://models/fixture.tscn"), {first, second});
    panel.setAvailable(true);
    panel.resize(350, 520);
    panel.show();
    const auto button = [&panel](const QString &label) {
        for (auto *candidate : panel.findChildren<QPushButton *>()) {
            if (candidate->text() == label || candidate->accessibleName() == label) {
                return candidate;
            }
        }
        return static_cast<QPushButton *>(nullptr);
    };
    auto *surface = panel.findChild<QComboBox *>(QStringLiteral("materialStackSurface"));
    auto *list = panel.findChild<QListWidget *>(QStringLiteral("materialStackLayers"));
    auto *save = panel.findChild<QPushButton *>(QStringLiteral("materialStackSave"));
    auto *preset = panel.findChild<QComboBox *>(QStringLiteral("materialStackPreset"));
    CHECK(surface && list && save && preset && !save->isEnabled());
    CHECK(button("Add Group") && button("Undo") && button("Redo") && button("Discard") && button("Down"));

    button("Add Group")->click();
    for (auto *number : panel.findChildren<QDoubleSpinBox *>()) {
        CHECK(number->buttonSymbols() == QAbstractSpinBox::NoButtons);
        CHECK(number->parentWidget()->findChild<QSlider *>(QString{}, Qt::FindDirectChildrenOnly));
    }
    auto *coverage = panel.findChild<QSlider *>("layer_coverage_slider");
    auto *precise = panel.findChild<QDoubleSpinBox *>("layer_coverage");
    CHECK(coverage && precise && coverage->isEnabled());
    for (const auto &key : panel.parameters_.keys()) {
        auto *field = panel.parameters_.value(key);
        auto *slider = panel.findChild<QSlider *>("layer_" + key + "_slider");
        CHECK(slider && slider->orientation() == Qt::Horizontal);
        const auto initial = panel.stack();
        const int target = slider->value() < slider->maximum() / 2 ? slider->maximum() : 0;
        slider->setValue(target);
        CHECK(field->value() == (target ? field->maximum() : field->minimum()));
        CHECK(panel.stack()["layers"].toArray().first().toObject()[key].toDouble(-999.) == field->value());
        button("Undo")->click();
        CHECK(panel.stack() == initial);
    }
    for (auto *axis : panel.direction_) {
        auto *slider = axis->parentWidget()->findChild<QSlider *>();
        CHECK(slider);
        slider->setValue(slider->maximum());
        CHECK(panel.stack()["layers"].toArray().first().toObject()["direction"].toArray()[panel.direction_.indexOf(axis)].toDouble() == 10.);
        button("Undo")->click();
    }
    for (const auto &pair : {qMakePair("curvature", "curvature_gain"), qMakePair("ao", "ao_gain")}) {
        auto *gain = panel.parameters_.value(pair.second);
        CHECK(!gain->isEnabled());
        panel.parameters_.value(pair.first)->setValue(-0.5);
        CHECK(gain->isEnabled());
        button("Undo")->click();
    }
    panel.parameters_.value("slope")->setValue(3);
    CHECK(panel.parameters_.value("softness")->maximum() == 3);
    panel.parameters_.value("slope")->setValue(0);
    CHECK(!panel.parameters_.value("softness")->isEnabled());
    button("Undo")->click();
    button("Undo")->click();
    CHECK(panel.parameters_.value("softness")->isEnabled());
    auto *scaleSlider = panel.findChild<QSlider *>("layer_scale_slider");
    auto *scaleField = panel.findChild<QDoubleSpinBox *>("layer_scale");
    CHECK(scaleSlider && scaleField && scaleField->value() == 4.0);
    CHECK(scaleSlider->value() > scaleSlider->maximum() * .45 && scaleSlider->value() < scaleSlider->maximum() * .55);
    scaleSlider->setValue(scaleSlider->maximum());
    CHECK(scaleField->value() == 128.0);
    button("Undo")->click();
    CHECK(scaleField->value() == 4.0);
    scaleField->setValue(.01);
    CHECK(scaleSlider->value() == 0);
    button("Undo")->click();
    auto *veil = panel.findChild<QSlider *>("layer_patina_slider");
    CHECK(veil && veil->value() == 0);
    veil->setValue(25);
    CHECK(panel.stack().value("layers").toArray().first().toObject().value("patina").toDouble() == 0.25);
    button("Undo")->click();
    CHECK(veil->value() == 0);
    const auto beforeDrag = panel.stack();
    coverage->setSliderDown(true);
    coverage->setValue(45);
    coverage->setValue(27);
    CHECK(precise->value() == 0.27);
    coverage->setSliderDown(false);
    CHECK(panel.stack().value("layers").toArray().first().toObject().value("coverage").toDouble() == 0.27);
    button("Undo")->click();
    CHECK(panel.stack() == beforeDrag);
    precise->setValue(0.61);
    CHECK(coverage->value() == 61);
    button("Undo")->click();
    CHECK(panel.stack() == beforeDrag);
    preset->setCurrentIndex(preset->findData(QStringLiteral("foliage_snow")));
    button("Add Group")->click();
    CHECK(panel.stack()["mesh_stack"].toBool() && panel.stack()["layers"].toArray()[0].toObject()["projection"] == "auto");
    CHECK(panel.preview().value(QStringLiteral("weather")).toArray() == QJsonArray({0.0, 1.0, 0.0}));
    auto *simulate = panel.findChild<QCheckBox *>("simulateLayerWeather");
    CHECK(simulate && !simulate->isChecked() && !panel.preview()["simulate"].toBool(true));
    if (qEnvironmentVariableIsSet("DREAD_CAPTURE_PAINT")) {
        auto *preview = simulate->parentWidget();
        const auto prefix = qEnvironmentVariable("DREAD_CAPTURE_PAINT") + qEnvironmentVariable("QT_SCALE_FACTOR");
        for (int width : {320, 520}) {
            preview->resize(width, preview->sizeHint().height());
            CHECK(preview->grab().save(prefix + "-simulate-" + QString::number(width) + ".png"));
        }
    }
    const auto authored = panel.stack();
    panel.weather_[1]->setValue(35);
    CHECK(panel.preview()["weather"].toArray()[1].toDouble() == 0.35);
    simulate->click();
    CHECK(panel.preview()["simulate"].toBool() && !panel.weather_[1]->isEnabled());
    CHECK(panel.preview()["weather"].toArray()[1].toDouble() == 1.0);
    simulate->click();
    CHECK(panel.weather_[1]->isEnabled() && panel.preview()["weather"].toArray()[1].toDouble() == 0.35);
    CHECK(panel.stack() == authored);
    panel.weather_[1]->setValue(100);
    CHECK(panel.dirty() && list->count() == 2 && save->isEnabled() && surface->isEnabled());
    preset->setCurrentIndex(preset->findData(QStringLiteral("moss")));
    button("Add Group")->click();
    CHECK(list->item(0)->text() == "Foliage Snow" && list->item(1)->text() == "Moss");
    button("Undo")->click();
    button("Down")->click();
    CHECK(panel.preview().value(QStringLiteral("layer")).toInt(-1) == 0);

    int full = 0, live = 0, brush = 0;
    panel.changed = [&]{ ++full; };
    panel.painted = [&]{ ++live; };
    panel.brushChanged = [&]{ ++brush; };
    auto *tool = panel.findChild<QToolButton *>("meshPaint_RegionBrush");
    CHECK(tool);
    tool->click();
    CHECK(tool->isChecked() && panel.preview().value("brush").toObject().value("tool") == "paint");
    auto *strip = panel.paintToolbar();
    const auto actions = strip->findChildren<QToolButton *>();
    CHECK(actions.size() == 10);
    for (const auto &name : {"Navigate","RegionBrush","MaskErase","MaskSmooth","Open","MaskFill","BoundaryClear","MaskInvert","MaskReset"}) {
        const auto *action = strip->findChild<QToolButton *>("meshPaint_" + QString(name));
        const auto shared = Appearance::recordIcon(name);
        CHECK(action && action->autoRaise() && action->iconSize() == QSize(16,16));
        CHECK(shared.cacheKey() != Appearance::recordIcon("Project").cacheKey());
        CHECK(action->icon().cacheKey() == shared.cacheKey());
    }
    for (auto *action : actions) {
        CHECK(!action->icon().isNull() && !action->accessibleName().isEmpty());
        CHECK(action->size() == QSize(26,26) && action->text().isEmpty());
    }
    QWidget host;
    auto *layout = new QVBoxLayout(&host);
    layout->setContentsMargins(0,0,0,0);
    auto *reference = new QToolBar(&host);
    reference->setIconSize(QSize(16,16));
    for (const auto *key : {"Open","World","SaveTerrain","SaveRegions","Undo","Redo","Refresh","Objects","Render","Mountain","Texture"}) {
        reference->addAction(Appearance::recordIcon(key),key);
    }
    layout->setSpacing(1);
    layout->addWidget(reference);
    layout->addWidget(strip);
    layout->addStretch();
    strip->show();
    host.show();
    tool->setFocus();
    for (int width : {1577,710,360,1040}) {
        host.resize(width,150);
        QTest::qWait(35);
        CHECK(strip->width() == qMin(width,1180));
        for (auto *widget : strip->findChildren<QWidget *>()) {
            if (!widget->isVisible() || widget->window() != &host) continue;
            const auto rect = QRect(widget->mapTo(strip,QPoint()),widget->size());
            CHECK(strip->rect().contains(rect));
        }
        if (qEnvironmentVariableIsSet("DREAD_CAPTURE_PAINT")) {
            const auto prefix = qEnvironmentVariable("DREAD_CAPTURE_PAINT") + qEnvironmentVariable("QT_SCALE_FACTOR") + "-";
            CHECK(host.grab(QRect(0,0,width,strip->geometry().bottom()+1)).save(prefix + "compare-" + QString::number(width) + ".png"));
            CHECK(host.grab(QRect(0,strip->y(),width,strip->height())).save(prefix + QString::number(width) + ".png"));
        }
    }
    auto *alpha = strip->findChild<QToolButton *>("meshBrushAlpha");
    CHECK(alpha && alpha->menu()->actions().size() >= 5);
    alpha->menu()->actions()[1]->trigger();
    CHECK(panel.preview().value("brush").toObject().value("alpha") == "sponge");
    CHECK(brush == 1);
    brush = 0;
    strip->hide();
    strip->setParent(&panel);
    panel.applyBrush({{"sequence",1},{"brush",QJsonObject{{"radius",0.15},{"strength",0.85},{"falloff",0.3}}}});
    CHECK(panel.preview().value("brush").toObject().value("strength").toDouble() == 0.85);
    CHECK(brush == 0 && full == 1);
    const QJsonArray painted{QJsonObject{{QStringLiteral("tool"), QStringLiteral("fill")}}};
    panel.applyPaint({{QStringLiteral("sequence"), 1}, {QStringLiteral("slot"), QStringLiteral("branches")},
            {QStringLiteral("layer"), 0}, {"live", true}, {QStringLiteral("strokes"), painted}});
    CHECK(full == 1 && live == 1);
    const auto paintedStack = panel.stack();
    CHECK(paintedStack.value(QStringLiteral("layers")).toArray().at(0).toObject().value(QStringLiteral("strokes")).toArray() == painted);
    button("Undo")->click();
    CHECK(panel.stack() != paintedStack);
    button("Redo")->click();
    CHECK(panel.stack() == paintedStack);
    // Duplicate reports after an undo/redo cannot overwrite the current stroke history.
    panel.applyPaint({{QStringLiteral("sequence"), 1}, {QStringLiteral("slot"), QStringLiteral("branches")},
            {QStringLiteral("layer"), 0}, {QStringLiteral("strokes"), QJsonArray{}}});
    CHECK(panel.stack() == paintedStack);

    bool submitted = false;
    panel.save = [&] { submitted = panel.dirty() && panel.stack() == paintedStack; };
    save->click();
    CHECK(submitted);
    bool exported = false;
    panel.exportMaps = [&] { exported = panel.dirty() && panel.stack() == paintedStack; };
    button("Export Maps")->click();
    CHECK(exported && panel.dirty());
    button("Discard")->click();
    CHECK(!panel.dirty() && !save->isEnabled() && list->count() == 0 && surface->isEnabled());
    surface->setCurrentIndex(1);
    CHECK(panel.slot() == QStringLiteral("trunk"));
    auto legacy = first;
    legacy.insert("stack", paintedStack);
    legacy.insert("material_path", "res://materials/environment/rock.tres");
    QString opened;
    panel.editBase = [&](QString path) { opened = path; };
    panel.inspectMask = [&](QString path) { opened = path; };
    panel.setSlots("res://models/fixture.tscn", {legacy});
    CHECK(!panel.dirty() && save->isEnabled());
    auto *base = panel.findChild<QPushButton *>("layerBaseMaterial");
    auto *mask = panel.findChild<QPushButton *>("layerSavedMask");
    CHECK(base && mask && mask->isHidden());
    base->click();
    CHECK(opened == legacy.value("material_path").toString());
    legacy.insert("layer_material", "res://materials/generated/mesh_layers/rock.tres");
    legacy.insert("masks", QJsonArray{"res://textures/generated/mesh_layers/rock_mask.png"});
    panel.setSlots("res://models/fixture.tscn", {legacy});
    CHECK(!save->isEnabled() && !mask->isHidden());
    legacy.insert("stale_normal", true);
    panel.setSlots("res://models/fixture.tscn", {legacy});
    CHECK(save->isEnabled() && !panel.dirty());
    legacy.remove("stale_normal");
    panel.setSlots("res://models/fixture.tscn", {legacy});
    mask->click();
    CHECK(opened == legacy.value("masks").toArray().at(0).toString());
    MaterialRecipes::install(panel, QDir(QCoreApplication::applicationDirPath()).absoluteFilePath("../.."));
    auto *recipes = panel.findChild<QComboBox *>("materialRecipePicker");
    CHECK(recipes && recipes->findText("Alpine Rock") > 0);
    recipes->activated(recipes->findText("Alpine Rock"));
    CHECK(list->count() == 5 && panel.dirty());
    auto *addMask = panel.findChild<QToolButton *>("materialMaskOperationAdd");
    CHECK(addMask && addMask->isEnabled());
    for (int i = 0; i < 21; ++i) addMask->click();
    CHECK(panel.preview().value("operation").toInt() == 21);
    auto *strength = panel.findChild<QSlider *>("materialMaskOperationStrength_slider");
    CHECK(strength && strength->isEnabled());
    strength->setValue(37);
    CHECK(panel.activeOperation()["opacity"].toDouble() == 0.37);
    button("Undo")->click();
    CHECK(panel.stack().value("layers").toArray().at(0).toObject().value("operations").toArray().size() == 21);
    button("Undo")->click();
    CHECK(panel.preview().value("operation").toInt() == 20);
    if (qEnvironmentVariableIsSet("DREAD_CAPTURE_PAINT")) {
        panel.resize(365, 820);
        QTest::qWait(35);
        CHECK(panel.grab().save(qEnvironmentVariable("DREAD_CAPTURE_PAINT") + qEnvironmentVariable("QT_SCALE_FACTOR") + "-operations.png"));
    }
    QTemporaryDir project;
    CHECK(project.isValid());
    MaterialStackPane writer(project.path());
    MaterialRecipes::install(writer, project.path());
    writer.setSlots("res://models/fixture.tscn", {first});
    writer.setAvailable(true);
    writer.applyRecipe(panel.stack());
    const auto file = project.filePath("data/creation_kit/material_recipes/Probe.json");
    QTimer::singleShot(50, &writer, [file] {
        if (auto *dialog = qobject_cast<QFileDialog *>(QApplication::activeModalWidget())) {
            dialog->findChild<QLineEdit *>("fileNameEdit")->setText(file);
            static_cast<QDialog *>(dialog)->accept();
        }
    });
    QTimer::singleShot(2500, &writer, [] {
        if (auto *dialog = qobject_cast<QFileDialog *>(QApplication::activeModalWidget())) dialog->reject();
    });
    writer.findChild<QToolButton *>("saveRecipe")->click();
    CHECK(QFileInfo::exists(file));
    writer.discard();
    auto *library = writer.findChild<QComboBox *>("materialRecipePicker");
    CHECK(library->findText("Probe") > 0);
    library->activated(library->findText("Probe"));
    CHECK(writer.stack() == panel.stack());
    QJsonObject maps;
    writer.recipeMaps = [&] { return maps; };
    writer.applyRecipeMaps = [&](const QJsonObject &settings) { maps = settings; };
    writer.applyRecipe(panel.stack(), QJsonObject{{"roughness", QJsonObject{{"gamma", 1.2}}}});
    CHECK(maps.contains("roughness"));
    writer.stepHistory(true);
    CHECK(maps.isEmpty());
    writer.stepHistory(false);
    CHECK(maps.contains("roughness"));
    const auto model = QStringLiteral("res://models/fixture.tscn");
    GeneratorDialog inspector({QDir::currentPath(), {}, {}}, "model", nullptr, model);
    // This offscreen harness has no Godot worker to handle preview dispatch.
    inspector.runningAction_ = "environment";
    inspector.ready_ = true;
    MaterialEditorDialog editor({QDir::currentPath(), {}, {}}, {}, legacy.value("material_path").toString(), {});
    GeneratorDialog *page = nullptr;
    inspector.openMaterial = [&](const QJsonObject &row, const QString &asset, const QString &kind) {
        page = editor.openSurface(asset, kind, row.value("id").toString());
        editor.show();
    };
    inspector.updateMaterialSlots({{"slots", QJsonArray{second, legacy}}});
    inspector.materialSlot_->setCurrentIndex(1);
    inspector.openMaterial_->click();
    CHECK(!inspector.stackTabActive() && !inspector.inspectorTabs_->isTabVisible(1));
    CHECK(page && editor.isWindow() && editor.isVisible() && editor.window() != inspector.window());
    CHECK(page->window() == &editor && page->isVisible() && page->stackTabActive());
    page->runningAction_ = "environment";
    page->ready_ = true;
    auto wood = second;
    const QString woodPath = "res://materials/environment/wood.tres";
    wood.insert("material_path", woodPath);
    page->updateMaterialSlots({{"slots", QJsonArray{wood, legacy}}});
    auto *stack = page->materialStack_;
    CHECK(stack->slot() == "branches" && stack->surface_->count() == 2);
    CHECK(stack->activeLayer()["targets"].toArray() == QJsonArray{"branches"});
    CHECK(stack->targetMode_->currentIndex() == 1 && stack->targets_->count() == 2);
    stack->targetMode_->setCurrentIndex(0);
    CHECK(!stack->activeLayer().contains("targets"));
    stack->surface_->setCurrentIndex(0);
    CHECK(stack->dirty() && stack->slot() == "trunk" && !stack->activeLayer().contains("targets"));
    stack->targetMode_->setCurrentIndex(1);
    CHECK(stack->activeLayer()["targets"].toArray() == QJsonArray{"trunk"});
    stack->targets_->item(1)->setCheckState(Qt::Checked);
    CHECK(stack->activeLayer()["targets"].toArray().size() == 2);
    stack->stepHistory(true);
    CHECK(stack->activeLayer()["targets"].toArray() == QJsonArray{"trunk"});
    if (qEnvironmentVariableIsSet("DREAD_CAPTURE_PAINT")) {
        const auto prefix = qEnvironmentVariable("DREAD_CAPTURE_PAINT") + qEnvironmentVariable("QT_SCALE_FACTOR");
        stack->rules_->findChild<QToolButton *>("stackConditions")->setChecked(true);
        stack->projection_->setCurrentIndex(stack->projection_->findData("geometric"));
        QTest::qWait(20);
        for (int width : {320, 520}) {
            stack->rules_->resize(width, stack->rules_->sizeHint().height());
            CHECK(stack->rules_->grab().save(prefix + "-targets-" + QString::number(width) + ".png"));
        }
    }
    stack->discard();
    stack->surface_->setCurrentIndex(1);
    CHECK(editor.previewModel_ == model && editor.materialPages_->currentWidget() == page);
    page->materialStack_->base_->click();
    CHECK(editor.materialPages_->currentWidget() == editor.basePage_);
    const auto leaves = legacy.value("material_path").toString();
    const auto record = [](const QString &path, const QString &name) {
        return QJsonObject{{"ok", true}, {"path", path}, {"revision", name},
                {"data", QJsonObject{{"name", name}, {"material_type", name}, {"material_types", QJsonArray{name}}}}};
    };
    editor.showRecord(record(leaves, "Foliage"));
    auto *selector = editor.baseSurface_;
    CHECK(stack->surface_->isVisible() && selector->count() == 2 && selector->currentData() == "branches");
    CHECK(!editor.materialPages_->tabBar()->isVisible());
    CHECK(stack->base_->isChecked());
    // No bridge in this fixture. A failed read must restore the original selection.
    selector->setCurrentIndex(0);
    CHECK(editor.path_ == leaves && selector->currentData() == "branches" && stack->slot() == "branches");
    editor.finishBaseSwitch("trunk", woodPath, record(woodPath, "Wood"));
    CHECK(editor.path_ == woodPath && selector->currentData() == "trunk" && stack->slot() == "trunk");
    CHECK(editor.type_->currentText() == "Wood" && editor.name_->text() == "Wood");
    editor.finishBaseSwitch("branches", leaves, record(leaves, "Foliage"));
    CHECK(editor.type_->currentText() == "Foliage" && editor.path_ == leaves && stack->slot() == "branches");
    CHECK(!editor.hasUnsavedChanges() && editor.previewModel_ == model);
    if (qEnvironmentVariableIsSet("DREAD_CAPTURE_PAINT")) {
        const auto prefix = qEnvironmentVariable("DREAD_CAPTURE_PAINT") + qEnvironmentVariable("QT_SCALE_FACTOR");
        for (int width : {840, 1350}) {
            editor.resize(width, width == 840 ? 650 : 850);
            editor.editMap("roughness");
            CHECK(editor.grab().save(prefix + "-studio-" + QString::number(width) + ".png"));
            editor.finishMap(false);
            editor.materialPages_->setCurrentWidget(page);
            CHECK(editor.grab().save(prefix + "-layers-" + QString::number(width) + ".png"));
            stack->base_->click();
        }
    }
    CHECK(editor.openSurface(model, "model", "branches") == page && page->isVisible());
    CHECK(editor.close());
    return 0;
}

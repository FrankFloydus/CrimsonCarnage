// Standalone Qt Widgets test. Link with RegionObjectEditor, RegionRuleControls and Appearance.
#include "RegionObjectEditor.h"
#include "Appearance.h"
#include "AssetReferenceDrop.h"

#include <QApplication>
#include <QCheckBox>
#include <QComboBox>
#include <QCompleter>
#include <QKeyEvent>
#include <QDoubleSpinBox>
#include <QDialog>
#include <QFontDatabase>
#include <QHeaderView>
#include <QLabel>
#include <QLineEdit>
#include <QListView>
#include <QMenu>
#include <QPushButton>
#include <QSettings>
#include <QSlider>
#include <QSpinBox>
#include <QTemporaryDir>
#include <QToolButton>
#include <QTreeWidget>

#define CHECK(test) do { if (!(test)) { qCritical() << "FAIL" << __LINE__ << #test; return 1; } } while (false)

static bool drop(QWidget *target, QPoint point, const QString &path, const QString &type = "Static") {
    QMimeData mime;
    mime.setData(AssetReferenceDrop::mimeType,
                 QJsonDocument(QJsonObject{{"type", type}, {"path", path}, {"name", "Object"}}).toJson());
    QDragEnterEvent enter(point, Qt::CopyAction, &mime, Qt::LeftButton, Qt::NoModifier);
    QApplication::sendEvent(target, &enter);
    if (!enter.isAccepted()) return false;
    QDropEvent finish(point, Qt::CopyAction, &mime, Qt::LeftButton, Qt::NoModifier);
    QApplication::sendEvent(target, &finish);
    QApplication::processEvents();
    return finish.isAccepted();
}

int main(int argc, char **argv) {
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QApplication app(argc, argv);
    QFontDatabase::addApplicationFont(qEnvironmentVariable("SystemRoot") + "/Fonts/segoeui.ttf");
    app.setFont(QFont("Segoe UI", 9));
    QTemporaryDir preferences;
    CHECK(preferences.isValid());
    QSettings::setDefaultFormat(QSettings::IniFormat);
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, preferences.path());
    app.setApplicationName("RegionObjectEditorCheck");
    app.setOrganizationName("IsolatedDreadKitRegression");
    CHECK(QSettings().fileName().startsWith(preferences.path()));
    Appearance::apply(app);

    RegionObjectEditor editor(nullptr);
    QJsonObject region{{"id", "northern"}, {"seed", 22}, {"textures", QJsonArray{QJsonObject{{"material", "res://snow.tres"}}}}};
    int commits = 0;
    editor.changed = [&](const QString &field, const QJsonValue &value) {
        ++commits;
        if (field == "object_rules") {
            const auto update = value.toObject();
            region.insert("objects", update.value("objects"));
            region.insert("objects_enabled", update.value("objects_enabled"));
        } else {
            region.insert(field, value);
        }
        editor.setRegion(region);
    };
    const auto rule = [&](int i) { return region.value("objects").toArray().at(i).toObject(); };
    const auto button = [&](const QString &name) { return editor.findChild<QPushButton *>("regionObject" + name); };
    const auto field = [&](const QString &name) { return editor.findChild<QDoubleSpinBox *>("regionObject" + name); };
    const auto tree = editor.findChild<QTreeWidget *>("regionObjects");
    const auto enabled = editor.findChild<QCheckBox *>("regionObjectsEnabled");
    const auto surface = editor.findChild<QComboBox *>("regionObjectSurface");
    const auto ground = editor.findChild<QComboBox *>("regionObjectGround");
    const auto parent = editor.findChild<QComboBox *>("regionObjectParent");
    auto seed = editor.findChild<QSpinBox *>("regionObjectSeed");
    CHECK(tree && enabled && seed && parent && ground && surface);
    const QJsonArray assets{
        QJsonObject{{"path", "res://rock.tscn"}, {"name", "Rock"}, {"type", "PackedScene"}},
        QJsonObject{{"path", "res://fern.tres"}, {"name", "Fern"}, {"type", "FoliageType"}},
        QJsonObject{{"path", "res://bark.tres"}, {"name", "Bark"}, {"type", "Mesh"}}};
    const QJsonArray materials{
        QJsonObject{{"path", "res://gravel.tres"}, {"name", "Gravel"}},
        QJsonObject{{"path", "res://snow.tres"}, {"name", "Snow"}}};
    editor.setRegion(region);
    CHECK(!button("AddParent")->isEnabled());
    editor.setAssets(assets);
    editor.setTextureSets(materials);
    editor.resize(365, 860);
    editor.show();
    QApplication::processEvents();
    CHECK(commits == 0 && !enabled->isChecked() && seed->value() == 22 && button("AddParent")->isEnabled());
    CHECK(surface->count() == 3 && surface->itemText(1) == "Snow");
    const auto *model = surface->model();
    region.insert("textures", QJsonArray{QJsonObject{{"material", "res://snow.tres"}, {"density", 30}}});
    editor.setRegion(region);
    CHECK(surface->model() == model);
    CHECK(!drop(tree->viewport(), {8, 8}, "res://missing.tscn"));
    CHECK(!drop(tree->viewport(), {8, 8}, "res://rock.tscn", "Texture Set"));
    CHECK(drop(tree->viewport(), {8, 8}, "res://rock.tscn"));
    CHECK(enabled->isChecked() && rule(0).value("parent") == -1 && commits == 1);
    CHECK(!field("ParentRadius")->isVisible() && rule(0).value("radius") == 4);
    auto *root = tree->topLevelItem(0);
    CHECK(drop(tree->viewport(), tree->visualItemRect(root).center(), "res://fern.tres", "Vegetation"));
    CHECK(field("ParentRadius")->isVisible() && rule(1).value("parent") == 0 && commits == 2);
    CHECK(drop(tree->viewport(), tree->visualItemRect(root->child(0)).center(), "res://bark.tres"));
    CHECK(rule(2).value("parent") == 1 && commits == 3);
    editor.selectRule(0);
    CHECK(parent->count() == 1);
    editor.selectRule(1);
    CHECK(parent->count() == 2 && parent->currentData().toInt() == 0);
    field("Density")->setValue(0.1);
    CHECK(commits == 4 && rule(1).value("density") == 0.1);
    CHECK(drop(surface, {6, 6}, "res://snow.tres", "Texture Set"));
    CHECK(rule(1).value("surface") == "res://snow.tres" && commits == 5);
    for (const auto &name : {"Limits", "Variation", "Footprint"}) {
        auto *toggle = editor.findChild<QToolButton *>("regionObject" + QString(name));
        CHECK(toggle && !toggle->isChecked());
        toggle->click();
    }
    QApplication::processEvents();
    auto *diameter = editor.findChild<QLabel *>("regionObjectGroundDiameter");
    auto *scaleSlider = editor.findChild<QSlider *>("regionObjectGroundNoiseScale_slider");
    CHECK(diameter && !diameter->isVisible() && scaleSlider && !scaleSlider->isEnabled());
    CHECK(!field("GroundRadius")->isEnabled() && editor.minimumSizeHint().width() <= 365);
    ground->setCurrentIndex(1);
    CHECK(diameter->isVisible() && diameter->text() == "2 m");
    CHECK(field("GroundRadius")->isEnabled() && rule(1).value("ground") == "res://gravel.tres" && commits == 6);
    field("GroundRadius")->setValue(1.75);
    CHECK(diameter->text() == "3.5 m");
    seed->setValue(-42);
    CHECK(rule(1).value("ground_radius") == 1.75 && region.value("seed") == -42 && commits == 8);
    if (argc > 1) CHECK(editor.grab().save(QString::fromLocal8Bit(argv[1])));
    tree->currentItem()->setCheckState(0, Qt::Unchecked);
    CHECK(!rule(1).value("enabled").toBool() && commits == 9);
    const auto before = region;
    editor.setRegion(QJsonObject{{"id", "southern"}});
    editor.setRegion(before);
    CHECK(commits == 9 && tree->topLevelItemCount() == 1);
    editor.selectRule(1);
    CHECK(field("Density")->value() == 0.1 && surface->currentText() == "Snow");
    button("AddParent")->click();
    auto *search = editor.findChild<QLineEdit *>("regionObjectSearch");
    auto *choices = editor.findChild<QListView *>("regionObjectChoices");
    CHECK(search && choices);
    search->setText("bARk.");
    CHECK(choices->model()->rowCount() == 1);
    search->returnPressed();
    CHECK(commits == 10 && rule(3).value("asset") == "res://bark.tres");
    tree->header()->setSortIndicator(0, Qt::AscendingOrder);
    CHECK(tree->topLevelItem(0)->text(0) == "Bark" && rule(0).value("asset") == "res://rock.tscn");
    button("Up")->click();
    CHECK(commits == 11 && rule(0).value("asset") == "res://bark.tres" && rule(2).value("parent") == 1 && rule(3).value("parent") == 2);
    editor.selectRule(2);
    parent->setCurrentIndex(parent->findData(0));
    parent->activated(parent->currentIndex());
    CHECK(commits == 12 && rule(1).value("parent") == 0 && rule(2).value("parent") == 1);
    CHECK(drop(editor.findChild<QLineEdit *>("regionObjectReference"), {5, 6}, "res://rock.tscn"));
    CHECK(commits == 13 && rule(1).value("asset") == "res://rock.tscn" && rule(1).value("density") == 0.1);
    for (int i = 3; i >= 0; --i) {
        editor.selectRule(i);
        button("Remove")->click();
    }
    CHECK(commits == 17 && !enabled->isChecked() && region.value("objects").toArray().isEmpty());
    QJsonArray full;
    for (int i = 0; i < 32; ++i) full.append(QJsonObject{{"asset", "res://fern.tres"}, {"parent", -1}});
    editor.setRegion(QJsonObject{{"id", "full"}, {"objects", full}});
    CHECK(!button("AddParent")->isEnabled() && !button("AddChild")->isEnabled() && !drop(tree->viewport(), {8, 8}, "res://rock.tscn"));
    CHECK(commits == 17);
    // Load a rule as saved before the variation controls existed. Selecting
    // the rule must not write new values or change the ground assignment.
    struct Setting {
        QString name, key;
        double initial, minimum, maximum, edited;
    };
    const Setting settings[] = {
        {"GroundRadiusVariance", "ground_radius_variance", 0, 0, 100, 25},
        {"GroundOpacity", "ground_opacity", 100, 0, 100, 72.5},
        {"GroundFalloff", "ground_falloff", 100, 0, 100, 33},
        {"GroundEdgeNoise", "ground_edge_noise", 0, 0, 100, 40},
        {"GroundNoiseScale", "ground_noise_scale", 1, 0.1, 64, 0.65},
        {"GroundOffsetVariance", "ground_offset_variance", 0, 0, 100, 15},
    };
    region = before;
    auto legacyRows = region.value("objects").toArray();
    auto legacy = legacyRows.at(1).toObject();
    for (const auto &setting : settings) legacy.remove(setting.key);
    legacyRows.replace(1, legacy);
    region.insert("objects", legacyRows);
    editor.setRegion(region);
    editor.selectRule(1);
    CHECK(commits == 17 && !field("GroundNoiseScale")->isEnabled() && !scaleSlider->isEnabled());
    CHECK(field("GroundNoiseScale")->toolTip().contains("Edge Noise") && field("GroundNoiseScale")->suffix() == " m");
    for (const auto &setting : settings) {
        auto *input = field(setting.name);
        CHECK(input && input->isEnabled() && !input->toolTip().isEmpty());
        CHECK(input->minimum() == setting.minimum && input->maximum() == setting.maximum && input->value() == setting.initial);
        const int count = commits;
        input->setValue(setting.edited);
        CHECK(commits == count + 1 && rule(1).value(setting.key).toDouble() == setting.edited);
    }
    CHECK(scaleSlider->isEnabled() && diameter->text() == "2.625–4.375 m");
    ground->setCurrentIndex(0);
    CHECK(!scaleSlider->isEnabled() && !diameter->isVisible());
    for (const auto &setting : settings) CHECK(!field(setting.name)->isEnabled());
    ground->setCurrentIndex(1);
    editor.selectRule(0);
    CHECK(!field("GroundOpacity")->isEnabled() && field("GroundOpacity")->value() == 100);
    editor.selectRule(1);
    for (const auto &setting : settings) CHECK(field(setting.name)->value() == setting.edited);
    field("GroundEdgeNoise")->setValue(0);
    CHECK(!field("GroundNoiseScale")->isEnabled() && !scaleSlider->isEnabled() && rule(1).value("ground_noise_scale") == 0.65);
    field("GroundRadius")->setValue(64);
    CHECK(diameter->text() == "96–160 m");
    field("GroundRadiusVariance")->setValue(0);
    CHECK(diameter->text() == "128 m" && editor.minimumSizeHint().width() <= 365);

    field("Density")->setValue(43.3);
    field("Radius")->setValue(0.37);
    field("ParentRadius")->setValue(6.64);
    auto *estimate = editor.findChild<QLabel *>("regionObjectPlacementEstimate");
    // The test previously disabled this child. An inactive branch has no attempts.
    CHECK(estimate && estimate->text().startsWith("0 attempts"));
    tree->currentItem()->setCheckState(0, Qt::Checked);
    CHECK(estimate->text().startsWith("253 attempts") && estimate->text().contains("109.5"));
    QJsonArray largeCatalog{
        QJsonObject{{"id", "GetSlope"}, {"type", "number"}, {"unit", "°"}, {"aliases", "incline angle"},
                {"contexts", QJsonArray{"Terrain Generation"}}},
        QJsonObject{{"id", "GetDistanceToRegionBoundary"}, {"type", "number"}, {"unit", "m"}, {"aliases", "distance boundary edge"},
                {"contexts", QJsonArray{"Terrain Generation", "World Geometry", "Custom test context"}}}
    };
    for (int i = 0; i < 10000; ++i)
        largeCatalog.append(QJsonObject{{"id", QString("GetExample%1").arg(i)}, {"type", "number"},
                                         {"contexts", QJsonArray{"Terrain Generation"}}});
    editor.setConditionCatalog(largeCatalog);
    QJsonValue previewed;
    int previewTerm = -9;
    editor.conditionPreviewChanged = [&](int index, const QString &key, const QJsonValue &value, int term) {
        if (index == 1 && key == "conditions") {
            previewed = value;
            previewTerm = term;
        }
    };
    const int conditionBefore = commits;
    auto *add = editor.findChild<QToolButton *>("regionAddCondition");
    CHECK(add && add->isEnabled());
    add->click();
    auto *item = editor.findChild<QDialog *>("regionConditionItem");
    CHECK(item && !item->isModal() && item->windowTitle() == "Condition Item");
    auto *functionSearch = item->findChild<QLineEdit *>("conditionFunctionSearch");
    auto *functions = item->findChild<QComboBox *>("conditionFunctions");
    auto *context = item->findChild<QComboBox *>("conditionContext");
    CHECK(functionSearch && functions && context);
    CHECK(context->findText("Custom test context") >= 0);
    CHECK(functions->isEditable() && functions->lineEdit() == functionSearch);
    CHECK(functions->count() == 10002 && functions->currentIndex() == -1);
    CHECK(!functions->view()->isVisible());
    functions->showPopup();
    CHECK(functions->view()->isVisible());
    functions->hidePopup();
    auto *completion = functions->findChild<QCompleter *>();
    CHECK(completion);
    functionSearch->insert("dIsTaNcE bOuNdArY");
    CHECK(completion->completionCount() == 1 && completion->currentCompletion() == "GetDistanceToRegionBoundary");
    functionSearch->selectAll();
    functionSearch->insert("incline");
    CHECK(completion->completionCount() == 1 && completion->popup()->isVisible());
    QKeyEvent enterKey(QEvent::KeyPress, Qt::Key_Return, Qt::NoModifier);
    QApplication::sendEvent(completion->popup(), &enterKey);
    CHECK(functions->currentText() == "GetSlope" && !completion->popup()->isVisible());
    auto *limit = item->findChild<QDoubleSpinBox *>("conditionValue");
    CHECK(limit && previewed.toArray().size() == 1 && previewTerm == 0);
    limit->setValue(15);
    const QString capture = qEnvironmentVariable("KIT_CONDITION_CAPTURE");
    if (!capture.isEmpty()) {
        QApplication::processEvents();
        CHECK(item->grab().save(capture));
    }
    CHECK(previewed.toArray().at(0).toObject().value("value") == 15 && commits == conditionBefore);
    context->setCurrentText("World Geometry");
    CHECK(!editor.acceptConditionEdit() && previewed.toArray().at(0).toObject().value("value") == 15);
    context->setCurrentText("Terrain Generation");
    CHECK(item->findChild<QDoubleSpinBox *>("conditionValue")->value() == 15);
    item->reject();
    QApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
    CHECK(previewed.isUndefined() && commits == conditionBefore && !rule(1).contains("conditions"));
    add->click();
    item = editor.findChild<QDialog *>("regionConditionItem");
    CHECK(item);
    functionSearch = item->findChild<QLineEdit *>("conditionFunctionSearch");
    functionSearch->setText("incline angle");
    functionSearch->returnPressed();
    item->findChild<QDoubleSpinBox *>("conditionValue")->setValue(35);
    CHECK(editor.acceptConditionEdit() && commits == conditionBefore + 1);
    CHECK(rule(1).value("conditions").toArray().at(0).toObject().value("value") == 35);
    QApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
    CHECK(previewed.isUndefined());
    add->click();
    item = editor.findChild<QDialog *>("regionConditionItem");
    CHECK(item);
    functionSearch = item->findChild<QLineEdit *>("conditionFunctionSearch");
    functionSearch->setText("incline");
    functionSearch->returnPressed();
    CHECK(!previewed.isUndefined());
    editor.hide();
    CHECK(!item->isVisible() && previewed.isUndefined() && commits == conditionBefore + 1);
    QApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
    editor.show();
    editor.setConditionCatalog(QJsonArray{QJsonObject{
        {"id", "GetLandscapeTextureWeight"}, {"type", "number"}, {"unit", "%"},
        {"object_only", true}, {"aliases", "surface coverage"}, {"contexts", QJsonArray{"Terrain Generation"}},
        {"parameters", QJsonArray{QJsonObject{{"id", "texture"}, {"type", "texture"}, {"label", "Texture Set"}}}}
    }});
    auto thumbnailMaterials = materials;
    auto gravel = materials.at(0).toObject();
    gravel.insert("albedo_color", QJsonArray{1, 0, 0, 1});
    thumbnailMaterials.replace(0, gravel);
    editor.setTextureSets(thumbnailMaterials);
    add->click();
    item = editor.findChild<QDialog *>("regionConditionItem");
    CHECK(item);
    functionSearch = item->findChild<QLineEdit *>("conditionFunctionSearch");
    functionSearch->setText("surface coverage");
    functionSearch->returnPressed();
    auto *texture = item->findChild<QComboBox *>("conditionArg_texture");
    auto *thumbnail = item->findChild<QLabel *>("conditionTextureThumbnail");
    CHECK(texture && thumbnail && thumbnail->pixmap().isNull());
    texture->setCurrentIndex(texture->findData(QStringLiteral("res://gravel.tres")));
    QApplication::processEvents();
    CHECK(!thumbnail->pixmap().isNull() && thumbnail->pixmap().toImage().pixelColor(1, 1) == Qt::red);
    CHECK(thumbnail->accessibleDescription().contains("Gravel"));
    item->reject();
    CHECK(commits == conditionBefore + 1);

    auto *directional = editor.findChild<QToolButton *>("regionObjectDirectional");
    auto *directionalTexture = editor.findChild<QComboBox *>("regionObjectDirectionalTexture");
    auto *directionalProfile = editor.findChild<QComboBox *>("regionObjectDirectionalProfile");
    auto *coverage = field("DirectionalCoverage");
    auto *variation = field("DirectionalVariation");
    CHECK(directional && directionalTexture && directionalProfile && coverage && variation);
    editor.selectRule(0);
    const int coatingRule = editor.selectedRuleIndex();
    const int beforeCoating = commits;
    const auto coating = [&] { return rule(coatingRule).value("directional_material").toObject(); };
    const auto otherRule = rule(1);
    directional->click();
    CHECK(coating().isEmpty() && !coverage->isEnabled() && directionalTexture->currentText() == "None");
    CHECK(drop(directionalTexture, {6, 6}, "res://snow.tres", "Texture Set"));
    CHECK(commits == beforeCoating + 1 && coating().value("texture_set") == "res://snow.tres");
    CHECK(coating().value("profile") == "snow" && coating().value("coverage") == 0.75
        && coating().value("variation") == 0.20);
    directionalProfile->setCurrentIndex(directionalProfile->findData(QStringLiteral("ice")));
    coverage->setValue(50);
    variation->setValue(25);
    CHECK(commits == beforeCoating + 4 && coating().value("profile") == "ice"
        && coating().value("coverage") == 0.5 && coating().value("variation") == 0.25);
    CHECK(rule(1) == otherRule);
    editor.setRegion(QJsonObject{{"id", "other"}});
    editor.setRegion(QJsonDocument::fromJson(QJsonDocument(region).toJson()).object());
    editor.selectRule(coatingRule);
    CHECK(commits == beforeCoating + 4 && coverage->isEnabled() && coverage->value() == 50
        && variation->value() == 25 && directionalProfile->currentText() == "Ice");
    auto *directionalSearch = directionalTexture->lineEdit();
    CHECK(directionalSearch);
    directionalSearch->setText("None");
    directionalSearch->editingFinished();
    CHECK(commits == beforeCoating + 5 && !rule(coatingRule).contains("directional_material")
        && !coverage->isEnabled() && rule(1) == otherRule);
    qInfo() << "PASS RegionObjectEditor" << editor.devicePixelRatioF() << editor.minimumSizeHint();
    return 0;
}

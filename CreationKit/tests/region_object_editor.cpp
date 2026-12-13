// Standalone Qt Widgets test. Link with RegionObjectEditor.cpp and Appearance.cpp.
#include "RegionObjectEditor.h"
#include "Appearance.h"
#include "AssetReferenceDrop.h"

#include <QApplication>
#include <QCheckBox>
#include <QComboBox>
#include <QDoubleSpinBox>
#include <QHeaderView>
#include <QLineEdit>
#include <QListView>
#include <QMenu>
#include <QPushButton>
#include <QSettings>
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
    CHECK(!field("GroundRadius")->isEnabled() && editor.minimumSizeHint().width() <= 365);
    ground->setCurrentIndex(1);
    CHECK(field("GroundRadius")->isEnabled() && rule(1).value("ground") == "res://gravel.tres" && commits == 6);
    field("GroundRadius")->setValue(1.75);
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
    qInfo() << "PASS RegionObjectEditor" << editor.devicePixelRatioF() << editor.minimumSizeHint();
    return 0;
}

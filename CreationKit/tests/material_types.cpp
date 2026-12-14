// Offscreen test of the actual editor and native project bridge.
#include "MaterialEditorDialog.h"
#include "GeneratorDialog.h"
#include <QFileInfo>
#include <QTabWidget>
#include <QApplication>
#include <QComboBox>
#include <QElapsedTimer>
#include <QSlider>
#include <QDoubleSpinBox>
#include <QTest>
#include "MaterialStackPane.h"
#include "Appearance.h"
#include <QPushButton>
#include <QToolButton>
#include <QFontDatabase>

int main(int argc, char **argv) {
    QApplication app(argc, argv);
    Appearance::apply(app);
    QFontDatabase::addApplicationFont("C:/Windows/Fonts/segoeui.ttf");
    app.setFont(QFont("Segoe UI", 9));
    if (argc != 3) {
        return 1;
    }
    const auto project = app.arguments().at(1);
    WorkspacePaths paths{project, app.arguments().at(2), project + "/CreationKit/bridge/content_bridge.gd"};
    MaterialEditorDialog editor(paths, {}, {}, {});
    auto waitFor = [&](const QString &type) {
        QElapsedTimer clock;
        clock.start();
        while (clock.elapsed() < 10000) {
            QTest::qWait(10);
            if (editor.materialReady_ && editor.type_->isEnabled() && editor.currentType_ == type) {
                return !editor.fields_.isEmpty();
            }
        }
        return false;
    };
    if (!waitFor("Standard") || editor.type_->count() != 8) {
        return 2;
    }
    for (int i = 1; i < editor.type_->count(); ++i) {
        const auto expected = editor.type_->itemText(i);
        editor.type_->setCurrentIndex(i);
        if (!waitFor(expected)) {
            qCritical() << "Could not load" << expected;
            return 3;
        }
    }
    editor.type_->setCurrentIndex(0);
    if (!waitFor("Standard")) {
        return 4;
    }
    for (auto *number : editor.findChildren<QDoubleSpinBox *>()) {
        if (number->buttonSymbols() != QAbstractSpinBox::NoButtons ||
                !number->parentWidget()->findChild<QSlider *>(QString{}, Qt::FindDirectChildrenOnly)) {
            qCritical() << "Missing material slider" << number->accessibleName();
            return 7;
        }
    }
    editor.previewDeposit_->setCurrentIndex(1);
    if (!editor.previewAmount_->isEnabled()) {
        return 5;
    }
    editor.previewDeposit_->setCurrentIndex(3);
    if (editor.previewAmount_->isEnabled()) return 6;

    const QString prefix = "res://materials/vegetation/plants/shrub/shrub_compact_";
    const auto wood = prefix + "wood_and_stems.tres";
    const auto leaves = prefix + "foliage.tres";
    if (!QFileInfo::exists(project + "/" + wood.mid(6)) || !QFileInfo::exists(project + "/" + leaves.mid(6))) return 0;
    const QString shrub = "res://models/vegetation/plants/shrub/variations/shrub_compact.tres";
    MaterialEditorDialog plant(paths, {}, wood, {});
    auto *page = plant.openSurface(shrub, "vegetation", "Wood and stems:0");
    page->updateMaterialSlots({{"slots", QJsonArray{
        QJsonObject{{"node", "Wood and stems"}, {"id", "Wood and stems:0"}, {"material_path", wood}},
        QJsonObject{{"node", "Foliage"}, {"id", "Foliage:0"}, {"material_path", leaves}}}}});
    plant.materialPages_->setCurrentWidget(plant.basePage_);
    auto loaded = [&](const QString &path) {
        QElapsedTimer clock;
        clock.start();
        while (plant.readingBase_ && clock.elapsed() < 10000) QTest::qWait(10);
        return plant.path_ == path && !plant.readingBase_ && !plant.fields_.isEmpty() && !plant.hasUnsavedChanges();
    };
    if (!loaded(wood)) return 8;
    const auto revision = plant.revision_;
    const auto original = plant.maps_;
    auto *regen = plant.findChild<QToolButton *>("regenerate_roughness");
    if (!regen) return 11;
    if (qEnvironmentVariableIsSet("DREAD_CAPTURE_PAINT")) {
        const auto prefix = qEnvironmentVariable("DREAD_CAPTURE_PAINT") + qEnvironmentVariable("QT_SCALE_FACTOR");
        for (int w : {840, 1350}) {
            plant.resize(w, w == 840 ? 650 : 850);
            if (!plant.grab().save(prefix + "-base-" + QString::number(w) + ".png")) return 16;
        }
    }
    regen->click();
    auto *contrast = plant.findChild<QDoubleSpinBox *>("generate_contrast");
    if (!contrast) return 12;
    contrast->setValue(1.7);
    if (plant.maps_["roughness"].toObject()["contrast"].toDouble() != 1.7) return 13;
    plant.finishMap(false);
    if (plant.hasUnsavedChanges() || plant.maps_ != original) return 14;
    regen->click();
    plant.finishMap(true);
    if (!plant.maps_.contains("roughness")) return 15;
    plant.maps_ = original;
    page->materialStack_->surface_->setCurrentIndex(1);
    if (!loaded(leaves) || plant.revision_ == revision || page->focusedMaterialSurface() != "Foliage:0") return 9;
    page->materialStack_->surface_->setCurrentIndex(0);
    if (!loaded(wood) || plant.revision_ != revision || page->focusedMaterialSurface() != "Wood and stems:0") return 10;
    qInfo() << "Shrub Compact base material round trip passed";
    return 0;
}

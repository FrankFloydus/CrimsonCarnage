// Standalone Qt Widgets + Qt Test check. Link WorldObjectPanel.cpp.
#include "WorldObjectPanel.h"

#include <QApplication>
#include <QToolButton>
#include <QLabel>
#include <QCheckBox>
#include <QComboBox>
#include <QCompleter>
#include <QDoubleSpinBox>
#include <QGroupBox>
#include <QPushButton>
#include <QSlider>
#include <QtTest/QTest>

#define REQUIRE(c) do { if (!(c)) { qCritical() << "FAIL" << __LINE__ << #c; return 1; } } while (false)

int main(int argc, char **argv) {
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QApplication app(argc, argv);
    QList<QJsonObject> commands;
    WorldObjectPanel panel(nullptr, [&](const QJsonObject &r) { commands.append(r); });
    const auto button = [&](const char *name) { return panel.findChild<QAbstractButton *>(name); };
    auto *base = panel.findChild<QComboBox *>("propBaseObject");
    auto *align = panel.findChild<QCheckBox *>("propAlign");
    auto *edits = panel.findChild<QComboBox *>("propGeneratedEdits");
    auto *revert = button("propRevertGenerated");
    auto *radius = panel.findChild<QDoubleSpinBox *>("propBrushRadius");
    auto *density = panel.findChild<QDoubleSpinBox *>("propBrushDensity");
    auto *slider = panel.findChild<QSlider *>("propBrushDensity_slider");
    auto *thin = button("propBrushExclude");
    auto *restore = button("propBrushRestore");
    auto *add = button("propBrushAdd");
    auto *stop = button("propBrushStop");
    auto *save = button("propSave");
    REQUIRE(base && align && edits && revert && radius && density && slider && thin && restore && add && stop && save);

    QJsonObject state{{"writable", true}, {"selected", "a"}, {"selection", QJsonArray{"a"}},
                      {"generated_selected", true}, {"reference", QJsonObject{{"x", 5}}}, {"gizmo_available", true}};
    panel.apply(state);
    panel.show();
    QApplication::processEvents();
    for (auto *b : {thin, restore, add, button("propGizmoMove"), button("propDuplicate"), button("propSnap")}) {
        auto *action = qobject_cast<QToolButton *>(b);
        REQUIRE(action && !action->icon().isNull() && !action->accessibleName().isEmpty() && action->autoRaise());
    }
    REQUIRE(!edits->isVisible() && !radius->isVisible() && !add->isEnabled());
    REQUIRE(panel.findChild<QGroupBox *>()->title() == "Regional object");
    panel.findChild<QDoubleSpinBox *>("prop_x")->setValue(12.0);
    REQUIRE(!thin->isEnabled() && !restore->isEnabled());
    button("propReset")->click();
    thin->click();
    REQUIRE(commands.size() == 1 && commands.last()["action"] == "props" && commands.last()["command"] == "brush");
    REQUIRE(commands.last()["mode"] == "exclude" && commands.last()["radius"] == 5 && commands.last()["density"] == 1);
    REQUIRE(!commands.last().contains("asset"));
    state["object_brush"] = "exclude";
    state["objects_dirty"] = true;
    panel.apply(state);
    REQUIRE(panel.findChild<QLabel *>("propBrushModeLabel")->text() == thin->text());
    REQUIRE(thin->isChecked() && radius->isVisible() && stop->isVisible() && save->isEnabled());
    REQUIRE(!button("propPlace")->isEnabled() && !button("propGizmoMove")->isEnabled() && !align->isEnabled());
    panel.activateGizmo(0);
    radius->setValue(2.5);
    slider->setValue(slider->minimum());
    REQUIRE(density->value() == 1);
    density->setValue(25);
    panel.apply(state); // A stale status must not overwrite unsent slider values.
    QTest::qWait(100);
    REQUIRE(commands.size() == 2 && commands.last()["radius"] == 2.5 && commands.last()["density"] == 0.25);
    state["brush_radius"] = 6.75;
    state["brush_density"] = 0.25;
    state["gizmo_dragging"] = true;
    panel.apply(state);
    REQUIRE(!save->isEnabled() && !restore->isEnabled() && !radius->isEnabled());
    state["gizmo_dragging"] = false;
    panel.apply(state);
    QTest::qWait(80);
    REQUIRE(commands.size() == 2 && radius->value() == 6.75 && save->isEnabled());
    restore->click();
    REQUIRE(commands.last()["mode"] == "restore");
    state["object_brush"] = "restore";
    panel.apply(state);
    REQUIRE(!density->isEnabled() && !slider->isEnabled() && restore->isChecked() && !thin->isChecked());
    stop->click();
    REQUIRE(commands.last()["command"] == "abort");

    // Same visible name, distinct asset paths.
    state["object_brush"] = "";
    state["catalog"] = QJsonArray{QJsonObject{{"group", "Trees"}, {"name", "Pine"}, {"asset", "res://a.tscn"}},
                                   QJsonObject{{"group", "Trees"}, {"name", "Pine"}, {"asset", "res://b.tscn"}}};
    panel.apply(state);
    base->setCurrentIndex(1);
    add->click();
    REQUIRE(commands.last()["mode"] == "add" && commands.last()["asset"] == "res://b.tscn");
    state["brush_asset"] = "res://b.tscn";
    state["object_brush"] = "add";
    panel.apply(state);
    REQUIRE(!base->isEnabled() && align->isEnabled() && !button("propPlace")->isEnabled());
    align->click();
    REQUIRE(commands.last()["mode"] == "add" && commands.last()["align"] == true);
    radius->setValue(10.0);
    save->click();
    QTest::qWait(80);
    REQUIRE(commands.last()["command"] == "save");

    // A row's identity survives list reordering and remains independent from the 3D selection.
    const QJsonObject moved{{"id", "a"}, {"name", "Pine (1, 2)"}, {"removed", false}};
    const QJsonObject removed{{"id", "b"}, {"name", "Pine (2, 1)"}, {"removed", true}};
    state["brush_asset"] = "";
    state["object_brush"] = "";
    state["generated_changes"] = QJsonArray{removed, moved};
    state["generated_selected_id"] = "a";
    panel.apply(state);
    REQUIRE(edits->isVisible() && edits->currentData() == "a" && revert->isEnabled());
    REQUIRE(edits->completer()->filterMode() == Qt::MatchContains && edits->itemText(0).contains("Removed"));
    edits->setCurrentIndex(0);
    state["generated_changes"] = QJsonArray{moved, removed};
    panel.apply(state);
    REQUIRE(edits->currentIndex() == 1 && edits->currentData() == "b");
    edits->setEditText("Pine");
    REQUIRE(!revert->isEnabled());
    edits->setEditText(edits->itemText(1));
    revert->click();
    REQUIRE(commands.last()["command"] == "restore_generated" && commands.last()["edit_id"] == "b");
    state["generated_changes"] = QJsonArray{moved};
    panel.apply(state);
    REQUIRE(!revert->isEnabled());
    state["generated_changes"] = QJsonArray{};
    state["generated_selected_id"] = "";
    panel.apply(state);
    REQUIRE(!edits->isVisible() && !radius->isVisible());
    qInfo() << "PASS prop brush + regional edits";
    return 0;
}

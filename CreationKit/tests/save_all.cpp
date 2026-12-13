// Standalone Qt Widgets + Qt Test check. Link the Kit objects except main.cpp
// with -fno-access-control. No game project, engine or native display required.
#include "MainWindow.h"
#include "PreviewViewport.h"
#include "WarningsWindow.h"
#include <QTableWidget>
#include <QClipboard>
#include "RegionDialog.h"
#include "WorldObjectPanel.h"

#include <QAction>
#include <QApplication>
#include <QDoubleSpinBox>
#include <QFile>
#include <QJsonDocument>
#include <QMessageBox>
#include <QPushButton>
#include <QSettings>
#include <QSpinBox>
#include <QTemporaryDir>
#include <QtTest/QTest>

#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAIL %d %s\n", __LINE__, #c); return 1; } } while (false)

class TestEditor final : public QWidget, public KitSaveParticipant {
public:
    explicit TestEditor(QWidget *parent) : QWidget(parent, Qt::Window), field(this) {
        setWindowTitle("Test draft");
        field.setKeyboardTracking(false);
    }
    bool hasUnsavedChanges() const override { return field.value() != saved; }
    bool isSaving() const override { return bool(waiting); }
    void saveChanges(SaveResult done) override {
        ++writes;
        snapshot = field.value();
        waiting = std::move(done);
    }
    void discardChanges() override { ++discards; }
    void finish(bool ok) {
        if (ok) saved = snapshot;
        auto done = std::exchange(waiting, {});
        done(ok, ok ? QString{} : QStringLiteral("Simulated failure"));
    }
    QSpinBox field;
    int saved = 0, snapshot = 0, writes = 0, discards = 0;
    SaveResult waiting;
};

int main(int argc, char **argv) {
    // A real child process records only the launch arguments and its own environment.
    if (argc >= 3 && QByteArray(argv[1]) == "--path") {
        QCoreApplication child(argc, argv);
        QFile report("launch.json");
        if (!report.open(QIODevice::WriteOnly)) return 3;
        report.write(QJsonDocument(QJsonObject{
            {"scene", child.arguments().value(3)},
            {"environment", QString::fromUtf8(qgetenv("CRIMSON_PLAY_ENVIRONMENT"))},
            {"spawn", QString::fromUtf8(qgetenv("CRIMSON_PLAY_FROM_CELL"))}
        }).toJson());
        report.close();
        QTimer::singleShot(15000, &child, &QCoreApplication::quit);
        return child.exec();
    }
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QCoreApplication::setAttribute(Qt::AA_DontUseNativeDialogs);
    QApplication app(argc, argv);
    app.setQuitOnLastWindowClosed(false);
    app.setApplicationName("KitSaveAll");
    app.setOrganizationName("IsolatedPreview");
    QTemporaryDir preferences;
    CHECK(preferences.isValid());
    QSettings::setDefaultFormat(QSettings::IniFormat);
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, preferences.path());
    CHECK(QSettings().fileName().startsWith(preferences.path()));

    // The empty workspace generates one expected catalogue warning at startup.
    int warnings = 0, questions = 0;
    bool hasAllChoices = false;
    auto answer = QMessageBox::Cancel;
    QString playChoice;
    QTimer respond;
    QObject::connect(&respond, &QTimer::timeout, &app, [&] {
        auto *box = qobject_cast<QMessageBox *>(QApplication::activeModalWidget());
        if (!box) return;
        if (box->icon() == QMessageBox::Question) {
            if (!playChoice.isEmpty()) {
                for (auto *button : box->buttons()) {
                    if (button->text() == playChoice) {
                        button->click();
                        return;
                    }
                }
                box->reject();
                return;
            }
            ++questions;
            hasAllChoices = box->button(QMessageBox::Save) && box->button(QMessageBox::Discard) && box->button(QMessageBox::Cancel);
            if (auto *button = box->button(answer)) {
                button->click();
                return;
            }
        } else {
            ++warnings;
        }
        box->reject();
    });
    respond.start(5);
    const WorkspacePaths paths{preferences.path(), {}, {}};
    MainWindow kit(paths);
    kit.show();
    CHECK(warnings == 1);
    CHECK(QTest::qWaitFor([&] { return QApplication::activeWindow() == &kit; }, 1000));
    const auto *action = kit.findChild<QAction *>("projectSaveAll");
    CHECK(action && action->shortcut() == QKeySequence(QKeySequence::Save) && action->shortcutContext() == Qt::ApplicationShortcut);
    TestEditor draft(&kit);
    draft.show();
    draft.activateWindow();
    CHECK(QTest::qWaitFor([&] { return QApplication::activeWindow() == &draft; }, 1000));
    draft.field.setFocus();
    CHECK(draft.field.hasFocus());
    draft.field.selectAll();
    QTest::keyClicks(&draft.field, "34");
    CHECK(draft.field.value() == 0);
    QTest::keyClick(&draft.field, Qt::Key_S, Qt::ControlModifier);
    CHECK(draft.writes == 1 && draft.snapshot == 34 && draft.waiting);
    draft.field.setValue(39);
    kit.saveAll();
    CHECK(draft.writes == 1);
    draft.finish(true);
    QTest::qWait(15);
    CHECK(draft.writes == 2 && draft.snapshot == 39);
    draft.finish(true);
    QTest::qWait(15);
    CHECK(!kit.savingAll_ && kit.modifiedEditors().isEmpty());

    // Save failures and Cancel must never discard or close any draft.
    draft.field.setValue(55);
    CHECK(!kit.close() && questions == 1 && hasAllChoices && !draft.waiting && draft.hasUnsavedChanges());
    answer = QMessageBox::Save;
    CHECK(!kit.close() && questions == 2 && draft.waiting);
    draft.finish(false);
    QTest::qWait(20);
    CHECK(kit.isVisible() && !kit.savingAll_ && warnings == 2 && draft.discards == 0 && draft.hasUnsavedChanges());

    QFile config(preferences.filePath("project.godot"));
    CHECK(config.open(QIODevice::WriteOnly));
    config.write("[application]\nrun/main_scene=\"res://level.tscn\"\n");
    config.close();
    QFile level(preferences.filePath("level.tscn"));
    CHECK(level.open(QIODevice::WriteOnly));
    level.close();
    kit.paths_.godot = app.applicationFilePath();
    playChoice = "Cancel";
    kit.requestPlay(false);
    CHECK(!kit.game_.active() && !kit.playAfterSave_ && draft.hasUnsavedChanges());
    playChoice = "Save && Play";
    kit.requestPlay(false);
    CHECK(draft.waiting && kit.playAfterSave_);
    draft.finish(false);
    QTest::qWait(35);
    CHECK(!kit.game_.active() && !kit.playAfterSave_ && draft.hasUnsavedChanges() && warnings == 3);
    playChoice = "Play Saved";
    kit.requestPlay(false);
    QFile launch(preferences.filePath("launch.json"));
    CHECK(QTest::qWaitFor([&] { return launch.size() > 0; }, 2500));
    CHECK(PreviewViewport::gameRunning && draft.hasUnsavedChanges() && launch.open(QIODevice::ReadOnly));
    const auto first = launch.readAll();
    const auto info = QJsonDocument::fromJson(first).object();
    CHECK(info["scene"].toString().isEmpty() && info["spawn"].toString().isEmpty());
    CHECK(QJsonDocument::fromJson(info["environment"].toString().toUtf8()).object().contains("time"));
    launch.close();
    CHECK(launch.remove());
    QSettings().setValue("play/time", false);
    kit.requestPlay(false, {}, true);
    CHECK(QTest::qWaitFor([&] { return launch.size() > 0; }, 5500));
    CHECK(launch.open(QIODevice::ReadOnly) && launch.readAll() == first);
    launch.close();
    kit.game_.stop();
    CHECK(QTest::qWaitFor([&] { return !kit.game_.active() && !PreviewViewport::gameRunning; }, 5000));
    playChoice.clear();

    // Feed the real scene controller a bake reply, then a transform and finally
    // the object publication. A hidden Regions editor must wait for these.
    auto *scene = new RegionDialog(paths, &kit, RegionDialog::Mode::Scene);
    auto *regions = new RegionDialog(paths, &kit, RegionDialog::Mode::RegionMap);
    for (auto *editor : {scene, regions}) {
        QCoreApplication::removePostedEvents(editor, QEvent::MetaCall);
        editor->loading_ = false;
        editor->loadedLevel_ = "res://example.tscn";
    }
    // A worker can exit before ready.json. Keep the original error and its
    // location even when the status bar has room for only a short summary.
    kit.warnings_->resetForProject();
    scene->diagnostics_ = "SCRIPT ERROR: Parse Error: Cannot infer the type of key.\n"
                          "at: GDScript::reload (res://CreationKit/bridge/region_preview.gd:841)";
    scene->failPreview("Godot preview exited (code 1).");
    auto *log = kit.warnings_->table_;
    CHECK(log->rowCount() == 1 && log->item(0, 0)->text() == "Error");
    CHECK(log->item(0, 1)->text() == "3D Render Window" && log->item(0, 2)->text() == scene->loadedLevel_);
    CHECK(log->item(0, 3)->text().contains("region_preview.gd:841"));
    kit.warnings_->copyReport();
    CHECK(QApplication::clipboard()->text().contains("Cannot infer the type"));
    kit.warnings_->run(paths, "all");
    CHECK(log->rowCount() >= 1);
    kit.warnings_->resetForProject();
    CHECK(log->rowCount() == 0);
    kit.worldPreview_ = scene;
    kit.regionsWindow_ = regions;
    scene->previewSession_ = std::make_unique<QTemporaryDir>();
    CHECK(scene->previewSession_->isValid());
    scene->previewReady_ = true;
    scene->previewRendering_ = false;
    scene->environmentDirty_ = false;
    scene->applySculptState(1, {{"dirty", true}});
    QJsonObject props{{"ok", true}, {"items", QJsonArray{}}, {"writable", true}, {"selected", "a"},
                      {"gizmo_available", true}, {"reference", QJsonObject{{"x", 1.0}}}};
    scene->applyPropState(1, props);
    scene->worldObjects_->findChild<QDoubleSpinBox *>("prop_x")->setValue(10.0);
    CHECK(scene->worldObjects_->hasPendingFields());
    const auto request = [&] {
        QFile file(scene->previewSession_->filePath("request.json"));
        return file.open(QIODevice::ReadOnly) ? QJsonDocument::fromJson(file.readAll()).object() : QJsonObject{};
    };
    const auto reply = [&](QJsonObject response) {
        QFile file(scene->previewSession_->filePath("response.json"));
        response["id"] = scene->requestId_;
        if (!file.open(QIODevice::WriteOnly) || file.write(QJsonDocument(response).toJson()) < 0) return false;
        file.close();
        scene->pollPreview();
        return true;
    };
    regions->dirty_ = true;
    regions->saving_ = true; // mock an in-flight publish without launching Godot
    draft.hide();
    kit.saveAll();
    CHECK(draft.waiting && scene->previewAction_.isEmpty());
    draft.finish(true);
    QTest::qWait(10);
    CHECK(request()["action"] == "sculpt" && request()["command"] == "save");
    CHECK(reply({{"ok", true}, {"dirty", false}, {"sculpt_sequence", 2}}));
    CHECK(request()["action"] == "props" && request()["command"] == "transform");
    CHECK(request()["fields"].toObject()["x"] == 10 && request()["prop_id"] == "a");
    props["reference"] = QJsonObject{{"x", 10.0}};
    props["prop_sequence"] = 2;
    props["objects_dirty"] = true;
    CHECK(reply(props) && request()["command"] == "save" && !regions->saveCompletion_);
    const QString locked = "Could not publish world objects. File still in use. world_objects.tscn";
    CHECK(reply({{"ok", false}, {"error", locked}}));
    CHECK(QTest::qWaitFor([&] { return !kit.savingAll_ && warnings == 4; }, 1000));
    CHECK(scene->hasUnsavedChanges() && !regions->saveCompletion_);
    CHECK(log->rowCount() == 1 && log->item(0, 3)->text() == locked);
    CHECK(log->item(0, 1)->text().contains("props") && log->item(0, 2)->text() == scene->loadedLevel_);
    kit.saveAll();
    CHECK(request()["action"] == "props" && request()["command"] == "save");
    props["prop_sequence"] = 3;
    props["objects_dirty"] = false;
    CHECK(reply(props));
    QTest::qWait(15);
    CHECK(regions->saveCompletion_ && !scene->hasUnsavedChanges());
    regions->receiveLevel({{"ok", false}, {"error", "Region conflict"}}, true);
    QTest::qWait(20);
    CHECK(!kit.savingAll_ && regions->dirty_ && regions->isVisible() && warnings == 5);
    // A successful explicit retry closes only after the final confirmation.
    regions->saving_ = true;
    CHECK(!kit.close() && kit.isVisible() && questions == 3 && regions->saveCompletion_);
    regions->receiveLevel({{"ok", true}, {"level", regions->loadedLevel_}, {"unified_regions", QJsonArray{}},
                           {"grid", QJsonObject{{"origin", QJsonArray{0, 0}}, {"extent", QJsonArray{64, 64}}, {"cell_size", 64}}},
                           {"generated", true}}, true);
    QTest::qWait(35);
    CHECK(!kit.isVisible() && !kit.savingAll_ && questions == 3 && draft.discards == 0);
    qInfo() << "PASS global Save All, typed fields, single confirmation, deferred close and error recovery";
    return 0;
}

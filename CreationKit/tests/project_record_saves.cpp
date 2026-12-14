// Standalone Qt Widgets + Qt Test check. Compile with -fno-access-control.
// The executable doubles as a ContentBridge worker. No game project or GPU.
#include "EnvironmentDialog.h"
#include "GeneratorDialog.h"
#include "MaterialEditorDialog.h"
#include "MaterialStackPane.h"
#include "PreviewViewport.h"
#include "PreviewEnvironmentPanel.h"

#include <QApplication>
#include <QCheckBox>
#include <QComboBox>
#include <QDir>
#include <QTabWidget>
#include <QFile>
#include <QJsonDocument>
#include <QLineEdit>
#include <QPushButton>
#include <QSettings>
#include <QShortcut>
#include <QTemporaryDir>
#include <QtTest/QTest>

#include <cstring>

#define CHECK(condition) do { if (!(condition)) { qCritical() << "FAIL" << __LINE__ << #condition; return 1; } } while (false)

namespace {

int reply(const QStringList &arguments) {
    QFile request(arguments.at(arguments.size() - 2));
    QFile response(arguments.last());
    if (!request.open(QIODevice::ReadOnly) || !response.open(QIODevice::WriteOnly)) return 1;
    const auto data = QJsonDocument::fromJson(request.readAll()).object();
    const auto action = data.value("action").toString();
    const auto path = data.value("path").toString();
    const auto name = action == "environment" ? data.value("name").toString() :
                      data.value("data").toObject().value("name").toString();
    QJsonObject result{{"ok", true}, {"revision", "committed"}};
    if (name == "Conflict") {
        result = {{"ok", false}, {"error", "Changed on disk"}};
    } else if (name == "Missing revision") {
        result.remove("revision");
    }
    if (action == "environment") {
        result.insert("source", path);
        result.insert("name", name);
    } else if (action == "material_read") {
        result.insert("data", QJsonObject{{"name", "Image Default"}, {"type", "StandardMaterial3D"},
                {"fields", QJsonArray{QJsonObject{{"key", "use_feature"}, {"kind", "bool"}, {"value", false}}}}});
    } else if (action == "material_save") {
        result.insert("path", path.isEmpty() ? QStringLiteral("res://materials/test.tres") : path);
    }
    const auto bytes = QJsonDocument(result).toJson();
    return response.write(bytes) == bytes.size() ? 0 : 1;
}

struct Result {
    int calls = 0;
    bool ok = false;
    QString error;
    KitSaveParticipant::SaveResult callback() {
        return [this](bool success, const QString &message) {
            ++calls;
            ok = success;
            error = message;
        };
    }
    bool finished() { return QTest::qWaitFor([this] { return calls > 0; }, 5000) && calls == 1; }
};

}

int main(int argc, char **argv) {
    if (argc > 1 && std::strcmp(argv[1], "--headless") == 0) {
        QCoreApplication worker(argc, argv);
        return reply(worker.arguments());
    }
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QApplication app(argc, argv);
    app.setOrganizationName("IsolatedDreadKitRegression");
    app.setApplicationName("RecordSaves");
    QTemporaryDir project;
    CHECK(project.isValid());
    QSettings::setDefaultFormat(QSettings::IniFormat);
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, project.path());
    const WorkspacePaths paths{project.path(), app.applicationFilePath(), project.filePath("bridge.gd")};
    CHECK(QFile(project.filePath("project.godot")).open(QIODevice::WriteOnly));
    CHECK(QFile(paths.bridge).open(QIODevice::WriteOnly));

    EnvironmentDialog environment(paths, {});
    MaterialEditorDialog material(paths, {}, {}, "res://textures/image.png");
    CHECK(QTest::qWaitFor([&] { return !environment.busy_ && material.materialReady_; }, 5000));
    CHECK(!environment.hasUnsavedChanges() && !material.hasUnsavedChanges());
    for (auto *shortcut : environment.findChildren<QShortcut *>()) {
        CHECK(shortcut->key() != QKeySequence(QKeySequence::Save));
    }
    Result clean;
    material.saveChanges(clean.callback());
    CHECK(clean.calls == 1 && clean.ok && material.path_.isEmpty());
    auto *toggle = material.findChild<QCheckBox *>("use_feature");
    CHECK(toggle);
    toggle->setChecked(true);
    CHECK(material.hasUnsavedChanges());
    toggle->setChecked(false);
    CHECK(!material.hasUnsavedChanges());

    environment.id_->setText("incomplete");
    Result incomplete;
    environment.saveChanges(incomplete.callback());
    CHECK(incomplete.calls == 1 && !incomplete.ok && environment.hasUnsavedChanges());
    environment.name_->setText("Conflict");
    Result conflict;
    environment.saveChanges(conflict.callback());
    CHECK(environment.isSaving() && conflict.calls == 0);
    CHECK(conflict.finished() && !conflict.ok && !conflict.error.isEmpty());
    CHECK(environment.hasUnsavedChanges() && environment.recordName() == "Conflict");
    environment.name_->setText("Frozen Sky");
    environment.save_->click();
    Result joined;
    environment.saveChanges(joined.callback());
    CHECK(environment.isSaving() && joined.calls == 0);
    CHECK(joined.finished() && joined.ok && !environment.hasUnsavedChanges());
    CHECK(environment.path_ == "res://data/environments/frozen_sky.tres");
    environment.name_->setText("New draft");
    environment.discardChanges();
    CHECK(!environment.hasUnsavedChanges() && environment.recordName() == "Frozen Sky");

    material.name_->clear();
    Result invalid;
    material.saveChanges(invalid.callback());
    CHECK(invalid.calls == 1 && !invalid.ok && !invalid.error.isEmpty() && material.hasUnsavedChanges());
    material.name_->setText("Missing revision");
    Result failed;
    material.saveChanges(failed.callback());
    CHECK(failed.finished() && !failed.ok && material.path_.isEmpty() && material.hasUnsavedChanges());
    material.name_->setText("Stone");
    Result concurrent;
    material.saveChanges(concurrent.callback());
    CHECK(material.isSaving() && concurrent.calls == 0);
    toggle->setChecked(true);
    CHECK(concurrent.finished() && concurrent.ok && material.hasUnsavedChanges());
    CHECK(material.path_ == "res://materials/test.tres" && material.fileName_->isReadOnly());
    Result finalSave;
    material.saveChanges(finalSave.callback());
    CHECK(finalSave.finished() && finalSave.ok && !material.hasUnsavedChanges());
    CHECK(QTest::qWaitFor([&] { return !material.readingUsage_; }, 5000));
    toggle->setChecked(false);
    CHECK(material.hasUnsavedChanges());
    material.discardChanges();
    CHECK(!material.hasUnsavedChanges() && !material.terrainDelay_.isActive());

    // Native previews forward Save All across the floating editor's QWidget tree.
    QWidget owner;
    QAction saveAll(&owner);
    saveAll.setObjectName("projectSaveAll");
    int shortcuts = 0;
    QObject::connect(&saveAll, &QAction::triggered, [&] { ++shortcuts; });
    QDialog floatingPreview(&owner);
    PreviewViewport viewport(&floatingPreview);
    const auto publish = [&](const QTemporaryDir &session, int sequence) {
        QFile request(session.filePath("save_shortcut.json"));
        const auto bytes = QJsonDocument(QJsonObject{{"sequence", sequence}}).toJson();
        if (!request.open(QIODevice::WriteOnly) || request.write(bytes) != bytes.size()) return false;
        request.close();
        viewport.pollProjectSave(session);
        viewport.pollProjectSave(session);
        QCoreApplication::processEvents();
        return true;
    };
    CHECK(publish(project, 0) && shortcuts == 0);
    CHECK(publish(project, 10) && shortcuts == 1);
    CHECK(publish(project, 10) && shortcuts == 1);
    CHECK(publish(project, 11) && shortcuts == 2);
    QTemporaryDir restarted;
    CHECK(restarted.isValid() && publish(restarted, 1) && shortcuts == 3);

    // A changed generator preview must not open a file dialog or generate an asset.
    GeneratorDialog generator(paths, "mountain");
    auto *lighting = generator.previewSettings_;
    const int globalTime = PreviewWeatherState::instance()->timeMinutes();
    lighting->manualSun_->setChecked(true);
    lighting->applyLightingSnapshot({{"lighting", "weather"}, {"manual_sun", false}, {"time_minutes", 1071}});
    CHECK(lighting->time_->value() == 1071 && lighting->timeValue_->time() == QTime(17, 51));
    CHECK(lighting->source_->currentIndex() == 1 && !lighting->manualSun_->isChecked());
    CHECK(lighting->environment().value("time_minutes").toInt() == 1071);
    CHECK(PreviewWeatherState::instance()->timeMinutes() == globalTime);
    generator.previewDirty_ = true;
    Result preview;
    generator.saveChanges(preview.callback());
    CHECK(preview.calls == 1 && preview.ok && !generator.hasUnsavedChanges() && generator.runningAction_.isEmpty());
    generator.modelRoot_ = QStringLiteral("res://models");
    generator.ready_ = true;
    generator.loadCatalogue(QJsonArray{QJsonObject{
        {"id", "alpine-horn"},
        {"name", "Alpine Horn"},
        {"defaults", QJsonObject{{"seed", 7}, {"resolution", 32}, {"size", QJsonArray{4.0, 5.0, 6.0}}}}
    }});
    generator.job_ = std::make_unique<QTemporaryDir>();
    CHECK(generator.job_->isValid() && generator.materialStack_->slot() == ".:0");
    CHECK(generator.generatedPath() == "res://models/environment/mountains/alpine_horn_7.tscn");
    generator.assetFilename_->setText("test_horn");
    CHECK(QDir(project.path()).mkpath("models/environment/mountains"));
    CHECK(QFile(project.filePath("models/environment/mountains/test_horn.tscn")).open(QIODevice::WriteOnly));
    CHECK(generator.generatedPath() == "res://models/environment/mountains/test_horn_2.tscn");
    generator.outputFormat_->setCurrentIndex(1);
    CHECK(generator.generatedPath() == "res://models/environment/mountains/test_horn.res");
    generator.assetFilename_->setText("../test");
    CHECK(generator.generatedPath().isEmpty());
    generator.assetFilename_->setText("test_horn");
    generator.outputFormat_->setCurrentIndex(0);
    generator.inspectorTabs_->setCurrentWidget(generator.materialStack_);
    CHECK(generator.materialStack_->paintToolbar()->parentWidget() == generator.previewToolbar_);
    CHECK(!generator.materialStack_->paintToolbar()->isHidden());
    generator.materialStack_->preset_->setCurrentIndex(generator.materialStack_->preset_->findData("fresh_snow"));
    generator.materialStack_->add_->click();
    CHECK(generator.materialStack_->dirty() && !generator.hasUnsavedChanges());
    const auto layers = generator.materialStack_->stack();
    CHECK(layers.value("layers").toArray().at(0).toObject().value("activation") == "snow");
    CHECK(generator.mountainLayers(false).value("brush").toObject().value("tool") == "off");
    generator.inspectorTabs_->setCurrentIndex(0);
    CHECK(generator.materialStack_->stack() == layers);
    CHECK(generator.materialStack_->paintToolbar()->isHidden());
    generator.changeTimer_.stop();
    generator.previewDirty_ = false;
    generator.canSave_ = true;
    generator.updateActions();
    const auto message = [&](const QString &file) {
        QFile json(generator.job_->filePath(file));
        return json.open(QIODevice::ReadOnly) ? QJsonDocument::fromJson(json.readAll()).object() : QJsonObject{};
    };
    generator.exportMaterialStack();
    auto request = message("request.json");
    CHECK(request.value("action") == "mountain_export");
    CHECK(request.value("layers").toObject().value("stack").toObject() == layers);
    const auto workerReply = [&](QJsonObject response) {
        response.insert("id", request.value("id"));
        QFile reply(generator.job_->filePath("response.json"));
        const auto bytes = QJsonDocument(response).toJson();
        if (!reply.open(QIODevice::WriteOnly) || reply.write(bytes) != bytes.size()) return false;
        reply.close();
        generator.poll();
        return true;
    };
    CHECK(workerReply(QJsonObject{{"ok", true}, {"folder", "res://textures/generated/test"}}));
    CHECK(generator.materialStack_->dirty());
    QString published;
    generator.assetPublished = [&](const QString &path) { published = path; };
    generator.saveAsset();
    request = message("request.json");
    CHECK(request.value("action") == "save");
    CHECK(request.value("path") == "res://models/environment/mountains/test_horn_2.tscn");
    CHECK(request.value("options").toObject().value("seed") == 7);
    CHECK(request.value("layers").toObject().value("stack").toObject() == layers);
    CHECK(workerReply(QJsonObject{{"ok", true}, {"path", request.value("path")}}));
    CHECK(published == request.value("path").toString() && !generator.materialStack_->dirty());

    generator.runningAction_ = "save";
    Result exportResult;
    generator.saveChanges(exportResult.callback());
    CHECK(generator.isSaving() && exportResult.calls == 0);
    generator.fail("Export interrupted");
    CHECK(exportResult.calls == 1 && !exportResult.ok && !generator.isSaving());
    qInfo() << "PASS project save participants, async results, conflicts, newer edits, discard, forwarded shortcuts and preview-only generator";
    return 0;
}

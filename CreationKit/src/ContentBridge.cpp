#include "ContentBridge.h"

#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QTemporaryDir>

namespace {

QJsonObject failure(const QString &message) {
    return {{QStringLiteral("ok"), false}, {QStringLiteral("error"), message}};
}

}

ContentBridge::ContentBridge(QObject *parent) : QObject(parent) {
    timeout_.setSingleShot(true);
    connect(&timeout_, &QTimer::timeout, this, [this] {
        timedOut_ = true;
        process_.kill();
    });
    connect(&process_, &QProcess::finished, this, &ContentBridge::readResponse);
    connect(&process_, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart) {
            complete(failure(tr("Could not start Godot: %1").arg(process_.errorString())));
        }
    });
}

ContentBridge::~ContentBridge() {
    process_.disconnect(this);
    if (process_.state() != QProcess::NotRunning) {
        process_.kill();
        process_.waitForFinished(1000);
    }
}

void ContentBridge::submit(const WorkspacePaths &paths, const QJsonObject &request, Completion completion) {
    if (completion_) {
        completion(failure(tr("A project operation is already in progress.")));
        return;
    }

    if (!QFileInfo(paths.project + QStringLiteral("/project.godot")).isFile() ||
        !QFileInfo(paths.godot).isFile() || !QFileInfo(paths.bridge).isFile()) {
        completion(failure(tr("A Godot project, the custom Godot executable and the content bridge are required.")));
        return;
    }

    auto job = std::make_unique<QTemporaryDir>();
    if (!job->isValid()) {
        completion(failure(tr("Could not create the temporary request directory.")));
        return;
    }

    const QString requestPath = job->filePath(QStringLiteral("request.json"));
    const QByteArray payload = QJsonDocument(request).toJson(QJsonDocument::Compact);
    QFile file(requestPath);
    if (!file.open(QIODevice::WriteOnly) || file.write(payload) != payload.size() || !file.flush()) {
        completion(failure(tr("Could not write the Godot request.")));
        return;
    }
    file.close();

    job_ = std::move(job);
    completion_ = std::move(completion);
    timedOut_ = false;
    process_.setWorkingDirectory(paths.project);
    process_.setProgram(paths.godot);
    process_.setArguments({
        QStringLiteral("--headless"), QStringLiteral("--path"), paths.project,
        QStringLiteral("--script"), paths.bridge, QStringLiteral("--"),
        requestPath, job_->filePath(QStringLiteral("response.json"))
    });
    const auto action = request.value(QStringLiteral("action")).toString();
    const bool terrainOperation = action == QStringLiteral("create_worldspace") ||
            action == QStringLiteral("region_generate") || action == QStringLiteral("region_publish");
    const bool materialBake = action == "material_batch_item" || action == "foliage_atlas" ||
            action == QStringLiteral("model_stack_save") || action == QStringLiteral("model_stack_export");
    if (materialBake) {
        timeoutMessage_ = tr("Material stack bake timed out after one hour. Reload the model before retrying.");
    } else if (terrainOperation) {
        timeoutMessage_ = tr("Terrain operation timed out after one hour. Refresh the world before retrying.");
    } else {
        timeoutMessage_ = tr("Godot did not finish the request within one minute.");
    }
    timeout_.start(materialBake || terrainOperation ? 60 * 60 * 1000 : 60000);
    process_.start();
}

void ContentBridge::readResponse(int exitCode, QProcess::ExitStatus exitStatus) {
    if (!completion_) {
        return;
    }
    const QString diagnostics = QString::fromUtf8(process_.readAllStandardError()).trimmed();
    process_.readAllStandardOutput();
    if (timedOut_) {
        complete(failure(timeoutMessage_));
        return;
    }

    QFile file(job_->filePath(QStringLiteral("response.json")));
    if (file.open(QIODevice::ReadOnly)) {
        const QJsonDocument document = QJsonDocument::fromJson(file.readAll());
        file.close();
        if (document.isObject() && document.object().value(QStringLiteral("ok")).isBool() &&
            (exitStatus == QProcess::NormalExit && (exitCode == 0 || !document.object().value(QStringLiteral("ok")).toBool()))) {
            complete(document.object());
            return;
        }
    }
    QString message = tr("Godot did not return a valid response (exit code %1).").arg(exitCode);
    if (!diagnostics.isEmpty()) {
        message += QStringLiteral("\n\n") + diagnostics.left(1500);
    }
    complete(failure(message));
}

void ContentBridge::complete(const QJsonObject &response) {
    timeout_.stop();
    Completion callback = std::move(completion_);
    completion_ = {};
    job_.reset();
    if (callback) {
        callback(response);
    }
}

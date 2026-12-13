#include "GameLaunchController.h"
#include "PreviewViewport.h"

#include <QDir>
#include <QFileInfo>
#include <QJsonDocument>
#include <QSettings>
#include <utility>

GameLaunchController::GameLaunchController(QObject *parent) : QObject(parent) {
    process_.setProcessChannelMode(QProcess::MergedChannels);
    killTimer_.setSingleShot(true);
    spawnTimeout_.setSingleShot(true);
    connect(&killTimer_, &QTimer::timeout, &process_, &QProcess::kill);
    connect(&spawnTimeout_, &QTimer::timeout, this, [this] {
        process_.kill();
        output_.append("\nThe saved world did not confirm the requested spawn. Check the partition and bake.\n");
    });
    connect(&process_, &QProcess::started, this, [this] {
        if (stopping_) {
            process_.terminate();
            return;
        }
        if (!last_->spawn.isEmpty()) {
            spawnTimeout_.start(60000);
        }
        if (status) {
            status(tr("Game process started in %1 ms.").arg(elapsed_.elapsed()));
        }
    });
    connect(&process_, &QProcess::readyReadStandardOutput, this, &GameLaunchController::readOutput);
    connect(&process_, &QProcess::errorOccurred, this, [this](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart) {
            finish(process_.errorString());
        }
    });
    connect(&process_, &QProcess::finished, this, [this](int code, QProcess::ExitStatus exit) {
        readOutput();
        finish(code || exit == QProcess::CrashExit
                ? tr("Game exited with code %1.\n%2").arg(code).arg(QString::fromUtf8(output_.right(1800))) : QString{});
    });
}

GameLaunchController::~GameLaunchController() {
    process_.disconnect(this);
    if (active()) {
        process_.kill();
        process_.waitForFinished();
    }
    PreviewViewport::gameRunning = false;
}

void GameLaunchController::readOutput() {
    output_ = (output_ + process_.readAllStandardOutput()).right(16384);
    if (spawnTimeout_.isActive() && output_.contains("CRIMSON_PLAY_SPAWN_READY")) {
        spawnTimeout_.stop();
        if (status) {
            status(tr("Spawn confirmed in %1 ms.").arg(elapsed_.elapsed()));
        }
    }
}

void GameLaunchController::play(const Request &request) {
    const QDir project(request.paths.project);
    const QString config = project.filePath("project.godot");
    const QString scene = request.scene.isEmpty()
            ? QSettings(config, QSettings::IniFormat).value("application/run/main_scene").toString() : request.scene;
    if (request.paths.project.isEmpty() || !QFileInfo(config).isFile() || scene.isEmpty() ||
            (scene.startsWith("res://") && !QFileInfo(project.filePath(scene.mid(6))).isFile())) {
        error(scene.isEmpty() ? tr("Choose a main scene in Project Settings before using Play Game.")
                              : tr("Cannot find the project or saved scene %1.").arg(scene));
        return;
    }
    if (active()) {
        stop();
        next_ = request;
        return;
    }

    auto env = QProcessEnvironment::systemEnvironment();
    env.remove("CRIMSON_PLAY_FROM_CELL");
    if (!request.spawn.isEmpty()) {
        env.insert("CRIMSON_PLAY_FROM_CELL", QString::fromUtf8(QJsonDocument(request.spawn).toJson(QJsonDocument::Compact)));
    }
    env.insert("CRIMSON_PLAY_ENVIRONMENT", QString::fromUtf8(QJsonDocument(request.environment).toJson(QJsonDocument::Compact)));
    process_.setProcessEnvironment(env);
    process_.setWorkingDirectory(request.paths.project);
    QStringList args{"--path", request.paths.project};
    if (!request.scene.isEmpty()) {
        args << request.scene;
    }
    last_ = request;
    output_.clear();
    PreviewViewport::gameRunning = true;
    elapsed_.start();
    process_.start(request.paths.godot, args);
    if (changed) {
        changed();
    }
}

void GameLaunchController::stop() {
    next_.reset();
    if (active() && !stopping_) {
        stopping_ = true;
        spawnTimeout_.stop();
        process_.terminate();
        killTimer_.start(2500);
    }
}

void GameLaunchController::finish(QString message) {
    killTimer_.stop();
    spawnTimeout_.stop();
    const bool stopped = std::exchange(stopping_, false);
    PreviewViewport::gameRunning = false;
    if (changed) {
        changed();
    }
    if (next_) {
        const auto request = std::exchange(next_, std::nullopt);
        play(*request);
    } else if (!stopped && !message.isEmpty()) {
        error(message);
    }
}

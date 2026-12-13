#include "RegionBrushSession.h"
#include "PreviewViewport.h"

#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QSaveFile>

RegionBrushSession::RegionBrushSession(const WorkspacePaths &paths) : paths_(paths) {
    poll_.setInterval(12);
    deadline_.setSingleShot(true);
    deadline_.setInterval(15000);
    connect(&poll_, &QTimer::timeout, this, &RegionBrushSession::read);
    connect(&deadline_, &QTimer::timeout, this, [this] {
        process_.kill();
        fail(tr("The map brush timed out. The last confirmed boundary is intact."));
    });
    connect(&process_, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart) {
            fail(tr("Cannot start the map brush. Check the engine path."));
        }
    });
    connect(&process_, &QProcess::finished, this, [this] {
        if (busy()) {
            fail(tr("Map brush stopped. %1").arg(QString::fromUtf8(process_.readAllStandardError()).right(200)));
        }
    });
}

RegionBrushSession::~RegionBrushSession() {
    process_.disconnect(this);
    if (process_.state() != QProcess::NotRunning) {
        QFile closeRequest(directory_.filePath("close"));
        const bool sent = closeRequest.open(QIODevice::WriteOnly);
        closeRequest.close();
        if (!sent || !process_.waitForFinished(350)) {
            process_.kill();
            process_.waitForFinished(1000);
        }
    }
}

void RegionBrushSession::warmUp() {
    if (process_.state() != QProcess::NotRunning || paths_.godot.isEmpty() || !directory_.isValid()) {
        return;
    }
    process_.setWorkingDirectory(paths_.project);
    process_.setStandardOutputFile(QProcess::nullDevice());
    PreviewViewport::keepStartupHidden(process_);
    process_.start(paths_.godot, {"--headless", "--path", paths_.project, "--script",
                                  "res://CreationKit/bridge/region_map_brush.gd", "--", directory_.path()});
}

void RegionBrushSession::paint(const QJsonArray &polygons, int index, const QJsonArray &stroke, double radius, bool erase, int limit, const QJsonArray &bounds) {
    queue_.enqueue({{"stroke", stroke}, {"radius", radius}, {"erase", erase}, {"limit", limit}, {"bounds", bounds}});
    if (queue_.size() == 1) {
        polygons_ = polygons;
        index_ = index;
        send();
    }
}

void RegionBrushSession::send() {
    warmUp();
    if (process_.state() == QProcess::NotRunning || !directory_.isValid()) {
        fail(tr("The map brush is unavailable. Check your engine and temporary directory."));
        return;
    }
    auto payload = queue_.head();
    payload.insert("id", ++id_);
    payload.insert("polygons", polygons_);
    payload.insert("index", index_);
    QSaveFile out(directory_.filePath("request.json"));
    const auto bytes = QJsonDocument(payload).toJson(QJsonDocument::Compact);
    if (!out.open(QIODevice::WriteOnly) || out.write(bytes) != bytes.size() || !out.commit()) {
        fail(tr("Cannot send the stroke to the map brush."));
        return;
    }
    deadline_.start();
    poll_.start();
}

void RegionBrushSession::read() {
    QFile response(directory_.filePath("response.json"));
    if (!response.open(QIODevice::ReadOnly)) {
        return;
    }
    const auto bytes = response.readAll();
    response.close();
    const auto data = QJsonDocument::fromJson(bytes).object();
    if (data.value("id").toInteger(-1) != id_ || !busy()) {
        return;
    }
    response.remove();
    poll_.stop();
    deadline_.stop();
    queue_.dequeue();
    QString error;
    if (!data.value("ok").toBool()) {
        error = data.value("error").toString(tr("The stroke could not be applied."));
    } else {
        const auto result = data.value("polygons").toArray();
        const int index = data.value("index").toInt(-1);
        if (index < 0 || index >= result.size()) {
            fail(tr("Invalid map brush response."));
            return;
        }
        polygons_ = result;
        index_ = index;
    }
    if (completed) {
        completed(polygons_, index_, error);
    }
    if (busy()) {
        send();
    }
}

void RegionBrushSession::fail(const QString &message) {
    poll_.stop();
    deadline_.stop();
    queue_.clear();
    if (completed) {
        completed({}, -1, message);
    }
}

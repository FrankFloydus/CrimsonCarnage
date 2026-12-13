#pragma once

#include "ContentBridge.h"

#include <QJsonArray>
#include <QProcess>
#include <QQueue>
#include <QTemporaryDir>
#include <QTimer>

#include <functional>

// The headless worker only runs the shared polygon brush. Qt owns selection,
// previews and undo. Serialize complete strokes so clicks never overwrite one another.
class RegionBrushSession final : public QObject {
public:
    explicit RegionBrushSession(const WorkspacePaths &paths);
    ~RegionBrushSession() override;
    void warmUp();
    void paint(const QJsonArray &polygons, int index, const QJsonArray &stroke, double radius, bool erase, int limit, const QJsonArray &bounds);
    bool busy() const { return !queue_.isEmpty(); }
    std::function<void(const QJsonArray &, int, const QString &)> completed;

private:
    void send();
    void read();
    void fail(const QString &message);

    WorkspacePaths paths_;
    QProcess process_;
    QTemporaryDir directory_;
    QQueue<QJsonObject> queue_;
    QJsonArray polygons_;
    int index_ = 0;
    qint64 id_ = 0;
    QTimer poll_;
    QTimer deadline_;
};

#pragma once

#include "ContentBridge.h"

#include <QElapsedTimer>
#include <optional>

class GameLaunchController final : public QObject {
public:
    struct Request {
        WorkspacePaths paths;
        QString scene;
        QJsonObject environment;
        QJsonObject spawn;
    };

    explicit GameLaunchController(QObject *parent);
    ~GameLaunchController() override;
    void play(const Request &request);
    void stop();
    bool active() const { return process_.state() != QProcess::NotRunning; }
    const std::optional<Request> &last() const { return last_; }
    void clearHistory() { last_.reset(); }
    std::function<void()> changed;
    std::function<void(const QString &)> error;
    std::function<void(const QString &)> status;

private:
    void finish(QString message);
    void readOutput();
    QProcess process_;
    QTimer killTimer_;
    QTimer spawnTimeout_;
    QElapsedTimer elapsed_;
    QByteArray output_;
    std::optional<Request> last_;
    std::optional<Request> next_;
    bool stopping_ = false;
};

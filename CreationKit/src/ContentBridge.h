#pragma once

#include <QJsonObject>
#include <QProcess>
#include <QString>
#include <QTimer>

#include <functional>
#include <memory>

class QTemporaryDir;

struct WorkspacePaths {
    QString project;
    QString godot;
    QString bridge;
};

class ContentBridge final : public QObject {
public:
    using Completion = std::function<void(const QJsonObject &)>;

    explicit ContentBridge(QObject *parent = nullptr);
    ~ContentBridge() override;

    void submit(const WorkspacePaths &paths, const QJsonObject &request, Completion completion);

private:
    void readResponse(int exitCode, QProcess::ExitStatus exitStatus);
    void complete(const QJsonObject &response);

    QProcess process_;
    QTimer timeout_;
    std::unique_ptr<QTemporaryDir> job_;
    Completion completion_;
    QString timeoutMessage_;
    bool timedOut_ = false;
};

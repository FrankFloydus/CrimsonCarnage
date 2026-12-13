#pragma once

#include <QByteArray>
#include <QDateTime>
#include <QObject>
#include <QProcess>
#include <QSet>
#include <QStringList>
#include <QTimer>

class CodexImageSession final : public QObject {
    Q_OBJECT

public:
    explicit CodexImageSession(QString workingDirectory, QObject *parent = nullptr);
    ~CodexImageSession() override;

    bool start(const QString &prompt, const QStringList &imagePaths);
    void cancel();
    void reset();

signals:
    void imageReady(const QString &localPath);
    void assistantText(const QString &text);
    void statusChanged(const QString &status);
    void failed(const QString &message);
    void busyChanged(bool busy);

private:
    void readOutput(bool completed = false);
    void readDiagnostics();
    void handleEvent(const QByteArray &line);
    void processFinished(int exitCode, QProcess::ExitStatus exitStatus);
    void complete(const QString &error, const QString &imagePath = {});
    QString locateImage() const;

    const QString workingDirectory_;
    QProcess process_;
    QTimer watchdog_;
    QString generatedDirectory_;
    QString threadId_;
    QString observedThreadId_;
    QSet<QString> previousImages_;
    QDateTime requestStarted_;
    QByteArray request_;
    QByteArray output_;
    QByteArray diagnostics_;
    QString reportedError_;
    QString finalText_;
    bool running_ = false;
    bool cancelled_ = false;
    bool timedOut_ = false;
    bool turnCompleted_ = false;
};
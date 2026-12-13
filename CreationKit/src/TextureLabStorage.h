#pragma once

#include <QFileInfo>
#include <QObject>
#include <QProcessEnvironment>
#include <QStringList>

#include <memory>

class QProcess;
class QThread;

namespace TextureLabCli {

// Keep this signature stable so older Texture Lab jobs can be recognized.
inline constexpr char requestMarker[] =
    "Use Codex's built-in image generation tool to create or edit one bitmap texture for the Dread Creation Kit. ";

QString executable();
QProcessEnvironment environment();
QString home(const QString &workingDirectory);
bool validThreadId(const QString &id);
QFileInfoList generatedFiles(const QString &root, const QString &thread);
void recordOutput(const QString &root, const QString &thread, const QString &path);

} // namespace TextureLabCli

class TextureLabStorage final : public QObject {
    Q_OBJECT

public:
    explicit TextureLabStorage(const QString &projectRoot, QObject *parent = nullptr);
    ~TextureLabStorage() override;

    void refreshWeeklyLimit();
    void scanTemporaryImages(const QStringList &protectedPaths);
    void removeTemporaryImages(const QStringList &protectedPaths);

signals:
    void weeklyLimitChanged(const QString &label, const QString &tooltip);
    void scanFinished(int count, qint64 bytes, const QString &directory);
    void cleanupFinished(int removed, qint64 bytes, int skipped);
    void cleanupFailed(const QString &message);

private:
    struct Scan;
    void finishLimit(const QJsonObject &result);
    const QString projectRoot_;
    const QString home_;
    QProcess *query_ = nullptr;
    bool refreshPending_ = false;
    QThread *worker_ = nullptr;
    std::shared_ptr<Scan> scan_;
};

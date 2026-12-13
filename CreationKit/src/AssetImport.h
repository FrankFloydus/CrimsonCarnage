#pragma once

#include "ContentBridge.h"

#include <QPointer>
#include <QJsonArray>
#include <QString>
#include <QStringList>

class QThread;

namespace AssetImport {

enum class Kind { SoundClip, Image, Texture };

struct Result {
    QStringList importedPaths;
    QStringList createdPaths;
    QStringList problems;
    bool needsImport = false;
};

QString filters(Kind kind);
bool acceptsFile(const QString &localFile, Kind kind);
Result stage(const WorkspacePaths &paths, const QStringList &localFiles, Kind kind, const QStringList &catalogue = {});

// One batch owns its staging thread, importer and validation worker. The
// Object Window can keep browsing the previous catalogue until it completes.
class Job final : public QObject {
public:
    explicit Job(const WorkspacePaths &paths, QObject *parent);
    ~Job() override;
    void start(Kind kind, const QString &recordType, const QStringList &inputs, const QStringList &catalogue);
    void cancel();

    std::function<void(const QString &)> progress;
    std::function<void(const QJsonArray &, const QStringList &, const QStringList &, bool)> finished;

private:
    void validate();
    void complete(const QJsonObject &response = {});

    WorkspacePaths paths_;
    QString type_;
    QPointer<QThread> staging_;
    Result staged_;
    QProcess importer_;
    ContentBridge validator_;
    QByteArray diagnostics_;
    bool cancelled_ = false;
};

} // namespace AssetImport

#pragma once

#include <QString>
#include <QStringList>

struct WorkspacePaths;

namespace AssetImport {

enum class Kind { SoundClip, Image, Texture };

struct Result {
    QStringList importedPaths;
    QStringList createdPaths;
    QStringList problems;
};

QString filters(Kind kind);
bool acceptsFile(const QString &localFile, Kind kind);
Result stage(const WorkspacePaths &paths, const QStringList &localFiles, Kind kind);

} // namespace AssetImport

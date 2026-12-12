#include "AssetImport.h"
#include "ContentBridge.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QRegularExpression>
#include <QSet>

#include <algorithm>

namespace {

QStringList extensions(AssetImport::Kind kind) {
    if (kind == AssetImport::Kind::SoundClip) {
        return {QStringLiteral("wav"), QStringLiteral("ogg"), QStringLiteral("mp3")};
    }
    if (kind == AssetImport::Kind::Image) {
        return {QStringLiteral("png"), QStringLiteral("jpg"), QStringLiteral("jpeg"), QStringLiteral("webp")};
    }
    return {QStringLiteral("png"), QStringLiteral("jpg"), QStringLiteral("jpeg"), QStringLiteral("webp"),
            QStringLiteral("bmp"), QStringLiteral("tga"), QStringLiteral("dds"), QStringLiteral("exr"),
            QStringLiteral("hdr"), QStringLiteral("svg"), QStringLiteral("ktx2")};
}

bool belowRoot(const QString &path, const QString &root) {
#ifdef Q_OS_WIN
    return path.startsWith(root + u'/', Qt::CaseInsensitive);
#else
    return path.startsWith(root + u'/');
#endif
}

QString sourceName(const QString &basename, AssetImport::Kind kind) {
    static const QRegularExpression camelBoundary(QStringLiteral("([a-z0-9])([A-Z])"));
    static const QRegularExpression separators(QStringLiteral("[^a-z0-9]+"));
    static const QRegularExpression edges(QStringLiteral("^_+|_+$"));
    QString stem = basename.normalized(QString::NormalizationForm_KD)
                           .replace(camelBoundary, QStringLiteral("\\1_\\2"))
                           .toLower().replace(separators, QStringLiteral("_")).remove(edges);
    if (stem.isEmpty()) {
        stem = kind == AssetImport::Kind::SoundClip ? QStringLiteral("sound_clip") : QStringLiteral("image");
    }
    if (kind == AssetImport::Kind::SoundClip) {
        return stem.left(100);
    }
    static const auto channels = QList<QPair<QStringList, QString>>{
        {{QStringLiteral("a"), QStringLiteral("albedo"), QStringLiteral("base_color"), QStringLiteral("basecolor"),
                 QStringLiteral("diffuse")}, QStringLiteral("_A")},
        {{QStringLiteral("n"), QStringLiteral("normal"), QStringLiteral("normal_map")}, QStringLiteral("_N")},
        {{QStringLiteral("r"), QStringLiteral("rough"), QStringLiteral("roughness")}, QStringLiteral("_R")},
        {{QStringLiteral("ao"), QStringLiteral("ambient_occlusion")}, QStringLiteral("_AO")},
        {{QStringLiteral("m"), QStringLiteral("metallic"), QStringLiteral("metalness")}, QStringLiteral("_M")},
        {{QStringLiteral("orm")}, QStringLiteral("_ORM")},
        {{QStringLiteral("h"), QStringLiteral("height"), QStringLiteral("displacement")}, QStringLiteral("_H")},
        {{QStringLiteral("e"), QStringLiteral("emissive"), QStringLiteral("emission")}, QStringLiteral("_E")},
        {{QStringLiteral("opacity")}, QStringLiteral("_Opacity")},
    };
    for (const auto &[aliases, suffix] : channels) {
        for (const QString &alias : aliases) {
            if (stem.endsWith(u'_' + alias)) {
                return stem.first(stem.size() - alias.size() - 1).left(92) + suffix;
            }
        }
    }
    return stem.left(100);
}

QString uniqueFileName(const QDir &directory, const QString &stem, const QString &extension) {
    static const QRegularExpression channel(QStringLiteral("(_A|_N|_R|_AO|_M|_ORM|_H|_E|_Opacity)$"));
    const auto match = channel.match(stem);
    const QString suffix = match.captured();
    const QString subject = match.hasMatch() ? stem.first(match.capturedStart()) : stem;
    QString candidate = stem + u'.' + extension;
    for (int variation = 2; directory.exists(candidate) || directory.exists(candidate + QStringLiteral(".import")); ++variation) {
        candidate = subject + QStringLiteral("_%1").arg(variation, 2, 10, QChar(u'0')) + suffix + u'.' + extension;
    }
    return candidate;
}

bool ensureProjectDirectory(const QString &root, const QString &relative) {
    QString directory = root;
    for (const QString &name : relative.split(u'/')) {
        const QString path = QDir(directory).filePath(name);
        if (!QFileInfo(path).exists() && !QDir(directory).mkdir(name)) {
            return false;
        }
        directory = QFileInfo(path).canonicalFilePath();
        if (!belowRoot(directory, root) || !QFileInfo(directory).isDir()) {
            return false;
        }
    }
    return true;
}

} // namespace

QString AssetImport::filters(Kind kind) {
    QStringList patterns;
    for (const QString &extension : extensions(kind)) {
        patterns.append(QStringLiteral("*.") + extension);
    }
    const QString label = kind == Kind::SoundClip ? QStringLiteral("Sound files") : QStringLiteral("Image files");
    return QStringLiteral("%1 (%2)").arg(label, patterns.join(u' '));
}

bool AssetImport::acceptsFile(const QString &localFile, Kind kind) {
    const QFileInfo file(localFile);
    return file.isFile() && file.isReadable() && file.size() > 0 &&
            extensions(kind).contains(file.suffix().toLower());
}

AssetImport::Result AssetImport::stage(const WorkspacePaths &paths, const QStringList &localFiles, Kind kind) {
    Result result;
    const QString root = QFileInfo(paths.project).canonicalFilePath();
    if (root.isEmpty() || !QFileInfo(QDir(root).filePath(QStringLiteral("project.godot"))).isFile()) {
        result.problems.append(QStringLiteral("The Dread Origin project could not be found."));
        return result;
    }
    QString folder;
    switch (kind) {
        case Kind::SoundClip:
            folder = QStringLiteral("data/audio/clips/imported");
            break;
        case Kind::Image:
            folder = QStringLiteral("data/art/references");
            break;
        case Kind::Texture:
            folder = QStringLiteral("textures/imported");
            break;
    }
    const QDir destination(QDir(root).filePath(folder));
    bool destinationReady = false;
    QSet<QString> seen;
    for (const QString &input : localFiles) {
        const QFileInfo file(input);
        if (!acceptsFile(input, kind)) {
            result.problems.append(QStringLiteral("%1 is unreadable, empty or has an unsupported file format.").arg(file.fileName()));
            continue;
        }
        const QString source = file.canonicalFilePath();
#ifdef Q_OS_WIN
        const QString key = source.toCaseFolded();
#else
        const QString &key = source;
#endif
        if (seen.contains(key)) {
            continue;
        }
        seen.insert(key);
        if (belowRoot(source, root)) {
            const QString projectPath = QDir(root).relativeFilePath(source);
            const auto parts = projectPath.split(u'/');
            const bool hidden = std::any_of(parts.cbegin(), parts.cend(), [](const QString &part) {
                return part.startsWith(u'.');
            });
            if (hidden) {
                result.problems.append(QStringLiteral("%1 is in a hidden project directory.").arg(file.fileName()));
                continue;
            }
            const auto directory = [&](const QString &prefix) { return projectPath.startsWith(prefix + u'/'); };
            const bool available = kind == Kind::Image ? directory(QStringLiteral("data/art/references"))
                    : kind == Kind::Texture ? directory(QStringLiteral("textures"))
                    : directory(QStringLiteral("data/audio/clips")) || directory(QStringLiteral("addons/dynamic_sky/audio/clips"));
            if (available) {
                result.importedPaths.append(QStringLiteral("res://") + projectPath);
                continue;
            }
        }
        if (!destinationReady) {
            destinationReady = ensureProjectDirectory(root, folder);
            if (!destinationReady) {
                result.problems.append(QStringLiteral("Could not create the import folder in Dread Origin."));
                break;
            }
        }
        const QString name = uniqueFileName(destination, sourceName(file.completeBaseName(), kind), file.suffix().toLower());
        if (!QFile::copy(source, destination.absoluteFilePath(name))) {
            result.problems.append(QStringLiteral("Could not copy %1 into the project.").arg(file.fileName()));
            continue;
        }
        const QString path = QStringLiteral("res://") + folder + u'/' + name;
        result.importedPaths.append(path);
        result.createdPaths.append(path);
    }
    return result;
}

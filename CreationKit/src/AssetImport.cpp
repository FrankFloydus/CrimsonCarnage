#include "AssetImport.h"
#include "ContentBridge.h"

#include <QCryptographicHash>
#include <QDir>
#include <QThread>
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

// Only reuse the same named source when its bytes are identical. A new
// revision with the same filename must not replace an existing asset.
bool identical(const QString &source, const QString &target) {
    if (!QFileInfo(target).isFile() || QFileInfo(target).isSymLink() || QFileInfo(source).size() != QFileInfo(target).size()) {
        return false;
    }
    QFile a(source), b(target);
    if (!a.open(QIODevice::ReadOnly) || !b.open(QIODevice::ReadOnly)) {
        return false;
    }
    while (!a.atEnd()) {
        const auto chunk = a.read(256 * 1024);
        if (chunk.isEmpty() || b.read(chunk.size()) != chunk) {
            return false;
        }
    }
    return b.atEnd() && a.error() == QFile::NoError && b.error() == QFile::NoError;
}

bool currentImport(const QString &root, const QString &resource) {
    // Match Godot's source digest and actual outputs, not just a sidecar.
    const QString relative = resource.mid(6);
    QFile sidecar(QDir(root).filePath(relative) + QStringLiteral(".import"));
    if (!sidecar.open(QIODevice::ReadOnly) || sidecar.size() > 1024 * 1024) {
        return false;
    }
    const auto settings = QString::fromUtf8(sidecar.readAll());
    if (!settings.contains(QStringLiteral("source_file=\"") + resource + u'"') ||
            settings.contains(QStringLiteral("valid=false"))) {
        return false;
    }
    const QString stem = QFileInfo(relative).fileName() + u'-' +
            QString::fromLatin1(QCryptographicHash::hash(resource.toUtf8(), QCryptographicHash::Md5).toHex());
    const QDir output(QDir(root).filePath(QStringLiteral(".godot/imported")));
    bool found = false;
    static const QRegularExpression dest(QStringLiteral(R"dest(^path(?:\.[^=\n]+)?="res://\.godot/imported/([^"/\\]+)")dest"),
                                         QRegularExpression::MultilineOption);
    auto matches = dest.globalMatch(settings);
    while (matches.hasNext()) {
        const QString file = matches.next().captured(1);
        if (!file.startsWith(stem + u'.') || !output.exists(file)) {
            return false;
        }
        found = true;
    }
    QFile checksum(output.filePath(stem + QStringLiteral(".md5")));
    QFile source(QDir(root).filePath(relative));
    QCryptographicHash hash(QCryptographicHash::Md5);
    return found && checksum.open(QIODevice::ReadOnly) && source.open(QIODevice::ReadOnly) &&
            hash.addData(&source) && checksum.readLine(128).trimmed() == "source_md5=\"" + hash.result().toHex() + '"';
}

QString uniqueFileName(const QDir &directory, const QString &stem, const QString &extension, const QSet<QString> &used) {
    static const QRegularExpression channel(QStringLiteral("(_A|_N|_R|_AO|_M|_ORM|_H|_E|_Opacity)$"));
    const auto match = channel.match(stem);
    const QString suffix = match.captured();
    const QString subject = match.hasMatch() ? stem.first(match.capturedStart()) : stem;
    QString candidate = stem + u'.' + extension;
    for (int variation = 2; used.contains(QFileInfo(candidate).completeBaseName().toCaseFolded()) || directory.exists(candidate) || directory.exists(candidate + QStringLiteral(".import")); ++variation) {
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

AssetImport::Result AssetImport::stage(const WorkspacePaths &paths, const QStringList &localFiles, Kind kind, const QStringList &catalogue) {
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
    QSet<QString> used;
    QStringList candidates = catalogue;
    const auto publish = [&](const QString &resource) {
        if (!result.importedPaths.contains(resource)) {
            result.importedPaths.append(resource);
            result.needsImport |= !currentImport(root, resource);
        }
    };
    for (const QString &resource : catalogue) {
        used.insert(QFileInfo(resource).completeBaseName().toCaseFolded());
    }
    for (const QString &input : localFiles) {
        if (QThread::currentThread()->isInterruptionRequested()) {
            break;
        }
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
                publish(QStringLiteral("res://") + projectPath);
                continue;
            }
        }
        const QString stem = sourceName(file.completeBaseName(), kind);
        const QString extension = file.suffix().toLower();
        // Search the category, including Texture Lab's textures/ directory.
        // Generated suffixes are also candidates on subsequent reimports.
        const QRegularExpression suffix(QStringLiteral("_[0-9]{2,}(?=(_A|_N|_R|_AO|_M|_ORM|_H|_E|_Opacity)?$)"));
        auto existing = std::find_if(candidates.cbegin(), candidates.cend(), [&](const QString &resource) {
            if (!resource.startsWith(QStringLiteral("res://"))) {
                return false;
            }
            const QFileInfo target(QDir(root).filePath(resource.mid(6)));
            const QString name = target.completeBaseName();
            return target.suffix().compare(extension, Qt::CaseInsensitive) == 0 &&
                    (name.compare(stem, Qt::CaseInsensitive) == 0 || QString(name).remove(suffix).compare(stem, Qt::CaseInsensitive) == 0) &&
                    belowRoot(target.canonicalFilePath(), root) && identical(source, target.filePath());
        });
        if (existing != candidates.cend()) {
            publish(*existing);
            continue;
        }
        if (!destinationReady) {
            destinationReady = ensureProjectDirectory(root, folder);
            if (!destinationReady) {
                result.problems.append(QStringLiteral("Could not create the import folder in Dread Origin."));
                break;
            }
        }
        const QString name = uniqueFileName(destination, stem, extension, used);
        if (!QFile::copy(source, destination.absoluteFilePath(name))) {
            result.problems.append(QStringLiteral("Could not copy %1 into the project.").arg(file.fileName()));
            continue;
        }
        const QString path = QStringLiteral("res://") + folder + u'/' + name;
        publish(path);
        candidates.append(path);
        used.insert(QFileInfo(name).completeBaseName().toCaseFolded());
        result.createdPaths.append(path);
    }
    return result;
}


namespace AssetImport {

Job::Job(const WorkspacePaths &paths, QObject *parent) : QObject(parent), paths_(paths) {
    importer_.setWorkingDirectory(paths.project);
    importer_.setProcessChannelMode(QProcess::MergedChannels);
    connect(&importer_, &QProcess::readyReadStandardOutput, this, [this] {
        diagnostics_ = (diagnostics_ + importer_.readAllStandardOutput()).right(2500);
    });
    connect(&importer_, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart) {
            staged_.problems.append(tr("Could not start the import. %1").arg(importer_.errorString()));
            complete();
        }
    });
    connect(&importer_, &QProcess::finished, this, [this](int code, QProcess::ExitStatus status) {
        if (cancelled_) {
            complete();
        } else if (status != QProcess::NormalExit || code != 0) {
            staged_.problems.append(tr("Engine import failed. Copied files remain in the project.\n%1")
                    .arg(QString::fromUtf8(diagnostics_ + importer_.readAllStandardOutput()).right(1700)));
            complete();
        } else {
            validate();
        }
    });
}

Job::~Job() {
    if (staging_) {
        staging_->requestInterruption();
        staging_->wait();
    }
}

void Job::start(Kind kind, const QString &recordType, const QStringList &inputs, const QStringList &catalogue) {
    type_ = recordType;
    progress(tr("Preparing %n file(s)…", nullptr, inputs.size()));
    const auto result = std::make_shared<Result>();
    staging_ = QThread::create([paths = paths_, inputs, kind, catalogue, result] {
        *result = stage(paths, inputs, kind, catalogue);
    });
    staging_->setParent(this);
    connect(staging_, &QThread::finished, this, [this, result] {
        staging_->deleteLater();
        staging_.clear();
        staged_ = *result;
        if (cancelled_ || staged_.importedPaths.isEmpty()) {
            complete();
        } else if (!staged_.needsImport) {
            validate();
        } else {
            progress(tr("Importing %n file(s)…", nullptr, staged_.importedPaths.size()));
            importer_.start(paths_.godot, {QStringLiteral("--headless"), QStringLiteral("--path"), paths_.project,
                                          QStringLiteral("--import")});
        }
    });
    staging_->start();
}

void Job::cancel() {
    cancelled_ = true;
    if (staging_) {
        staging_->requestInterruption();
    } else if (importer_.state() != QProcess::NotRunning) {
        importer_.kill();
    }
}

void Job::validate() {
    progress(tr("Checking imported files…"));
    validator_.submit(paths_, {{QStringLiteral("action"), QStringLiteral("validate_imports")},
            {QStringLiteral("type"), type_}, {QStringLiteral("paths"), QJsonArray::fromStringList(staged_.importedPaths)}},
            [this](const QJsonObject &response) { complete(response); });
}

void Job::complete(const QJsonObject &response) {
    if (!finished) {
        return;
    }
    if (!response.isEmpty() && !response.value("ok").toBool()) {
        staged_.problems.append(response.value("error").toString(tr("Could not verify imported files.")));
    }
    for (const auto &problem : response.value("problems").toArray()) {
        staged_.problems.append(problem.toString());
    }
    const auto callback = std::move(finished);
    callback(response.value("records").toArray(), staged_.createdPaths, staged_.problems, cancelled_);
}

} // namespace AssetImport

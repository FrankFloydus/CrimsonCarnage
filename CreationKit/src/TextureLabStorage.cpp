#include "TextureLabStorage.h"

#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QDirIterator>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocale>
#include <QProcess>
#include <QSet>
#include <QSettings>
#include <QStandardPaths>
#include <QSysInfo>
#include <QThread>
#include <QTimer>
#include <QUuid>

#include <utility>

#ifdef Q_OS_WIN
#include <qt_windows.h>
#endif

namespace TextureLabCli {

#ifdef Q_OS_WIN
constexpr auto filesystemCase = Qt::CaseInsensitive;
#else
constexpr auto filesystemCase = Qt::CaseSensitive;
#endif

QString executable() {
#ifdef Q_OS_WIN
    // Resolve npm's launcher to the native binary so process termination has a single owner.
    QStringList npmDirectories;
    const QString shim = QStandardPaths::findExecutable(QStringLiteral("codex.cmd"));
    if (!shim.isEmpty()) {
        npmDirectories.append(QFileInfo(shim).absolutePath());
    }
    const QString appData = qEnvironmentVariable("APPDATA");
    if (!appData.isEmpty()) {
        npmDirectories.append(QDir(appData).filePath(QStringLiteral("npm")));
    }
    const bool arm64 = QSysInfo::currentCpuArchitecture() == QStringLiteral("arm64");
    const QString platform = arm64 ? QStringLiteral("arm64") : QStringLiteral("x64");
    const QString target = arm64 ? QStringLiteral("aarch64-pc-windows-msvc") : QStringLiteral("x86_64-pc-windows-msvc");
    for (const QString &directory : std::as_const(npmDirectories)) {
        const QDir vendor(QDir(directory).filePath(QStringLiteral("node_modules/@openai/codex/node_modules/@openai/codex-win32-%1/vendor/%2")
                                                 .arg(platform, target)));
        for (const QString &binary : {QStringLiteral("bin/codex.exe"), QStringLiteral("codex/codex.exe")}) {
            const QFileInfo candidate(vendor.filePath(binary));
            if (candidate.isFile() && candidate.isExecutable()) {
                return candidate.canonicalFilePath();
            }
        }
    }
    return QStandardPaths::findExecutable(QStringLiteral("codex.exe"));
#else
    return QStandardPaths::findExecutable(QStringLiteral("codex"));
#endif
}

bool validThreadId(const QString &id) {
    const QUuid uuid(id);
    return !uuid.isNull() && id.compare(uuid.toString(QUuid::WithoutBraces), Qt::CaseInsensitive) == 0;
}

static bool validImageId(const QString &id) {
    return id.startsWith(QStringLiteral("exec-")) && validThreadId(id.mid(5));
}

QString exactChild(const QDir &parent, const QString &name) {
    const QString expected = parent.absoluteFilePath(name);
    const QFileInfo child(expected);
    const QString actual = child.canonicalFilePath();
    if (actual.isEmpty() || child.isSymLink() || child.isJunction() || QDir::cleanPath(actual).compare(QDir::cleanPath(expected), filesystemCase) != 0) {
        return {};
    }
    return actual;
}

QFileInfoList generatedFiles(const QString &root, const QString &thread) {
    if (!validThreadId(thread)) {
        return {};
    }
    const QString canonicalRoot = QFileInfo(root).canonicalFilePath();
    if (canonicalRoot.isEmpty()) {
        return {};
    }
    const QString threadDirectory = exactChild(QDir(canonicalRoot), thread);
    if (threadDirectory.isEmpty()) {
        return {};
    }
    QFileInfoList images;
    const auto files = QDir(threadDirectory).entryInfoList({QStringLiteral("exec-*.png")},
                                                          QDir::Files | QDir::Readable | QDir::NoSymLinks, QDir::Time);
    for (const QFileInfo &image : files) {
        const QString name = image.fileName();
        if (name.endsWith(QStringLiteral(".png")) && validImageId(image.completeBaseName()) &&
            !exactChild(image.absoluteDir(), name).isEmpty()) {
            images.append(image);
        }
    }
    return images;
}

QProcessEnvironment environment() {
    QProcessEnvironment environment = QProcessEnvironment::systemEnvironment();
    for (const QString &name : {QStringLiteral("OPENAI_API_KEY"), QStringLiteral("CODEX_API_KEY"),
                                QStringLiteral("OPENAI_BASE_URL"), QStringLiteral("OPENAI_API_BASE")}) {
        environment.remove(name);
    }
    return environment;
}

QString home(const QString &workingDirectory) {
    const QString configuredHome = qEnvironmentVariable("CODEX_HOME");
    const QString codexHome = configuredHome.isEmpty() ? QDir::home().filePath(QStringLiteral(".codex")) :
                                QDir(workingDirectory).absoluteFilePath(configuredHome);
    return QDir::cleanPath(codexHome);
}

} // namespace TextureLabCli

namespace {

QString comparablePath(const QString &path) {
    const QString clean = QDir::cleanPath(QDir::fromNativeSeparators(path));
    return TextureLabCli::filesystemCase == Qt::CaseSensitive ? clean : clean.toCaseFolded();
}

QSet<QString> protectedFiles(const QStringList &paths) {
    QSet<QString> files;
    for (const QString &path : paths) {
        const QString file = QFileInfo(path).canonicalFilePath();
        if (!file.isEmpty()) {
            files.insert(comparablePath(file));
        }
    }
    return files;
}

QString outputDirectory(const QString &home) {
    const QString root = QFileInfo(home).canonicalFilePath();
    return root.isEmpty() ? QString() : TextureLabCli::exactChild(QDir(root), QStringLiteral("generated_images"));
}

// The index never supplies deletion paths. It contains only digests of the
// canonical path and exact PNG bytes emitted by this tool.
QSettings imageIndex() {
    return QSettings(QSettings::IniFormat, QSettings::UserScope,
                     QStringLiteral("Dread Origin"), QStringLiteral("TextureLabImages"));
}

QString imageKey(const QString &path) {
    return QString::fromLatin1(QCryptographicHash::hash(comparablePath(path).toUtf8(), QCryptographicHash::Sha256).toHex());
}

QByteArray digest(const QString &path) {
    QFile input(path);
    QCryptographicHash hash(QCryptographicHash::Sha256);
    return input.open(QIODevice::ReadOnly) && hash.addData(&input) ? hash.result() : QByteArray();
}

using Signatures = QHash<QString, QByteArray>;

// Before the Kit maintained an index, Codex exec kept the original PNG and
// request together in the rollout. Match a single turn, not an entire thread.
void legacySignatures(const QString &filePath, const QString &thread, const QString &root, Signatures &hashes) {
    QFile file(filePath);
    if (!file.open(QIODevice::ReadOnly)) {
        return;
    }
    const QJsonObject header = QJsonDocument::fromJson(file.readLine(1024 * 1024)).object();
    const QJsonObject meta = header.value("payload").toObject();
    if (header.value("type") != "session_meta" || meta.value("source") != "exec" || meta.value("id") != thread) {
        return;
    }
    QString ownedTurn;
    constexpr qint64 maxLine = 48 * 1024 * 1024;
    while (!file.atEnd() && !QThread::currentThread()->isInterruptionRequested()) {
        const auto line = file.readLine(maxLine);
        if (line.isEmpty() || !line.endsWith('\n') || line.size() >= maxLine - 1) {
            break;
        }
        if (!line.contains("\"item_completed\"") ||
            (!line.contains("\"UserMessage\"") && !line.contains("\"image_gen.generation\""))) {
            continue;
        }
        const auto event = QJsonDocument::fromJson(line).object();
        const auto payload = event.value("payload").toObject();
        if (event.value("type") != "event_msg" || payload.value("type") != "item_completed" ||
            payload.value("thread_id") != thread) {
            continue;
        }
        const auto item = payload.value("item").toObject();
        if (item.value("type") == "UserMessage") {
            ownedTurn.clear();
            const auto parts = item.value("content").toArray();
            for (const auto &part : parts) {
                const auto block = part.toObject();
                if (block.value("type") == "text" &&
                    block.value("text").toString().startsWith(QLatin1String(TextureLabCli::requestMarker))) {
                    ownedTurn = payload.value("turn_id").toString();
                }
            }
        } else if (!ownedTurn.isEmpty() && payload.value("turn_id") == ownedTurn &&
                   item.value("type") == "Extension" && item.value("kind") == "image_gen.generation" &&
                   item.value("status") == "completed") {
            const QString imageId = item.value("id").toString();
            const QString expected = root + '/' + thread + '/' + imageId + ".png";
            if (!TextureLabCli::validImageId(imageId) ||
                comparablePath(item.value("savedPath").toString()) != comparablePath(expected)) {
                continue;
            }
            const auto image = QByteArray::fromBase64(item.value("result").toString().toLatin1(),
                                                     QByteArray::AbortOnBase64DecodingErrors);
            if (image.startsWith("\x89PNG\r\n\x1a\n")) {
                hashes.insert(comparablePath(expected), QCryptographicHash::hash(image, QCryptographicHash::Sha256));
            }
        }
    }
}

Signatures scanImages(const QString &home, const QString &root, const QSet<QString> &keep, qint64 &bytes) {
    auto index = imageIndex();
    Signatures hashes;
    QSet<QString> legacyThreads;
    QFileInfoList images;
    const auto threads = QDir(root).entryList(QDir::Dirs | QDir::NoDotAndDotDot | QDir::NoSymLinks);
    for (const QString &thread : threads) {
        if (QThread::currentThread()->isInterruptionRequested()) {
            return {};
        }
        for (const QFileInfo &image : TextureLabCli::generatedFiles(root, thread)) {
            const QString path = image.absoluteFilePath();
            if (keep.contains(comparablePath(path))) {
                continue;
            }
            images.append(image);
            const auto hash = index.value(imageKey(path)).toByteArray();
            if (hash.isEmpty()) {
                legacyThreads.insert(thread);
            } else {
                hashes.insert(comparablePath(path), hash);
            }
        }
    }
    for (const auto &directory : {QStringLiteral("sessions"), QStringLiteral("archived_sessions")}) {
        const QString parent = TextureLabCli::exactChild(QDir(home), directory);
        if (parent.isEmpty() || legacyThreads.isEmpty()) {
            continue;
        }
        QDirIterator entries(parent, {QStringLiteral("rollout-*.jsonl")}, QDir::Files | QDir::NoSymLinks,
                             QDirIterator::Subdirectories);
        while (entries.hasNext() && !QThread::currentThread()->isInterruptionRequested()) {
            const QFileInfo file(entries.next());
            const QString thread = file.completeBaseName().right(36);
            if (legacyThreads.contains(thread)) {
                legacySignatures(file.absoluteFilePath(), thread, root, hashes);
            }
        }
    }
    Signatures candidates;
    for (const QFileInfo &image : std::as_const(images)) {
        if (QThread::currentThread()->isInterruptionRequested()) {
            return {};
        }
        const QString path = image.absoluteFilePath();
        const auto hash = hashes.value(comparablePath(path));
        if (!hash.isEmpty() && hash == digest(path)) {
            candidates.insert(path, hash);
            bytes += image.size();
        }
    }
    return candidates;
}

bool removeImage(const QString &root, const QString &path, const QByteArray &hash) {
    const QFileInfo file(path);
    const QString thread = file.dir().dirName();
    if (root.isEmpty() || !TextureLabCli::validThreadId(thread) ||
        !TextureLabCli::validImageId(file.completeBaseName()) || file.suffix() != QStringLiteral("png")) {
        return false;
    }
    const QString directory = TextureLabCli::exactChild(QDir(root), thread);
    if (directory.isEmpty() || TextureLabCli::exactChild(QDir(directory), file.fileName()) != path) {
        return false;
    }
#ifdef Q_OS_WIN
    // Open exclusively. Delete by the same handle that was verified. Reject
    // locked files, hard links and reparse points, even after confirmation.
    const std::wstring name = QDir::toNativeSeparators(path).toStdWString();
    HANDLE handle = CreateFileW(name.c_str(), GENERIC_READ | DELETE, 0, nullptr, OPEN_EXISTING,
                                FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
    if (handle == INVALID_HANDLE_VALUE) {
        return false;
    }
    BY_HANDLE_FILE_INFORMATION info{};
    bool ok = GetFileInformationByHandle(handle, &info) && info.nNumberOfLinks == 1 &&
              !(info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT);
    std::wstring target(name.size() + 16, L'\0');
    const DWORD size = GetFinalPathNameByHandleW(handle, target.data(), static_cast<DWORD>(target.size()), 0);
    ok = ok && size > 0 && size < target.size() &&
         comparablePath(QString::fromWCharArray(target.data(), size).remove(0, 4)) == comparablePath(path);
    QCryptographicHash actual(QCryptographicHash::Sha256);
    char buffer[64 * 1024];
    DWORD read = 0;
    while (ok) {
        ok = ReadFile(handle, buffer, sizeof(buffer), &read, nullptr);
        if (!ok || !read) {
            break;
        }
        actual.addData(QByteArrayView(buffer, read));
    }
    FILE_DISPOSITION_INFO disposition{TRUE};
    ok = ok && actual.result() == hash &&
         SetFileInformationByHandle(handle, FileDispositionInfo, &disposition, sizeof(disposition));
    CloseHandle(handle);
    return ok;
#else
    return hash == digest(path) && QFile::remove(path);
#endif
}

} // namespace

void TextureLabCli::recordOutput(const QString &root, const QString &thread, const QString &path) {
    if (!generatedFiles(root, thread).contains(QFileInfo(path))) {
        return;
    }
    const auto hash = digest(path);
    if (!hash.isEmpty()) {
        imageIndex().setValue(imageKey(path), hash);
    }
}

struct TextureLabStorage::Scan {
    QString root;
    Signatures candidates;
    qint64 bytes = 0;
    int removed = 0;
};

TextureLabStorage::TextureLabStorage(const QString &projectRoot, QObject *parent) :
    QObject(parent), projectRoot_(projectRoot), home_(TextureLabCli::home(projectRoot)) {}

TextureLabStorage::~TextureLabStorage() {
    if (worker_) {
        worker_->requestInterruption();
        worker_->wait();
    }
    // A reply may already have reached the UI while the CLI is still exiting.
    for (QProcess *process : findChildren<QProcess *>(Qt::FindDirectChildrenOnly)) {
        process->disconnect(this);
        if (process->state() != QProcess::NotRunning) {
            process->kill();
            process->waitForFinished(1000);
        }
    }
}

void TextureLabStorage::scanTemporaryImages(const QStringList &protectedPaths) {
    if (worker_) {
        return;
    }
    scan_ = std::make_shared<Scan>();
    worker_ = QThread::create([scan = scan_, home = home_, protectedPaths] {
        scan->root = outputDirectory(home);
        if (!scan->root.isEmpty()) {
            scan->candidates = scanImages(home, scan->root, protectedFiles(protectedPaths), scan->bytes);
        }
    });
    worker_->setParent(this);
    connect(worker_, &QThread::finished, this, [this] {
        worker_->deleteLater();
        worker_ = nullptr;
        emit scanFinished(scan_->candidates.size(), scan_->bytes, QDir::toNativeSeparators(scan_->root));
    });
    worker_->start();
}

void TextureLabStorage::removeTemporaryImages(const QStringList &protectedPaths) {
    if (worker_) {
        return;
    }
    auto scan = std::exchange(scan_, {});
    if (!scan || scan->root.isEmpty() || scan->root != outputDirectory(home_)) {
        emit cleanupFailed(tr("Scan Texture Lab images again before cleaning up."));
        return;
    }
    worker_ = QThread::create([scan, protectedPaths] {
        auto index = imageIndex();
        const auto keep = protectedFiles(protectedPaths);
        scan->bytes = 0;
        for (auto it = scan->candidates.cbegin(); it != scan->candidates.cend(); ++it) {
            if (QThread::currentThread()->isInterruptionRequested()) {
                break;
            }
            const auto &path = it.key();
            const auto bytes = QFileInfo(path).size();
            if (!keep.contains(comparablePath(path)) && removeImage(scan->root, path, it.value())) {
                scan->bytes += bytes;
                ++scan->removed;
                index.remove(imageKey(path));
            }
        }
    });
    worker_->setParent(this);
    connect(worker_, &QThread::finished, this, [this, scan] {
        worker_->deleteLater();
        worker_ = nullptr;
        emit cleanupFinished(scan->removed, scan->bytes, scan->candidates.size() - scan->removed);
    });
    worker_->start();
}

void TextureLabStorage::refreshWeeklyLimit() {
    if (query_) {
        // Several tabs may complete during a single account request. Refresh
        // once more after its reply so the final completion is accounted for.
        refreshPending_ = true;
        return;
    }
    const QString program = TextureLabCli::executable();
    if (program.isEmpty()) {
        finishLimit({});
        return;
    }
    // Ask the signed-in CLI for account metadata only. Never open a thread,
    // start a turn, copy credentials, or infer a weekly budget from token logs.
    auto *process = new QProcess(this);
    query_ = process;
    process->setWorkingDirectory(projectRoot_);
    process->setProcessEnvironment(TextureLabCli::environment());
    process->setStandardErrorFile(QProcess::nullDevice());
#ifdef Q_OS_WIN
    process->setCreateProcessArgumentsModifier([](QProcess::CreateProcessArguments *arguments) {
        arguments->flags |= CREATE_NO_WINDOW;
    });
#endif
    connect(process, &QProcess::started, this, [process] {
        process->write(R"({"method":"initialize","id":1,"params":{"clientInfo":{"name":"dread_texture_lab","title":"Dread Texture Lab","version":"1.0"}}})" "\n");
    });
    connect(process, &QProcess::readyReadStandardOutput, this, [this, process] {
        while (query_ == process && process->canReadLine()) {
            const auto response = QJsonDocument::fromJson(process->readLine()).object();
            const int id = response.value("id").toInt();
            if (id == 1 && response.contains("result")) {
                process->write(R"({"method":"initialized"})" "\n"
                               R"({"method":"account/rateLimits/read","id":2})" "\n");
            } else if (id == 1 || id == 2) {
                finishLimit(response.value("result").toObject());
            }
        }
        if (query_ == process && process->bytesAvailable() > 1024 * 1024) {
            finishLimit({});
        }
    });
    const auto unavailable = [this, process] {
        if (query_ == process) {
            finishLimit({});
        }
    };
    connect(process, &QProcess::errorOccurred, this, unavailable);
    connect(process, &QProcess::finished, this, unavailable);
    QTimer::singleShot(15000, process, unavailable);
    process->start(program, {"--disable", "hooks", "-c", "forced_login_method=\"chatgpt\"",
                             "app-server", "--listen", "stdio://"});
}

void TextureLabStorage::finishLimit(const QJsonObject &result) {
    if (auto *process = std::exchange(query_, nullptr)) {
        process->disconnect(this);
        if (process->state() == QProcess::NotRunning) {
            process->deleteLater();
        } else {
            connect(process, &QProcess::finished, process, &QObject::deleteLater);
            process->closeWriteChannel();
            QTimer::singleShot(1000, process, &QProcess::kill);
        }
    }
    if (std::exchange(refreshPending_, false)) {
        QTimer::singleShot(0, this, [this] {
            if (!query_) {
                refreshWeeklyLimit();
            }
        });
    }
    auto bucket = result.value("rateLimitsByLimitId").toObject().value("codex").toObject();
    if (bucket.isEmpty()) {
        bucket = result.value("rateLimits").toObject();
    }
    if (bucket.value("limitId").toString("codex") == "codex") {
        for (const auto &key : {QStringLiteral("primary"), QStringLiteral("secondary")}) {
            const auto window = bucket.value(key).toObject();
            const double used = window.value("usedPercent").toDouble(-1);
            if (window.value("windowDurationMins").toInt() != 7 * 24 * 60 || used < 0 || used > 100) {
                continue;
            }
            const auto reset = window.value("resetsAt").toInteger();
            QString details = tr("Remaining Codex usage for this account's seven-day window.");
            if (reset > 0) {
                const auto time = QDateTime::fromSecsSinceEpoch(reset).toLocalTime();
                details += tr("\nResets %1 (local time).").arg(QLocale::system().toString(time, QLocale::ShortFormat));
            }
            emit weeklyLimitChanged(tr("Weekly %1% left").arg(QString::number(100.0 - used, 'g', 4)), details);
            return;
        }
    }
    emit weeklyLimitChanged(tr("Weekly unavailable"),
                            tr("The signed-in Codex CLI did not report a seven-day usage window."));
}

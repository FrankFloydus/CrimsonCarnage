#include "CodexImageSession.h"

#include <QDir>
#include <QFileInfo>
#include <QImage>
#include <QImageReader>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMimeDatabase>
#include <QProcessEnvironment>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QSysInfo>
#include <QUuid>

#include <utility>

#ifdef Q_OS_WIN
#include <qt_windows.h>
#endif

namespace {

constexpr auto outputLimit = 1024 * 1024;
constexpr auto diagnosticsLimit = 4096;
constexpr auto generationTimeout = 10 * 60 * 1000;

#ifdef Q_OS_WIN
constexpr auto filesystemCase = Qt::CaseInsensitive;
#else
constexpr auto filesystemCase = Qt::CaseSensitive;
#endif

QString nativeCodex() {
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

QString exactChild(const QDir &parent, const QString &name) {
    const QString expected = parent.absoluteFilePath(name);
    const QFileInfo child(expected);
    const QString actual = child.canonicalFilePath();
    if (actual.isEmpty() || child.isSymLink() || QDir::cleanPath(actual).compare(QDir::cleanPath(expected), filesystemCase) != 0) {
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
    return QDir(threadDirectory).entryInfoList({QStringLiteral("exec-*.png")}, QDir::Files | QDir::Readable | QDir::NoSymLinks, QDir::Time);
}

QString safeError(QString message) {
    message = message.simplified();
    // Structured diagnostics can contain prose from the service. Limit what reaches the dialog.
    return message.left(1000);
}

} // namespace

CodexImageSession::CodexImageSession(QString workingDirectory, QObject *parent) :
    QObject(parent), workingDirectory_(workingDirectory.isEmpty() ? QString() : QDir(workingDirectory).absolutePath()) {
    process_.setProcessChannelMode(QProcess::SeparateChannels);
#ifdef Q_OS_WIN
    process_.setCreateProcessArgumentsModifier([](QProcess::CreateProcessArguments *arguments) {
        arguments->flags |= CREATE_NO_WINDOW;
    });
#endif
    watchdog_.setSingleShot(true);
    watchdog_.setInterval(generationTimeout);
    connect(&process_, &QProcess::started, this, [this] {
        process_.write(request_);
        request_.clear();
        process_.closeWriteChannel();
    });
    connect(&process_, &QProcess::readyReadStandardOutput, this, [this] { readOutput(); });
    connect(&process_, &QProcess::readyReadStandardError, this, &CodexImageSession::readDiagnostics);
    connect(&process_, &QProcess::finished, this, &CodexImageSession::processFinished);
    connect(&process_, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (running_ && error == QProcess::FailedToStart) {
            complete(tr("Could not start the Codex CLI. %1").arg(process_.errorString()));
        }
    });
    connect(&watchdog_, &QTimer::timeout, this, [this] {
        if (running_) {
            timedOut_ = true;
            process_.kill();
        }
    });
}

CodexImageSession::~CodexImageSession() {
    process_.disconnect(this);
    if (process_.state() != QProcess::NotRunning) {
        process_.kill();
        process_.waitForFinished(1000);
    }
}

bool CodexImageSession::start(const QString &prompt, const QStringList &imagePaths) {
    if (running_ || process_.state() != QProcess::NotRunning) {
        return false;
    }
    const QString text = prompt.trimmed();
    if (text.isEmpty()) {
        emit failed(tr("Describe the texture you want to generate."));
        return false;
    }
    if (!QFileInfo(workingDirectory_).isDir()) {
        emit failed(tr("The Texture Lab working directory is unavailable."));
        return false;
    }
    const QString executable = nativeCodex();
    if (executable.isEmpty()) {
        emit failed(tr("Codex CLI is unavailable. Install it and sign in with ChatGPT to enable texture generation."));
        return false;
    }

    const QMimeDatabase mimeDatabase;
    const QStringList imageTypes{QStringLiteral("image/png"), QStringLiteral("image/jpeg"),
                                 QStringLiteral("image/webp"), QStringLiteral("image/gif")};
    QStringList references;
    for (const QString &path : imagePaths) {
        const QFileInfo image(path);
        const QString file = image.canonicalFilePath();
        if (file.isEmpty() || !image.isAbsolute() || !image.isFile() || !image.isReadable() ||
            !imageTypes.contains(mimeDatabase.mimeTypeForFile(file, QMimeDatabase::MatchContent).name())) {
            emit failed(tr("Could not read the selected image reference %1.").arg(image.fileName()));
            return false;
        }
        references.append(file);
    }

    QProcessEnvironment environment = QProcessEnvironment::systemEnvironment();
    for (const QString &name : {QStringLiteral("OPENAI_API_KEY"), QStringLiteral("CODEX_API_KEY"),
                                QStringLiteral("OPENAI_BASE_URL"), QStringLiteral("OPENAI_API_BASE")}) {
        environment.remove(name);
    }
    const QString configuredHome = environment.value(QStringLiteral("CODEX_HOME"));
    const QString codexHome = configuredHome.isEmpty() ? QDir::home().filePath(QStringLiteral(".codex")) :
                                QDir(workingDirectory_).absoluteFilePath(configuredHome);
    generatedDirectory_ = QDir(codexHome).filePath(QStringLiteral("generated_images"));
    previousImages_.clear();
    for (const QFileInfo &image : generatedFiles(generatedDirectory_, threadId_)) {
        previousImages_.insert(image.fileName().toCaseFolded());
    }

    QStringList arguments{
        QStringLiteral("-a"), QStringLiteral("never"),
        QStringLiteral("exec"), QStringLiteral("--json"),
        QStringLiteral("--sandbox"), QStringLiteral("read-only"),
        QStringLiteral("--skip-git-repo-check"), QStringLiteral("--ignore-user-config"),
        QStringLiteral("--enable"), QStringLiteral("image_generation"),
        QStringLiteral("--disable"), QStringLiteral("shell_tool"),
        QStringLiteral("--disable"), QStringLiteral("hooks"),
        QStringLiteral("--disable"), QStringLiteral("multi_agent"),
        QStringLiteral("--color"), QStringLiteral("never"),
        QStringLiteral("-c"), QStringLiteral("forced_login_method=\"chatgpt\""),
        QStringLiteral("-c"), QStringLiteral("web_search=\"disabled\""),
        QStringLiteral("-C"), workingDirectory_
    };
    if (!threadId_.isEmpty()) {
        arguments.append({QStringLiteral("resume"), threadId_});
    }
    for (const QString &path : std::as_const(references)) {
        arguments.append({QStringLiteral("--image"), path});
    }
    arguments.append({QStringLiteral("--"), QStringLiteral("-")});

    request_ = (QStringLiteral("Use Codex's built-in image generation tool to create or edit one bitmap texture for the Dread Creation Kit. "
                               "Use the supplied description and any attached image references. Keep the generated PNG in Codex's default output location. "
                               "Respond with a short summary after generating the texture.\n\n") + text).toUtf8();
    output_.clear();
    diagnostics_.clear();
    observedThreadId_.clear();
    reportedError_.clear();
    requestStarted_ = QDateTime::currentDateTimeUtc();
    turnCompleted_ = false;
    timedOut_ = false;
    cancelled_ = false;
    running_ = true;

    process_.setWorkingDirectory(workingDirectory_);
    process_.setProcessEnvironment(environment);
    emit busyChanged(true);
    emit statusChanged(tr("Opening Codex…"));
    watchdog_.start();
    process_.start(executable, arguments);
    return true;
}

void CodexImageSession::cancel() {
    if (!running_ || cancelled_) {
        return;
    }
    cancelled_ = true;
    watchdog_.stop();
    emit statusChanged(tr("Cancelling…"));
    if (process_.state() == QProcess::NotRunning) {
        complete({});
    } else {
        process_.kill();
    }
}

void CodexImageSession::reset() {
    threadId_.clear();
    if (running_) {
        cancel();
    } else {
        emit statusChanged(tr("New conversation"));
    }
}

void CodexImageSession::readOutput(bool completed) {
    output_ += process_.readAllStandardOutput();
    qsizetype start = 0;
    for (qsizetype end = output_.indexOf('\n'); end != -1; end = output_.indexOf('\n', start)) {
        handleEvent(output_.mid(start, end - start));
        start = end + 1;
    }
    if (start > 0) {
        output_.remove(0, start);
    }
    if (completed) {
        handleEvent(output_);
        output_.clear();
    } else if (output_.size() > outputLimit) {
        output_.clear();
    }
}

void CodexImageSession::readDiagnostics() {
    diagnostics_ += process_.readAllStandardError();
    if (diagnostics_.size() > diagnosticsLimit) {
        diagnostics_ = diagnostics_.right(diagnosticsLimit);
    }
}

void CodexImageSession::handleEvent(const QByteArray &line) {
    if (cancelled_ || timedOut_) {
        return;
    }
    const QJsonObject event = QJsonDocument::fromJson(line).object();
    const QString type = event.value(QStringLiteral("type")).toString();
    if (type == QStringLiteral("thread.started")) {
        const QString id = event.value(QStringLiteral("thread_id")).toString();
        if (validThreadId(id) && (threadId_.isEmpty() || id.compare(threadId_, Qt::CaseInsensitive) == 0)) {
            observedThreadId_ = id;
        }
    } else if (type == QStringLiteral("turn.started")) {
        emit statusChanged(tr("Codex is preparing the texture…"));
    } else if (type == QStringLiteral("turn.completed")) {
        turnCompleted_ = true;
    } else if (type == QStringLiteral("turn.failed")) {
        reportedError_ = safeError(event.value(QStringLiteral("error")).toObject().value(QStringLiteral("message")).toString());
    } else if (type == QStringLiteral("error")) {
        reportedError_ = safeError(event.value(QStringLiteral("message")).toString());
    } else if (type == QStringLiteral("item.completed")) {
        const QJsonObject item = event.value(QStringLiteral("item")).toObject();
        if (item.value(QStringLiteral("type")).toString() == QStringLiteral("agent_message")) {
            const QString text = item.value(QStringLiteral("text")).toString().trimmed();
            if (!text.isEmpty()) {
                emit assistantText(text);
            }
        }
    }
}

QString CodexImageSession::locateImage() const {
    // Exec streams turn events, while the image itself is saved by the built-in tool.
    static const QRegularExpression generatedName(QStringLiteral("^exec-[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\\.png$"),
                                                 QRegularExpression::CaseInsensitiveOption);
    for (const QFileInfo &image : generatedFiles(generatedDirectory_, observedThreadId_)) {
        if (!generatedName.match(image.fileName()).hasMatch() ||
            previousImages_.contains(image.fileName().toCaseFolded()) ||
            image.lastModified().toUTC() < requestStarted_.addSecs(-1)) {
            continue;
        }
        const QString path = exactChild(image.absoluteDir(), image.fileName());
        if (path.isEmpty()) {
            continue;
        }
        QImageReader reader(path);
        reader.setDecideFormatFromContent(true);
        if (reader.format() == "png" && !reader.read().isNull()) {
            return path;
        }
    }
    return {};
}

void CodexImageSession::processFinished(int exitCode, QProcess::ExitStatus exitStatus) {
    if (!running_) {
        return;
    }
    readOutput(true);
    if (!running_) {
        return;
    }
    readDiagnostics();
    if (cancelled_) {
        complete({});
        return;
    }
    if (timedOut_) {
        complete(tr("Codex took too long to finish generating this texture."));
        return;
    }
    if (exitStatus != QProcess::NormalExit || exitCode != 0 || !turnCompleted_) {
        const QString details = reportedError_.isEmpty() ? safeError(QString::fromUtf8(diagnostics_)) : reportedError_;
        complete(details.isEmpty() ? tr("Codex did not complete the request. Check the ChatGPT sign-in in Codex CLI.") :
                                    tr("Codex did not complete the request. %1").arg(details));
        return;
    }
    if (observedThreadId_.isEmpty()) {
        complete(tr("Codex did not identify this conversation in its response."));
        return;
    }
    threadId_ = observedThreadId_;
    const QString image = locateImage();
    if (image.isEmpty()) {
        complete(tr("Codex finished without a new PNG for this request."));
        return;
    }
    complete({}, image);
}

void CodexImageSession::complete(const QString &error, const QString &imagePath) {
    watchdog_.stop();
    request_.clear();
    output_.clear();
    diagnostics_.clear();
    running_ = false;
    emit statusChanged(cancelled_ ? tr("Cancelled") : error.isEmpty() ? tr("Texture ready") : tr("Generation failed"));
    if (!cancelled_ && !error.isEmpty()) {
        emit failed(error);
    } else if (!cancelled_ && !imagePath.isEmpty()) {
        emit imageReady(imagePath);
    }
    emit busyChanged(false);
}
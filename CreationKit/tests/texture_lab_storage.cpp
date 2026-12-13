// Standalone Qt Core + Qt Test regression. Compile with -fno-access-control.
// Default mode uses only a disposable CODEX_HOME and settings directory.
// --scan-only and --quota-only never generate images or delete files.
#include "CodexImageSession.h"
#include "TextureLabStorage.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSettings>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QUuid>

namespace {

#define REQUIRE(expr) do { if (!(expr)) { qCritical() << "Failed" << __LINE__ << #expr; return 1; } } while (false)

QString id() { return QUuid::createUuid().toString(QUuid::WithoutBraces); }

bool writeFile(const QString &path, const QByteArray &data) {
    QFile file(path);
    return QDir().mkpath(QFileInfo(path).absolutePath()) && file.open(QIODevice::WriteOnly) &&
           file.write(data) == data.size() && file.flush();
}

QByteArray line(const QJsonObject &obj) {
    return QJsonDocument(obj).toJson(QJsonDocument::Compact) + '\n';
}

QByteArray item(const QString &thread, const QString &turn, const QJsonObject &event) {
    return line({{"type", "event_msg"}, {"payload", QJsonObject{
        {"type", "item_completed"}, {"turn_id", turn}, {"thread_id", thread}, {"item", event}}}});
}

int cleanup(const QString &home) {
    auto root = home + "/generated_images";
    auto project = home + "/DreadOrigin";
    auto thread = id();
    auto image = [&] { return root + '/' + thread + "/exec-" + id() + ".png"; };
    const auto png = QByteArray::fromBase64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIW2P4//8/AwAI/AL+KDv0GAAAAABJRU5ErkJggg==");
    const auto saved = project + "/textures/generated/test_A.png";
    const auto ref = home + "/import.png";
    const auto old = image(), unrelated = image(), changed = image(), busy = image();
    const auto current = image(), addedLater = image(), protectedAtDelete = image();
    for (const auto &path : {old, unrelated, changed, busy, current, saved, ref, protectedAtDelete}) {
        REQUIRE(writeFile(path, png));
    }
    const auto turn = id(), foreign = id();
    const auto log = home + "/sessions/2025/03/14/rollout-2025-03-14T01-00-00-" + thread + ".jsonl";
    const auto message = [&](const QString &t, const QString &text) {
        return item(thread, t, {{"type","UserMessage"}, {"content", QJsonArray{QJsonObject{
            {"type", "text"}, {"text", text}}}}});
    };
    const auto generated = [&](const QString &t, const QString &path) {
        return item(thread, t, {{"type", "Extension"}, {"kind","image_gen.generation"}, {"status","completed"},
                                {"id", QFileInfo(path).completeBaseName()}, {"savedPath", path},
                                {"result", QString::fromLatin1(png.toBase64())}});
    };
    auto record = line({{"type", "session_meta"}, {"payload", QJsonObject{{"source","exec"}, {"id",thread}}}});
    record += message(turn, QString::fromLatin1(TextureLabCli::requestMarker) + "test");
    record += generated(turn, old);
    record += generated(turn, ref);
    record += message(foreign, "A different job");
    record += generated(foreign, unrelated);
    REQUIRE(writeFile(log, record));
    for (const auto &path : {busy, changed, saved, protectedAtDelete}) {
        TextureLabCli::recordOutput(root, thread, path);
    }
    // Simulate a successful stream with one new PNG and several older files.
    {
        CodexImageSession session(project);
        session.generatedDirectory_ = root;
        session.requestStarted_ = QDateTime::currentDateTimeUtc().addSecs(-5);
        for (const auto &file : TextureLabCli::generatedFiles(root, thread)) {
            if (file.absoluteFilePath() != current) {
                session.previousImages_.insert(file.fileName());
            }
        }
        session.handleEvent(line({{"type", "thread.started"}, {"thread_id", thread}}));
        session.handleEvent(line({{"type", "turn.completed"}}));
        REQUIRE(session.turnCompleted_ && session.locateImage() == current);
        TextureLabCli::recordOutput(root, thread, session.locateImage());
    }
    TextureLabStorage storage(project);
    QSignalSpy scanned(&storage, &TextureLabStorage::scanFinished);
    QSignalSpy cleaned(&storage, &TextureLabStorage::cleanupFinished);
    QSignalSpy failed(&storage, &TextureLabStorage::cleanupFailed);
    storage.scanTemporaryImages({busy});
    REQUIRE(scanned.wait(5000));
    REQUIRE(scanned.at(0).at(0).toInt() == 4);
    REQUIRE(scanned.at(0).at(1).toLongLong() == png.size() * 4);
    REQUIRE(writeFile(addedLater, png));
    TextureLabCli::recordOutput(root, thread, addedLater);
    auto replaced = png;
    replaced[33] = 'Z';
    REQUIRE(writeFile(changed, replaced));
    storage.removeTemporaryImages({protectedAtDelete});
    REQUIRE(cleaned.wait(5000));
    REQUIRE(cleaned.at(0).at(0).toInt() == 2);
    REQUIRE(cleaned.at(0).at(1).toLongLong() == png.size() * 2);
    REQUIRE(cleaned.at(0).at(2).toInt() == 2);
    REQUIRE(!QFile::exists(old) && !QFile::exists(current));
    for (const auto &path : {busy, saved, log, unrelated, ref, protectedAtDelete, changed, addedLater}) {
        REQUIRE(QFile::exists(path));
    }
    storage.removeTemporaryImages({});
    REQUIRE(failed.size() == 1);
    // A second cleanup cannot act on an old selection, but an independent
    // session still sees all remaining verified jobs.
    TextureLabStorage later(project);
    QSignalSpy again(&later, &TextureLabStorage::scanFinished);
    later.scanTemporaryImages({});
    REQUIRE(again.wait(5000));
    REQUIRE(again.first().first().toInt() == 3);
#ifdef Q_OS_WIN
    // Keep an image open just like another Texture Lab instance.
    QFile inUse(addedLater);
    REQUIRE(inUse.open(QIODevice::ReadOnly));
    QSignalSpy secondDeletion(&later, &TextureLabStorage::cleanupFinished);
    later.removeTemporaryImages({});
    REQUIRE(secondDeletion.wait(5000));
    REQUIRE(secondDeletion.first().first().toInt() == 2);
    REQUIRE(QFile::exists(addedLater));
#endif
    return 0;
}

int usage(const QString &home) {
    TextureLabStorage storage(home);
    QSignalSpy limits(&storage, &TextureLabStorage::weeklyLimitChanged);
    const QJsonObject weekly{{"windowDurationMins", 10080}, {"usedPercent", 31}, {"resetsAt", 2012345678}};
    const QJsonObject hourly{{"windowDurationMins", 300}, {"usedPercent", 77}};
    const QJsonObject codex{{"limitId", "codex"}, {"primary", hourly}, {"secondary", weekly}};
    storage.finishLimit({{"rateLimitsByLimitId", QJsonObject{{"codex", codex}}}});
    REQUIRE(limits.takeFirst().first().toString().contains("69%"));
    storage.finishLimit({{"rateLimits", QJsonObject{{"primary", weekly}}}});
    REQUIRE(limits.takeFirst().first().toString().contains("69%"));
    storage.finishLimit({{"rateLimits", QJsonObject{{"primary", hourly}}}});
    REQUIRE(!limits.takeFirst().first().toString().contains("%"));
    storage.finishLimit({{"rateLimits", QJsonObject{{"limitId", "other"}, {"primary", weekly}}}});
    REQUIRE(!limits.takeFirst().first().toString().contains("%"));

    CodexImageSession session(home);
    QSignalSpy messages(&session, &CodexImageSession::assistantText);
    const auto response = [&](const QString &message, const QString &phase) {
        session.handleEvent(line({{"type", "item.completed"}, {"item", QJsonObject{
            {"type","agent_message"}, {"phase",phase}, {"text",message}}}}));
    };
    response("I'm working on it.", "commentary");
    response("Image ready.", "final_answer");
    session.complete({}, "example.png");
    REQUIRE(messages.isEmpty());
    response("Sto generando una texture.", {});
    session.complete({}, "example.png");
    REQUIRE(messages.isEmpty());
    response("Try a larger repeat for this grain.", "final_answer");
    session.complete({}, "example.png");
    REQUIRE(messages.size() == 1);
    return 0;
}

#ifdef Q_OS_WIN
int fakeLimits() {
    REQUIRE(QFileInfo(QCoreApplication::applicationDirPath()) == QFileInfo(qEnvironmentVariable("CODEX_HOME")));
    QFile input;
    REQUIRE(input.open(stdin, QIODevice::ReadOnly));
    REQUIRE(input.readLine().contains("initialize"));
    puts(R"({"id":1,"result":{}})");
    fflush(stdout);
    REQUIRE(input.readLine().contains("initialized"));
    REQUIRE(input.readLine().contains("account/rateLimits/read"));
    puts(R"({"id":2,"result":{"rateLimits":{"secondary":{"usedPercent":31,"windowDurationMins":10080}}}})");
    return 0;
}

int overlappingRequests(const QString &home) {
    const auto path = QDir(home).filePath("codex.exe");
    qputenv("APPDATA", home.toUtf8());
    qputenv("PATH", home.toUtf8() + ";" + qgetenv("PATH"));
    REQUIRE(writeFile(QDir(home).filePath("codex.cmd"), {}));
    REQUIRE(writeFile(path, "Invalid executable fixture"));
    REQUIRE(QFileInfo(TextureLabCli::executable()) == QFileInfo(path));
    CodexImageSession session(home);
    QSignalSpy failure(&session, &CodexImageSession::failed);
    REQUIRE(!session.start("Unsent draft", {}) && failure.size() == 1);
    REQUIRE(QFile::remove(path));
    REQUIRE(QFile::copy(QCoreApplication::applicationFilePath(), path));
    REQUIRE(QFileInfo(TextureLabCli::executable()) == QFileInfo(path));
    TextureLabStorage storage(home);
    QSignalSpy replies(&storage, &TextureLabStorage::weeklyLimitChanged);
    storage.refreshWeeklyLimit();
    storage.refreshWeeklyLimit();
    storage.refreshWeeklyLimit();
    REQUIRE(storage.refreshPending_);
    REQUIRE(replies.wait(5000));
    REQUIRE(replies.size() == 2 || replies.wait(5000));
    REQUIRE(replies.size() == 2 && !storage.query_ && !storage.refreshPending_);
    REQUIRE(replies.last().first().toString().contains("69%"));
    return 0;
}
#endif

} // namespace

int main(int argc, char **argv) {
    QCoreApplication app(argc, argv);
#ifdef Q_OS_WIN
    if (app.arguments().contains("app-server")) {
        return fakeLimits();
    }
#endif
    if (app.arguments().contains("--scan-only")) {
        TextureLabStorage storage(QDir::currentPath());
        QSignalSpy spy(&storage, &TextureLabStorage::scanFinished);
        storage.scanTemporaryImages({});
        REQUIRE(spy.wait(30000));
        qInfo() << "Verified Texture Lab PNGs" << spy.first().at(0).toInt() << "bytes" << spy.first().at(1).toLongLong();
        return 0;
    }
    if (app.arguments().contains("--quota-only")) {
        TextureLabStorage storage(QDir::currentPath());
        QSignalSpy spy(&storage, &TextureLabStorage::weeklyLimitChanged);
        storage.refreshWeeklyLimit();
        REQUIRE(spy.wait(18000));
        REQUIRE(spy.first().first().toString().contains("%"));
        qInfo() << "Signed-in CLI reported a weekly limit.";
        return 0;
    }
    QTemporaryDir temporary;
    REQUIRE(temporary.isValid());
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, temporary.path());
    qputenv("CODEX_HOME", temporary.path().toUtf8());
    REQUIRE(cleanup(temporary.path()) == 0);
    REQUIRE(usage(temporary.path()) == 0);
#ifdef Q_OS_WIN
    REQUIRE(overlappingRequests(temporary.path()) == 0);
#endif
    qInfo() << "PASS Texture Lab history, cleanup, message filtering and weekly usage";
    return 0;
}

// Standalone Qt Core + Gui test. Pass the engine executable as the only argument.
// Link src/AssetImport.cpp and src/ContentBridge.cpp directly.
#include "AssetImport.h"

#include <QCoreApplication>
#include <QDebug>
#include <QDir>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QFile>
#include <QFileInfo>
#include <QImage>
#include <QTemporaryDir>
#include <QTimer>

namespace {

#define CHECK(condition) \
    do { \
        if (!(condition)) { \
            qCritical() << "FAIL" << __LINE__ << #condition; \
            return 1; \
        } \
    } while (false)

// Keep the fixture independent of project autoloads, catalogues and dependencies.
// The engine's --import still creates every sidecar, digest and native texture.
const QByteArray validator = R"gd(extends SceneTree
func _initialize():
    var args = OS.get_cmdline_user_args()
    var req = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
    var result = {"ok": req.action == "validate_imports" and req.type == "Texture",
                  "records": [], "ready": [], "problems": []}
    for path in req.paths:
        var image = ResourceLoader.load(path)
        if image is Texture2D and image.get_width() > 0 and image.get_height() > 0:
            result.ready.append(path)
            result.records.append({"type": req.type, "path": path,
                                   "revision": FileAccess.get_sha256(path)})
        else:
            result.problems.append("Could not load " + path)
    var response = FileAccess.open(args[1], FileAccess.WRITE)
    response.store_string(JSON.stringify(result))
    response.close()
    quit()
)gd";

bool writeFile(const QString &path, const QByteArray &data) {
    QFile file(path);
    return file.open(QIODevice::WriteOnly) && file.write(data) == data.size();
}

QByteArray readFile(const QString &path) {
    QFile file(path);
    return file.open(QIODevice::ReadOnly) ? file.readAll() : QByteArray();
}

struct Outcome {
    QStringList records;
    QStringList created;
    QStringList problems;
    bool cancelled = false;
    bool completed = false;
    qint64 milliseconds = 0;
};

Outcome run(const WorkspacePaths &paths, const QStringList &inputs, const QStringList &catalogue,
            bool cancel = false) {
    QEventLoop loop;
    QElapsedTimer clock;
    Outcome out;
    AssetImport::Job job(paths, nullptr);
    job.progress = [](const QString &message) { qInfo().noquote() << message; };
    job.finished = [&](const QJsonArray &records, const QStringList &created,
                       const QStringList &problems, bool cancelled) {
        out.completed = true;
        out.milliseconds = clock.elapsed();
        for (const auto &row : records) {
            out.records.append(row.toObject().value("path").toString());
        }
        out.created = created;
        out.problems = problems;
        out.cancelled = cancelled;
        if (!problems.isEmpty()) {
            qWarning() << problems;
        }
        loop.quit();
    };
    QTimer::singleShot(90000, &loop, &QEventLoop::quit);
    clock.start();
    job.start(AssetImport::Kind::Texture, "Texture", inputs, catalogue);
    if (cancel) {
        job.cancel();
    }
    if (!out.completed) {
        loop.exec();
    }
    if (!out.completed) {
        job.cancel();
    }
    return out;
}

} // namespace

int main(int argc, char **argv) {
    QCoreApplication app(argc, argv);
    const auto args = app.arguments();
    CHECK(args.size() == 2 && QFileInfo(args.last()).isExecutable());
    QTemporaryDir fixture(QDir::tempPath() + "/Dread-Import-XXXXXX");
    CHECK(fixture.isValid());
    const QDir root(fixture.path());
    CHECK(root.mkpath("Project/textures") && root.mkpath("first") && root.mkpath("second"));
    CHECK(root.mkpath("cache"));
    for (const char *key : {"APPDATA", "LOCALAPPDATA", "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME"}) {
        qputenv(key, root.filePath("cache").toUtf8());
    }
    const WorkspacePaths paths{root.filePath("Project"), QFileInfo(args.last()).absoluteFilePath(),
                               root.filePath("Project/check_imports.gd")};
    CHECK(writeFile(root.filePath("Project/project.godot"),
                    "config_version=5\n[application]\nconfig/name=\"Asset Import Fixture\"\n"));
    CHECK(writeFile(paths.bridge, validator));
    const QString existing = "res://textures/sand_03.png";
    const QString revised = "res://textures/imported/sand_03_02.png";
    const QString original = root.filePath("Project/textures/sand_03.png");
    const QString external = root.filePath("first/Sand 03.png");
    const QString duplicate = root.filePath("second/Sand 03.png");
    const QString imported = root.filePath("Project/textures/imported/sand_03_02.png");
    QImage fixtureImage(512, 512, QImage::Format_RGB32);
    fixtureImage.fill(0xff478991);
    CHECK(fixtureImage.save(original));
    const QByteArray first = readFile(original);
    CHECK(!first.isEmpty() && QFile::copy(original, external));
    const auto stage = [&](const QStringList &inputs, const QStringList &catalogue) {
        return AssetImport::stage(paths, inputs, AssetImport::Kind::Texture, catalogue);
    };
    const auto same = stage({external, original, external}, {existing});
    CHECK(same.problems.isEmpty() && same.importedPaths == QStringList{existing});
    CHECK(same.createdPaths.isEmpty() && same.needsImport);

    fixtureImage.fill(0xff914789);
    CHECK(fixtureImage.save(external) && QFile::copy(external, duplicate));
    const QByteArray second = readFile(external);
    CHECK(!second.isEmpty() && first != second);
    const auto cold = run(paths, {external, duplicate, external}, {existing});
    CHECK(cold.completed && !cold.cancelled && cold.problems.isEmpty());
    CHECK(cold.records == QStringList{revised} && cold.created == QStringList{revised});
    CHECK(readFile(original) == first && readFile(imported) == second);
    const QStringList catalogue{existing, revised};
    const auto warm = stage({external, duplicate, imported, original}, catalogue);
    const QStringList expected{revised, existing};
    CHECK(warm.importedPaths == expected && warm.problems.isEmpty());
    CHECK(!warm.needsImport && warm.createdPaths.isEmpty());
    const auto repeat = run(paths, {external, duplicate}, catalogue);
    CHECK(repeat.completed && !repeat.cancelled && repeat.problems.isEmpty());
    CHECK(repeat.records == QStringList{revised} && repeat.created.isEmpty());
    CHECK(QDir(root.filePath("Project/textures/imported")).entryList({"*.png"}, QDir::Files).size() == 1);
    qInfo() << "Cold import" << cold.milliseconds << "ms / identical import" << repeat.milliseconds << "ms";

    const auto cancelled = run(paths, {external}, catalogue, true);
    CHECK(cancelled.completed && cancelled.cancelled && cancelled.records.isEmpty());
    CHECK(writeFile(imported, first));
    CHECK(stage({imported}, catalogue).needsImport);
    CHECK(writeFile(imported, second));
    CHECK(!stage({imported}, catalogue).needsImport);
    const QString sidecar = imported + ".import";
    const auto settings = readFile(sidecar);
    CHECK(!settings.isEmpty() && QFile::remove(sidecar));
    CHECK(stage({external}, catalogue).needsImport);
    CHECK(writeFile(sidecar, settings) && !stage({external}, catalogue).needsImport);
    const QDir compiled(root.filePath("Project/.godot/imported"));
    const auto outputs = compiled.entryList({"sand_03_02.png-*.ctex"}, QDir::Files);
    CHECK(!outputs.isEmpty());
    const QString texture = compiled.filePath(outputs.first());
    CHECK(QFile::rename(texture, texture + ".offline"));
    CHECK(stage({external}, catalogue).needsImport);
    CHECK(QFile::rename(texture + ".offline", texture));
    CHECK(!stage({external}, catalogue).needsImport);
    const auto digests = compiled.entryList({"sand_03_02.png-*.md5"}, QDir::Files);
    CHECK(digests.size() == 1 && QFile::remove(compiled.filePath(digests.first())));
    CHECK(stage({external}, catalogue).needsImport);
    CHECK(readFile(original) == first && readFile(imported) == second);
    CHECK(fixture.remove());
    qInfo() << "PASS asset import, suffix reuse, same batch, async cancellation, cache invalidation";
    return 0;
}

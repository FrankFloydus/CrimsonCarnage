#include "MaterialThumbnails.h"

#include "ContentBridge.h"
#include "ImagePreview.h"
#include "ProjectImageReader.h"

#include <QApplication>
#include <QCache>
#include <QElapsedTimer>
#include <QFile>
#include <QFutureWatcher>
#include <QJsonDocument>
#include <QPromise>
#include <QSaveFile>
#include <QSet>
#include <QTemporaryDir>
#include <QThreadPool>
#include <QTimer>

#include <utility>

namespace {

constexpr int batchSize = 64;
constexpr int imageSide = 96;

QIcon originalIcon(const QPixmap &pixels) {
    QIcon result(pixels);
    result.addPixmap(pixels, QIcon::Active);
    result.addPixmap(pixels, QIcon::Selected);
    return result;
}

void prioritize(QStringList &queue, const QString &path) {
    queue.removeOne(path);
    queue.append(path);
    if (queue.size() > batchSize * 2) {
        queue.removeFirst();
    }
}

}

struct MaterialThumbnails::State final : QObject {
    explicit State(MaterialThumbnails *owner) : service(owner) {
        collect.setSingleShot(true);
        collect.setInterval(0);
        connect(&collect, &QTimer::timeout, this, [this] { dispatch(); });
        poll.setInterval(25);
        connect(&poll, &QTimer::timeout, this, [this] { readResponse(); });
    }

    ~State() override {
        stopWorker();
    }

    void stopWorker() {
        poll.stop();
        if (worker) {
            worker->disconnect(this);
            if (worker->state() != QProcess::NotRunning) {
                QFile close(session->filePath("close"));
                if (close.open(QIODevice::WriteOnly)) {
                    close.close();
                }
                if (!worker->waitForFinished(200)) {
                    worker->kill();
                    worker->waitForFinished(500);
                }
            }
            worker.reset();
        }
        session.reset();
    }

    void ensureWorker() {
        if (worker) {
            return;
        }
        session = std::make_unique<QTemporaryDir>();
        if (!session->isValid()) {
            fail();
            return;
        }
        worker = std::make_unique<QProcess>();
        worker->setWorkingDirectory(paths.project);
        worker->setStandardOutputFile(QProcess::nullDevice());
        worker->setStandardErrorFile(QProcess::nullDevice());
        connect(worker.get(), &QProcess::finished, this, [this] { fail(); });
        connect(worker.get(), &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
            if (error == QProcess::FailedToStart) {
                fail();
            }
        });
        worker->start(paths.godot, {"--headless", "--path", paths.project, "--script",
                                    "res://CreationKit/bridge/material_thumbnails.gd", "--", session->path()});
    }

    void dispatch() {
        if (!service->configured() || !batch.isEmpty()) {
            return;
        }
        // Build the next batch from the latest visible rows, not accumulated scroll history.
        const auto append = [this](const QString &path) {
            if (path.startsWith("res://") && !materials.contains(path) && !batch.contains(path)) {
                batch.append(path);
            }
        };
        while (!urgent.isEmpty() && batch.size() < batchSize) {
            append(urgent.takeLast());
        }
        for (const auto &rows : std::as_const(visible)) {
            for (const auto &path : rows) {
                if (batch.size() == batchSize) {
                    break;
                }
                append(path);
            }
        }
        if (batch.isEmpty()) {
            return;
        }
        ensureWorker();
        if (failed) {
            return;
        }
        const auto data = QJsonDocument(QJsonObject{{"id", ++sequence}, {"paths", QJsonArray::fromStringList(batch)}})
                                  .toJson(QJsonDocument::Compact);
        QSaveFile request(session->filePath("request.json"));
        if (!request.open(QIODevice::WriteOnly) || request.write(data) != data.size() || !request.commit()) {
            fail();
            return;
        }
        elapsed.start();
        poll.start();
    }

    void readResponse() {
        if (elapsed.elapsed() > 30000) {
            fail();
            return;
        }
        QFile file(session->filePath("response.json"));
        if (!file.open(QIODevice::ReadOnly)) {
            return;
        }
        const auto response = QJsonDocument::fromJson(file.readAll()).object();
        file.remove();
        if (response.value("id").toInteger() != sequence) {
            return;
        }
        if (!response.value("ok").toBool()) {
            fail();
            return;
        }
        complete(response.value("items").toArray());
    }

    void fail() {
        if (!failed) {
            failed = true;
            qWarning("Material thumbnail worker unavailable. Refresh the catalogue to retry.");
            complete({});
        }
    }

    void complete(const QJsonArray &items) {
        poll.stop();
        QHash<QString, QJsonObject> results;
        for (const auto &entry : items) {
            results.insert(entry.toObject().value("path").toString(), entry.toObject());
        }
        const auto submitted = std::exchange(batch, {});
        const auto skip = std::exchange(invalidated, {});
        for (const auto &path : submitted) {
            if (!skip.contains(path)) {
                auto metadata = results.value(path);
                metadata.insert("path", path);
                materials.insert(path, new QJsonObject(metadata));
            }
        }
        for (const auto &path : submitted) {
            if (!skip.contains(path)) {
                emit service->ready(path);
            }
        }
        collect.start();
    }

    void loadImages() {
        while (!queuedImages.isEmpty() && loadingImages.size() < 2) {
            const auto path = queuedImages.takeLast();
            if (icons.contains(path) || loadingImages.contains(path)) {
                continue;
            }
            loadingImages.insert(path);
            auto job = std::make_shared<QPromise<QImage>>();
            auto *watcher = new QFutureWatcher<QImage>(this);
            connect(watcher, &QFutureWatcher<QImage>::finished, this, [this, watcher, path, generation = revision] {
                watcher->deleteLater();
                loadingImages.remove(path);
                if (generation == revision) {
                    const auto image = watcher->result();
                    icons.insert(path, new QIcon(image.isNull() ? QIcon{} : originalIcon(QPixmap::fromImage(image))));
                }
                emit service->iconReady(path);
                loadImages();
            });
            job->start();
            watcher->setFuture(job->future());
            QThreadPool::globalInstance()->start([job, project = paths.project, path] {
                const auto file = ImagePreview::projectImagePath(project, path);
                auto image = file.isEmpty() ? QImage{} : ProjectImageReader::read(file, QSize(imageSide, imageSide));
                if (!image.isNull() && image.width() != image.height()) {
                    const int side = qMin(image.width(), image.height());
                    image = image.copy((image.width() - side) / 2, (image.height() - side) / 2, side, side)
                                 .scaled(imageSide, imageSide, Qt::IgnoreAspectRatio, Qt::SmoothTransformation);
                }
                job->addResult(std::move(image));
                job->finish();
            });
        }
    }

    MaterialThumbnails *service;
    WorkspacePaths paths;
    QCache<QString, QJsonObject> materials{512};
    QCache<QString, QIcon> icons{256};
    QHash<QObject *, QStringList> visible;
    QStringList urgent, batch, queuedImages;
    QSet<QString> invalidated, loadingImages;
    std::unique_ptr<QProcess> worker;
    std::unique_ptr<QTemporaryDir> session;
    QTimer collect, poll;
    QElapsedTimer elapsed;
    qint64 sequence = 0;
    quint64 revision = 0;
    bool failed = false;
};

MaterialThumbnails &MaterialThumbnails::instance() {
    static auto *service = new MaterialThumbnails(qApp);
    return *service;
}

MaterialThumbnails::MaterialThumbnails(QObject *parent) : QObject(parent), state_(std::make_unique<State>(this)) {}
MaterialThumbnails::~MaterialThumbnails() = default;

bool MaterialThumbnails::configured() const {
    return !state_->failed && !state_->paths.project.isEmpty() && !state_->paths.godot.isEmpty();
}

void MaterialThumbnails::configure(const WorkspacePaths &paths) {
    auto &s = *state_;
    if (paths.project == s.paths.project && paths.godot == s.paths.godot) {
        return;
    }
    s.stopWorker();
    s.paths = paths;
    s.batch.clear();
    s.urgent.clear();
    s.invalidated.clear();
    for (auto &rows : s.visible) {
        rows.clear();
    }
    invalidate();
}

void MaterialThumbnails::invalidate(const QString &path) {
    auto &s = *state_;
    if (s.failed) {
        s.stopWorker();
        s.failed = false;
    }
    ++s.revision;
    if (path.isEmpty()) {
        s.materials.clear();
        s.icons.clear();
        s.queuedImages.clear();
        for (const auto &material : std::as_const(s.batch)) {
            s.invalidated.insert(material);
        }
    } else {
        s.icons.remove(lookup(path).value("albedo").toString());
        s.icons.remove(path);
        s.materials.remove(path);
        if (s.batch.contains(path)) {
            s.invalidated.insert(path);
        }
    }
    emit invalidated(path);
    s.collect.start();
}

void MaterialThumbnails::setVisiblePaths(QObject *owner, const QStringList &paths) {
    auto &s = *state_;
    if (!owner || (s.visible.contains(owner) && s.visible.value(owner) == paths)) {
        return;
    }
    if (!s.visible.contains(owner)) {
        connect(owner, &QObject::destroyed, this, [this, owner] { state_->visible.remove(owner); });
    }
    s.visible.insert(owner, paths.mid(0, 256));
    s.collect.start();
}

void MaterialThumbnails::request(const QString &path) {
    auto &s = *state_;
    if (configured() && path.startsWith("res://") && !s.materials.contains(path) &&
            (!s.batch.contains(path) || s.invalidated.contains(path))) {
        prioritize(s.urgent, path);
        s.collect.start();
    }
}

QJsonObject MaterialThumbnails::lookup(const QString &path) const {
    const auto *entry = state_->materials.object(path);
    return entry ? *entry : QJsonObject{};
}

QColor MaterialThumbnails::baseColor(const QJsonArray &rgba) {
    if (rgba.size() < 3) {
        return {};
    }
    const auto channel = [&rgba](int i) { return qBound(0., rgba.at(i).toDouble(1.), 1.); };
    return QColor::fromRgbF(channel(0), channel(1), channel(2), channel(3));
}

QIcon MaterialThumbnails::icon(const QJsonObject &metadata) {
    auto &s = *state_;
    auto path = metadata.value("albedo").toString();
    if (path.isEmpty()) {
        const auto color = baseColor(metadata.value("albedo_color").toArray());
        if (!color.isValid()) {
            return {};
        }
        path = color.name(QColor::HexArgb);
        if (!s.icons.contains(path)) {
            QPixmap pixels(imageSide, imageSide);
            pixels.fill(color);
            s.icons.insert(path, new QIcon(originalIcon(pixels)));
        }
    }
    if (const auto *icon = s.icons.object(path)) {
        return *icon;
    }
    if (!s.paths.project.isEmpty() && !s.loadingImages.contains(path)) {
        prioritize(s.queuedImages, path);
        s.loadImages();
    }
    return {};
}

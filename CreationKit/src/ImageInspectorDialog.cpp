#include "ImageInspectorDialog.h"

#include "ContentBridge.h"
#include "ProjectImageReader.h"
#include "TextureCanvas.h"

#include <QDialogButtonBox>
#include <QDir>
#include <QFileInfo>
#include <QFutureWatcher>
#include <QHBoxLayout>
#include <QLabel>
#include <QPromise>
#include <QPushButton>
#include <QRunnable>
#include <QStackedWidget>
#include <QThreadPool>
#include <QVBoxLayout>

#include <memory>

namespace {

QThreadPool &inspectionPool() {
    static const auto pool = [] {
        auto threads = std::make_unique<QThreadPool>();
        threads->setMaxThreadCount(2);
        return threads;
    }();
    return *pool;
}

QString projectImagePath(const QString &project, const QString &resourcePath) {
    if (project.isEmpty() || !resourcePath.startsWith(QStringLiteral("res://"))) {
        return {};
    }
    const QString root = QDir(project).canonicalPath();
    const QString relative = resourcePath.sliced(6);
    if (root.isEmpty() || relative.isEmpty() || QDir::isAbsolutePath(relative) || QDir::cleanPath(relative) != relative ||
            relative == QStringLiteral("..") || relative.startsWith(QStringLiteral("../"))) {
        return {};
    }
    const QFileInfo file(QDir(root).filePath(relative));
    if (!file.isFile() || !file.isReadable()) {
        return {};
    }
    const QString canonical = file.canonicalFilePath();
#ifdef Q_OS_WIN
    constexpr auto pathSensitivity = Qt::CaseInsensitive;
#else
    constexpr auto pathSensitivity = Qt::CaseSensitive;
#endif
    const QString prefix = root.endsWith(u'/') ? root : root + u'/';
    return canonical.startsWith(prefix, pathSensitivity) ? canonical : QString{};
}

}

ImageInspectorDialog::ImageInspectorDialog(const WorkspacePaths &paths, const QString &path, const QString &name,
        QWidget *parent) : QDialog(parent, Qt::Window), resourcePath_(path) {
    const QString title = name.trimmed().isEmpty() ? QFileInfo(path).fileName() : name;
    const bool referenceImage = path.startsWith(QStringLiteral("res://data/art/references/"));
    setObjectName(QStringLiteral("imageInspectorDialog"));
    setWindowTitle(referenceImage ? tr("Image — %1").arg(title) : tr("Texture — %1").arg(title));
    setWindowModality(Qt::NonModal);
    resize(760, 560);
    setMinimumSize(420, 290);

    auto *layout = new QVBoxLayout(this);
    auto *tools = new QHBoxLayout;
    fit_ = new QPushButton(tr("Fit Image"), this);
    fit_->setObjectName(QStringLiteral("imageInspectorFit"));
    fit_->setToolTip(tr("Fit the image to the available canvas. Double-clicking the canvas does the same."));
    tiled_ = new QPushButton(tr("Tile Preview"), this);
    tiled_->setObjectName(QStringLiteral("imageInspectorTiled"));
    tiled_->setToolTip(tr("Repeat the image in a 3 × 3 grid to inspect seams."));
    tiled_->setCheckable(true);
    for (auto *button : {fit_, tiled_}) {
        button->setEnabled(false);
        button->setAutoDefault(false);
        tools->addWidget(button);
    }
    tools->addStretch();
    details_ = new QLabel(this);
    details_->setObjectName(QStringLiteral("imageInspectorDimensions"));
    details_->setTextFormat(Qt::PlainText);
    details_->setToolTip(tr("Width and height in pixels of the decoded image."));
    tools->addWidget(details_);
    layout->addLayout(tools);

    view_ = new QStackedWidget(this);
    message_ = new QLabel(tr("Loading image…"), view_);
    message_->setObjectName(QStringLiteral("imageInspectorStatus"));
    message_->setAlignment(Qt::AlignCenter);
    message_->setTextFormat(Qt::PlainText);
    message_->setWordWrap(true);
    message_->setMargin(18);
    message_->setToolTip(resourcePath_);
    view_->addWidget(message_);
    canvas_ = new TextureCanvas(view_);
    canvas_->setObjectName(QStringLiteral("imageInspectorCanvas"));
    canvas_->setAccessibleName(tr("Image preview"));
    canvas_->setToolTip(tr("Scroll to zoom, drag to pan, and double-click to fit the image."));
    canvas_->setEditingEnabled(false);
    view_->addWidget(canvas_);
    layout->addWidget(view_, 1);
    connect(fit_, &QPushButton::clicked, canvas_, &TextureCanvas::fitImage);
    connect(tiled_, &QPushButton::toggled, canvas_, &TextureCanvas::setTiled);

    auto *buttons = new QDialogButtonBox(QDialogButtonBox::Close, this);
    useReference_ = buttons->addButton(tr("Use as Reference"), QDialogButtonBox::ActionRole);
    useReference_->setObjectName(QStringLiteral("imageInspectorUseReference"));
    useReference_->setToolTip(tr("Queue this source image as a reference in Texture Lab."));
    useReference_->setAutoDefault(false);
    useReference_->setEnabled(false);
    buttons->button(QDialogButtonBox::Close)->setAutoDefault(false);
    connect(buttons, &QDialogButtonBox::rejected, this, &QDialog::reject);
    connect(useReference_, &QPushButton::clicked, this, [this] { emit useAsReferenceRequested(resourcePath_); });
    layout->addWidget(buttons);

    loadImage(paths.project);
}

void ImageInspectorDialog::loadImage(const QString &project) {
    const QString file = projectImagePath(project, resourcePath_);
    if (file.isEmpty()) {
        message_->setText(tr("The project image is missing or unreadable."));
        return;
    }
    const QString format = QFileInfo(file).suffix().toUpper();
    auto decode = std::make_shared<QPromise<QImage>>();
    auto *watcher = new QFutureWatcher<QImage>(this);
    connect(watcher, &QFutureWatcher<QImage>::finished, this, [this, watcher, format] {
        const QImage image = watcher->result();
        watcher->deleteLater();
        showImage(image, format);
    });
    decode->start();
    watcher->setFuture(decode->future());
    inspectionPool().start(QRunnable::create([decode, file] {
        decode->addResult(ProjectImageReader::read(file));
        decode->finish();
    }));
}

void ImageInspectorDialog::showImage(const QImage &image, const QString &format) {
    if (image.isNull()) {
        message_->setText(tr("The image format is unsupported here or the file could not be decoded."));
        return;
    }
    const QString dimensions = tr("%1 × %2 px").arg(image.width()).arg(image.height());
    details_->setText(format.isEmpty() ? dimensions : tr("%1 · %2").arg(dimensions, format));
    canvas_->setImage(image);
    view_->setCurrentWidget(canvas_);
    fit_->setEnabled(true);
    tiled_->setEnabled(true);
    useReference_->setEnabled(true);
}

#include "ImagePreview.h"

#include "Appearance.h"
#include "ProjectImageReader.h"
#include "TextureCanvas.h"

#include <QCheckBox>
#include <QDialog>
#include <QDir>
#include <QFileInfo>
#include <QFutureWatcher>
#include <QHBoxLayout>
#include <QLabel>
#include <QPromise>
#include <QPushButton>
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

class PreviewWindow final : public QDialog {
public:
    explicit PreviewWindow(QWidget *parent) : QDialog(parent, Qt::Window) {
        setObjectName(QStringLiteral("imagePreviewDialog"));
        setAttribute(Qt::WA_DeleteOnClose);
        setWindowFlag(Qt::WindowMinMaxButtonsHint);
        auto *layout = new QVBoxLayout(this);
        layout->setContentsMargins(8, 8, 8, 8);
        layout->addWidget(preview);
        resize(760, 560);
        setMinimumSize(420, 290);
    }

    ImagePreview *preview = new ImagePreview(this);
};

} // namespace

QString ImagePreview::projectImagePath(const QString &project, const QString &resourcePath) {
    if (project.isEmpty() || !resourcePath.startsWith(QStringLiteral("res://"))) {
        return {};
    }
    const QString root = QDir(project).canonicalPath();
    const QString relative = resourcePath.sliced(6);
    if (root.isEmpty() || relative.isEmpty() || relative.contains(u'\\') || QDir::isAbsolutePath(relative) ||
            QDir::cleanPath(relative) != relative ||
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

QDialog *ImagePreview::openWindow(QWidget *parent, const QString &title, const QString &project,
        const QString &resourcePath, const QColor &fallback) {
    PreviewWindow *window = nullptr;
    if (parent) {
        for (auto *child : parent->children()) {
            auto *existing = dynamic_cast<PreviewWindow *>(child);
            if (existing && existing->isVisible()) {
                window = existing;
                break;
            }
        }
    }
    if (!window) {
        window = new PreviewWindow(parent);
    }
    window->setWindowTitle(title);
    if (resourcePath.isEmpty() && fallback.isValid()) {
        QImage swatch(256, 256, QImage::Format_ARGB32_Premultiplied);
        swatch.fill(fallback);
        window->preview->present(swatch, tr("Base color · %1").arg(fallback.name(
                fallback.alpha() == 255 ? QColor::HexRgb : QColor::HexArgb).toUpper()));
    } else {
        window->preview->loadImage(project, resourcePath);
    }
    if (window->isMinimized()) {
        window->showNormal();
    } else {
        window->show();
    }
    Appearance::applyTitleBarTheme(*window);
    window->raise();
    window->activateWindow();
    return window;
}

ImagePreview::ImagePreview(QWidget *parent, Mode mode) : QWidget(parent) {
    auto *layout = new QVBoxLayout(this);
    layout->setContentsMargins(0, 0, 0, 0);
    layout->setSpacing(6);
    auto *tools = new QHBoxLayout;
    tools->setSpacing(4);
    const auto button = [this, tools](const QString &title, const QString &id, const QString &tip) {
        auto *control = new QPushButton(title, this);
        control->setObjectName(id);
        control->setAutoDefault(false);
        control->setToolTip(tip);
        control->setEnabled(false);
        control->setFixedWidth(control->fontMetrics().horizontalAdvance(title) + 22);
        tools->addWidget(control);
        return control;
    };
    fit_ = button(mode == Mode::MaterialMap ? tr("Fit") : tr("Fit Image"), "imageInspectorFit",
                  tr("Fit the image to the canvas. Double-clicking the canvas does the same."));
    actualSize_ = button(tr("100%"), "imageInspectorActualSize", mode == Mode::MaterialMap ?
            tr("Show the UV frame at the original image size. UV scale still controls repetition.") :
            tr("Show one image pixel per screen pixel."));
    if (mode == Mode::MaterialMap) {
        tiled_ = new QCheckBox(tr("Seamless"), this);
        tiled_->setObjectName("materialTextureSeamless");
        tiled_->setToolTip(tr("Repeat the texture across the whole canvas to inspect seams. This does not change the material."));
        tiled_->setEnabled(false);
        tools->addWidget(tiled_);
    } else {
        tiled_ = button(tr("Repeat"), "imageInspectorTiled", tr("Fill the canvas with repeats. The red outline marks the original tile."));
        tiled_->setCheckable(true);
    }
    auto *zoom = new QLabel(this);
    zoom->setObjectName(QStringLiteral("imageInspectorZoom"));
    zoom->setToolTip(tr("Current zoom relative to the original image pixels."));
    zoom->setAlignment(Qt::AlignCenter);
    zoom->setMinimumWidth(zoom->fontMetrics().horizontalAdvance("6400%") + 6);
    tools->addWidget(zoom);
    details_ = new QLabel(this);
    details_->setObjectName(QStringLiteral("imageInspectorDimensions"));
    details_->setTextFormat(Qt::PlainText);
    details_->setTextInteractionFlags(Qt::TextSelectableByMouse);
    details_->setAlignment(Qt::AlignRight | Qt::AlignVCenter);
    details_->setWordWrap(true);
    details_->setToolTip(tr("Decoded pixel dimensions and image format."));
    tools->addStretch();
    layout->addLayout(tools);

    view_ = new QStackedWidget(this);
    message_ = new QLabel(tr("No image selected."), view_);
    message_->setObjectName(QStringLiteral("imageInspectorStatus"));
    message_->setAlignment(Qt::AlignCenter);
    message_->setTextFormat(Qt::PlainText);
    message_->setWordWrap(true);
    message_->setMargin(12);
    view_->addWidget(message_);
    canvas_ = new TextureCanvas(view_);
    canvas_->setObjectName(QStringLiteral("imageInspectorCanvas"));
    canvas_->setAccessibleName(tr("Image preview"));
    canvas_->setToolTip(tr("Scroll to zoom, drag to pan, and double-click to fit the image."));
    canvas_->setEditingEnabled(false);
    if (mode == Mode::MaterialMap) {
        canvas_->setUvTransform({1, 1}, {});
    }
    auto *channels = new QHBoxLayout;
    channels->addWidget(canvas_->createChannelBar(this));
    channels->addWidget(details_, 1);
    layout->addLayout(channels);
    view_->addWidget(canvas_);
    layout->addWidget(view_, 1);
    connect(fit_, &QAbstractButton::clicked, canvas_, &TextureCanvas::fitImage);
    connect(actualSize_, &QAbstractButton::clicked, canvas_, &TextureCanvas::actualSize);
    connect(tiled_, &QAbstractButton::toggled, canvas_, &TextureCanvas::setTiled);
    connect(canvas_, &TextureCanvas::zoomChanged, zoom, [zoom](qreal percent) {
        zoom->setText(percent <= 0 ? QString{} : QString::number(percent, 'f', percent < 10 ? 1 : 0) + u'%');
    });
}

ImagePreview::~ImagePreview() {
    cancelLoad();
}

void ImagePreview::setUvTransform(const QPointF &scale, const QPointF &offset, qreal rotation) {
    canvas_->setUvTransform(scale, offset, rotation);
}

void ImagePreview::cancelLoad() {
    if (request_) {
        request_->disconnect(this);
        request_->cancel();
        request_->deleteLater();
        request_ = nullptr;
    }
}

void ImagePreview::setMessage(const QString &message) {
    cancelLoad();
    message_->setText(message);
    message_->setToolTip({});
    view_->setCurrentWidget(message_);
    canvas_->setImage({});
    details_->clear();
    for (auto *button : {fit_, actualSize_, tiled_}) {
        button->setEnabled(false);
    }
}

void ImagePreview::loadImage(const QString &project, const QString &resourcePath, const QImage &thumbnail) {
    setMessage(tr("Loading image…"));
    message_->setToolTip(resourcePath);
    auto job = std::make_shared<QPromise<QImage>>();
    request_ = new QFutureWatcher<QImage>(this);
    connect(request_, &QFutureWatcher<QImage>::finished, this, [this, resourcePath, thumbnail] {
        const QImage image = request_->result();
        request_->deleteLater();
        request_ = nullptr;
        if (!image.isNull()) {
            setImage(image, QFileInfo(resourcePath).suffix().toUpper());
        } else if (!thumbnail.isNull()) {
            setImage(thumbnail, tr("Thumbnail"));
        } else {
            message_->setText(tr("The project image is missing, unreadable or unsupported."));
        }
    });
    job->start();
    request_->setFuture(job->future());
    inspectionPool().start([job, project, resourcePath] {
        if (!job->isCanceled()) {
            const QString file = projectImagePath(project, resourcePath);
            job->addResult(file.isEmpty() ? QImage{} : ProjectImageReader::read(file));
        }
        job->finish();
    });
}

void ImagePreview::setImage(const QImage &image, const QString &format) {
    if (image.isNull()) {
        setMessage(tr("Image unavailable."));
        return;
    }
    const auto size = tr("%1 × %2 px").arg(image.width()).arg(image.height());
    present(image, format.isEmpty() ? size : tr("%1 · %2").arg(size, format));
}

void ImagePreview::present(const QImage &image, const QString &description) {
    cancelLoad();
    details_->setText(description);
    view_->setCurrentWidget(canvas_);
    canvas_->setImage(image);
    for (auto *button : {fit_, actualSize_, tiled_}) {
        button->setEnabled(true);
    }
    if (imageLoaded) {
        imageLoaded();
    }
}

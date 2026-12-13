#include "TextureCanvas.h"

#include <QFocusEvent>
#include <QKeyEvent>
#include <QKeySequence>
#include <QMouseEvent>
#include <QPainter>
#include <QPixmap>
#include <QResizeEvent>
#include <QWheelEvent>

#include <cmath>

namespace {

constexpr qreal fittedMargin = 14.0;
constexpr qreal minimumZoom = 0.00001;
constexpr qreal maximumZoom = 64.0;
constexpr qreal markScreenWidth = 3.5;

const QPixmap &checkerboard() {
    static const QPixmap tile = [] {
        QPixmap result(16, 16);
        result.fill(QColor(48, 48, 48));
        QPainter painter(&result);
        painter.fillRect(QRect(0, 0, 8, 8), QColor(65, 65, 65));
        painter.fillRect(QRect(8, 8, 8, 8), QColor(65, 65, 65));
        painter.end();
        return result;
    }();
    return tile;
}

bool clipSegment(QPointF &start, QPointF &end, const QRectF &bounds) {
    const QPointF delta = end - start;
    qreal enter = 0.0;
    qreal leave = 1.0;
    const auto clipAxis = [&enter, &leave](qreal position, qreal direction, qreal low, qreal high) {
        if (qFuzzyIsNull(direction)) {
            return position >= low && position <= high;
        }
        const qreal first = (low - position) / direction;
        const qreal last = (high - position) / direction;
        enter = qMax(enter, qMin(first, last));
        leave = qMin(leave, qMax(first, last));
        return enter <= leave;
    };
    if (!clipAxis(start.x(), delta.x(), bounds.left(), bounds.right()) ||
            !clipAxis(start.y(), delta.y(), bounds.top(), bounds.bottom())) {
        return false;
    }
    end = start + delta * leave;
    start += delta * enter;
    return true;
}

} // namespace

TextureCanvas::TextureCanvas(QWidget *parent)
    : QWidget(parent) {
    setMinimumSize(160, 140);
    setFocusPolicy(Qt::StrongFocus);
    setAccessibleName(tr("Texture canvas"));
}

void TextureCanvas::setImage(const QImage &image) {
    image_ = image;
    if (!image_.isNull() && image_.devicePixelRatio() != 1.0) {
        image_.setDevicePixelRatio(1.0);
    }
    resetInteraction();
    clearMarks();
    fitImage();
}

void TextureCanvas::setTiled(bool tiled) {
    if (tiled_ == tiled) {
        return;
    }
    finishMark();
    tiled_ = tiled;
    if (fitted_) {
        fitImage();
    } else {
        update();
    }
}

void TextureCanvas::setUvTransform(const QPointF &scale, const QPointF &offset, qreal rotation) {
    if (!materialMap_ || uvScale_ != scale || uvOffset_ != offset || uvRotation_ != rotation) {
        materialMap_ = true;
        uvScale_ = scale;
        uvOffset_ = offset;
        uvRotation_ = rotation;
        update();
    }
}

void TextureCanvas::setDrawing(bool drawing) {
    drawing_ = drawing;
    if (!drawing_) {
        finishMark();
    }
    updateCanvasCursor();
}

void TextureCanvas::setEditingEnabled(bool enabled) {
    editingEnabled_ = enabled;
    if (!editingEnabled_) {
        finishMark();
    }
    updateCanvasCursor();
}

QRectF TextureCanvas::sourceRect() const {
    return QRectF(QPointF(), QSizeF(image_.size()));
}

QRectF TextureCanvas::visibleSourceRect() const {
    // All visible copies are editable. A stroke on any copy maps back into the original tile.
    return tiled_ ? QRectF(sourcePosition(contentsRect().topLeft()), QSizeF(contentsRect().size()) / zoom_) : sourceRect();
}

void TextureCanvas::fitImage() {
    finishMark();
    fitted_ = true;
    actualSize_ = false;
    if (!image_.isNull()) {
        const QRectF view = QRectF(contentsRect()).adjusted(fittedMargin, fittedMargin, -fittedMargin, -fittedMargin);
        // Repeat starts with three tiles along the limiting axis. There is no limit on the drawn extent.
        const qreal copies = tiled_ ? 3.0 : 1.0;
        const qreal fit = qMin(view.width() / image_.width(), view.height() / image_.height()) / copies;
        zoom_ = qBound(minimumZoom, fit, maximumZoom);
        origin_ = view.center() - sourceRect().center() * zoom_;
    }
    emit zoomChanged(zoomPercent());
    update();
}

void TextureCanvas::actualSize() {
    if (image_.isNull()) {
        return;
    }
    finishMark();
    fitted_ = false;
    actualSize_ = true;
    // At 100% one source pixel occupies one screen pixel, including fractional Windows scaling.
    const qreal scale = devicePixelRatioF();
    zoom_ = 1.0 / scale;
    const QPointF pixels = QRectF(contentsRect()).center() * scale - sourceRect().center();
    origin_ = QPointF(pixels.toPoint()) / scale;
    emit zoomChanged(zoomPercent());
    update();
}

QPointF TextureCanvas::sourcePosition(const QPointF &position) const {
    return (position - origin_) / zoom_;
}

bool TextureCanvas::isMarking() const {
    return interaction_ == Interaction::MarkPending || interaction_ == Interaction::Mark;
}

void TextureCanvas::addMarkSegment(const QPointF &from, const QPointF &to) {
    QPointF start = sourcePosition(from);
    QPointF end = sourcePosition(to);
    if (!clipSegment(start, end, visibleSourceRect())) {
        return;
    }
    if (interaction_ == Interaction::MarkPending) {
        const QSize size = image_.size();
        const qreal maxWidth = qMax(1.0, qMin(size.width(), size.height()) / 8.0);
        markOffset_ = tiled_ ? QPointF(std::floor(start.x() / size.width()) * size.width(),
                std::floor(start.y() / size.height()) * size.height()) : QPointF();
        const QPointF anchor = start - markOffset_;
        strokes_.append(Stroke{QPainterPath(anchor), anchor, qBound(1.0, markScreenWidth / zoom_, maxWidth), tiled_});
        interaction_ = Interaction::Mark;
    }
    Stroke &stroke = strokes_.last();
    const QPointF point = start - markOffset_;
    if (stroke.path.currentPosition() != point) {
        stroke.path.moveTo(point);
    }
    stroke.path.lineTo(end - markOffset_);
    update();
}

void TextureCanvas::resetInteraction() {
    interaction_ = Interaction::None;
    heldButton_ = Qt::NoButton;
    updateCanvasCursor();
}

void TextureCanvas::finishMark() {
    if (!isMarking()) {
        return;
    }
    const bool added = interaction_ == Interaction::Mark;
    resetInteraction();
    if (added) {
        emit marksChanged(true);
    }
}

void TextureCanvas::undoMark() {
    if (!editingEnabled_ || strokes_.isEmpty()) {
        return;
    }
    if (isMarking()) {
        resetInteraction();
    }
    strokes_.removeLast();
    emit marksChanged(hasMarks());
    update();
}

void TextureCanvas::clearMarks() {
    if (strokes_.isEmpty()) {
        return;
    }
    if (isMarking()) {
        resetInteraction();
    }
    strokes_.clear();
    emit marksChanged(false);
    update();
}

QImage TextureCanvas::annotatedImage() const {
    if (image_.isNull() || !hasMarks()) {
        return image_;
    }
    QImage result = image_.convertToFormat(image_.depth() > 32 ? QImage::Format_RGBA64_Premultiplied :
            QImage::Format_ARGB32_Premultiplied);
    result.setDevicePixelRatio(1.0);
    QPainter painter(&result);
    paintMarks(painter, sourceRect());
    painter.end();
    return result;
}

void TextureCanvas::paintMarks(QPainter &painter, const QRectF &bounds) const {
    if (strokes_.isEmpty()) {
        return;
    }
    const QColor outline(52, 16, 12, 225);
    const QColor ink(255, 91, 67);
    painter.save();
    painter.setRenderHint(QPainter::Antialiasing);
    painter.setClipRect(bounds, Qt::IntersectClip);
    const QRectF tile = sourceRect();
    for (const Stroke &stroke : strokes_) {
        const qreal outlineWidth = stroke.width * 1.58;
        const qreal radius = outlineWidth / 2.0;
        const bool point = stroke.path.isEmpty();
        const QRectF pathBounds = point ? QRectF(stroke.start, QSizeF(0.0, 0.0)) : stroke.path.boundingRect();
        QRectF area = pathBounds.adjusted(-radius, -radius, radius, radius);
        if (!stroke.wraps) {
            area = area.intersected(tile);
        }
        const int firstColumn = int(std::ceil((bounds.left() - area.right()) / tile.width()));
        const int lastColumn = int(std::floor((bounds.right() - area.left()) / tile.width()));
        const int firstRow = int(std::ceil((bounds.top() - area.bottom()) / tile.height()));
        const int lastRow = int(std::floor((bounds.bottom() - area.top()) / tile.height()));
        for (int row = firstRow; row <= lastRow; ++row) {
            for (int column = firstColumn; column <= lastColumn; ++column) {
                painter.save();
                painter.translate(column * tile.width(), row * tile.height());
                if (!stroke.wraps) {
                    painter.setClipRect(tile, Qt::IntersectClip);
                }
                if (point) {
                    painter.setPen(Qt::NoPen);
                    painter.setBrush(outline);
                    painter.drawEllipse(stroke.start, radius, radius);
                    painter.setBrush(ink);
                    painter.drawEllipse(stroke.start, stroke.width / 2.0, stroke.width / 2.0);
                } else {
                    painter.setBrush(Qt::NoBrush);
                    painter.setPen(QPen(outline, outlineWidth, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
                    painter.drawPath(stroke.path);
                    painter.setPen(QPen(ink, stroke.width, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
                    painter.drawPath(stroke.path);
                }
                painter.restore();
            }
        }
    }
    painter.restore();
}

void TextureCanvas::paintEvent(QPaintEvent *) {
    QPainter painter(this);
    painter.fillRect(rect(), palette().base());
    if (image_.isNull()) {
        painter.setPen(palette().color(QPalette::Disabled, QPalette::Text));
        painter.drawText(rect(), Qt::AlignCenter, tr("No texture loaded"));
        return;
    }
    painter.setClipRect(contentsRect());
    const QRectF tile(origin_, QSizeF(image_.size()) * zoom_);
    if (image_.hasAlphaChannel()) {
        painter.drawTiledPixmap(tiled_ ? QRectF(contentsRect()) : tile, checkerboard());
    }

    // A texture brush repeats into the clipped viewport in one draw even when zoomed far out.
    const auto repeat = [&](const QImage &pattern) {
        QBrush brush(pattern);
        QTransform transform;
        transform.translate(origin_.x(), origin_.y());
        transform.scale(tile.width() / pattern.width(), tile.height() / pattern.height());
        brush.setTransform(transform);
        painter.fillRect(contentsRect(), brush);
    };
    if (materialMap_) {
        // The fixed UV frame is independent of viewport pan/zoom. Invert
        // UV = rotate(input * scale, -rotation) + offset to place source pixels.
        const auto fraction = [](qreal value) { return value - std::floor(value); };
        QPointF shift(fraction(uvOffset_.x()), fraction(uvOffset_.y()));
        auto scale = uvScale_;
        auto map = image_;
        if (uvRotation_ != 0) {
            // A rotated line cannot be represented by the single row/column
            // below. Keep the inverse defined within a sub-texel footprint.
            if (scale.x() == 0) {
                scale.setX(1e-9);
            }
            if (scale.y() == 0) {
                scale.setY(1e-9);
            }
        } else if (scale.x() == 0 || scale.y() == 0) {
            // A zero axis samples one column or row, not an inverse of zero.
            QRect sample = image_.rect();
            if (scale.x() == 0) {
                sample.setX(int(shift.x() * map.width()));
                sample.setWidth(1);
                scale.setX(1);
            }
            if (scale.y() == 0) {
                sample.setY(int(shift.y() * map.height()));
                sample.setHeight(1);
                scale.setY(1);
            }
            map = image_.copy(sample);
        }
        QTransform transform;
        transform.translate(origin_.x(), origin_.y());
        transform.scale(tile.width() / scale.x(), tile.height() / scale.y());
        transform.rotateRadians(uvRotation_);
        transform.translate(-shift.x(), -shift.y());
        transform.scale(1.0 / map.width(), 1.0 / map.height());
        QBrush brush(map);
        brush.setTransform(transform);
        painter.fillRect(tiled_ ? QRectF(contentsRect()) : tile, brush);
    } else if (tiled_) {
        repeat(image_);
    } else {
        painter.drawImage(tile, image_, sourceRect());
    }
    if (hasMarks()) {
        if (tiled_ && qMin(tile.width(), tile.height()) < 96.0) {
            // Rasterize the guide once at small scales instead of drawing thousands of paths per frame.
            const QSize pixels = (tile.size() * devicePixelRatioF()).toSize().boundedTo(QSize(2048, 2048)).expandedTo(QSize(1, 1));
            QImage guide(pixels, QImage::Format_ARGB32_Premultiplied);
            guide.fill(Qt::transparent);
            QPainter pen(&guide);
            pen.scale(qreal(pixels.width()) / image_.width(), qreal(pixels.height()) / image_.height());
            paintMarks(pen, sourceRect());
            pen.end();
            repeat(guide);
        } else {
            painter.save();
            painter.translate(origin_);
            painter.scale(zoom_, zoom_);
            paintMarks(painter, visibleSourceRect());
            painter.restore();
        }
    }
    if (tiled_ && !materialMap_) {
        // This frame is a display aid only and never enters clean or annotated references.
        painter.setBrush(Qt::NoBrush);
        painter.setPen(QPen(QColor(231, 30, 36), 2.0));
        painter.drawRect(tile);
    }
}

bool TextureCanvas::event(QEvent *event) {
#if QT_VERSION >= QT_VERSION_CHECK(6, 6, 0)
    if (event->type() == QEvent::DevicePixelRatioChange) {
        if (actualSize_) {
            actualSize();
        } else {
            emit zoomChanged(zoomPercent());
        }
    }
#endif
    return QWidget::event(event);
}

void TextureCanvas::resizeEvent(QResizeEvent *event) {
    QWidget::resizeEvent(event);
    if (fitted_) {
        fitImage();
    } else if (event->oldSize().isValid()) {
        origin_ += QPointF(event->size().width() - event->oldSize().width(), event->size().height() - event->oldSize().height()) / 2.0;
        update();
    }
}

void TextureCanvas::wheelEvent(QWheelEvent *event) {
    if (image_.isNull() || interaction_ != Interaction::None) {
        event->ignore();
        return;
    }
    const qreal wheelSteps = event->angleDelta().y() != 0 ? event->angleDelta().y() / 120.0 : event->pixelDelta().y() / 100.0;
    if (qFuzzyIsNull(wheelSteps)) {
        event->ignore();
        return;
    }
    const QPointF point = sourcePosition(event->position());
    const qreal minScale = qMax(minimumZoom, qMin(zoom_, 8.0 / qMin(image_.width(), image_.height())));
    zoom_ = qBound(minScale, zoom_ * std::pow(1.22, wheelSteps), maximumZoom);
    origin_ = event->position() - point * zoom_;
    fitted_ = false;
    actualSize_ = false;
    emit zoomChanged(zoomPercent());
    update();
    event->accept();
}

void TextureCanvas::mousePressEvent(QMouseEvent *event) {
    if (image_.isNull() || interaction_ != Interaction::None ||
            (event->button() != Qt::LeftButton && event->button() != Qt::MiddleButton)) {
        QWidget::mousePressEvent(event);
        return;
    }
    setFocus(Qt::MouseFocusReason);
    lastPointer_ = event->position();
    if (event->button() == Qt::MiddleButton || spaceHeld_ || !drawing_ || !editingEnabled_) {
        interaction_ = Interaction::Pan;
    } else {
        interaction_ = Interaction::MarkPending;
        addMarkSegment(lastPointer_, lastPointer_);
    }
    heldButton_ = event->button();
    updateCanvasCursor();
    event->accept();
}

void TextureCanvas::mouseMoveEvent(QMouseEvent *event) {
    if (interaction_ == Interaction::Pan) {
        origin_ += event->position() - lastPointer_;
        fitted_ = false;
    } else if (isMarking()) {
        addMarkSegment(lastPointer_, event->position());
    } else {
        QWidget::mouseMoveEvent(event);
        return;
    }
    lastPointer_ = event->position();
    update();
    event->accept();
}

void TextureCanvas::mouseReleaseEvent(QMouseEvent *event) {
    if (event->button() != heldButton_ || interaction_ == Interaction::None) {
        QWidget::mouseReleaseEvent(event);
        return;
    }
    if (isMarking()) {
        addMarkSegment(lastPointer_, event->position());
        finishMark();
    } else {
        resetInteraction();
    }
    event->accept();
}

void TextureCanvas::mouseDoubleClickEvent(QMouseEvent *event) {
    if (event->button() == Qt::LeftButton && (!drawing_ || !editingEnabled_) && !image_.isNull()) {
        resetInteraction();
        fitImage();
        event->accept();
    } else {
        mousePressEvent(event);
    }
}

void TextureCanvas::keyPressEvent(QKeyEvent *event) {
    if (event->matches(QKeySequence::Undo)) {
        undoMark();
        event->accept();
    } else if (event->key() == Qt::Key_Space && !image_.isNull()) {
        spaceHeld_ = true;
        updateCanvasCursor();
        event->accept();
    } else {
        QWidget::keyPressEvent(event);
    }
}

void TextureCanvas::keyReleaseEvent(QKeyEvent *event) {
    if (event->key() == Qt::Key_Space && spaceHeld_) {
        if (!event->isAutoRepeat()) {
            spaceHeld_ = false;
            updateCanvasCursor();
        }
        event->accept();
    } else {
        QWidget::keyReleaseEvent(event);
    }
}

void TextureCanvas::focusOutEvent(QFocusEvent *event) {
    spaceHeld_ = false;
    updateCanvasCursor();
    QWidget::focusOutEvent(event);
}

void TextureCanvas::updateCanvasCursor() {
    if (image_.isNull()) {
        unsetCursor();
    } else if (interaction_ == Interaction::Pan) {
        setCursor(Qt::ClosedHandCursor);
    } else if (drawing_ && editingEnabled_ && !spaceHeld_) {
        setCursor(Qt::CrossCursor);
    } else {
        setCursor(Qt::OpenHandCursor);
    }
}

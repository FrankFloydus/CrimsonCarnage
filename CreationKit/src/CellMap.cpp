#include "CellMap.h"

#include <QKeyEvent>
#include <QMouseEvent>
#include <QPainter>
#include <QWheelEvent>

#include <cmath>
#include <utility>

CellMap::CellMap(QWidget *parent) : QWidget(parent) {
    setObjectName(QStringLiteral("terrainCellMap"));
    setMinimumSize(205, 175);
    setFocusPolicy(Qt::StrongFocus);
    setMouseTracking(true);
    setAccessibleName(tr("Terrain cell map"));
    setToolTip(tr("Click or drag a rectangle to select cells. Shift-click toggles a cell. "
                  "Shift-drag adds and Alt-drag removes. Ctrl+A selects all, Ctrl+I inverts and Esc clears.\n"
                  "Press F to frame the selection. Double-click or press Enter to open the current cell. "
                  "Wheel to zoom, drag with the middle button to pan or press Home to fit. X increases right and Z down."));
}

void CellMap::setGrid(const QSize &cells, int regionSize, const QImage &relief, const QHash<QPoint, int> &rows,
                      const QHash<QPoint, QString> &names, bool resetView) {
    resetView |= cells != cells_;
    cells_ = cells;
    regionSize_ = regionSize;
    rows_ = rows;
    names_ = names;
    relief_ = relief;
    selection_ = {};
    hover_ = {-1, -1};
    dragging_ = panning_ = false;
    unsetCursor();
    if (resetView) {
        fitMap();
    }
    update();
}

qreal CellMap::pitch() const {
    return zoom_ * qMin((width() - 12.0) / qMax(1, cells_.width()), (height() - 12.0) / qMax(1, cells_.height()));
}

QPointF CellMap::topLeft() const {
    return QPointF(width() * 0.5, height() * 0.5) + pan_ - QPointF(cells_.width(), cells_.height()) * (pitch() * 0.5);
}

QPoint CellMap::cellAt(const QPointF &position) const {
    const auto index = (position - topLeft()) / pitch();
    return {qFloor(index.x()), qFloor(index.y())};
}

void CellMap::limitPan() {
    const auto span = pitch();
    const auto x = qMax(0.0, (cells_.width() * span - width() + 12.0) / 2);
    const auto z = qMax(0.0, (cells_.height() * span - height() + 12.0) / 2);
    pan_ = {qBound(-x, pan_.x(), x), qBound(-z, pan_.y(), z)};
}

void CellMap::fitMap() {
    zoom_ = 1.0;
    pan_ = {};
    update();
}

void CellMap::setSelection(const CellSelection &selection, bool reveal) {
    dragging_ = false;
    selection_ = selection;
    const auto index = selection.current;
    const auto centre = topLeft() + (QPointF(index) + QPointF(0.5, 0.5)) * pitch();
    if (reveal && rows_.contains(index) && !rect().contains(centre.toPoint())) {
        pan_ += QPointF(rect().center()) - centre;
        limitPan();
    }
    update();
}

QRect CellMap::dragBounds() const {
    const auto end = cellAt(last_);
    return QRect(QPoint(qMin(anchor_.x(), end.x()), qMin(anchor_.y(), end.y())),
                 QPoint(qMax(anchor_.x(), end.x()), qMax(anchor_.y(), end.y())))
            .intersected(QRect(QPoint(), cells_));
}

bool CellMap::selectedAt(const QPoint &index, const QRect &bounds) const {
    const bool selected = selection_.cells.contains(index);
    if (!dragging_) {
        return selected;
    }
    const bool inside = bounds.contains(index);
    if (modifiers_.testFlag(Qt::AltModifier)) {
        return selected && !inside;
    }
    if (modifiers_.testFlag(Qt::ShiftModifier) || modifiers_.testFlag(Qt::ControlModifier)) {
        return inside && anchor_ == cellAt(last_) ? !selected : selected || inside;
    }
    return inside;
}

void CellMap::paintEvent(QPaintEvent *) {
    QPainter painter(this);
    painter.fillRect(rect(), palette().alternateBase());
    if (cells_.isEmpty() || rows_.isEmpty()) {
        painter.drawText(rect(), Qt::AlignCenter, tr("No cells to display"));
        return;
    }
    const auto step = pitch();
    const QRectF map(topLeft(), QSizeF(cells_) * step);
    if (!relief_.isNull()) {
        painter.setRenderHint(QPainter::SmoothPixmapTransform);
        painter.drawImage(map, relief_);
    } else {
        painter.fillRect(map, QColor(136, 148, 127));
    }

    const auto topCell = cellAt({});
    const auto bottomCell = cellAt({qreal(width()), qreal(height())});
    const QPoint first(qMax(0, topCell.x()), qMax(0, topCell.y()));
    const QPoint end(qMin(cells_.width(), bottomCell.x() + 1), qMin(cells_.height(), bottomCell.y() + 1));
    const auto drawLine = [&](int n, QPointF a, QPointF b) {
        const bool major = regionSize_ > 1 && n % regionSize_ == 0;
        if (major || step >= 4) {
            painter.setPen(major ? QColor(20, 32, 38, 205) : QColor(17, 26, 29, 100));
            painter.drawLine(a, b);
        }
    };
    for (int x = first.x(); x <= end.x(); ++x) {
        const qreal left = map.left() + x * step;
        drawLine(x, {left, map.top()}, {left, map.bottom()});
    }
    for (int z = first.y(); z <= end.y(); ++z) {
        const qreal top = map.top() + z * step;
        drawLine(z, {map.left(), top}, {map.right(), top});
    }
    const auto drag = dragging_ ? dragBounds() : QRect();
    const QFontMetrics metrics = painter.fontMetrics();
    for (int z = first.y(); z < end.y(); ++z) {
        for (int x = first.x(); x < end.x(); ++x) {
            const QPoint index(x, z);
            const QRectF tile(map.topLeft() + QPointF(index) * step, QSizeF(step, step));
            if (!rows_.contains(index)) {
                painter.fillRect(tile, QColor(30, 30, 30, 165));
                continue;
            }
            if (selectedAt(index, drag)) {
                painter.fillRect(tile, QColor(251, 182, 38, 125));
            }
            if (index == hover_) {
                painter.fillRect(tile, QColor(255, 255, 255, 48));
            }
            if (step < 52) {
                continue;
            }
            const auto label = names_.value(index, tr("%1, %2").arg(x).arg(z));
            const auto text = metrics.elidedText(label, Qt::ElideRight, qFloor(step) - 6);
            const auto bounds = metrics.boundingRect(text);
            QRectF badge(0, 0, bounds.width() + 6, metrics.height() + 2);
            badge.moveCenter(tile.center());
            painter.fillRect(badge, QColor(24, 35, 40, 145));
            painter.setPen(Qt::white);
            painter.drawText(badge, Qt::AlignCenter, text);
        }
    }
    if (dragging_ && !drag.isEmpty()) {
        const QRectF outline(map.topLeft() + QPointF(drag.topLeft()) * step, QSizeF(drag.size()) * step);
        painter.setPen(QPen(modifiers_.testFlag(Qt::AltModifier) ? QColor(255, 115, 93) : QColor(255, 222, 106), 2));
        painter.drawRect(outline);
    } else if (rows_.contains(selection_.current)) {
        const QRectF highlight(map.topLeft() + QPointF(selection_.current) * step, QSizeF(step, step));
        painter.setPen(QPen(QColor(48, 36, 12, 208), 4));
        painter.drawRect(highlight);
        painter.setPen(QPen(QColor(255, 222, 106), 2));
        painter.drawRect(highlight);
    }
    if (rows_.contains(hover_)) {
        const QString label = tr("X %1   Z %2   %3").arg(hover_.x()).arg(hover_.y()).arg(names_.value(hover_)).trimmed();
        const QString text = metrics.elidedText(label, Qt::ElideRight, width() - 22);
        QRect badge(5, height() - metrics.height() - 9, metrics.horizontalAdvance(text) + 10, metrics.height() + 4);
        if (badge.contains(last_.toPoint())) {
            badge.moveTop(5);
        }
        painter.fillRect(badge, QColor(24, 35, 40, 220));
        painter.setPen(Qt::white);
        painter.drawText(badge, Qt::AlignCenter, text);
    }
}

void CellMap::pick(const QPoint &index, bool open) {
    if (choose && rows_.contains(index)) {
        choose(rows_.value(index), open);
    }
}

void CellMap::mousePressEvent(QMouseEvent *event) {
    if (dragging_ || panning_) {
        return;
    }
    last_ = event->position();
    if (event->button() == Qt::MiddleButton) {
        panning_ = true;
        setCursor(Qt::ClosedHandCursor);
    } else if (event->button() == Qt::LeftButton) {
        anchor_ = cellAt(last_);
        modifiers_ = event->modifiers();
        dragging_ = !rows_.isEmpty();
        update();
    } else if (event->button() == Qt::RightButton && context) {
        const int row = rows_.value(cellAt(last_), -1);
        if (row >= 0) {
            context(row, event->globalPosition().toPoint());
        }
    }
}

void CellMap::mouseMoveEvent(QMouseEvent *event) {
    if (panning_) {
        pan_ += event->position() - last_;
        limitPan();
    }
    last_ = event->position();
    hover_ = cellAt(last_);
    update();
}

void CellMap::mouseReleaseEvent(QMouseEvent *event) {
    if (event->button() == Qt::MiddleButton) {
        panning_ = false;
        unsetCursor();
    } else if (event->button() == Qt::LeftButton && dragging_) {
        last_ = event->position();
        const auto end = cellAt(last_);
        const auto bounds = dragBounds();
        // Preview only the visible cells during a drag. Commit the whole gesture once.
        if (changeSelection && !bounds.isEmpty() && (end != anchor_ || rows_.contains(end))) {
            CellSelection next;
            for (auto it = rows_.cbegin(); it != rows_.cend(); ++it) {
                if (selectedAt(it.key(), bounds)) {
                    next.cells.insert(it.key());
                }
            }
            next.current = next.cells.contains(end) ? end : selection_.current;
            dragging_ = false;
            changeSelection(std::move(next));
        }
        dragging_ = false;
        update();
    }
}

void CellMap::mouseDoubleClickEvent(QMouseEvent *event) {
    if (event->button() == Qt::LeftButton) {
        dragging_ = false;
        pick(cellAt(event->position()), true);
    }
}

void CellMap::wheelEvent(QWheelEvent *event) {
    if (cells_.isEmpty()) {
        return;
    }
    const auto anchor = (event->position() - topLeft()) / pitch();
    zoom_ = qBound(1.0, zoom_ * std::pow(1.25, event->angleDelta().y() / 120.0), 256.0);
    pan_ += event->position() - topLeft() - anchor * pitch();
    limitPan();
    hover_ = cellAt(event->position());
    update();
    event->accept();
}

void CellMap::leaveEvent(QEvent *) {
    hover_ = {-1, -1};
    update();
}

void CellMap::keyPressEvent(QKeyEvent *event) {
    const auto current = selection_.current;
    switch (event->key()) {
    case Qt::Key_Up:    pick(current + QPoint(0, -1), false); break;
    case Qt::Key_Down:  pick(current + QPoint(0, 1), false); break;
    case Qt::Key_Left:  pick(current + QPoint(-1, 0), false); break;
    case Qt::Key_Right: pick(current + QPoint(1, 0), false); break;
    case Qt::Key_Enter:
    case Qt::Key_Return: pick(current, true); break;
    case Qt::Key_Home: fitMap(); break;
    default: QWidget::keyPressEvent(event); break;
    }
}

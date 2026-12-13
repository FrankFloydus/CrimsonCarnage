#include "RegionMap.h"

#include <QApplication>
#include <QKeyEvent>
#include <QLineF>
#include <QMouseEvent>
#include <QPainter>
#include <QWheelEvent>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <utility>

namespace {
constexpr int maxVertices = 512;
constexpr double coordinateLimit = 1000000.0;
constexpr double minEdge = 0.01;
constexpr double handleRadius = 8.0;
constexpr double snapDistance = 6.0; // logical screen pixels, independent of map zoom
constexpr double minZoom = 0.2;
constexpr double maxZoom = 256.0;
const QColor gold(255, 219, 131);
const QColor ink(26, 34, 41, 214);

QColor contrast(const QColor &color) {
    return qGray(color.rgb()) < 112 ? QColor(252, 252, 252, 230) : ink;
}

bool inRange(const QPointF &point) {
    return qAbs(point.x()) <= coordinateLimit && qAbs(point.y()) <= coordinateLimit;
}

QPolygonF decodePoints(const QJsonArray &values) {
    QPolygonF points;
    for (const auto &value : values) {
        const auto pair = value.toArray();
        if (pair.size() != 2 || !pair.at(0).isDouble() || !pair.at(1).isDouble() || points.size() >= maxVertices) {
            return {};
        }
        points.append(QPointF(pair.at(0).toDouble(), pair.at(1).toDouble()));
    }
    return points;
}

QPointF projected(const QPointF &point, const QLineF &edge) {
    const auto delta = edge.p2() - edge.p1();
    const double squared = QPointF::dotProduct(delta, delta);
    const double t = squared > 0 ? qBound(0.0, QPointF::dotProduct(point - edge.p1(), delta) / squared, 1.0) : 0.0;
    return edge.pointAt(t);
}

bool nearEdge(const QPointF &point, const QLineF &edge) {
    return QLineF(point, projected(point, edge)).length() < minEdge;
}

// Match the region store's 1 cm clearance, including overlapping collinear segments.
// Run once on Finish. The bridge validates the final records again when saved.
bool simpleBoundary(const QPolygonF &points) {
    const int count = points.size();
    if (count < 3 || count > maxVertices) {
        return false;
    }
    for (int i = 0; i < count; ++i) {
        const QLineF edge(points[i], points[(i + 1) % count]);
        const QLineF next(edge.p2(), points[(i + 2) % count]);
        if (!inRange(edge.p1()) || edge.length() < minEdge || nearEdge(next.p2(), edge) || nearEdge(edge.p1(), next)) {
            return false;
        }
        for (int j = i + 2; j < count - (i == 0 ? 1 : 0); ++j) {
            const QLineF other(points[j], points[(j + 1) % count]);
            if (edge.intersects(other) == QLineF::BoundedIntersection
                    || nearEdge(edge.p1(), other) || nearEdge(edge.p2(), other)
                    || nearEdge(other.p1(), edge) || nearEdge(other.p2(), edge)) {
                return false;
            }
        }
    }
    return true;
}

QString ownerId(const QString &areaId) {
    const auto slash = areaId.lastIndexOf('/');
    return slash < 0 ? areaId : areaId.left(slash);
}

QPainterPath outerEdge(QPainterPath area, const QPolygonF &points, double metres) {
    if (area.isEmpty()) {
        area.addPolygon(points);
        area.closeSubpath();
    }
    QPainterPathStroker band;
    band.setWidth(2.0 * metres);
    band.setJoinStyle(Qt::RoundJoin);
    return area.united(band.createStroke(area));
}

void drawBadge(QPainter &painter, const QPointF &centre, const QString &text, const QColor &colour) {
    const auto metrics = painter.fontMetrics();
    QRectF badge(0, 0, metrics.horizontalAdvance(text) + 10, metrics.height() + 4);
    badge.moveCenter(centre);
    painter.fillRect(badge, ink);
    painter.setPen(colour);
    painter.drawText(badge, Qt::AlignCenter, text);
}
} // namespace

RegionMap::RegionMap(QWidget *parent) : QWidget(parent) {
    setFocusPolicy(Qt::StrongFocus);
    setMouseTracking(true);
    setAccessibleName(tr("Region map"));
    setAttribute(Qt::WA_OpaquePaintEvent);
}

QColor RegionMap::defaultColor(const QString &id) {
    // Keep an older record's colour independent of sort order and Qt hash seed.
    quint32 hash = 2166136261u;
    for (QChar ch : id) {
        hash = (hash ^ ch.unicode()) * 16777619u;
    }
    return QColor::fromHsv(int(hash % 360), 172, 235).toRgb();
}

bool RegionMap::setGrid(const QJsonObject &grid, bool resetView) {
    const auto origin = grid.value("origin").toArray();
    const auto extent = grid.value("extent").toArray();
    const QRectF bounds(origin.at(0).toDouble(), origin.at(1).toDouble(),
                        extent.at(0).toDouble(), extent.at(1).toDouble());
    const int size = grid.value("cell_size").toInt();
    resetView |= bounds != world_ || size != cellSize_;
    cellSize_ = size;
    partitionSize_ = grid.value("region_size").toInt();
    world_ = origin.size() == 2 && size > 0 && bounds.isValid() && inRange(bounds.topLeft())
            && inRange(bounds.bottomRight()) ? bounds : QRectF();
    relief_ = {};
    missingCells_ = {};
    if (resetView || world_.isEmpty()) {
        cancelBrushStroke();
        clearBrushPreview();
        cancelDraft();
        endGesture();
        fitMap();
    }
    if (world_.isEmpty()) {
        regions_.clear();
        update();
        return false;
    }
    const auto png = QByteArray::fromBase64(grid.value("map_png").toString().toLatin1());
    if (!png.isEmpty()) {
        relief_.loadFromData(png, "PNG");
    }
    const auto authored = grid.value("authored_cells").toArray();
    const int columns = qCeil(world_.width() / size);
    const int rows = qCeil(world_.height() / size);
    if (!authored.isEmpty() && qint64(columns) * rows > authored.size() && columns <= 2048 && rows <= 2048) {
        missingCells_ = QImage(columns, rows, QImage::Format_ARGB32_Premultiplied);
        missingCells_.fill(QColor(48, 57, 59, 155));
        for (const auto &entry : authored) {
            const auto cell = entry.toArray();
            const QPoint index(cell.at(0).toInt(), cell.at(1).toInt());
            if (missingCells_.valid(index)) {
                missingCells_.setPixel(index, 0);
            }
        }
    }
    update();
    return true;
}

void RegionMap::setRegions(const QJsonArray &records, const QString &selectedId) {
    selectedId_ = selectedId;
    brushColor_ = defaultColor(selectedId_);
    const auto previous = std::exchange(regions_, {});
    regions_.reserve(records.size());
    for (const auto &value : records) {
        const auto record = value.toObject();
        Region region;
        region.id = record.value("id").toString();
        region.areaIndex = record.value("area_index").toInt(-1);
        region.points = decodePoints(record.value("points").toArray());
        region.bounds = region.points.boundingRect();
        region.label = record.value("name").toString(region.id);
        region.priority = record.value("priority").toInt();
        region.enabled = record.value("enabled").toBool(true);
        const auto color = record.value("color").toString();
        region.fill = color.size() == 7 && color.startsWith('#') ? QColor::fromString(color) : QColor();
        if (!region.fill.isValid()) {
            region.fill = defaultColor(region.areaIndex >= 0 ? ownerId(region.id) : region.id);
        }
        region.falloff = qMax(0.0, record.value("falloff").toDouble());
        if (region.id == selectedId) {
            brushColor_ = region.fill;
        }
        regions_.append(region);
    }
    std::stable_sort(regions_.begin(), regions_.end(), [](const Region &a, const Region &b) {
        return a.priority < b.priority;
    });
    bool hasFalloff = false;
    for (int first = 0; first < regions_.size();) {
        // areaRecords emits each owner's areas together at the same priority.
        const auto owner = ownerId(regions_[first].id);
        int end = first + 1;
        while (end < regions_.size() && ownerId(regions_[end].id) == owner) {
            ++end;
        }
        bool reuse = end <= previous.size() && (end == previous.size() || ownerId(previous[end].id) != owner);
        for (int i = first; i < end; ++i) {
            regions_[i].leader = i;
            reuse = reuse && previous[i].id == regions_[i].id && previous[i].areaIndex == regions_[i].areaIndex
                    && previous[i].points == regions_[i].points;
        }
        if (reuse) {
            for (int i = first; i < end; ++i) {
                regions_[i].leader = previous[i].leader;
                regions_[i].joined = previous[i].joined;
                regions_[i].labelAnchors = previous[i].labelAnchors;
            }
        } else if (end > first + 1) {
            groupAreas(first, end);
        }
        for (int i = first; i < end; ++i) {
            if (regions_[i].id != selectedId_) {
                continue;
            }
            const int leader = regions_[i].leader;
            auto &part = regions_[leader];
            part.active = true;
            hasFalloff = part.falloff > 0 && part.points.size() >= 3;
            if (hasFalloff && (!reuse || !previous[leader].active || previous[leader].falloff != part.falloff)) {
                falloff_ = outerEdge(part.joined, part.points, part.falloff);
            }
            break;
        }
        first = end;
    }
    if (!hasFalloff) {
        falloff_ = {};
    }
    update();
}

void RegionMap::groupAreas(int first, int end) {
    // A logical area may contain disjoint islands. Explicitly separate areas
    // stay separate even if their edges touch. Older records lack this key,
    // so only those use the collinear span test to hide technical seams.
    QHash<int, int> logical;
    struct Span { double from, to; int index; };
    QHash<QPair<qint64, qint64>, QList<Span>> lines;
    const auto leader = [this](int i) {
        while (i != regions_[i].leader) {
            i = regions_[i].leader;
        }
        return i;
    };
    for (int i = first; i < end; ++i) {
        const auto &part = regions_.at(i);
        const auto &points = part.points;
        if (points.size() < 3) {
            continue;
        }
        if (part.areaIndex >= 0) {
            const auto group = logical.constFind(part.areaIndex);
            if (group == logical.cend()) {
                logical.insert(part.areaIndex, i);
            } else {
                regions_[i].leader = group.value();
            }
            continue;
        }
        // Most multi-area records consist of isolated islands. Skip their
        // vertices entirely unless another area can touch this one's bounds.
        const QRectF nearby = part.bounds.adjusted(-minEdge, -minEdge, minEdge, minEdge);
        if (std::none_of(regions_.cbegin() + first, regions_.cbegin() + end,
                [&](const Region &other) { return &other != &part && nearby.intersects(other.bounds); })) {
            continue;
        }
        for (int j = 0; j < points.size(); ++j) {
            auto a = points.at(j);
            auto b = points.at((j + 1) % points.size());
            const auto delta = b - a;
            const bool vertical = qAbs(delta.y()) > qAbs(delta.x());
            if (vertical) {
                a = a.transposed();
                b = b.transposed();
            }
            if (a.x() > b.x()) {
                std::swap(a, b);
            }
            if (b.x() - a.x() < minEdge * 0.5) {
                continue;
            }
            const double slope = (b.y() - a.y()) / (b.x() - a.x());
            const double offset = a.y() - slope * a.x();
            // The low bit records the dominant axis. Quantize below the
            // store's centimetre clearance to absorb roundoff on split edges.
            auto &spans = lines[{qRound64(slope * 1e8) * 2 + vertical, qRound64(offset * 1e5)}];
            for (const auto &other : std::as_const(spans)) {
                if (qMin(b.x(), other.to) > qMax(a.x(), other.from)) {
                    const int u = leader(i), v = leader(other.index);
                    regions_[qMax(u, v)].leader = qMin(u, v);
                }
            }
            spans.append({a.x(), b.x(), i});
        }
    }
    const auto append = [](QPainterPath &path, const QPolygonF &points) {
        // Normalize winding so overlapping areas remain filled, while real
        // gaps between the pieces (the erased holes) stay transparent.
        double winding = 0;
        for (int j = 0; j < points.size(); ++j) {
            const auto &a = points.at(j);
            const auto &b = points.at((j + 1) % points.size());
            winding += a.x() * b.y() - b.x() * a.y();
        }
        QPainterPath ring;
        ring.addPolygon(points);
        ring.closeSubpath();
        path.addPath(winding < 0 ? ring.toReversed() : ring);
    };
    for (int i = first; i < end; ++i) {
        const int root = regions_[i].leader = leader(i);
        if (i == root) {
            continue;
        }
        auto &group = regions_[root];
        auto &path = group.joined;
        if (path.isEmpty()) {
            path.setFillRule(Qt::WindingFill);
            append(path, group.points);
            group.labelAnchors.append(group.bounds.center());
        }
        append(path, regions_[i].points);
        group.labelAnchors.append(regions_[i].bounds.center());
    }
    for (int i = first; i < end; ++i) {
        if (!regions_[i].joined.isEmpty()) {
            regions_[i].joined = regions_[i].joined.simplified();
        }
    }
}

double RegionMap::pixelsPerMetre() const {
    if (world_.isEmpty()) {
        return 1.0;
    }
    return zoom_ * qMin(qMax(1, width() - 48) / world_.width(), qMax(1, height() - 48) / world_.height());
}

QPointF RegionMap::worldToScreen(const QPointF &point) const {
    return QRectF(rect()).center() + (point - centre_) * pixelsPerMetre();
}

QPointF RegionMap::screenToWorld(const QPointF &pixel) const {
    return centre_ + (pixel - QRectF(rect()).center()) / pixelsPerMetre();
}

void RegionMap::fitMap() {
    zoom_ = 1.0;
    centre_ = world_.center();
    update();
}

void RegionMap::focusRegion(const QString &id) {
    for (const auto &region : regions_) {
        if (region.id == id && region.points.size() >= 3) {
            const auto box = region.points.boundingRect();
            centre_ = box.center();
            const double scale = qMin(width() / qMax(minEdge, box.width()), height() / qMax(minEdge, box.height()));
            zoom_ = qBound(minZoom, 0.72 * scale * zoom_ / pixelsPerMetre(), maxZoom);
            update();
            return;
        }
    }
}

void RegionMap::paintTerrain(QPainter &painter) const {
    const QRectF map(worldToScreen(world_.topLeft()), worldToScreen(world_.bottomRight()));
    painter.save();
    const QRectF visible = map.intersected(QRectF(rect()));
    painter.setClipRect(visible);
    painter.fillRect(visible, QColor(151, 166, 133));
    const double step = cellSize_ * pixelsPerMetre();
    const int columns = qCeil(world_.width() / cellSize_);
    const int rows = qCeil(world_.height() / cellSize_);
    const QRectF raster(map.topLeft(), QSizeF(columns, rows) * step);
    // Clip the source as well, so zooming deep into a large map never hands
    // the raster paint engine a destination hundreds of thousands of pixels wide.
    const auto drawRaster = [&](const QImage &image, bool smooth) {
        if (image.isNull() || visible.isEmpty()) {
            return;
        }
        const double sx = image.width() / raster.width();
        const double sy = image.height() / raster.height();
        const QRectF source((visible.left() - raster.left()) * sx, (visible.top() - raster.top()) * sy,
                            visible.width() * sx, visible.height() * sy);
        painter.setRenderHint(QPainter::SmoothPixmapTransform, smooth);
        painter.drawImage(visible, image, source);
    };
    drawRaster(relief_, true);
    drawRaster(missingCells_, false);

    const int stride = qMax(1, qCeil(12.0 / step));
    const auto penFor = [&](int i) {
        return partitionSize_ > 1 && i % partitionSize_ == 0 ? QColor(29, 43, 46, 148) : QColor(29, 43, 46, 71);
    };
    for (int i = 0; i < columns; i += stride) {
        const double x = map.left() + i * step;
        if (x >= 0 && x < width()) {
            painter.setPen(penFor(i));
            painter.drawLine(QPointF(x, map.top()), QPointF(x, map.bottom()));
        }
    }
    for (int i = 0; i < rows; i += stride) {
        const double y = map.top() + i * step;
        if (y >= 0 && y < height()) {
            painter.setPen(penFor(i));
            painter.drawLine(QPointF(map.left(), y), QPointF(map.right(), y));
        }
    }
    painter.restore();
    painter.setPen(QColor(48, 64, 59));
    painter.drawRect(map);
}

void RegionMap::paintRegions(QPainter &painter) const {
    painter.setRenderHint(QPainter::Antialiasing);
    QTransform transform;
    const auto origin = worldToScreen({});
    transform.translate(origin.x(), origin.y());
    transform.scale(pixelsPerMetre(), pixelsPerMetre());

    QColor draftColor = defaultColor(draftId_);
    for (int i = 0; i < regions_.size(); ++i) {
        const auto &region = regions_.at(i);
        if (region.id == draftId_) {
            draftColor = region.fill;
            continue;
        }
        if (region.points.size() < 3 || (!isDrawing() && region.leader != i)) {
            continue;
        }
        const bool joined = !isDrawing() && !region.joined.isEmpty();
        const bool active = !isDrawing() && region.active;
        const auto outline = region.fill;
        const auto border = contrast(outline);
        if (active && !falloff_.isEmpty()) {
            const auto edge = transform.map(falloff_);
            painter.save();
            painter.setClipRect(transform.mapRect(world_), Qt::IntersectClip);
            painter.strokePath(edge, QPen(border, 3.0, Qt::DashLine));
            QPen dash(outline, 1.5, Qt::DashLine);
            dash.setDashPattern({8, 4});
            painter.strokePath(edge, dash);
            painter.restore();
        }
        const auto bounds = transform.mapRect(joined ? region.joined.boundingRect() : region.bounds);
        if (!bounds.intersects(rect())) {
            continue;
        }
        const auto polygon = joined ? QPolygonF() : transform.map(region.points);
        const auto shape = joined ? transform.map(region.joined) : QPainterPath();
        const auto draw = [&] {
            if (joined) {
                painter.drawPath(shape);
            } else {
                painter.drawPolygon(polygon);
            }
        };
        QColor fill = region.fill;
        fill.setAlpha(region.enabled ? (active ? 100 : 75) : 32);
        painter.save();
        painter.setClipRect(transform.mapRect(world_), Qt::IntersectClip);
        painter.setBrush(fill);
        painter.setPen(QPen(border, active ? 6.0 : 3.5));
        draw();
        painter.restore();
        painter.setBrush(Qt::NoBrush);
        painter.setPen(QPen(outline, active ? 3.5 : 1.5, region.enabled ? Qt::SolidLine : Qt::DashLine));
        draw();
        auto title = region.label;
        if (joined && region.areaIndex < 0) {
            const auto suffix = title.lastIndexOf(QStringLiteral(" · "));
            if (suffix > 0) {
                title.truncate(suffix);
            }
        }
        auto anchor = transform.map(region.bounds.center());
        if (joined && region.areaIndex >= 0) {
            // A single badge follows an island that is still in view when
            // zooming in, rather than landing in the empty gap between them.
            for (const auto &candidate : region.labelAnchors) {
                anchor = transform.map(candidate);
                if (rect().contains(anchor.toPoint())) {
                    break;
                }
            }
        }
        const auto label = painter.fontMetrics().elidedText(title, Qt::ElideRight, qMax(40, width() - 24));
        drawBadge(painter, anchor, label, active ? gold : Qt::white);
    }

    if (!isDrawing() || draft_.isEmpty()) {
        return;
    }
    const auto points = transform.map(draft_);
    const auto border = contrast(draftColor);
    const int hovered = panButton_ == Qt::NoButton && rect().contains(cursor_.toPoint()) ? handleAt(cursor_) : -1;
    painter.setPen(QPen(border, 5.0));
    if (closed_) {
        QColor fill = draftColor;
        fill.setAlpha(70);
        painter.setBrush(fill);
        painter.drawPolygon(points);
        painter.setBrush(Qt::NoBrush);
        painter.setPen(QPen(draftColor, 3.0));
        painter.drawPolygon(points);
    } else {
        painter.drawPolyline(points);
        painter.setPen(QPen(draftColor, 3.0));
        painter.drawPolyline(points);
        if (moving_ < 0 && panButton_ == Qt::NoButton && rect().contains(cursor_.toPoint())) {
            const auto tip = hovered == 0 && points.size() >= 3 ? points.first() : worldToScreen(draftPoint(cursor_));
            painter.setPen(QPen(border, 3.0, Qt::DashLine));
            painter.drawLine(points.last(), tip);
            QPen guide(draftColor, 1.5, Qt::DashLine);
            guide.setDashPattern({8, 4});
            painter.setPen(guide);
            painter.drawLine(points.last(), tip);
        }
    }
    if (closed_ && hovered < 0 && moving_ < 0 && panButton_ == Qt::NoButton && rect().contains(cursor_.toPoint())) {
        const int edge = edgeAt(cursor_);
        if (edge >= 0) {
            const auto p = projected(cursor_, QLineF(points[edge], points[(edge + 1) % points.size()]));
            painter.setBrush(ink);
            painter.setPen(QPen(gold, 1.5));
            painter.drawEllipse(p, 7.0, 7.0);
            painter.drawLine(p - QPointF(3, 0), p + QPointF(3, 0));
            painter.drawLine(p - QPointF(0, 3), p + QPointF(0, 3));
        }
    }
    for (int i = 0; i < points.size(); ++i) {
        const bool current = i == moving_ || i == vertex_;
        const double radius = i == hovered || current ? 7.0 : i == 0 ? 6.0 : 5.0;
        painter.setBrush(current ? gold : Qt::white);
        painter.setPen(QPen(ink, 2.0));
        painter.drawEllipse(points[i], radius, radius);
        painter.setBrush(draftColor);
        painter.setPen(Qt::NoPen);
        painter.drawEllipse(points[i], radius - 3.0, radius - 3.0);
    }
}

void RegionMap::paintBrush(QPainter &painter) const {
    if ((!brush_ || isDrawing()) && pendingStrokes_.isEmpty()) {
        return;
    }
    const QColor subtract(250, 96, 91);
    const double scale = pixelsPerMetre();
    const auto origin = worldToScreen({});
    const QTransform transform(scale, 0, 0, scale, origin.x(), origin.y());
    painter.save();
    painter.setClipRect(transform.mapRect(world_), Qt::IntersectClip);
    painter.setWorldTransform(transform);
    const auto preview = [&](const Stroke &stroke) {
        QColor color = stroke.erase ? subtract : stroke.color;
        color.setAlpha(145);
        const double diameter = qMax(1.0 / scale, stroke.radius * 2);
        painter.setPen(QPen(color, diameter, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
        if (stroke.points.size() == 1) {
            painter.drawPoint(stroke.points.first());
        } else {
            painter.drawPolyline(stroke.points);
        }
    };
    for (const auto &stroke : pendingStrokes_) {
        preview(stroke);
    }
    if (brushDragging()) {
        preview(stroke_);
    }
    painter.restore();
    if (!brush_ || isDrawing() || panButton_ != Qt::NoButton || !rect().contains(cursor_.toPoint())
            || !world_.contains(screenToWorld(cursor_))) {
        return;
    }
    const bool erase = brushDragging() ? stroke_.erase : erase_;
    const auto color = erase ? subtract : brushColor_;
    const double metres = brushDragging() ? stroke_.radius : brushRadius_;
    const double radius = metres * scale;
    painter.setBrush(Qt::NoBrush);
    painter.setPen(QPen(contrast(color), 4));
    painter.drawEllipse(cursor_, radius, radius);
    painter.setPen(QPen(color, 2));
    painter.drawEllipse(cursor_, radius, radius);
    const auto text = tr("%1 %2 m").arg(erase ? tr("Erase") : tr("Paint")).arg(metres, 0, 'g', 4);
    const double half = painter.fontMetrics().horizontalAdvance(text) / 2.0 + 8;
    const double x = cursor_.x() + half * 2 + 16 <= width() ? cursor_.x() + half + 16 : cursor_.x() - half - 16;
    drawBadge(painter, {x, cursor_.y() > 36 ? cursor_.y() - 20 : cursor_.y() + 20}, text, Qt::white);
}

void RegionMap::paintScale(QPainter &painter) const {
    const double scale = pixelsPerMetre();
    const double step = std::pow(10.0, std::floor(std::log10(100 / scale)));
    const double length = qRound(100 / scale / step) * step;
    const QPointF base(14, height() - 13);
    const auto label = tr("%1 m").arg(length, 0, 'g', 4);
    const auto metrics = painter.fontMetrics();
    const double span = length * scale;
    painter.fillRect(QRectF(7, height() - metrics.height() - 23, qMax(span, double(metrics.horizontalAdvance(label))) + 15,
                            metrics.height() + 17), ink);
    painter.setPen(QPen(Qt::white, 2));
    painter.drawLine(base, base + QPointF(span, 0));
    painter.drawText(base - QPointF(0, 6), label);
    if (rect().contains(cursor_.toPoint())) {
        const int handle = isDrawing() ? (moving_ >= 0 ? moving_ : handleAt(cursor_)) : -1;
        const auto point = handle >= 0 ? draft_[handle] : isDrawing() && !closed_ ? draftPoint(cursor_) : screenToWorld(cursor_);
        const auto text = tr("X %1 m   Z %2 m").arg(point.x(), 0, 'f', 1).arg(point.y(), 0, 'f', 1);
        drawBadge(painter, {width() - metrics.horizontalAdvance(text) * 0.5 - 14, height() - metrics.height() * 0.5 - 10},
                  text, Qt::white);
    }
}

void RegionMap::paintEvent(QPaintEvent *) {
    QPainter painter(this);
    painter.fillRect(rect(), palette().alternateBase());
    if (world_.isEmpty()) {
        painter.setPen(palette().text().color());
        painter.drawText(rect(), Qt::AlignCenter, tr("No terrain grid available"));
        return;
    }
    paintTerrain(painter);
    paintRegions(painter);
    paintDiagnostics(painter);
    paintBrush(painter);
    if (!isDrawing() && !brushDragging()) {
        paintScale(painter);
    }
}

void RegionMap::limitPan() {
    // At least the centre of the view stays on the terrain, even after a fast drag.
    centre_.setX(qBound(world_.left(), centre_.x(), world_.right()));
    centre_.setY(qBound(world_.top(), centre_.y(), world_.bottom()));
}

void RegionMap::endGesture() {
    const bool movedVertex = moving_ >= 0;
    panButton_ = Qt::NoButton;
    dragged_ = false;
    moving_ = -1;
    setCursor(isDrawing() || brush_ ? Qt::CrossCursor : Qt::ArrowCursor);
    if (movedVertex) {
        recordDraft();
    }
}

void RegionMap::reportDraft() const {
    if (statusChanged) {
        if (closed_) {
            statusChanged(tr("Drag a vertex, click an edge to add one, or press Delete to remove the selected vertex. Alt bypasses edge snapping."));
        } else if (draft_.size() == maxVertices) {
            statusChanged(tr("512 vertices reached. Finish the boundary or undo a point."));
        } else {
            statusChanged(tr("Vertices %1. Click to add, drag a vertex to move it. Double-click, right-click or press Enter to finish.").arg(draft_.size()));
        }
    }
}

void RegionMap::beginDraft(const QString &id, const QJsonArray &points) {
    if (world_.isEmpty() || id.isEmpty()) {
        return;
    }
    cancelBrushStroke();
    endGesture();
    draftId_ = id;
    original_ = draft_ = decodePoints(points);
    closed_ = draft_.size() >= 3;
    vertex_ = -1;
    history_.clear();
    historyIndex_ = -1;
    setCursor(Qt::CrossCursor);
    setFocus(Qt::OtherFocusReason);
    recordDraft();
}

void RegionMap::clearDraft() {
    if (!isDrawing()) {
        return;
    }
    endGesture();
    draft_.clear();
    closed_ = false;
    vertex_ = -1;
    recordDraft();
}

void RegionMap::cancelDraft() {
    if (!isDrawing()) {
        return;
    }
    draftId_.clear();
    original_.clear();
    draft_.clear();
    history_.clear();
    historyIndex_ = moving_ = vertex_ = -1;
    closed_ = false;
    endGesture();
    update();
    if (draftChanged) {
        draftChanged();
    }
}

void RegionMap::recordDraft() {
    // Keep one implicitly shared snapshot per operation, including one per
    // completed drag regardless of the number of mouse moves received.
    if (historyIndex_ >= 0 && history_[historyIndex_].points == draft_ && history_[historyIndex_].closed == closed_) {
        return;
    }
    history_.resize(historyIndex_ + 1);
    history_.append({draft_, closed_, vertex_});
    if (history_.size() > maxVertices + 1) {
        history_.removeFirst();
    }
    historyIndex_ = history_.size() - 1;
    reportDraft();
    update();
    if (draftChanged) {
        draftChanged();
    }
}

void RegionMap::restoreDraft(int index) {
    const auto &version = history_.at(index);
    historyIndex_ = index;
    draft_ = version.points;
    closed_ = version.closed;
    vertex_ = version.vertex;
    reportDraft();
    update();
    if (draftChanged) {
        draftChanged();
    }
}

void RegionMap::undoPoint() {
    endGesture();
    if (canUndoPoint()) {
        restoreDraft(historyIndex_ - 1);
    }
}

void RegionMap::redoPoint() {
    endGesture();
    if (canRedoPoint()) {
        restoreDraft(historyIndex_ + 1);
    }
}

QJsonArray RegionMap::fitToTerrain(const QJsonArray &group) const {
    QPainterPath terrain;
    terrain.addRect(world_);
    QJsonArray result;
    for (const auto &part : group) {
        const auto polygon = decodePoints(part.toArray());
        if (world_.contains(polygon.boundingRect())) {
            result.append(part);
            continue;
        }
        QPainterPath path;
        path.addPolygon(polygon);
        path.closeSubpath();
        const auto pieces = path.intersected(terrain).toSubpathPolygons();
        if (pieces.isEmpty()) return {};
        for (auto piece : pieces) {
            if (piece.isClosed()) piece.removeLast();
            if (!simpleBoundary(piece)) return {};
            QJsonArray points;
            for (const auto &p : std::as_const(piece)) points.append(QJsonArray{p.x(),p.y()});
            result.append(points);
        }
    }
    return result;
}

void RegionMap::finishDraft() {
    if (!isDrawing()) {
        return;
    }
    endGesture();
    if (!simpleBoundary(draft_)) {
        if (statusChanged) {
            statusChanged(tr("Draw at least three distinct points without crossing or overlapping edges."));
        }
        return;
    }
    QJsonArray points;
    for (const auto &point : std::as_const(draft_)) {
        points.append(QJsonArray{point.x(), point.y()});
    }
    cancelDraft();
    if (finished) {
        finished(points);
    }
}

void RegionMap::addVertex(QPointF point, int index) {
    if (draft_.size() >= maxVertices || !inRange(point)
            || (!draft_.isEmpty() && QLineF(point, draft_.last()).length() < minEdge)) {
        return;
    }
    if (index >= 0) {
        draft_.insert(index, point);
        vertex_ = moving_ = index;
        setCursor(Qt::ClosedHandCursor);
        update();
    } else {
        draft_.append(point);
        vertex_ = draft_.size() - 1;
        recordDraft();
    }
}

int RegionMap::handleAt(const QPointF &position) const {
    int hit = -1;
    double nearest = handleRadius;
    for (int i = 0; i < draft_.size(); ++i) {
        const auto distance = QLineF(worldToScreen(draft_[i]), position).length();
        if (distance <= nearest) {
            nearest = distance;
            hit = i;
        }
    }
    return hit;
}

int RegionMap::edgeAt(const QPointF &position) const {
    if (!closed_ || draft_.size() >= maxVertices) {
        return -1;
    }
    int hit = -1;
    double nearest = snapDistance;
    for (int i = 0; i < draft_.size(); ++i) {
        const QLineF edge(worldToScreen(draft_[i]), worldToScreen(draft_[(i + 1) % draft_.size()]));
        const auto distance = QLineF(position, projected(position, edge)).length();
        if (distance <= nearest) {
            hit = i;
            nearest = distance;
        }
    }
    return hit;
}

QPointF RegionMap::draftPoint(const QPointF &position) const {
    auto point = screenToWorld(position);
    point.setX(qBound(world_.left(),point.x(),world_.right()));
    point.setY(qBound(world_.top(),point.y(),world_.bottom()));
    if (precision_) {
        return point;
    }
    const double tolerance = snapDistance / pixelsPerMetre();
    const auto snap = [tolerance](double value, double minimum, double maximum) {
        const double edge = qAbs(value - minimum) < qAbs(value - maximum) ? minimum : maximum;
        return qAbs(value - edge) <= tolerance ? edge : value;
    };
    return {snap(point.x(), world_.left(), world_.right()), snap(point.y(), world_.top(), world_.bottom())};
}

void RegionMap::setBrush(bool active, double radius) {
    radius = qBound(0.1, radius, 128.0);
    if (brush_ == active && brushRadius_ == radius) {
        return;
    }
    brush_ = active;
    brushRadius_ = radius;
    if (!active) {
        cancelBrushStroke();
        erase_ = false;
    }
    if (!isDrawing() && panButton_ == Qt::NoButton) {
        setCursor(active ? Qt::CrossCursor : Qt::ArrowCursor);
    }
    update();
}

void RegionMap::cancelBrushStroke() {
    stroke_ = {};
    update();
}

void RegionMap::clearBrushPreview() {
    pendingStrokes_.clear();
    update();
}

QString RegionMap::sampleRegion(const QPointF &point) const {
    // Same priority, transition and 8-bit contribution as the 3D overlay.
    QString hit;
    int remaining = 255;
    int strongest = 0;
    for (auto it = regions_.crbegin(); it != regions_.crend(); ++it) {
        const auto &points = it->points;
        const double fade = it->falloff;
        if (!it->enabled || points.size() < 3 || !it->bounds.adjusted(-fade, -fade, fade, fade).contains(point)) {
            continue;
        }
        int contribution = remaining;
        if (!points.containsPoint(point, Qt::OddEvenFill)) {
            double distance = coordinateLimit * 4;
            for (int i = 0; i < points.size(); ++i) {
                const QLineF edge(points.at(i), points.at((i + 1) % points.size()));
                const double length = QLineF(point, projected(point, edge)).length();
                if (length < 1e-7) {
                    distance = 0;
                    break;
                }
                distance = qMin(distance, length);
            }
            if (distance >= fade && distance > 0) {
                continue;
            }
            const double t = fade > 0 ? distance / fade : 0;
            contribution = qRound(remaining * (1 - t * t * (3 - 2 * t)));
        }
        if (contribution > strongest) {
            strongest = contribution;
            hit = it->id;
        }
        remaining -= contribution;
        if (remaining <= strongest) {
            break;
        }
    }
    return hit;
}

void RegionMap::appendBrushPoint(const QPointF &position, bool final) {
    auto point = screenToWorld(position);
    point.setX(qBound(world_.left(),point.x(),world_.right()));
    point.setY(qBound(world_.top(),point.y(),world_.bottom()));
    // The shared brush sweeps a capsule between samples, even across a fast drag.
    const double distance = QLineF(point, stroke_.points.last()).length();
    if (distance > 0 && (final || distance * pixelsPerMetre() >= 1.5)) {
        stroke_.points.append(point);
    }
}

void RegionMap::finishBrushStroke() {
    auto stroke = std::exchange(stroke_, {});
    if (painted) {
        QJsonArray path;
        for (const auto &point : std::as_const(stroke.points)) {
            path.append(QJsonArray{point.x(), point.y()});
        }
        // The worker can acknowledge earlier strokes during the next drag.
        // Keep submitted previews separate from the current, cancellable path.
        pendingStrokes_.append(stroke);
        painted(path, stroke.radius, stroke.erase);
    }
    update();
}

void RegionMap::mousePressEvent(QMouseEvent *event) {
    if (cornerPicked && !brush_ && !isDrawing() && event->button() == Qt::LeftButton && event->modifiers() == Qt::ShiftModifier) {
        double best = 12.0;
        QPointF nearest;
        const auto points = cornerPoints();
        for (const auto &point : points) {
            const double distance = QLineF(worldToScreen(point),event->position()).length();
            if (distance < best) {
                best = distance;
                nearest = point;
            }
        }
        if (!points.isEmpty()) {
            if (best < 12.0) cornerPicked(nearest);
            return;
        }
    }
    if (inspecting_ && !brush_ && !isDrawing() && event->button() == Qt::LeftButton && !event->modifiers()) {
        pinned_ = true;
        inspectAt(screenToWorld(event->position()));
        if (pinChanged) pinChanged();
        return;
    }
    if (world_.isEmpty()) {
        return;
    }
    setFocus(Qt::MouseFocusReason);
    cursor_ = event->position();
    precision_ = event->modifiers().testFlag(Qt::AltModifier);
    erase_ = event->modifiers().testFlag(Qt::ShiftModifier);
    if (brushDragging()) {
        return;
    }
    const auto point = screenToWorld(cursor_);
    if (!isDrawing() && event->button() == Qt::RightButton && event->modifiers() == Qt::ControlModifier) {
        const auto hit = sampleRegion(point);
        if (picked && !hit.isEmpty()) {
            picked(hit);
        }
        return;
    }
    if (event->button() == Qt::MiddleButton || event->button() == Qt::RightButton) {
        endGesture();
        pressedAt_ = cursor_;
        panButton_ = event->button();
        setCursor(Qt::ClosedHandCursor);
        return;
    }
    if (event->button() != Qt::LeftButton || panButton_ != Qt::NoButton) {
        return;
    }
    if (!isDrawing()) {
        if (brush_) {
            if (world_.contains(point) && !precision_ && !event->modifiers().testFlag(Qt::ControlModifier)) {
                stroke_ = {QPolygonF{point}, brushRadius_, erase_, brushColor_};
                update();
            }
            return;
        }
        QString hit;
        for (auto it = regions_.crbegin(); it != regions_.crend(); ++it) {
            if (it->points.size() >= 3 && it->points.containsPoint(point, Qt::OddEvenFill)) {
                hit = it->id;
                break;
            }
        }
        if (selected) {
            selected(hit);
        }
        return;
    }
    pressedAt_ = cursor_;
    vertex_ = moving_ = handleAt(cursor_);
    if (moving_ >= 0) {
        setCursor(Qt::ClosedHandCursor);
        update();
    } else if (!closed_) {
        addVertex(draftPoint(cursor_));
    } else {
        const int edge = edgeAt(cursor_);
        if (edge >= 0) {
            const auto next = projected(point, QLineF(draft_[edge], draft_[(edge + 1) % draft_.size()]));
            if (world_.contains(next)) addVertex(next, edge + 1);
        }
        update();
    }
}

void RegionMap::mouseDoubleClickEvent(QMouseEvent *event) {
    if (isDrawing() && event->button() == Qt::LeftButton && panButton_ == Qt::NoButton) {
        // Qt normally sends a press and release for the first click. Some
        // synthetic double-clicks arrive alone, so accept their vertex too.
        if (!closed_ && handleAt(event->position()) < 0) {
            precision_ = event->modifiers().testFlag(Qt::AltModifier);
            addVertex(draftPoint(event->position()));
        }
        finishDraft();
    } else {
        mousePressEvent(event);
    }
}

void RegionMap::moveGesture(const QPointF &position, Qt::KeyboardModifiers modifiers) {
    precision_ = modifiers.testFlag(Qt::AltModifier);
    erase_ = modifiers.testFlag(Qt::ShiftModifier);
    if (panButton_ != Qt::NoButton) {
        // A right click closes the polygon. Only a deliberate drag pans it.
        if (dragged_ || panButton_ == Qt::MiddleButton || !isDrawing()
                || (position - pressedAt_).manhattanLength() >= QApplication::startDragDistance()) {
            centre_ -= (position - (dragged_ ? cursor_ : pressedAt_)) / pixelsPerMetre();
            limitPan();
            dragged_ = true;
        }
    } else if (brushDragging()) {
        appendBrushPoint(position, false);
    } else if (moving_ >= 0) {
        if (dragged_ || (position - pressedAt_).manhattanLength() >= 3.0) {
            const auto point = draftPoint(position);
            if (inRange(point)) {
                draft_[moving_] = point;
            }
            dragged_ = true;
        }
    } else if (isDrawing()) {
        const int handle = handleAt(position);
        const bool close = !closed_ && handle == 0 && draft_.size() >= 3;
        const auto shape = close ? Qt::PointingHandCursor : handle >= 0 ? Qt::OpenHandCursor : Qt::CrossCursor;
        if (cursor().shape() != shape) {
            setCursor(shape);
        }
    }
    cursor_ = position;
    update();
}

void RegionMap::mouseMoveEvent(QMouseEvent *event) {
    if (!pinned_ && !diagnostics_.isEmpty() && !event->buttons() && !brush_ && !isDrawing())
        inspectAt(screenToWorld(event->position()));
    if ((panButton_ != Qt::NoButton && !event->buttons().testFlag(panButton_))
            || (moving_ >= 0 && !event->buttons().testFlag(Qt::LeftButton))) {
        endGesture();
    }
    if (brushDragging() && !event->buttons().testFlag(Qt::LeftButton)) {
        cancelBrushStroke();
    }
    moveGesture(event->position(), event->modifiers());
}

void RegionMap::mouseReleaseEvent(QMouseEvent *event) {
    if (brushDragging() && event->button() == Qt::LeftButton) {
        cursor_ = event->position();
        appendBrushPoint(cursor_, true);
        finishBrushStroke();
        return;
    }
    if (event->button() == panButton_ || (panButton_ == Qt::NoButton && event->button() == Qt::LeftButton)) {
        // The last motion can be coalesced with the release by the platform.
        if (event->position() != cursor_ || (moving_ >= 0 && dragged_)) {
            moveGesture(event->position(), event->modifiers());
        }
        const bool finish = isDrawing() && !dragged_ && (panButton_ == Qt::RightButton
                || (!closed_ && moving_ == 0 && draft_.size() >= 3));
        endGesture();
        if (finish) {
            finishDraft();
        }
        update();
    }
}

void RegionMap::wheelEvent(QWheelEvent *event) {
    if (world_.isEmpty()) {
        return;
    }
    cursor_ = event->position();
    const auto mods = event->modifiers();
    if (brush_ && !isDrawing() && !(mods & (Qt::AltModifier | Qt::MetaModifier))
            && (mods & (Qt::ControlModifier | Qt::ShiftModifier))) {
        if (!brushDragging() && brushCommand && event->angleDelta().y()) {
            const bool increasing = event->angleDelta().y() > 0;
            if (mods.testFlag(Qt::ControlModifier)) {
                brushCommand(increasing ? QStringLiteral("falloff_up") : QStringLiteral("falloff_down"));
            } else {
                brushCommand(increasing ? QStringLiteral("radius_up") : QStringLiteral("radius_down"));
            }
        }
        event->accept();
        update();
        return;
    }
    const auto fixed = screenToWorld(cursor_);
    zoom_ = qBound(minZoom, zoom_ * std::pow(1.2, event->angleDelta().y() / 120.0), maxZoom);
    centre_ += fixed - screenToWorld(cursor_);
    limitPan();
    event->accept();
    update();
}

void RegionMap::keyPressEvent(QKeyEvent *event) {
    if (event->key() == Qt::Key_Escape && pinned_ && !isDrawing() && !brushDragging()) {
        pinned_ = false;
        if (pinChanged) pinChanged();
        update();
        return;
    }
    if (event->key() == Qt::Key_Escape && brushDragging()) {
        cancelBrushStroke();
    } else if (event->key() == Qt::Key_Delete && isDrawing() && vertex_ >= 0 && moving_ < 0) {
        if (!closed_ || draft_.size() > 3) {
            draft_.removeAt(vertex_);
            vertex_ = -1;
            recordDraft();
        } else if (statusChanged) {
            statusChanged(tr("A closed boundary needs at least three vertices."));
        }
    } else if (event->key() == Qt::Key_Shift && brush_ && !isDrawing()) {
        erase_ = true;
        update();
    } else if (event->key() == Qt::Key_Alt && isDrawing()) {
        precision_ = true;
        update();
    } else if (event->key() == Qt::Key_Home) {
        fitMap();
    } else {
        QWidget::keyPressEvent(event);
    }
}

void RegionMap::keyReleaseEvent(QKeyEvent *event) {
    if (event->key() == Qt::Key_Shift) {
        erase_ = false;
        update();
    } else if (event->key() == Qt::Key_Alt) {
        precision_ = false;
        update();
    } else {
        QWidget::keyReleaseEvent(event);
    }
}

void RegionMap::leaveEvent(QEvent *) {
    if (!pinned_ && inspected && !diagnostics_.isEmpty()) inspected({});
    if (panButton_ == Qt::NoButton) {
        cursor_ = {-1, -1};
    }
    update();
}

void RegionMap::focusOutEvent(QFocusEvent *event) {
    cancelBrushStroke();
    precision_ = erase_ = false;
    endGesture();
    QWidget::focusOutEvent(event);
}

void RegionMap::setInspect(bool active) {
    inspecting_ = active;
    if (!active && pinned_) { pinned_ = false; if (pinChanged) pinChanged(); }
    update();
}

void RegionMap::setDiagnostics(const QJsonArray &parts, const QString &view, double opacity) {
    diagnostics_.clear();
    diagnosticView_ = view;
    opacity_ = opacity;
    QList<QRgb> ramp;
    for (int i = 0; i < 256; ++i)
        ramp.append(qRgb(69 + 186 * i / 255, 31 + 181 * i / 255, 145 - 114 * i / 255));
    for (const auto &part : parts) {
        const auto row = part.toObject();
        const auto b = row["bounds"].toArray();
        const auto data = QByteArray::fromBase64(row["values"].toString().toLatin1());
        const int w = row["w"].toInt(), h = row["h"].toInt();
        if (w <= 0 || h <= 0 || w > 384 || h > 384 || data.size() != w*h || b.size() != 4) continue;
        QImage field = QImage(reinterpret_cast<const uchar *>(data.constData()), w,h,w,QImage::Format_Indexed8).copy();
        field.setColorTable(ramp);
        Diagnostic d{QRectF(b[0].toDouble(),b[1].toDouble(),b[2].toDouble(),b[3].toDouble()),
            field,row["points"].toArray(),row["reach"].toDouble(),row["child"].toBool(),row["truncated"].toBool(),
            row["guide"].toObject(), {}, {}, {}, {}, {}};
        const auto floats = [&](const char *key) {
            const auto payload = QByteArray::fromBase64(d.guide.value(key).toString().toLatin1());
            QList<float> values;
            if (!payload.isEmpty() && payload.size() % sizeof(float) == 0 && payload.size() <= 256 * 1024) {
                values.resize(payload.size() / sizeof(float));
                std::memcpy(values.data(), payload.constData(), payload.size());
            }
            return values;
        };
        const auto lines = [&](const char *key) {
            const auto coords = floats(key);
            QList<QLineF> out;
            for (int i = 0; i + 3 < coords.size(); i += 4)
                out.append(QLineF(coords[i],coords[i+1],coords[i+2],coords[i+3]));
            return out;
        };
        d.refs = lines("refs");
        d.outline = lines("outline");
        d.start = lines("start_lines");
        d.end = lines("end_lines");
        d.samples = floats("samples");
        diagnostics_.append(std::move(d));
    }
    if (view.isEmpty()) pinned_ = false;
    if (pinned_) inspectAt(probe_);
    update();
}

void RegionMap::inspectAt(QPointF world) {
    probe_ = world;
    if (!inspected) return;
    QString text = tr("X %1  Z %2 m · ").arg(world.x(),0,'f',2).arg(world.y(),0,'f',2);
    for (const auto &d : diagnostics_) {
        if (!d.bounds.contains(world)) continue;
        double best = 1e20;
        QJsonArray nearest;
        for (const auto &v : d.markers) {
            const auto m = v.toArray();
            const double dist = QLineF(world,QPointF(m[0].toDouble(),m[1].toDouble())).length();
            if (dist < best) { best = dist; nearest = m; }
        }
        const auto p = world - d.bounds.topLeft();
        const int x = qBound(0,int(p.x()/d.bounds.width()*d.field.width()),d.field.width()-1);
        const int y = qBound(0,int(p.y()/d.bounds.height()*d.field.height()),d.field.height()-1);
        if (!d.child) text += tr("%1% · ").arg(qRound(d.field.pixelIndex(x,y)*100./255));
        if (!nearest.isEmpty() && best <= qMax(nearest[2].toDouble(),6./pixelsPerMetre()))
            text += tr("%1 · radius %2 m").arg(nearest[3].toString()).arg(nearest[2].toDouble(),0,'f',2);
        else if (!nearest.isEmpty())
            text += tr("Nearest %1candidate %2 m").arg(d.truncated ? tr("sampled ") : QString()).arg(best,0,'f',2);
        else if (d.child) text += tr("No sampled parent");
        inspected(text);
        update();
        return;
    }
    inspected(text + tr("No samples"));
    update();
}

void RegionMap::paintDiagnostics(QPainter &painter) const {
    painter.save();
    painter.setRenderHint(QPainter::Antialiasing);
    for (const auto &d : diagnostics_) {
        if (!d.child || diagnosticView_ == "result") {
            painter.setOpacity(opacity_);
            painter.drawImage(QRectF(worldToScreen(d.bounds.topLeft()),worldToScreen(d.bounds.bottomRight())),d.field);
            painter.setOpacity(1);
        }
        QPointF parent;
        double best = 1e20;
        if (d.child) {
            for (const auto &v : d.markers) {
                const auto m = v.toArray();
                const QPointF at(m[5].toDouble(),m[6].toDouble());
                const double dist = QLineF(at,pinned_ ? probe_ : centre_).length();
                if (dist < best) { parent = at; best = dist; }
            }
            if (best == 1e20) continue;
            painter.setPen(QPen(Qt::cyan,2,Qt::DashLine));
            const double r = d.reach*pixelsPerMetre();
            painter.drawEllipse(worldToScreen(parent),r,r);
            painter.drawEllipse(worldToScreen(parent),4,4);
        }
        for (const auto &v : d.markers) {
            const auto m = v.toArray();
            const bool accepted = m[3].toString() == "Accepted";
            if (!accepted && diagnosticView_ == "result") continue;
            const auto at = worldToScreen({m[0].toDouble(),m[1].toDouble()});
            const double radius = m[2].toDouble()*pixelsPerMetre();
            const bool sample = d.child && parent == QPointF(m[5].toDouble(),m[6].toDouble());
            QColor color = accepted ? QColor(50,245,245) : QColor(255,154,90);
            if (d.child && diagnosticView_ != "result")
                color = QColor::fromRgb(d.field.color(qBound(0,qRound(255*m[diagnosticView_ == "selected" ? 7 : 4].toDouble()),255)));
            painter.setPen(QPen(color,sample ? 2 : 1));
            if (sample || (!d.child && radius >= 5)) painter.drawEllipse(at,radius,radius);
            if (accepted) painter.drawEllipse(at,2.0,2.0);
            else {
                painter.drawLine(at-QPointF(2,2),at+QPointF(2,2));
                painter.drawLine(at-QPointF(2,-2),at+QPointF(2,-2));
            }
        }
    }
    if (!diagnostics_.isEmpty() && !isDrawing() && !brush_ && diagnosticView_ != "result" && !diagnostics_.first().guide.isEmpty()) {
        paintGuide(painter);
    } else if (!diagnostics_.isEmpty() && !isDrawing() && !brush_) {
        const QRect legend(12,12,148,27);
        painter.fillRect(legend,QColor(15,18,28,220));
        const auto &palette = diagnostics_.first().field;
        QLinearGradient scale(52,0,108,0);
        scale.setColorAt(0,QColor::fromRgb(palette.color(0)));
        scale.setColorAt(1,QColor::fromRgb(palette.color(255)));
        painter.fillRect(QRect(52,21,56,9),scale);
        painter.setPen(Qt::white);
        painter.drawText(21,30,tr("0%"));
        painter.drawText(114,30,tr("100%"));
    }
    if (pinned_) {
        painter.setPen(QPen(Qt::white,2));
        painter.drawEllipse(worldToScreen(probe_),7,7);
    }
    painter.restore();
}

QList<QPointF> RegionMap::cornerPoints() const {
    QList<QPointF> points;
    if (diagnostics_.isEmpty() || diagnostics_.first().guide["function"] != "GetDistanceToRegionCorner") return points;
    for (const auto &ref : diagnostics_.first().refs) points.append(ref.p1());
    std::sort(points.begin(), points.end(), [](QPointF a, QPointF b) {
        return a.x() == b.x() ? a.y() < b.y() : a.x() < b.x();
    });
    return points;
}

void RegionMap::paintGuide(QPainter &p) const {
    const QPointF target = pinned_ || cursor_.x() >= 0 ? probe_ : centre_;
    const Diagnostic *active = &diagnostics_.first();
    const QColor start(58,245,247), end(255,255,255);
    auto line = [&](QLineF l, QColor color, double width = 1.5) {
        QLineF screen(worldToScreen(l.p1()),worldToScreen(l.p2()));
        p.setPen(QPen(QColor(13,19,32,175),width+2));
        p.drawLine(screen);
        p.setPen(QPen(color,width));
        p.drawLine(screen);
    };
    for (const auto &part : diagnostics_) {
        if (part.bounds.contains(target)) active = &part;
        for (const auto &segment : part.start) line(segment,start);
        for (const auto &segment : part.end) line(segment,end);
    }
    const auto &d = *active;
    const auto &g = d.guide;
    const QString fn = g["function"].toString();
    const bool corner = fn == "GetDistanceToRegionCorner";
    const bool nearby = fn == "GetDistanceToObject";
    const bool parent = fn == "GetDistanceToParent";
    const bool inside = fn == "IsInsideRegion";
    const auto origin = g["origin"].toArray();
    const bool fixed = origin.size() == 2;
    QPointF source, sample = target;
    double best = std::numeric_limits<double>::infinity();
    const auto consider = [&](QPointF q) {
        const double distance = QLineF(q,target).length();
        if (distance < best) { best = distance; source = q; }
    };
    int crossings = 0;
    for (const auto &edge : d.outline) line(edge,QColor(255,178,77));
    for (const QLineF &ref : d.refs) {
        const auto a = ref.p1(), b = ref.p2(), delta = b-a;
        if (corner || nearby) {
            const auto screen = worldToScreen(a);
            if (rect().contains(screen.toPoint())) {
                p.setPen(QPen(Qt::white,1.5));
                p.setBrush(ink);
                p.drawEllipse(screen,4,4);
                p.setBrush(Qt::NoBrush);
            }
            if (!fixed) consider(a);
        } else {
            line(ref,QColor(255,178,77));
            const double length = QPointF::dotProduct(delta,delta);
            if (length > 0) consider(a + delta*qBound(0.,QPointF::dotProduct(target-a,delta)/length,1.));
            if ((a.y()>target.y()) != (b.y()>target.y()) &&
                target.x() < a.x()+(target.y()-a.y())*delta.x()/delta.y()) ++crossings;
        }
    }
    if (fixed) consider({origin[0].toDouble(),origin[1].toDouble()});
    if (parent) {
        for (const auto &part : diagnostics_) for (const auto &entry : part.markers) {
            const auto m = entry.toArray();
            if (m.size() < 7 || !m[5].isDouble()) continue;
            const QPointF child(m[0].toDouble(),m[1].toDouble());
            const double dist = QLineF(child,target).length();
            if (dist < best) { best = dist; sample = child; source = {m[5].toDouble(),m[6].toDouble()}; }
        }
    }
    const auto ring = [&](QPointF center, double radius, QColor color) {
        const double r = radius*pixelsPerMetre();
        if (r <= 0) return;
        p.setPen(QPen(ink,4));
        p.drawEllipse(worldToScreen(center),r,r);
        p.setPen(QPen(color,1.7));
        p.drawEllipse(worldToScreen(center),r,r);
    };
    QString reading;
    if (nearby) ring(target,g["arg"].toDouble(),QColor(255,165,68));
    if (inside) reading = crossings%2 ? tr("Inside") : tr("Outside");
    if (std::isfinite(best) && (!nearby || best <= g["arg"].toDouble()) && (!g["truncated"].toBool() || fixed)) {
        const double distance = QLineF(source,sample).length();
        if (parent || nearby || corner) {
            ring(source,g["low"].toDouble(),start);
            if (g["high"] != g["low"]) ring(source,g["high"].toDouble(),end);
        }
        line(QLineF(sample,source),Qt::white,2);
        p.setBrush(QColor(22,31,44));
        p.setPen(QPen(start,2));
        p.drawEllipse(worldToScreen(source),6,6);
        p.setBrush(Qt::NoBrush);
        if (!inside) reading = tr("%1 m").arg(distance,0,'f',2);
        if (corner || parent || nearby) reading += tr(" · X %1 Z %2").arg(source.x(),0,'f',2).arg(source.y(),0,'f',2);
    } else if (parent || nearby || corner || g["truncated"].toBool()) {
        reading = g["truncated"].toBool() ? tr("Sampled markers · pin for exact value") : tr("No matching reference");
    } else if (d.bounds.contains(target) && d.samples.size() == 65*65) {
        const auto local = target-d.bounds.topLeft();
        const int x = qBound(0,qRound(64*local.x()/d.bounds.width()),64);
        const int z = qBound(0,qRound(64*local.y()/d.bounds.height()),64);
        const auto unit = g["unit"].toString();
        reading = tr("≈ %1%2").arg(d.samples[z*65+x]*(unit=="%" ? 100. : 1.),0,'f',2).arg(unit);
        if (fn == "GetNoiseValue") line(QLineF(target,target+QPointF(g["arg"].toDouble(),0)),start,2);
    }
    const auto title = (corner ? tr("Region outline corner") : fn) + " · " + g["reference"].toString();
    const QString text = g["caption"].toString();
    const int h = p.fontMetrics().height()+4;
    const int w = qMin(width()-24, qMax(240, qMax(p.fontMetrics().horizontalAdvance(title),p.fontMetrics().horizontalAdvance(text))+26));
    p.fillRect(QRect(10,10,w,4*h+10),QColor(12,18,30,232));
    const auto row = [&](int i, const QString &label, QColor color) {
        p.setPen(color);
        p.drawText(QRect(20,15+i*h,w-18,h),Qt::AlignVCenter,p.fontMetrics().elidedText(label,Qt::ElideRight,w-20));
    };
    row(0,title,corner ? QColor(255,178,77) : Qt::white);
    const int split = text.indexOf("End ");
    if (split > 0) {
        row(1,text.left(split),start);
        p.setPen(end);
        const int offset = p.fontMetrics().horizontalAdvance(text.left(split));
        p.drawText(QRect(20+offset,15+h,w-18-offset,h),Qt::AlignVCenter,text.mid(split));
    } else {
        row(1,text,start);
    }
    row(2,reading,Qt::white);
    row(3,diagnosticView_ == "combined" ? tr("Combined · purple 0% → gold 100%") :
            (g["op"] == "influence" ? tr("Factor · purple 0% → gold 100%") : tr("Purple = fail · Gold = pass")),QColor(255,217,118));
}

#pragma once

#include <QImage>
#include <QLineF>
#include <QJsonArray>
#include <QJsonObject>
#include <QPainterPath>
#include <QPolygonF>
#include <QWidget>

#include <functional>

// Top-down terrain view. Both saved records and draft vertices stay in world X/Z metres.
class RegionMap final : public QWidget {
public:
    explicit RegionMap(QWidget *parent);
    static QColor defaultColor(const QString &id);
    bool setGrid(const QJsonObject &grid, bool resetView);
    void setRegions(const QJsonArray &records, const QString &selectedId);
    void fitMap();
    void setDiagnostics(const QJsonArray &parts, const QString &view, double opacity);
    void setInspect(bool active);
    std::function<void(const QString &)> inspected;
    std::function<void()> pinChanged;
    std::function<void(QPointF)> cornerPicked;
    QList<QPointF> cornerPoints() const;
    QJsonArray pin() const { return pinned_ ? QJsonArray{probe_.x(),probe_.y()} : QJsonArray{}; }
    void focusRegion(const QString &id);
    QPointF worldToScreen(const QPointF &point) const;
    QPointF screenToWorld(const QPointF &pixel) const;

    bool isDrawing() const { return !draftId_.isEmpty(); }
    bool draftModified() const { return isDrawing() && draft_ != original_; }
    bool canUndoPoint() const { return historyIndex_ > 0; }
    bool canRedoPoint() const { return historyIndex_ + 1 < history_.size(); }
    void beginDraft(const QString &id, const QJsonArray &points);
    void cancelDraft();
    void clearDraft();
    void undoPoint();
    void redoPoint();
    void finishDraft();
    QJsonArray terrainBounds() const { return {world_.x(),world_.y(),world_.width(),world_.height()}; }
    QJsonArray fitToTerrain(const QJsonArray &group) const;

    void setBrush(bool active, double radius);
    bool brushDragging() const { return !stroke_.points.isEmpty(); }
    void cancelBrushStroke();
    void clearBrushPreview();

    std::function<void(const QString &id)> selected;
    std::function<void(const QJsonArray &points)> finished;
    std::function<void()> draftChanged;
    std::function<void(const QString &id)> picked;
    std::function<void(const QJsonArray &stroke, double radius, bool erase)> painted;
    std::function<void(const QString &command)> brushCommand;
    std::function<void(const QString &text)> statusChanged;

protected:
    void paintEvent(QPaintEvent *) override;
    void mousePressEvent(QMouseEvent *event) override;
    void mouseMoveEvent(QMouseEvent *event) override;
    void mouseReleaseEvent(QMouseEvent *event) override;
    void mouseDoubleClickEvent(QMouseEvent *event) override;
    void wheelEvent(QWheelEvent *event) override;
    void keyPressEvent(QKeyEvent *event) override;
    void keyReleaseEvent(QKeyEvent *event) override;
    void leaveEvent(QEvent *event) override;
    void focusOutEvent(QFocusEvent *event) override;

private:
    struct Region {
        QString id;
        QString label;
        QColor fill;
        int priority = 0;
        bool enabled = true;
        QPolygonF points;
        QRectF bounds;
        double falloff = 0;
        // The editable ID always addresses one physical polygon. Explicit
        // area indices group islands and technical cuts for display only.
        int areaIndex = -1;
        int leader = -1;
        QPainterPath joined;
        QList<QPointF> labelAnchors;
        bool active = false;
    };
    struct Draft {
        QPolygonF points;
        bool closed;
        int vertex;
    };
    struct Stroke {
        QPolygonF points;
        double radius = 0;
        bool erase = false;
        QColor color;
    };

    double pixelsPerMetre() const;
    void groupAreas(int first, int end);
    void paintTerrain(QPainter &painter) const;
    void paintRegions(QPainter &painter) const;
    void paintBrush(QPainter &painter) const;
    void paintScale(QPainter &painter) const;
    void limitPan();
    int handleAt(const QPointF &position) const;
    int edgeAt(const QPointF &position) const;
    QPointF draftPoint(const QPointF &position) const;
    void moveGesture(const QPointF &position, Qt::KeyboardModifiers modifiers);
    void endGesture();
    void addVertex(QPointF point, int index = -1);
    void recordDraft();
    void restoreDraft(int index);
    void reportDraft() const;
    QString sampleRegion(const QPointF &point) const;
    void appendBrushPoint(const QPointF &position, bool final);
    void finishBrushStroke();

    struct Diagnostic {
        QRectF bounds;
        QImage field;
        QJsonArray markers;
        double reach;
        bool child;
        bool truncated;
        QJsonObject guide;
        QList<QLineF> refs, start, end, outline;
        QList<float> samples;
    };
    QList<Diagnostic> diagnostics_;
    QString diagnosticView_;
    double opacity_ = 0.6;
    bool inspecting_ = false;
    bool pinned_ = false;
    QPointF probe_;
    void inspectAt(QPointF world);
    void paintDiagnostics(QPainter &painter) const;
    void paintGuide(QPainter &painter) const;

    QRectF world_;
    int cellSize_ = 0;
    int partitionSize_ = 0;
    QImage relief_;
    QImage missingCells_;
    QPointF centre_;
    double zoom_ = 1.0;
    QPointF cursor_{-1, -1};
    Qt::MouseButton panButton_ = Qt::NoButton;
    QPointF pressedAt_;
    bool dragged_ = false;

    QList<Region> regions_;
    QString selectedId_;
    QPainterPath falloff_;
    QString draftId_;
    QPolygonF original_;
    QPolygonF draft_;
    QList<Draft> history_;
    int historyIndex_ = -1;
    bool closed_ = false;
    int moving_ = -1;
    int vertex_ = -1;
    bool precision_ = false;

    bool brush_ = false;
    bool erase_ = false;
    double brushRadius_ = 10.0;
    QColor brushColor_;
    Stroke stroke_;
    QList<Stroke> pendingStrokes_;
};

#pragma once

#include <QHash>
#include <QImage>
#include <QSet>
#include <QWidget>

#include <functional>

struct CellSelection {
    QSet<QPoint> cells;
    QPoint current{-1, -1};
};

class CellMap final : public QWidget {
public:
    explicit CellMap(QWidget *parent);
    void setGrid(const QSize &cells, int regionSize, const QImage &relief, const QHash<QPoint, int> &rows,
                 const QHash<QPoint, QString> &names, bool resetView);
    const CellSelection &selection() const { return selection_; }
    int itemIndex(const QPoint &cell) const { return rows_.value(cell, -1); }
    void setSelection(const CellSelection &selection, bool reveal);
    void fitMap();
    std::function<void(int row, bool open)> choose;
    std::function<void(CellSelection)> changeSelection;
    std::function<void(int row, const QPoint &global)> context;

protected:
    void paintEvent(QPaintEvent *) override;
    void mousePressEvent(QMouseEvent *event) override;
    void mouseMoveEvent(QMouseEvent *event) override;
    void mouseReleaseEvent(QMouseEvent *event) override;
    void mouseDoubleClickEvent(QMouseEvent *event) override;
    void wheelEvent(QWheelEvent *event) override;
    void keyPressEvent(QKeyEvent *event) override;
    void leaveEvent(QEvent *) override;

private:
    qreal pitch() const;
    QPointF topLeft() const;
    QPoint cellAt(const QPointF &position) const;
    void limitPan();
    void pick(const QPoint &index, bool open);
    QRect dragBounds() const;
    bool selectedAt(const QPoint &index, const QRect &bounds) const;

    QSize cells_;
    int regionSize_ = 0;
    QHash<QPoint, int> rows_;
    QHash<QPoint, QString> names_;
    QImage relief_;
    CellSelection selection_;
    QPoint anchor_;
    Qt::KeyboardModifiers modifiers_;
    bool dragging_ = false;
    QPoint hover_{-1, -1};
    QPointF last_;
    QPointF pan_;
    qreal zoom_ = 1.0;
    bool panning_ = false;
};

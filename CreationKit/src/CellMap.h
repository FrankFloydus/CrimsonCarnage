#pragma once

#include <QHash>
#include <QImage>
#include <QWidget>

#include <functional>

class CellMap final : public QWidget {
public:
    explicit CellMap(QWidget *parent);
    void setGrid(const QSize &cells, int regionSize, const QImage &relief, const QHash<QPoint, int> &rows,
                 const QHash<QPoint, QString> &names, bool resetView);
    void selectCell(const QPoint &index);
    void fitMap();
    std::function<void(int row, bool open)> choose;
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

    QSize cells_;
    int regionSize_ = 0;
    QHash<QPoint, int> rows_;
    QHash<QPoint, QString> names_;
    QImage relief_;
    QPoint selected_{-1, -1};
    QPoint hover_{-1, -1};
    QPointF last_;
    QPointF pan_;
    qreal zoom_ = 1.0;
    bool panning_ = false;
};

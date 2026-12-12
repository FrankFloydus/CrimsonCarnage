#pragma once

#include <QImage>
#include <QList>
#include <QPainterPath>
#include <QWidget>

class QFocusEvent;
class QKeyEvent;
class QMouseEvent;
class QPaintEvent;
class QPainter;
class QResizeEvent;
class QWheelEvent;

class TextureCanvas final : public QWidget {
    Q_OBJECT

public:
    explicit TextureCanvas(QWidget *parent = nullptr);

    void setImage(const QImage &image);
    void setTiled(bool tiled);
    void setDrawing(bool drawing);
    void setEditingEnabled(bool enabled);
    void fitImage();
    void undoMark();
    void clearMarks();
    bool hasMarks() const { return !strokes_.isEmpty(); }
    QImage annotatedImage() const;

signals:
    void marksChanged(bool hasMarks);

protected:
    void paintEvent(QPaintEvent *event) override;
    void resizeEvent(QResizeEvent *event) override;
    void wheelEvent(QWheelEvent *event) override;
    void mousePressEvent(QMouseEvent *event) override;
    void mouseMoveEvent(QMouseEvent *event) override;
    void mouseReleaseEvent(QMouseEvent *event) override;
    void mouseDoubleClickEvent(QMouseEvent *event) override;
    void keyPressEvent(QKeyEvent *event) override;
    void keyReleaseEvent(QKeyEvent *event) override;
    void focusOutEvent(QFocusEvent *event) override;

private:
    struct Stroke {
        QPainterPath path;
        QPointF start;
        qreal width;
        bool wraps;
    };
    enum class Interaction { None, Pan, MarkPending, Mark };

    QRectF sourceRect() const;
    QRectF displayRect() const;
    QPointF sourcePosition(const QPointF &position) const;
    bool isMarking() const;
    void addMarkSegment(const QPointF &from, const QPointF &to);
    void finishMark();
    void resetInteraction();
    void paintMarks(QPainter &painter, const QRectF &bounds) const;
    void updateCanvasCursor();

    QImage image_;
    QList<Stroke> strokes_;
    QPointF origin_;
    QPointF lastPointer_;
    QPointF markOffset_;
    qreal zoom_ = 1.0;
    Interaction interaction_ = Interaction::None;
    Qt::MouseButton heldButton_ = Qt::NoButton;
    bool tiled_ = false;
    bool drawing_ = false;
    bool editingEnabled_ = true;
    bool spaceHeld_ = false;
    bool fitted_ = true;
};

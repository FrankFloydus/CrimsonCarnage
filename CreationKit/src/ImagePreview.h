#pragma once

#include <QColor>
#include <QImage>
#include <QWidget>

#include <functional>

class QAbstractButton;
class QDialog;
template <typename T> class QFutureWatcher;
class QLabel;
class QStackedWidget;
class TextureCanvas;

// Read-only viewer shared by standalone inspections and embedded texture tabs.
class ImagePreview final : public QWidget {
public:
    enum class Mode { Image, MaterialMap };
    explicit ImagePreview(QWidget *parent = nullptr, Mode mode = Mode::Image);
    ~ImagePreview() override;

    static QString projectImagePath(const QString &project, const QString &resourcePath);
    static QDialog *openWindow(QWidget *parent, const QString &title, const QString &project,
                               const QString &resourcePath, const QColor &fallback = {});

    void loadImage(const QString &project, const QString &resourcePath, const QImage &thumbnail = {});
    void setImage(const QImage &image, const QString &format);
    void setMessage(const QString &message);
    void setUvTransform(const QPointF &scale, const QPointF &offset, qreal rotation = 0);
    std::function<void()> imageLoaded;

private:
    void cancelLoad();
    void present(const QImage &image, const QString &description);

    QFutureWatcher<QImage> *request_ = nullptr;
    QStackedWidget *view_ = nullptr;
    TextureCanvas *canvas_ = nullptr;
    QLabel *message_ = nullptr;
    QLabel *details_ = nullptr;
    QAbstractButton *fit_ = nullptr;
    QAbstractButton *actualSize_ = nullptr;
    QAbstractButton *tiled_ = nullptr;
};

#pragma once

#include <QMetaObject>
#include <QPointer>
#include <QWidget>

class QLabel;
class PreviewViewport;
class QStackedLayout;
class QMenuBar;

class RenderWindow final : public QWidget {
    Q_OBJECT

public:
    explicit RenderWindow(QWidget *parent = nullptr);
    ~RenderWindow() override;

    static RenderWindow *instance();

    PreviewViewport *viewport() const { return viewport_; }
    bool hasSource() const { return owner_ != nullptr; }
    bool activeFor(const QWidget *owner) const;
    bool renderingFor(const QWidget *owner) const;
    bool syncNativeWindow(QWidget *owner, quintptr handle, bool enabled = true);
    QMenuBar *menuBar() const { return menuBar_; }
    void setStatusWidget(QWidget *widget);
    void presentNative(QWidget *owner, const QString &title);
    void presentRuntime(QWidget *view);
    bool hasRuntime() const { return runtime_ != nullptr; }
    void closeRuntime();
    void release(QWidget *owner);
    void clear();
    void beginObjectDrag(const QString &type, const QString &asset);
    void endObjectDrag();

signals:
    void presentationChanged();
    void objectDrag(const QString &asset, QPointF position, bool dropped);

protected:
    bool event(QEvent *event) override;
    bool eventFilter(QObject *watched, QEvent *event) override;

private:
    void detach();
    void detachNative();
    void syncViewport();

    static RenderWindow *instance_;
    QString title_;
    QWidget *owner_ = nullptr;
    QMetaObject::Connection ownerDestroyed_;
    QMenuBar *menuBar_ = nullptr;
    QPointer<QWidget> status_;
    QPointer<QWidget> dropSurface_;
    QStackedLayout *pages_ = nullptr;
    QLabel *empty_ = nullptr;
    QWidget *runtime_ = nullptr;
    PreviewViewport *viewport_ = nullptr;
    bool nativeEnabled_ = false;
    quintptr nativeHandle_ = 0;
};

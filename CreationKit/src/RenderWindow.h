#pragma once

#include <QMetaObject>
#include <QPointer>
#include <QWidget>

class QLabel;
class PreviewViewport;
class QStackedLayout;
class QVBoxLayout;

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
    void presentNative(QWidget *owner, const QString &title, QWidget *toolbar = nullptr);
    void release(QWidget *owner);
    void clear();

signals:
    void presentationChanged();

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
    QPointer<QWidget> toolbar_;
    QPointer<QWidget> toolbarParent_;
    QVBoxLayout *toolbarLayout_ = nullptr;
    QStackedLayout *pages_ = nullptr;
    QLabel *empty_ = nullptr;
    PreviewViewport *viewport_ = nullptr;
    bool nativeEnabled_ = false;
    quintptr nativeHandle_ = 0;
};

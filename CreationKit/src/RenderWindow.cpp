#include "RenderWindow.h"

#include "Appearance.h"
#include "PreviewViewport.h"

#include <QEvent>
#include <QLabel>
#include <QStackedLayout>
#include <QVBoxLayout>

RenderWindow *RenderWindow::instance_ = nullptr;

namespace {

void hideNativeWindow(quintptr handle) {
#ifdef Q_OS_WIN
    if (handle) {
        ShowWindowAsync(reinterpret_cast<HWND>(handle), SW_HIDE);
    }
#else
    Q_UNUSED(handle);
#endif
}

void returnWidget(QLayout *layout, QWidget *widget, QWidget *parent) {
    if (!widget) {
        return;
    }
    layout->removeWidget(widget);
    widget->hide();
    if (parent) {
        widget->setParent(parent);
    } else {
        widget->deleteLater();
    }
}

}

RenderWindow::RenderWindow(QWidget *parent) : QWidget(parent, Qt::Window) {
    instance_ = this;
    title_ = tr("3D Render Window");
    setObjectName(QStringLiteral("shared3DRenderWindow"));
    setWindowTitle(title_);
    setWindowModality(Qt::NonModal);
    setWindowIcon(Appearance::recordIcon(QStringLiteral("Render")));
    resize(920, 600);
    setMinimumSize(420, 290);

    auto *layout = new QVBoxLayout(this);
    layout->setContentsMargins(8, 6, 8, 8);
    layout->setSpacing(4);
    toolbarLayout_ = new QVBoxLayout;
    toolbarLayout_->setContentsMargins(0, 0, 0, 0);
    layout->addLayout(toolbarLayout_);

    auto *content = new QWidget(this);
    pages_ = new QStackedLayout(content);
    pages_->setContentsMargins(0, 0, 0, 0);
    empty_ = new QLabel(tr("Choose a terrain cell in Cell View."), content);
    empty_->setAlignment(Qt::AlignCenter);
    empty_->setWordWrap(true);
    pages_->addWidget(empty_);
    viewport_ = new PreviewViewport(content);
    viewport_->setAccessibleName(title_);
    viewport_->installEventFilter(this);
    pages_->addWidget(viewport_);
    layout->addWidget(content, 1);
}

RenderWindow::~RenderWindow() {
    instance_ = nullptr;
    detach();
}

RenderWindow *RenderWindow::instance() {
    return instance_;
}

bool RenderWindow::activeFor(const QWidget *owner) const {
    return owner && owner_ == owner;
}

bool RenderWindow::renderingFor(const QWidget *owner) const {
    return activeFor(owner) && isVisible() && !isMinimized();
}

void RenderWindow::presentNative(QWidget *owner, const QString &title, QWidget *toolbar) {
    if (!owner) {
        return;
    }
    const bool changed = owner_ != owner || toolbar_ != toolbar;
    if (changed) {
        detach();
        owner_ = owner;
        ownerDestroyed_ = connect(owner, &QObject::destroyed, this, [this] { clear(); });
        if (toolbar) {
            toolbarParent_ = toolbar->parentWidget() ? toolbar->parentWidget() : owner;
            toolbar_ = toolbar;
            toolbarLayout_->addWidget(toolbar);
            toolbar->show();
        }
        pages_->setCurrentWidget(viewport_);
    }
    setWindowTitle(title.isEmpty() ? title_ : tr("%1 — %2").arg(title_, title));
    if (isMinimized()) {
        showNormal();
    } else if (!isVisible()) {
        show();
        Appearance::applyTitleBarTheme(*this);
    }
    raise();
    activateWindow();
    if (changed) {
        emit presentationChanged();
    }
}

bool RenderWindow::syncNativeWindow(QWidget *owner, quintptr handle, bool enabled) {
    if (!activeFor(owner)) {
        if (handle != nativeHandle_) {
            hideNativeWindow(handle);
        }
        return false;
    }
    if (handle != nativeHandle_) {
        detachNative();
        nativeHandle_ = handle;
    }
    nativeEnabled_ = enabled;
    syncViewport();
    return viewport_->nativeVisible();
}

void RenderWindow::release(QWidget *owner) {
    if (activeFor(owner)) {
        clear();
    }
}

void RenderWindow::clear() {
    if (!owner_) {
        return;
    }
    detach();
    setWindowTitle(title_);
    emit presentationChanged();
}

void RenderWindow::detach() {
    disconnect(ownerDestroyed_);
    owner_ = nullptr;
    detachNative();
    if (pages_) {
        pages_->setCurrentWidget(empty_);
    }
    returnWidget(toolbarLayout_, toolbar_, toolbarParent_);
    toolbar_.clear();
    toolbarParent_.clear();
}

void RenderWindow::detachNative() {
    hideNativeWindow(nativeHandle_);
    if (viewport_) {
        viewport_->detachNativeWindow();
    }
    nativeHandle_ = 0;
    nativeEnabled_ = false;
}

void RenderWindow::syncViewport() {
    if (nativeHandle_) {
        viewport_->syncNativeWindow(nativeHandle_, nativeEnabled_ && renderingFor(owner_));
    }
}

bool RenderWindow::event(QEvent *event) {
    const bool handled = QWidget::event(event);
    switch (event->type()) {
        case QEvent::Show:
        case QEvent::Hide:
        case QEvent::WindowStateChange:
            syncViewport();
            emit presentationChanged();
            break;
        case QEvent::Move:
        case QEvent::Resize:
            syncViewport();
            break;
        default:
            break;
    }
    return handled;
}

bool RenderWindow::eventFilter(QObject *watched, QEvent *event) {
    if (watched == viewport_ && (event->type() == QEvent::Resize || event->type() == QEvent::Move)) {
        syncViewport();
    }
    return QWidget::eventFilter(watched, event);
}

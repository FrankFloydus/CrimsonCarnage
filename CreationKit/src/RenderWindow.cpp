#include "RenderWindow.h"

#include "Appearance.h"
#include "PreviewViewport.h"

#include <QDragEnterEvent>
#include <QEvent>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMimeData>
#include <QLabel>
#include <QMenuBar>
#include <QStackedLayout>
#include <QVBoxLayout>

RenderWindow *RenderWindow::instance_ = nullptr;

namespace {

// Godot owns a native popup in a separate process. A regular drop handler on
// the Qt widget underneath cannot receive OLE drags over that popup. Expose a
// transparent Qt target only during an Object Window drag, never while editing.
class ObjectDropSurface final : public QWidget {
public:
    ObjectDropSurface(RenderWindow *host, const QString &type, const QString &asset)
        : QWidget(host, Qt::Tool | Qt::FramelessWindowHint | Qt::WindowDoesNotAcceptFocus | Qt::NoDropShadowWindowHint),
          host_(host), type_(type), asset_(asset) {
        setObjectName(QStringLiteral("objectDropSurface"));
        setAttribute(Qt::WA_ShowWithoutActivating);
        setAcceptDrops(true);
        // Fully transparent layered windows are skipped by Win32 hit testing.
        setWindowOpacity(1.0 / 255.0);
    }

protected:
    void dragEnterEvent(QDragEnterEvent *event) override {
        const auto format = QStringLiteral("application/x-dread-origin-asset");
        const auto obj = QJsonDocument::fromJson(event->mimeData()->data(format)).object();
        if (obj.value(QStringLiteral("type")).toString() != type_ || obj.value(QStringLiteral("path")).toString() != asset_) {
            event->ignore();
            return;
        }
        forward(event, false);
    }

    void dragMoveEvent(QDragMoveEvent *event) override { forward(event, false); }

    void dragLeaveEvent(QDragLeaveEvent *event) override {
        emit host_->objectDrag({}, {}, false);
        event->accept();
    }

    void dropEvent(QDropEvent *event) override { forward(event, true); }

private:
    void forward(QDropEvent *event, bool dropped) {
        if (!event->possibleActions().testFlag(Qt::CopyAction) || !host_->viewport()->canPresent() ||
                width() <= 0 || height() <= 0 || !rect().contains(event->position().toPoint())) {
            event->ignore();
            return;
        }
        event->setDropAction(Qt::CopyAction);
        event->accept();
        const auto point = event->position();
        emit host_->objectDrag(asset_, QPointF(point.x() / width(), point.y() / height()), dropped);
    }

    RenderWindow *host_;
    QString type_;
    QString asset_;
};

void hideNativeWindow(quintptr handle) {
#ifdef Q_OS_WIN
    if (handle) {
        ShowWindowAsync(reinterpret_cast<HWND>(handle), SW_HIDE);
    }
#else
    Q_UNUSED(handle);
#endif
}

}

RenderWindow::RenderWindow(QWidget *parent) : QWidget(parent, Qt::Window) {
    instance_ = this;
    title_ = tr("3D Render Window");
    setObjectName(QStringLiteral("shared3DRenderWindow"));
    setWindowTitle(title_);
    setWindowModality(Qt::NonModal);
    resize(920, 600);
    setMinimumSize(420, 290);

    auto *layout = new QVBoxLayout(this);
    layout->setContentsMargins(0, 0, 0, 0);
    layout->setSpacing(0);
    menuBar_ = new QMenuBar(this);
    layout->setMenuBar(menuBar_);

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
    return activeFor(owner) && viewport_->canPresent();
}

void RenderWindow::setStatusWidget(QWidget *widget) {
    if (status_ == widget) {
        return;
    }
    if (status_) {
        layout()->removeWidget(status_);
        status_->hide();
    }
    status_ = widget;
    if (status_) {
        status_->setContentsMargins(6, 2, 6, 2);
        layout()->addWidget(status_);
        status_->setVisible(!runtime_);
    }
}

void RenderWindow::presentNative(QWidget *owner, const QString &title) {
    closeRuntime();
    if (!owner) {
        return;
    }
    const bool changed = owner_ != owner;
    if (changed) {
        detach();
        owner_ = owner;
        ownerDestroyed_ = connect(owner, &QObject::destroyed, this, [this] { clear(); });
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
void RenderWindow::presentRuntime(QWidget *view) {
    closeRuntime();
    runtime_=view;
    pages_->addWidget(view);
    pages_->setCurrentWidget(view);
    if(status_) status_->hide();
    syncViewport();
    setWindowTitle(tr("3D Render Window — Crimson"));
    showNormal();
    raise();
    activateWindow();
    view->setFocus();
    emit presentationChanged();
}

void RenderWindow::closeRuntime() {
    if(!runtime_) return;
    auto *old=runtime_;
    runtime_=nullptr;
    pages_->removeWidget(old);
    delete old;
    pages_->setCurrentWidget(owner_ ? static_cast<QWidget*>(viewport_) : empty_);
    if(status_) status_->show();
    setWindowTitle(title_);
    syncViewport();
    emit presentationChanged();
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
    closeRuntime();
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
    if (pages_ && !runtime_) {
        pages_->setCurrentWidget(empty_);
    }
}

void RenderWindow::beginObjectDrag(const QString &type, const QString &asset) {
    endObjectDrag();
    if (!nativeHandle_ || !nativeEnabled_ || !renderingFor(owner_) ||
            (type != QStringLiteral("Static") && type != QStringLiteral("Vegetation")) ||
            !asset.startsWith(QStringLiteral("res://"))) {
        return;
    }
#ifdef Q_OS_WIN
    const auto native = reinterpret_cast<HWND>(nativeHandle_);
    if (!IsWindowVisible(native)) {
        return;
    }
    const auto above = GetWindow(native, GW_HWNDPREV);
#endif
    dropSurface_ = new ObjectDropSurface(this, type, asset);
    dropSurface_->setGeometry(QRect(viewport_->mapToGlobal(QPoint()), viewport_->size()));
    dropSurface_->show();
#ifdef Q_OS_WIN
    // Keep editors and the drag source above the target even when they overlap.
    const auto bounds = viewport_->screenBounds();
    const auto anchor = above && !(GetWindowLongPtrW(above, GWL_EXSTYLE) & WS_EX_TOPMOST) ? above : HWND_TOP;
    SetWindowPos(reinterpret_cast<HWND>(dropSurface_->winId()), anchor, bounds.x(), bounds.y(),
            bounds.width(), bounds.height(), SWP_NOACTIVATE | SWP_NOOWNERZORDER);
#endif
}

void RenderWindow::endObjectDrag() {
    if (dropSurface_) {
        dropSurface_->hide();
        dropSurface_->deleteLater();
        dropSurface_.clear();
        emit objectDrag({}, {}, false);
    }
}

void RenderWindow::detachNative() {
    endObjectDrag();
    if (viewport_) {
        viewport_->detachNativeWindow();
    }
    nativeHandle_ = 0;
    nativeEnabled_ = false;
}

void RenderWindow::syncViewport() {
    if (nativeHandle_) {
        viewport_->syncNativeWindow(nativeHandle_, !runtime_ && nativeEnabled_ && activeFor(owner_));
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

#pragma once

#include <QAction>
#include <QColor>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QPalette>
#include <QProcess>
#include <QRect>
#include <QTemporaryDir>
#include <QTimer>
#include <QWidget>

#ifdef Q_OS_WIN
#include <QtCore/qt_windows.h>
#endif

class PreviewViewport final : public QWidget {
public:
    inline static bool gameRunning = false;

    explicit PreviewViewport(QWidget *parent = nullptr) : QWidget(parent) {
        setAttribute(Qt::WA_NativeWindow);
        setAutoFillBackground(true);
        QPalette colors = palette();
        colors.setColor(QPalette::Window, QColor(35, 38, 42));
        setPalette(colors);
    }

    ~PreviewViewport() override { detachNativeWindow(); }

    // Godot receives keyboard focus in the native popup. Reuse the host's
    // Save All action after polling, never the active preview's export button.
    void pollProjectSave(const QTemporaryDir &session) {
        QFile request(session.filePath(QStringLiteral("save_shortcut.json")));
        if (!request.exists() || !request.open(QIODevice::ReadOnly)) return;
        const qint64 sequence = QJsonDocument::fromJson(request.readAll()).object().value(QStringLiteral("sequence")).toInteger();
        request.remove();
        if (sequence <= 0 || (saveSession_ == session.path() && sequence <= saveSequence_)) return;
        saveSession_ = session.path();
        saveSequence_ = sequence;
        QWidget *owner = this;
        while (owner->parentWidget()) owner = owner->parentWidget();
        if (auto *action = owner->findChild<QAction *>(QStringLiteral("projectSaveAll"))) {
            QTimer::singleShot(0, action, &QAction::trigger);
        }
    }

    static void keepStartupHidden(QProcess &process) {
#ifdef Q_OS_WIN
        process.setCreateProcessArgumentsModifier([](QProcess::CreateProcessArguments *arguments) {
            arguments->startupInfo->dwFlags |= STARTF_USESHOWWINDOW;
            arguments->startupInfo->wShowWindow = SW_HIDE;
        });
#else
        Q_UNUSED(process);
#endif
    }

    QRect screenBounds() const {
#ifdef Q_OS_WIN
        RECT client{};
        POINT origin{};
        const HWND host = reinterpret_cast<HWND>(winId());
        if (!GetClientRect(host, &client) || !ClientToScreen(host, &origin)) {
            return {};
        }
        return {origin.x, origin.y, client.right - client.left, client.bottom - client.top};
#else
        return {mapToGlobal(QPoint()), size()};
#endif
    }

    // Qt owns presentation. The Godot popup receives focus during navigation.
    // A null foreground HWND, another app or an overlapping tool never implies
    // that the surface has gone away.
    bool canPresent() const {
        return !gameRunning && isVisible() && !window()->isMinimized() && !size().isEmpty();
    }

    bool syncNativeWindow(quintptr handle, bool enabled = true) {
#ifdef Q_OS_WIN
        const HWND native = reinterpret_cast<HWND>(handle);
        const bool changed = native != nativeWindow_;
        if (changed) {
            detachNativeWindow();
            nativeWindow_ = native;
            if (native) {
                GetWindowThreadProcessId(native, &nativePid_);
            }
        }
        if (!isAttached()) {
            nativeVisible_ = false;
            return false;
        }

        const QRect bounds = enabled && canPresent() ? screenBounds() : QRect{};
        const bool shown = !bounds.isEmpty();
        const bool toggle = changed || shown != nativeVisible_ || (IsWindowVisible(native) != FALSE) != shown;
        const HWND anchor = shown ? stackingAnchor(native) : nullptr;
        RECT actual{};
        const bool positioned = shown && GetWindowRect(native, &actual);
        const bool move = shown && (!positioned || bounds.topLeft() != nativeBounds_.topLeft() ||
                actual.left != bounds.x() || actual.top != bounds.y());
        const bool resize = shown && (!positioned || bounds.size() != nativeBounds_.size() ||
                actual.right - actual.left != bounds.width() || actual.bottom - actual.top != bounds.height());

        if (toggle || anchor || move || resize) {
            // Changes to stacking alone must not resize Godot's swap chain.
            UINT flags = SWP_NOACTIVATE | SWP_NOOWNERZORDER | SWP_ASYNCWINDOWPOS;
            if (!move) flags |= SWP_NOMOVE;
            if (!resize) flags |= SWP_NOSIZE;
            if (!anchor) flags |= SWP_NOZORDER;
            if (toggle) flags |= shown ? SWP_SHOWWINDOW : SWP_HIDEWINDOW;
            if (!shown && nativeVisible_) {
                PostMessageW(native, WM_CANCELMODE, 0, 0);
            }
            if (SetWindowPos(native, anchor, bounds.x(), bounds.y(), bounds.width(), bounds.height(), flags)) {
                if (shown) nativeBounds_ = bounds;
                nativeVisible_ = shown;
            }
        }
        return nativeVisible_;
#else
        Q_UNUSED(handle);
        Q_UNUSED(enabled);
        return false;
#endif
    }

    void detachNativeWindow() {
#ifdef Q_OS_WIN
        if (nativeVisible_ && isAttached()) {
            PostMessageW(nativeWindow_, WM_CANCELMODE, 0, 0);
            ShowWindowAsync(nativeWindow_, SW_HIDE);
        }
        nativeWindow_ = nullptr;
        nativePid_ = 0;
        nativeBounds_ = {};
#endif
        nativeVisible_ = false;
    }

    bool nativeVisible() const { return nativeVisible_; }

private:
#ifdef Q_OS_WIN
    bool isAttached() const {
        DWORD pid = 0;
        return nativeWindow_ && nativePid_ && GetWindowThreadProcessId(nativeWindow_, &pid) && pid == nativePid_;
    }

    HWND stackingAnchor(HWND native) const {
        // --wid creates an owned popup. Keep it directly above its owner and
        // below floating tools, sibling forms and menus, even after a click
        // raises the popup. Use the actual stacking order on every sync.
        const HWND owner = reinterpret_cast<HWND>(window()->winId());
        if (GetWindow(native, GW_OWNER) != owner) {
            return nullptr;
        }
        const HWND above = GetWindow(owner, GW_HWNDPREV);
        if (!above || above == native || (GetWindowLongPtrW(above, GWL_EXSTYLE) & WS_EX_TOPMOST)) {
            return nullptr;
        }
        return above;
    }

    HWND nativeWindow_ = nullptr;
    DWORD nativePid_ = 0;
    QRect nativeBounds_;
#endif
    bool nativeVisible_ = false;
    QString saveSession_;
    qint64 saveSequence_ = 0;
};

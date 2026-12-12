#pragma once

#include <QApplication>
#include <QColor>
#include <QHash>
#include <QPalette>
#include <QProcess>
#include <QRect>
#include <QWidget>
#include <QWindow>

#ifdef Q_OS_WIN
#include <QtCore/qt_windows.h>
#endif

class PreviewViewport final : public QWidget {
public:
    explicit PreviewViewport(QWidget *parent = nullptr) : QWidget(parent) {
        setAttribute(Qt::WA_NativeWindow);
        setAutoFillBackground(true);
        QPalette colors = palette();
        colors.setColor(QPalette::Window, QColor(35, 38, 42));
        setPalette(colors);
    }

    ~PreviewViewport() override { detachNativeWindow(); }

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

    bool syncNativeWindow(quintptr handle, bool enabled = true) {
        const bool changed = handle != nativeWindow_;
        if (changed) {
            detachNativeWindow();
            nativeWindow_ = handle;
#ifdef Q_OS_WIN
            DWORD process = 0;
            GetWindowThreadProcessId(reinterpret_cast<HWND>(nativeWindow_), &process);
            if (process != 0) {
                nativeWindows_.insert(reinterpret_cast<HWND>(nativeWindow_), process);
            }
#endif
        }
#ifdef Q_OS_WIN
        if (!nativeWindow_) {
            return false;
        }
        const HWND foreground = GetForegroundWindow();
        const QRect bounds = screenBounds();
        const bool shown = enabled && isVisible() && !window()->isMinimized() && !bounds.isEmpty() &&
                isKitWindow(foreground);
        const HWND overlay = shown ? overlayWindow(bounds) : nullptr;
        const HWND native = reinterpret_cast<HWND>(nativeWindow_);
        if (changed || shown != nativeVisible_ || (IsWindowVisible(native) != FALSE) != shown ||
                bounds != nativeBounds_ || overlay != nativeOverlay_) {
            // The Godot renderer is an owned popup. Keep it painted while Qt's
            // controls overlap it and put the transient above it without taking focus.
            UINT flags = SWP_NOACTIVATE | SWP_NOOWNERZORDER | SWP_ASYNCWINDOWPOS;
            flags |= shown ? SWP_SHOWWINDOW : SWP_HIDEWINDOW;
            const bool restoreOrder = !overlay && nativeOverlay_ && shown &&
                    foreground == reinterpret_cast<HWND>(window()->winId());
            if ((!overlay && !restoreOrder) || overlay == native) {
                flags |= SWP_NOZORDER;
            }
            if (!shown && nativeVisible_) {
                PostMessageW(native, WM_CANCELMODE, 0, 0);
            }
            if (SetWindowPos(native, restoreOrder ? HWND_TOP : overlay, bounds.x(), bounds.y(), bounds.width(), bounds.height(), flags)) {
                nativeBounds_ = bounds;
                nativeVisible_ = shown;
                nativeOverlay_ = overlay;
            }
        }
#else
        Q_UNUSED(changed);
        Q_UNUSED(enabled);
#endif
        return nativeVisible_;
    }

    void detachNativeWindow() {
#ifdef Q_OS_WIN
        nativeWindows_.remove(reinterpret_cast<HWND>(nativeWindow_));
#endif
        nativeWindow_ = 0;
        nativeBounds_ = {};
        nativeVisible_ = false;
#ifdef Q_OS_WIN
        nativeOverlay_ = nullptr;
#endif
    }

    bool nativeVisible() const { return nativeVisible_; }

private:
#ifdef Q_OS_WIN
    static bool isKitWindow(HWND foreground) {
        // Native Godot viewports run in separate processes and may receive focus.
        // Compare both the registered HWND and its PID, as Windows reuses handles.
        for (HWND candidate = foreground; candidate; candidate = GetWindow(candidate, GW_OWNER)) {
            DWORD process = 0;
            GetWindowThreadProcessId(candidate, &process);
            if (process != 0 && (process == GetCurrentProcessId() || nativeWindows_.value(candidate) == process)) {
                return true;
            }
        }
        return false;
    }

    HWND overlayWindow(const QRect &viewportBounds) const {
        const QWidget *overlay = QApplication::activePopupWidget();
        if (!overlay) {
            overlay = QApplication::activeModalWidget();
        }
        if (!overlay) {
            const QWidget *active = QApplication::activeWindow();
            for (const QWidget *owner = active ? active->parentWidget() : nullptr; owner; owner = owner->parentWidget()) {
                if (owner->window() == window()) {
                    overlay = active;
                    break;
                }
            }
            if (!overlay && active && active != window() && active->windowHandle() && window()->windowHandle()) {
                const HWND activeHandle = reinterpret_cast<HWND>(active->windowHandle()->winId());
                const HWND host = reinterpret_cast<HWND>(window()->windowHandle()->winId());
                for (HWND above = GetWindow(host, GW_HWNDPREV); above; above = GetWindow(above, GW_HWNDPREV)) {
                    if (above == activeHandle) {
                        overlay = active;
                        break;
                    }
                }
            }
        }
        if (!overlay || overlay == window() || !overlay->windowHandle()) {
            return nullptr;
        }
        const HWND handle = reinterpret_cast<HWND>(overlay->windowHandle()->winId());
        RECT rect{};
        if (!IsWindowVisible(handle) || !GetWindowRect(handle, &rect)) {
            return nullptr;
        }
        const QRect overlayBounds(rect.left, rect.top, rect.right - rect.left, rect.bottom - rect.top);
        return viewportBounds.intersects(overlayBounds) ? handle : nullptr;
    }
    HWND nativeOverlay_ = nullptr;
    inline static QHash<HWND, DWORD> nativeWindows_;
#endif
    quintptr nativeWindow_ = 0;
    QRect nativeBounds_;
    bool nativeVisible_ = false;
};

// Standalone Windows Qt Widgets test. The private desktop is never activated.
// The Win32 popup has the same owner chain as Godot's --wid window.
#include "PreviewViewport.h"

#include <QApplication>
#include <QDebug>
#include <QMenu>
#include <QStackedWidget>

namespace {

#define CHECK(expression) \
    do { \
        if (!(expression)) { \
            qCritical() << "FAIL" << __LINE__ << #expression; \
            return 1; \
        } \
    } while (false)

HWND makePopup(QWidget &parent) {
    return CreateWindowExW(WS_EX_TOOLWINDOW, L"STATIC", nullptr, WS_POPUP, 0, 0, 1, 1,
            reinterpret_cast<HWND>(parent.winId()), nullptr, GetModuleHandleW(nullptr), nullptr);
}

bool above(HWND upper, HWND lower) {
    for (HWND window = GetWindow(lower, GW_HWNDPREV); window; window = GetWindow(window, GW_HWNDPREV)) {
        if (window == upper) {
            return true;
        }
    }
    return false;
}

int exercise() {
    QStackedWidget form;
    form.setAttribute(Qt::WA_ShowWithoutActivating);
    PreviewViewport viewport;
    QWidget image;
    form.addWidget(&viewport);
    form.addWidget(&image);
    form.setGeometry(60, 70, 480, 320);
    form.show();
    QApplication::processEvents();

    const HWND owner = reinterpret_cast<HWND>(form.winId());
    HWND renderer = makePopup(viewport);
    CHECK(renderer && GetWindow(renderer, GW_OWNER) == owner);
    const auto sync = [&](bool enabled = true) {
        QApplication::processEvents();
        return viewport.syncNativeWindow(reinterpret_cast<quintptr>(renderer), enabled);
    };
    const auto aligned = [&] {
        RECT rect{};
        return GetWindowRect(renderer, &rect) &&
                viewport.screenBounds() == QRect(rect.left, rect.top, rect.right - rect.left, rect.bottom - rect.top);
    };

    // A window can stay fully exposed while Windows has no foreground HWND.
    ShowWindow(renderer, SW_SHOWNOACTIVATE);
    CHECK(IsWindowVisible(renderer) && !GetForegroundWindow());
    CHECK(sync());
    CHECK(IsWindowVisible(renderer) && aligned());
    ShowWindow(renderer, SW_HIDE);
    CHECK(sync() && IsWindowVisible(renderer));
    form.setGeometry(130, 110, 530, 380);
    CHECK(sync() && aligned());
    // Recover if the native surface drifts while the Qt geometry is unchanged.
    CHECK(SetWindowPos(renderer, nullptr, 3, 5, 120, 80, SWP_NOACTIVATE | SWP_NOZORDER));
    CHECK(!aligned() && sync() && aligned());

    // A camera click may raise the renderer over a tool which is already open.
    QWidget tool(&form, Qt::Tool);
    tool.setAttribute(Qt::WA_ShowWithoutActivating);
    tool.setGeometry(form.geometry().adjusted(20, 20, -40, -40));
    tool.show();
    CHECK(sync());
    const HWND overlay = reinterpret_cast<HWND>(tool.winId());
    CHECK(IsWindowVisible(overlay));
    CHECK(SetWindowPos(renderer, HWND_TOP, 0, 0, 0, 0, SWP_NOACTIVATE | SWP_NOMOVE | SWP_NOSIZE));
    CHECK(above(renderer, overlay));
    CHECK(sync() && above(overlay, renderer) && above(renderer, owner));
    QMenu menu(&form);
    menu.addAction(QStringLiteral("Reset View"));
    menu.popup(viewport.mapToGlobal(QPoint(40, 40)));
    CHECK(sync() && menu.isVisible() && above(reinterpret_cast<HWND>(menu.winId()), renderer));
    menu.hide();
    tool.hide();
    CHECK(sync() && IsWindowVisible(renderer) && aligned());

    form.setCurrentWidget(&image);
    CHECK(!sync() && !IsWindowVisible(renderer));
    form.setCurrentWidget(&viewport);
    CHECK(sync() && IsWindowVisible(renderer));
    form.showMinimized();
    CHECK(!sync() && !IsWindowVisible(renderer));
    form.showNormal();
    CHECK(sync() && IsWindowVisible(renderer) && aligned());
    CHECK(!sync(false) && !IsWindowVisible(renderer));
    CHECK(sync() && IsWindowVisible(renderer));

    viewport.detachNativeWindow();
    QApplication::processEvents();
    CHECK(!viewport.nativeVisible() && !IsWindowVisible(renderer));
    DestroyWindow(renderer);
    renderer = makePopup(viewport);
    CHECK(renderer && sync() && IsWindowVisible(renderer) && aligned());
    form.hide();
    CHECK(!sync() && !IsWindowVisible(renderer));
    viewport.detachNativeWindow();
    DestroyWindow(renderer);
    qInfo() << "PASS preview visibility, stacking, geometry and reattachment";
    return 0;
}

} // namespace

int main(int argc, char **argv) {
    // Bind before Qt creates any native window. Never fall back to the user's desktop.
    const auto name = QStringLiteral("KitViewportTest-%1").arg(GetCurrentProcessId()).toStdWString();
    const HDESK desktop = CreateDesktopW(name.c_str(), nullptr, nullptr, 0, GENERIC_ALL, nullptr);
    if (!desktop || !SetThreadDesktop(desktop)) {
        qCritical() << "Cannot isolate the preview test" << GetLastError();
        return 2;
    }
    QApplication app(argc, argv);
    return exercise();
}

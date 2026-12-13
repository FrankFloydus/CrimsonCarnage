// Standalone Windows regression. Use the same objects as the application and
// -fno-access-control for this file. Arguments are the game root and engine.
#include "Appearance.h"
#include "EnvironmentDialog.h"
#include "MainWindow.h"
#include "RegionDialog.h"
#include "RenderWindow.h"
#include "WorldspaceDialog.h"

#include <QApplication>
#include <QFile>
#include <QSettings>
#include <QTemporaryDir>
#include <QTest>
#include <windows.h>

#define CHECK(test) do { if (!(test)) { qCritical() << "FAIL" << __LINE__ << #test; return 1; } } while (false)

static QImage iconPixels(QWidget &window, WPARAM size) {
    const auto handle = reinterpret_cast<HWND>(window.winId());
    const auto icon = reinterpret_cast<HICON>(SendMessageW(handle, WM_GETICON, size, 0));
    return icon ? QImage::fromHICON(icon) : QImage();
}

int main(int argc, char **argv) {
    const auto name = QStringLiteral("KitIconTest-%1").arg(GetCurrentProcessId()).toStdWString();
    const auto desktop = CreateDesktopW(name.c_str(), nullptr, nullptr, 0, GENERIC_ALL, nullptr);
    CHECK(desktop && SetThreadDesktop(desktop));
    QApplication app(argc, argv);
    QTemporaryDir preferences;
    CHECK(preferences.isValid());
    QSettings::setDefaultFormat(QSettings::IniFormat);
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, preferences.path());
    app.setApplicationName("KitIconTest");
    app.setOrganizationName("IsolatedDreadKitRegression");
    CHECK(QSettings().fileName().startsWith(preferences.path()));
    const auto args = app.arguments();
    CHECK(args.size() >= 3);
    const auto game = args.at(args.size() - 2);
    const auto kit = game + "/CreationKit";
    QFile file(kit + "/bin/DreadCreationKit.ico");
    QFile embedded(":/branding/dread_creation_kit.ico");
    CHECK(file.open(QIODevice::ReadOnly) && embedded.open(QIODevice::ReadOnly));
    CHECK(file.size() > 0 && file.readAll() == embedded.readAll());
    const QIcon icon(file.fileName());
    for (const int size : {16, 20, 24, 32, 40, 48, 64, 128, 256}) {
        CHECK(icon.availableSizes().contains(QSize(size, size)));
    }
    app.setWindowIcon(icon);
    Appearance::apply(app);

    WorkspacePaths paths{game, args.last(), kit + "/bridge/content_bridge.gd"};
    MainWindow main(paths);
    main.firstWorldRead_ = false;
    main.show();
    main.objectWindow_->show();
    main.renderer3D_->show();
    for (int tick = 0; tick < 600 && main.busy_; ++tick) QTest::qWait(50);
    CHECK(!main.busy_);
    RegionDialog scene(paths, &main, RegionDialog::Mode::Scene);
    QCoreApplication::removePostedEvents(&scene, QEvent::MetaCall);
    WorldspaceDialog world(paths, {}, {});
    EnvironmentDialog environment(paths, {});
    QList<QWidget *> windows{&main, main.objectWindow_, main.renderer3D_, &world, &environment};
    CHECK(!scene.previewTools().isEmpty());
    windows.append(scene.previewTools());
    for (QWidget *window : windows) {
        CHECK(window && window->isWindow());
        CHECK(window->windowIcon().cacheKey() == icon.cacheKey());
        window->winId();
    }
    for (const auto size : {ICON_SMALL, ICON_BIG}) {
        const auto expected = iconPixels(main, size);
        CHECK(!expected.isNull());
        for (auto *window : windows) {
            if (iconPixels(*window, size) != expected) {
                qCritical() << "FAIL Windows icon" << window->windowTitle() << size;
                return 1;
            }
        }
    }
    qInfo() << "PASS Kit ICO, embedded data and both Windows icon sizes on" << windows.size() << "windows";
    return 0;
}

// Standalone Windows Qt Test harness. Compile with -fno-access-control.
// Test actual native hit-testing and inject Qt's drag events on a private desktop.
#include "PreviewViewport.h"
#include "RegionDialog.h"
#include "RenderWindow.h"
#include "WorldObjectPanel.h"

#include <QApplication>
#include <QCheckBox>
#include <QDragEnterEvent>
#include <QDropEvent>
#include <QFile>
#include <QJsonDocument>
#include <QMimeData>
#include <QSettings>
#include <QTemporaryDir>
#include <QTest>
#include <QTreeWidget>

#define CHECK(test) do { if (!(test)) { qCritical() << "FAIL" << __LINE__ << #test; return 1; } } while (false)

static QJsonObject readJson(const QString &path) {
    QFile file(path);
    return file.open(QIODevice::ReadOnly) ? QJsonDocument::fromJson(file.readAll()).object() : QJsonObject{};
}

int main(int argc, char **argv) {
    const auto name = QStringLiteral("KitDropTest-%1").arg(GetCurrentProcessId()).toStdWString();
    const auto desktop = CreateDesktopW(name.c_str(), nullptr, nullptr, 0, GENERIC_ALL, nullptr);
    CHECK(desktop && SetThreadDesktop(desktop));
    QApplication app(argc, argv);
    app.setOrganizationName("IsolatedPreview");
    app.setApplicationName("ObjectDropTest");
    QTemporaryDir preferences;
    CHECK(preferences.isValid());
    QSettings::setDefaultFormat(QSettings::IniFormat);
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, preferences.path());
    CHECK(QSettings().fileName().startsWith(preferences.path()));
    RenderWindow render;
    RegionDialog scene({preferences.path(), {}, {}}, nullptr, RegionDialog::Mode::Scene);
    QCoreApplication::removePostedEvents(&scene, QEvent::MetaCall);
    render.setGeometry(25, 30, 600, 375);
    render.presentNative(&scene, "Drop test");
    QTest::qWait(10);
    const auto hwnd = CreateWindowExW(WS_EX_TOOLWINDOW, L"BUTTON", nullptr, WS_POPUP, 0, 0, 1, 1,
            reinterpret_cast<HWND>(render.viewport()->winId()), nullptr, GetModuleHandleW(nullptr), nullptr);
    CHECK(hwnd);
    scene.previewWindow_ = reinterpret_cast<quintptr>(hwnd);
    scene.syncPreviewWindow();
    scene.previewSession_ = std::make_unique<QTemporaryDir>();
    CHECK(scene.previewSession_->isValid());
    scene.previewReady_ = true;
    scene.previewRendering_ = true;
    scene.loading_ = false;
    scene.applyPropState(1, {{"items", QJsonArray{}}, {"writable", true}});
    auto *panel = scene.worldObjects_;
    CHECK(panel->isEnabled() && !panel->isHidden());
    panel->repeat_->setChecked(true);
    const auto path = QStringLiteral("res://models/props/furniture/stone_bench.tscn");
    render.beginObjectDrag("Material", path);
    CHECK(!render.dropSurface_);
    render.beginObjectDrag("Static", path);
    auto *surface = render.dropSurface_.data();
    CHECK(surface && surface->isVisible());
    QTest::qWait(10);
    scene.syncPreviewWindow();
    const auto bounds = render.viewport()->screenBounds();
    const auto nativeTarget = reinterpret_cast<HWND>(surface->winId());
    CHECK(WindowFromPoint({bounds.center().x(), bounds.center().y()}) == nativeTarget);
    QMimeData mime;
    const auto center = surface->rect().center();
    QDragEnterEvent invalid(center, Qt::CopyAction, &mime, Qt::LeftButton, Qt::NoModifier);
    app.sendEvent(surface, &invalid);
    CHECK(!invalid.isAccepted());
    mime.setData("application/x-dread-origin-asset", QJsonDocument(QJsonObject{{"path", path}, {"type", "Static"}}).toJson());
    QDragEnterEvent enter(center, Qt::CopyAction, &mime, Qt::LeftButton, Qt::NoModifier);
    app.sendEvent(surface, &enter);
    CHECK(enter.isAccepted());
    QTest::qWait(50);
    const auto sample = scene.previewSession_->filePath("prop_drag.json");
    const auto hover = readJson(sample);
    CHECK(hover.value("asset") == path && qAbs(hover.value("u").toDouble() - 0.5) < 0.01);
    CHECK(hover.value("repeat").toBool());
    QDragLeaveEvent leave;
    app.sendEvent(surface, &leave);
    QTest::qWait(10);
    CHECK(readJson(sample).isEmpty() && scene.pendingCommands_.isEmpty());
    app.sendEvent(surface, &enter);
    const auto point = QPoint(surface->width() / 4, surface->height() / 3);
    QDropEvent drop(point, Qt::CopyAction, &mime, Qt::LeftButton, Qt::NoModifier);
    app.sendEvent(surface, &drop);
    CHECK(drop.isAccepted());
    render.endObjectDrag();
    QTest::qWait(20);
    const auto request = readJson(scene.previewSession_->filePath("request.json"));
    CHECK(request.value("action") == "props" && request.value("command") == "drop" && request.value("asset") == path);
    CHECK(qAbs(request.value("u").toDouble() - 0.25) < 0.01 && qAbs(request.value("v").toDouble() - 1.0 / 3.0) < 0.01);
    CHECK(!render.dropSurface_ && readJson(sample).isEmpty() && IsWindowVisible(hwnd));
    CHECK(WindowFromPoint({bounds.center().x(), bounds.center().y()}) == hwnd);
    scene.previewAction_.clear();
    const QJsonArray items{QJsonObject{{"id", "a"}, {"name", "Rock"}}, QJsonObject{{"id", "b"}, {"name", "Tree"}}};
    scene.applyPropState(2, {{"items", items}, {"selected", "a"}, {"selection", QJsonArray{"b", "a"}}, {"writable", true}});
    CHECK(scene.propPicker_->selectedItems().size() == 2 && scene.propPicker_->currentItem()->text(0) == "Rock");
    scene.stopPreview();
    DestroyWindow(hwnd);
    qInfo() << "PASS native drop target, hover, leave, final coordinates, selection and teardown.";
    return 0;
}

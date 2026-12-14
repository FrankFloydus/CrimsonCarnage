#include "Appearance.h"
#include "MainWindow.h"

#include <QAbstractItemView>
#include <QAbstractScrollArea>
#include <QAbstractSpinBox>
#include <QSlider>
#include <QApplication>
#include <QComboBox>
#include <QCommandLineParser>
#include <QDir>
#include <QFileInfo>
#include <QIcon>
#include <QLineEdit>
#include <QLocale>
#include <QWheelEvent>

#ifdef Q_OS_WIN
#include <windows.h>
#include <shobjidl.h>
#endif

namespace {

class AuthoringWheelFilter final : public QObject {
    bool eventFilter(QObject *watched, QEvent *event) override {
        if (event->type() != QEvent::Wheel) {
            return false;
        }
        auto *combo = qobject_cast<QComboBox *>(watched);
        if (!combo) {
            if (auto *editor = qobject_cast<QLineEdit *>(watched)) {
                auto *owner = qobject_cast<QComboBox *>(editor->parentWidget());
                if (owner && owner->lineEdit() == editor) {
                    combo = owner;
                }
            }
        }
        QWidget *control = combo;
        if (combo && combo->view()->isVisible()) return false;
        if (!combo) {
            // Scroll long property sheets without changing every control under the pointer.
            control = qobject_cast<QSlider *>(watched);
            if (!control) control = qobject_cast<QAbstractSpinBox *>(watched);
            if (!control || control->hasFocus() || control->isAncestorOf(QApplication::focusWidget())) return false;
        }
        bool inScrollArea = false;

        const auto *wheel = static_cast<QWheelEvent *>(event);
        for (auto *parent = control->parentWidget(); parent; parent = parent->parentWidget()) {
            if (auto *area = qobject_cast<QAbstractScrollArea *>(parent)) {
                inScrollArea = true;
                auto *viewport = area->viewport();
                QWheelEvent scroll(viewport->mapFromGlobal(wheel->globalPosition()), wheel->globalPosition(),
                                   wheel->pixelDelta(), wheel->angleDelta(), wheel->buttons(), wheel->modifiers(),
                                   wheel->phase(), wheel->inverted(), wheel->source(), wheel->pointingDevice());
                scroll.setTimestamp(wheel->timestamp());
                scroll.ignore();
                QCoreApplication::sendEvent(viewport, &scroll);
                if (scroll.isAccepted()) {
                    break;
                }
            }
            if (parent->isWindow()) {
                break;
            }
        }
        if (!combo && !inScrollArea) return false;
        event->accept();
        return true;
    }
};

WorkspacePaths locateWorkspace() {
    QDir directory(QCoreApplication::applicationDirPath());
    for (int level = 0; level < 4; ++level) {
        QDir project(directory);
        if (!project.exists(QStringLiteral("project.godot"))) {
            project.setPath(directory.filePath(QStringLiteral("DreadOrigin")));
        }
        const QString bridge = project.filePath(QStringLiteral("CreationKit/bridge/content_bridge.gd"));
        if (QFileInfo(project.filePath(QStringLiteral("project.godot"))).isFile() && QFileInfo(bridge).isFile()) {
            const QString localEngine = project.filePath(QStringLiteral("DreadEngine.exe"));
            const QString workspaceEngine = QDir::cleanPath(project.filePath(QStringLiteral("../DreadEngine.exe")));
            return {project.absolutePath(), QFileInfo(localEngine).isFile() ? localEngine : workspaceEngine, bridge};
        }
        if (!directory.cdUp()) {
            break;
        }
    }
    return {};
}

QString absolutePath(const QString &path) {
    return path.isEmpty() ? QString() : QFileInfo(path).absoluteFilePath();
}

}

int main(int argc, char **argv) {
#ifdef Q_OS_WIN
    SetCurrentProcessExplicitAppUserModelID(L"DreadOrigin.CreationKit");
#endif
    QApplication application(argc, argv);
    AuthoringWheelFilter authoringWheelFilter;
    application.installEventFilter(&authoringWheelFilter);
    QLocale::setDefault(QLocale::c());
    application.setApplicationName(QStringLiteral("Dread Creation Kit"));
    application.setApplicationVersion(QStringLiteral("0.1.0"));
    application.setOrganizationName(QStringLiteral("Dread Origin"));
    // Let every top-level window inherit the same icon, including the detached tools.
    const QString iconPath = QDir(QCoreApplication::applicationDirPath()).filePath(QStringLiteral("DreadCreationKit.ico"));
    QIcon kitIcon(iconPath);
    if (kitIcon.availableSizes().isEmpty()) {
        kitIcon = QIcon(QStringLiteral(":/branding/dread_creation_kit.ico"));
    }
    application.setWindowIcon(kitIcon);
    Appearance::apply(application);

    QCommandLineParser parser;
    parser.setApplicationDescription(QStringLiteral("Author Dread Origin content records."));
    parser.addHelpOption();
    parser.addVersionOption();
    const QCommandLineOption project(QStringLiteral("project"), QStringLiteral("Godot project directory."), QStringLiteral("directory"));
    const QCommandLineOption godot(QStringLiteral("godot"), QStringLiteral("Custom Godot editor executable."), QStringLiteral("executable"));
    const QCommandLineOption bridge(QStringLiteral("bridge"), QStringLiteral("Content bridge script."), QStringLiteral("script"));
    parser.addOptions({project, godot, bridge});
    parser.process(application);

    WorkspacePaths paths = locateWorkspace();
    if (parser.isSet(project)) {
        paths.project = absolutePath(parser.value(project));
    }
    if (parser.isSet(godot)) {
        paths.godot = absolutePath(parser.value(godot));
    }
    if (parser.isSet(bridge)) {
        paths.bridge = absolutePath(parser.value(bridge));
    }

    MainWindow window(std::move(paths));
    window.showWorkspace();
    return application.exec();
}

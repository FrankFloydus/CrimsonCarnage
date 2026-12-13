// Standalone Windows performance test. Never show the host or drive the user's input.
#include <QApplication>
#include <QDir>
#include <QFile>
#include <QProcess>
#include <QTimer>
#include <QWidget>

int main(int argc, char **argv) {
    QApplication app(argc, argv);
    const auto args = app.arguments();
    if (args.size() != 5) {
        qCritical("Expected engine, project root, fresh session folder and res:// level.");
        return 2;
    }
    const QDir session(args[3]);
    if (!session.isAbsolute() || !session.exists("preview_environment.json") || session.exists("probe.log")
            || session.exists("request.json") || session.exists("ready.json")) {
        qCritical("Provide an unused session with preview_environment.json.");
        return 2;
    }
    QWidget container;
    container.setAttribute(Qt::WA_NativeWindow);
    container.setAttribute(Qt::WA_ShowWithoutActivating);
    container.resize(1918, 957);

    QProcess worker;
    worker.setWorkingDirectory(args[2]);
    worker.setProcessChannelMode(QProcess::MergedChannels);
    worker.setStandardOutputFile(session.filePath("probe.log"));
    QObject::connect(&worker, &QProcess::finished, &app, [&](int rc, QProcess::ExitStatus status) {
        app.exit(status == QProcess::NormalExit ? rc : 8);
    });
    QTimer::singleShot(90000, &app, [&] {
        worker.kill();
        app.exit(9);
    });
    worker.start(args[1], {"--path", args[2], "--rendering-method", "forward_plus", "--rendering-driver", "d3d12",
            "--audio-driver", "Dummy", "--wid", QString::number(container.winId()), "--resolution", "1918x957",
            "--script", "res://CreationKit/tests/smooth_preview_probe.gd", "--", args[3], args[4], "scene"});
    if (!worker.waitForStarted(5000)) {
        qCritical() << worker.errorString();
        return 6;
    }
    return app.exec();
}

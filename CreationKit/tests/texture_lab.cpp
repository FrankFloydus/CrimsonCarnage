// Standalone Qt Widgets + Qt Test check. The test binary also acts as an isolated
// CLI fixture. No real account, production images, or network access are needed.

#include "TextureCanvas.h"
#include "TextureLabDialog.h"
#include "TextureLabPane.h"
#include "TextureLabStorage.h"

#include <QAction>
#include <QApplication>
#include <QComboBox>
#include <QCheckBox>
#include <QDebug>
#include <QFileDialog>
#include <QFontDatabase>
#include <QListWidget>
#include <QMenuBar>
#include <QMessageBox>
#include <QPlainTextEdit>
#include <QPushButton>
#include <QSettings>
#include <QSignalSpy>
#include <QTabWidget>
#include <QTemporaryDir>
#include <QTextBrowser>
#include <QTimer>
#include <QToolBar>
#include <QToolButton>
#include <QUuid>
#include <QtTest/QTest>

namespace {

#define REQUIRE(test) do { if (!(test)) { qCritical() << "FAIL" << __LINE__ << #test; return 1; } } while (false)

// Exercise normal JSON events, separate processes and thread resumption using
// tiny local PNGs. Only run this branch in the disposable fixture directory.
int simulate(const QStringList &args) {
    const QString home = qEnvironmentVariable("CODEX_HOME");
    REQUIRE(!home.isEmpty() && QFileInfo(home) == QFileInfo(QCoreApplication::applicationDirPath()));
    QFile input;
    REQUIRE(input.open(stdin, QIODevice::ReadOnly));
    if (args.contains("app-server")) {
        REQUIRE(input.readLine().contains("initialize"));
        puts(R"({"id":1,"result":{}})");
        fflush(stdout);
        REQUIRE(input.readLine().contains("initialized"));
        REQUIRE(input.readLine().contains("account/rateLimits/read"));
        puts(R"({"id":2,"result":{"rateLimits":{"secondary":{"usedPercent":26,"windowDurationMins":10080}}}})");
        return 0;
    }
    REQUIRE(args.contains("exec") && args.contains("read-only"));
    const QByteArray prompt = input.readAll();
    const bool sand = prompt.contains("Fixture Sand");
    const QString id = sand ? "e4b85caa-4807-48d0-bbc2-531dfe20bc85" : "9f3ca79d-d856-43dc-af4a-0b9a489db7ee";
    if (prompt.contains("Fixture Sand revision")) {
        REQUIRE(args.contains("resume") && args.value(args.indexOf("resume") + 1) == id);
    }
    printf("{\"type\":\"thread.started\",\"thread_id\":\"%s\"}\n", qPrintable(id));
    puts(R"({"type":"turn.started"})");
    puts(R"({"type":"item.completed","item":{"type":"agent_message","phase":"commentary","text":"Generating..."}})");
    fflush(stdout);
    const QDir output(home + "/generated_images/" + id);
    REQUIRE(QDir().mkpath(output.path()));
    const QString filename = "exec-" + QUuid::createUuid().toString(QUuid::WithoutBraces) + ".png";
    QImage generated(sand ? QSize(96, 96) : QSize(128, 128), QImage::Format_RGB32);
    generated.fill(sand ? qRgb(202, 177, 115) : qRgb(151, 185, 218));
    REQUIRE(generated.save(output.filePath(filename)));
    if (sand) {
        QThread::msleep(150);
    }
    puts(R"({"type":"item.completed","item":{"type":"agent_message","text":"Image ready!"}})");
    puts(R"({"type":"turn.completed"})");
    return 0;
}

bool reachable(QWidget *widget) {
    return widget && widget->isVisible() && widget->visibleRegion().contains(widget->rect().center());
}

int exercise(const QString &project) {
    TextureLabDialog dialog(project);
    dialog.resize(630, 405);
    dialog.show();
    QTest::qWait(50);
    auto *tabs = dialog.findChild<QTabWidget *>("textureConversations");
    auto *add = dialog.findChild<QToolButton *>("textureAddTab");
    auto *cleanup = dialog.findChild<QAction *>("textureCleanup");
    auto *weekly = dialog.findChild<QToolButton *>("textureWeeklyLimit");
    REQUIRE(tabs && tabs->count() == 1 && reachable(add) && reachable(weekly));
    REQUIRE(!dialog.findChild<QMenuBar *>()->findChild<QAction *>("textureSave"));
    auto *sand = qobject_cast<TextureLabPane *>(tabs->currentWidget());
    REQUIRE(sand);
    auto *sandPrompt = sand->findChild<QPlainTextEdit *>("texturePrompt");
    auto *sandImages = sand->findChild<QComboBox *>("textureGeneratedImages");
    auto *sandSave = sand->findChild<QAction *>("textureSave");
    REQUIRE(sandSave && !sandSave->isEnabled());
    REQUIRE(sand->findChild<QToolBar *>()->actions().contains(sandSave));
    sand->findChild<QAction *>("textureRequestSeamless")->setChecked(false);
    sandPrompt->setPlainText("Fixture Sand");
    sand->findChild<QPushButton *>("textureSend")->click();
    REQUIRE(sand->busy() && !cleanup->isEnabled() && add->isEnabled());
    add->click();
    auto *ice = qobject_cast<TextureLabPane *>(tabs->currentWidget());
    REQUIRE(tabs->count() == 2 && ice && ice != sand && !ice->busy());
    REQUIRE(ice->findChild<QAction *>("textureRequestSeamless")->isChecked());
    auto *iceImages = ice->findChild<QComboBox *>("textureGeneratedImages");
    auto *icePrompt = ice->findChild<QPlainTextEdit *>("texturePrompt");
    REQUIRE(icePrompt->toPlainText().isEmpty() && iceImages->count() == 0);
    icePrompt->setPlainText("Fixture Ice");
    ice->findChild<QPushButton *>("textureSend")->click();
    REQUIRE(ice->busy() && sand->busy());
    QTimer::singleShot(0, &dialog, [] {
        if (auto *box = qobject_cast<QMessageBox *>(QApplication::activeModalWidget())) {
            box->reject();
        }
    });
    REQUIRE(!dialog.close() && dialog.isVisible() && tabs->count() == 2);
    dialog.activateWindow();
    REQUIRE(QTest::qWaitFor([&] { return !sand->busy() && !ice->busy() && weekly->text().contains("74%"); }, 6000));
    if (iceImages->count() != 1 || sandImages->count() != 1) {
        qCritical() << ice->findChild<QTextBrowser *>()->toPlainText() << sand->findChild<QTextBrowser *>()->toPlainText();
    }
    REQUIRE(tabs->currentWidget() == ice && iceImages->count() == 1 && sandImages->count() == 1);
    REQUIRE(dialog.rect().contains(QRect(weekly->mapTo(&dialog, QPoint()), weekly->size())));
    REQUIRE(iceImages->currentData() != sandImages->currentData());
    REQUIRE(ice->findChild<QTextBrowser *>()->toPlainText() == "You\nFixture Ice");
    REQUIRE(sand->findChild<QTextBrowser *>()->toPlainText() == "You\nFixture Sand");
    REQUIRE(cleanup->isEnabled() && sandSave->isEnabled());
    auto *repeat = ice->findChild<QPushButton *>("textureRepeatView");
    auto *fit = ice->findChild<QPushButton *>("textureFit");
    auto *canvas = ice->findChild<TextureCanvas *>();
    REQUIRE(reachable(fit) && reachable(repeat) && reachable(canvas));
    auto *green = ice->findChild<QCheckBox *>("imageChannelG");
    REQUIRE(reachable(green));
    const auto raw = canvas->annotatedImage();
    green->click();
    REQUIRE(!green->isChecked() && canvas->annotatedImage() == raw);
    REQUIRE(sand->findChild<QCheckBox *>("imageChannelG")->isChecked());
    green->click();
    repeat->click();
    REQUIRE(!repeat->isChecked());
    const QString iceFile = iceImages->currentData().toString();
    const QString reference = sandImages->currentData().toString();
    dialog.attachReference(reference);
    dialog.attachReference(reference);
    REQUIRE(ice->findChild<QListWidget *>()->count() == 1 && sand->findChild<QListWidget *>()->count() == 0);
    QTest::qWait(10);
    REQUIRE(ice->protectedPaths().contains(reference) && !ice->findChild<QAction *>("textureSave")->isEnabled());
    REQUIRE(reachable(ice->findChild<QPushButton *>("textureSend")));
    ice->findChild<QAction *>("textureRemoveReference")->trigger();
    REQUIRE(iceImages->currentIndex() == 0);
    icePrompt->setPlainText("draft");
    tabs->setCurrentWidget(sand);
    REQUIRE(sand->findChild<QPushButton *>("textureRepeatView")->isChecked());
    sandPrompt->setPlainText("Fixture Sand revision");
    sand->findChild<QPushButton *>("textureSend")->click();
    REQUIRE(QTest::qWaitFor([&] { return !sand->busy(); }, 6000));
    REQUIRE(sandImages->count() == 2 && sandImages->currentIndex() == 1);
    tabs->setCurrentWidget(ice);
    REQUIRE(!repeat->isChecked() && icePrompt->toPlainText() == "draft");
    dialog.resize(1230, 435);
    repeat->click();
    fit->click();
    QTest::qWait(30);
    REQUIRE(canvas->width() > canvas->height() * 2);
    const QImage original = canvas->annotatedImage();
    REQUIRE(original.size() == QSize(128, 128));
    // Draw on a copy beyond the old 3 x 3 footprint. It must wrap into one clean tile.
    ice->findChild<QAction *>("textureDraw")->trigger();
    QTest::mouseClick(canvas, Qt::LeftButton, Qt::NoModifier, QPoint(12, canvas->height() / 2));
    REQUIRE(canvas->hasMarks() && canvas->annotatedImage() != original);
    ice->findChild<QAction *>("textureUseMarked")->trigger();
    auto *queued = ice->findChild<QListWidget *>();
    REQUIRE(queued->count() == 1);
    const QString marked = queued->item(0)->data(Qt::UserRole).toString();
    REQUIRE(QImage(marked) == canvas->annotatedImage().convertToFormat(QImage::Format_ARGB32));
    const QString saved = QDir(project).filePath("textures/generated/texture.png");
    // Run Ctrl+Shift+S with two different-sized results selected. Only the active original is exported.
    QSignalSpy saves(&dialog, &TextureLabDialog::textureSaved);
    QTimer::singleShot(40, &dialog, [] {
        if (auto *picker = qobject_cast<QFileDialog *>(QApplication::activeModalWidget())) {
            static_cast<QDialog *>(picker)->accept();
        }
    });
    QTimer::singleShot(1500, &dialog, [] {
        if (auto *modal = QApplication::activeModalWidget()) {
            modal->close();
        }
    });
    QTest::keyClick(canvas, Qt::Key_S, Qt::ControlModifier | Qt::ShiftModifier);
    REQUIRE(saves.count() == 1 && QFileInfo(saves.first().first().toString()) == QFileInfo(saved));
    REQUIRE(QImage(saved) == original);
    ice->findChild<QAction *>("textureUndoMark")->trigger();
    REQUIRE(!canvas->hasMarks() && canvas->annotatedImage() == original);
    dialog.activateWindow();
    REQUIRE(QTest::qWaitForWindowActive(&dialog));
    QTest::keyClick(canvas, Qt::Key_W, Qt::ControlModifier);
    REQUIRE(!QFileInfo::exists(marked) && QFileInfo::exists(saved));
    REQUIRE(tabs->count() == 1 && tabs->currentWidget() == sand && sandImages->count() == 2);
    // Only the closed fixture tab should be eligible. The active history, its
    // earlier revisions and the project copy must all survive a global cleanup.
    REQUIRE(QFileInfo(TextureLabCli::home(project)) == QFileInfo(QDir(project).absoluteFilePath("..")));
    auto *storage = dialog.findChild<TextureLabStorage *>();
    QSignalSpy cleaned(storage, &TextureLabStorage::cleanupFinished);
    QTimer answer;
    QObject::connect(&answer, &QTimer::timeout, &dialog, [] {
        if (auto *box = qobject_cast<QMessageBox *>(QApplication::activeModalWidget())) {
            if (auto *remove = box->button(QMessageBox::Discard)) {
                remove->click();
            } else {
                box->accept();
            }
        }
    });
    answer.start(10);
    cleanup->trigger();
    REQUIRE(QTest::qWaitFor([&] { return cleaned.count() == 1; }, 5000));
    answer.stop();
    REQUIRE(cleaned.first().first().toInt() == 1 && !QFileInfo::exists(iceFile) && QFileInfo::exists(saved));
    REQUIRE(QFileInfo::exists(reference) && QFileInfo::exists(sandImages->currentData().toString()));
    dialog.activateWindow();
    REQUIRE(QTest::qWaitForWindowActive(&dialog));
    QTest::keyClick(sandPrompt, Qt::Key_T, Qt::ControlModifier);
    REQUIRE(tabs->count() == 2 && tabs->currentIndex() == 1);
    tabs->tabCloseRequested(0);
    REQUIRE(tabs->count() == 1 && tabs->currentWidget()->findChild<QComboBox *>("textureGeneratedImages")->count() == 0);
    qInfo() << "Texture Lab parallel conversations, history, wrap, save, cleanup protection and tab closure passed";
    return 0;
}

} // namespace

int main(int argc, char **argv) {
    if (argc > 1) {
        QCoreApplication cli(argc, argv);
        return simulate(cli.arguments());
    }
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QCoreApplication::setAttribute(Qt::AA_DontUseNativeDialogs);
    QApplication app(argc, argv);
    QApplication::setStyle("windows");
#ifdef Q_OS_WIN
    QFontDatabase::addApplicationFont(qEnvironmentVariable("WINDIR") + "/Fonts/segoeui.ttf");
    QApplication::setFont(QFont("Segoe UI", 9));
#endif

    QTemporaryDir fixture;
    REQUIRE(fixture.isValid());
    QSettings::setDefaultFormat(QSettings::IniFormat);
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, fixture.path());
    const QByteArray local = fixture.path().toUtf8();
    qputenv("CODEX_HOME", local);
    qputenv("APPDATA", local);
    qputenv("PATH", local + QDir::listSeparator().toLatin1() + qgetenv("PATH"));
    const auto skill = fixture.filePath("skills/dark-fantasy-game-art");
    REQUIRE(QDir().mkpath(skill));
    QFile file(QDir(skill).filePath("SKILL.md"));
    REQUIRE(file.open(QIODevice::WriteOnly) && file.write("Fixture") > 0);
    file.close();
#ifdef Q_OS_WIN
    const auto program = fixture.filePath("codex.exe");
    // Ensure the command shim lookup also stays inside the test directory.
    QFile shim(fixture.filePath("codex.cmd"));
    REQUIRE(shim.open(QIODevice::WriteOnly));
    shim.close();
#else
    const auto program = fixture.filePath("codex");
#endif
    REQUIRE(QFile::copy(QCoreApplication::applicationFilePath(), program));
    REQUIRE(QFileInfo(TextureLabCli::executable()) == QFileInfo(program));
    const auto project = fixture.filePath("project");
    REQUIRE(QDir().mkpath(project));
    return exercise(project);
}

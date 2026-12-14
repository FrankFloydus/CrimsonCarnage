#include "NativePlay.h"
#include "PreviewWeatherState.h"
#include "PreviewWeatherToolBar.h"
#include "../runtime/Api.h"
#include <QApplication>
#include <QKeyEvent>
#include <QLibrary>
#include <QMainWindow>
#include <QMessageBox>
#include <QMouseEvent>
#include <QPointer>
#include <QSet>
#include <QShortcut>
#include <QStatusBar>
#include <QTimer>
#include <cmath>

namespace {
class GameView final : public QWidget {
    QLibrary library{QCoreApplication::applicationDirPath()+"/DreadRuntime.dll"};
    decltype(&dreadStep) step=nullptr;
    decltype(&dreadClose) stop=nullptr;
    QTimer timer;
    QElapsedTimer elapsed;
    QSet<int> held;
    DreadInput input{};
    QString project, preset;
    bool running=false, captured=false;
    QLabel *viewStatus=nullptr;
    void release() {
        held.clear();
        input.jump=0;
        if(captured) {
            captured=false;
            releaseMouse();
            unsetCursor();
        }
    }
    void readWeather() {
        const auto *state=PreviewWeatherState::instance();
        input.hour=state->timeMinutes()/60.f;
        const QString path=state->effectsEnabled()?state->weatherPath():PreviewWeatherState::clearWeatherPath();
        if(preset==path) return;
        preset=path;
        input.cloud=input.fog=input.rain=input.snow=0;
        if(!path.startsWith("res://") || path.contains("..")) return;
        QFile file(QDir(project).filePath(path.mid(6)));
        if(!file.open(QFile::ReadOnly)) return;
        while(!file.atEnd()) {
            const auto pair=file.readLine().split('=');
            if(pair.size()!=2) continue;
            const auto key=pair[0].trimmed();
            const auto value=std::clamp(pair[1].trimmed().toFloat(),0.f,1.f);
            if(key=="cloud_coverage") input.cloud=value;
            if(key=="fog_density") input.fog=value;
            if(key=="rain") input.rain=value;
            if(key=="snow") input.snow=value;
        }
    }
    void advance() {
        auto ms=elapsed.restart();
        if(!isVisible() || window()->isMinimized() || (!input.fly && !window()->isActiveWindow())) {
            release();
            return;
        }
        input.seconds=std::min(ms*.001f,.1f);
        input.width=qRound(width()*devicePixelRatioF());
        input.height=qRound(height()*devicePixelRatioF());
        if(!input.width || !input.height) return;
        input.forward=int(held.contains(Qt::Key_W))-int(held.contains(Qt::Key_S));
        input.right=int(held.contains(Qt::Key_D))-int(held.contains(Qt::Key_A));
        input.up=int(held.contains(Qt::Key_E))-int(held.contains(Qt::Key_Q));
        readWeather();
        DreadState result{};
        char error[1024]{};
        if(!step(&input,&result,error,sizeof error)) {
            timer.stop();
            release();
            QMessageBox::warning(this,tr("Native Play"),QString::fromUtf8(error));
            window()->close();
            return;
        }
        input.jump=0;
        input.focus=0;
        if(viewStatus) {
            viewStatus->setText(tr("Crimson  |  Saved export  |  WASD move, Q/E height, click to look, Esc release  |  %1 tiles").arg(result.tiles));
            return;
        }
        auto *host=static_cast<QMainWindow*>(window());
        host->statusBar()->showMessage(tr("Click to look  |  WASD move  |  Space jump  |  Esc release  |  F8 stop    •    %1 tiles    •    %2, %3, %4")
            .arg(result.tiles).arg(result.x,0,'f',1).arg(result.y,0,'f',1).arg(result.z,0,'f',1));
    }
public:
    void fly(QLabel *status,float x,float z,float size) {
        viewStatus=status;
        input.fly=input.focus=1;
        input.focusX=x;
        input.focusZ=z+size*.35f;
        input.focusHeight=size*.4f;
        input.pitch=-.8f;
    }
    GameView(QWidget *owner,QString root): QWidget(owner),project(std::move(root)) {
        setAttribute(Qt::WA_NativeWindow);
        setAttribute(Qt::WA_PaintOnScreen);
        setAttribute(Qt::WA_NoSystemBackground);
        setFocusPolicy(Qt::StrongFocus);
        setMouseTracking(true);
        timer.setTimerType(Qt::PreciseTimer);
        connect(PreviewWeatherState::instance(),&PreviewWeatherState::worldChanged,this,[this]{preset.clear();});
        connect(&timer,&QTimer::timeout,this,[this]{advance();});
    }
    QPaintEngine *paintEngine() const override { return nullptr; }
    void paintEvent(QPaintEvent *) override {}
    ~GameView() override {
        timer.stop();
        release();
        if(running) stop();
    }
    QString start(const QString &path) {
        library.setLoadHints(QLibrary::PreventUnloadHint);
        auto open=reinterpret_cast<decltype(&dreadOpen)>(library.resolve("dreadOpen"));
        step=reinterpret_cast<decltype(step)>(library.resolve("dreadStep"));
        stop=reinterpret_cast<decltype(stop)>(library.resolve("dreadClose"));
        if(!open || !step || !stop) return library.errorString();
        char error[1024]{};
        running=open(reinterpret_cast<void*>(winId()),path.toStdWString().c_str(),error,sizeof error);
        if(!running) return QString::fromUtf8(error);
        elapsed.start();
        timer.start(8);
        setFocus();
        return {};
    }
    void focusOutEvent(QFocusEvent *e) override { release(); QWidget::focusOutEvent(e); }
    void mousePressEvent(QMouseEvent *e) override {
        if(e->button()!=Qt::LeftButton) return;
        setFocus();
        captured=true;
        grabMouse();
        setCursor(Qt::BlankCursor);
        QCursor::setPos(mapToGlobal(rect().center()));
    }
    void mouseMoveEvent(QMouseEvent *e) override {
        if(!captured) return;
        const QPoint delta=e->pos()-rect().center();
        if(delta.isNull()) return;
        input.yaw+=delta.x()*.0025f;
        input.pitch=std::clamp(input.pitch-delta.y()*.0025f,-1.54f,1.54f);
        QCursor::setPos(mapToGlobal(rect().center()));
    }
    void keyPressEvent(QKeyEvent *e) override {
        if(e->isAutoRepeat()) return;
        if(e->key()==Qt::Key_Escape) {release();return;}
        if(e->key()==Qt::Key_Space) input.jump=1;
        held.insert(e->key());
    }
    void keyReleaseEvent(QKeyEvent *e) override {
        if(!e->isAutoRepeat()) held.remove(e->key());
    }
};
}
QWidget *createNativeView(QWidget *owner,const QString &project,const QString &level,QLabel *status,
                          float centerX,float centerZ,float size) {
    auto *view=new GameView(owner,project);
    view->fly(status,centerX,centerZ,size);
    const auto path=QCoreApplication::applicationDirPath()+"/"+QFileInfo(level).completeBaseName()+".dworld";
    const auto error=view->start(path);
    if(!error.isEmpty()) {
        delete view;
        QMessageBox::warning(owner,QObject::tr("Native View"),error);
        return nullptr;
    }
    return view;
}
void openNativePlay(QWidget *owner,const QString &project,const QString &level) {
    static QPointer<QMainWindow> active;
    if(active) {active->raise();active->activateWindow();return;}
    auto name=QFileInfo(level).completeBaseName();
    if(name.isEmpty()) {
        auto worlds=QDir(QDir(project).filePath("scenes/levels")).entryList({"*.tscn"},QDir::Files);
        if(worlds.size()==1) name=QFileInfo(worlds.first()).completeBaseName();
    }
    const auto path=QCoreApplication::applicationDirPath()+"/"+name+".dworld";
    if(name.isEmpty() || !QFileInfo::exists(path)) {
        QMessageBox::information(owner,QObject::tr("Native Play"),
            QObject::tr("Select a saved world with a native export in the Render Window. Missing export: %1").arg(path));
        return;
    }
    auto *host=new QMainWindow(owner,Qt::Window);
    active=host;
    host->setObjectName("nativePlay");
    auto *stop=new QShortcut(QKeySequence(Qt::Key_F8),host);
    QObject::connect(stop,&QShortcut::activated,host,&QWidget::close);
    host->setAttribute(Qt::WA_DeleteOnClose);
    host->setWindowTitle(QObject::tr("Native Play — %1").arg(name));
    host->addToolBar(new PreviewWeatherToolBar(host));
    auto *view=new GameView(host,project);
    host->setCentralWidget(view);
    host->statusBar();
    host->resize(1280,800);
    host->show();
    auto error=view->start(path);
    if(!error.isEmpty()) {
        host->close();
        QMessageBox::warning(owner,QObject::tr("Native Play"),error);
    }
}

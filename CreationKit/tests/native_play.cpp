#include "../src/NativePlay.h"
#include <QApplication>
#include <QMainWindow>
#include <QStatusBar>
#include <QTimer>
#include <QMessageBox>
#include <QLabel>
#include <QVBoxLayout>
#include <cstdio>

int main(int argc,char **argv) {
    QApplication app(argc,argv);
    app.setQuitOnLastWindowClosed(false);
    QWidget owner;
    int passes=0;
    bool preview=false;
    QTimer watchdog;
    QObject::connect(&watchdog,&QTimer::timeout,[&]{
        for(auto *w:app.topLevelWidgets()) if(auto *box=qobject_cast<QMessageBox*>(w)) {
            qCritical("%s",qPrintable(box->text()));
            box->reject();
            app.exit(3);
        }
    });
    watchdog.start(100);
    QTimer::singleShot(30000,&app,[&]{app.exit(2);});
    auto run=[&]{
        openNativePlay(&owner,"../..","res://scenes/levels/test.tscn");
        auto *host=owner.findChild<QMainWindow*>("nativePlay");
        if(!host) {app.exit(1);return;}
        host->resize(passes?1280:680,520);
        QTimer::singleShot(1600,host,[&,host]{
            auto text=host->statusBar()->currentMessage();
            qInfo("%s",qPrintable(text));
            if(!text.contains("tiles")) {app.exit(4);return;}
            host->close();
            ++passes;
        });
    };
    QObject::connect(&watchdog,&QTimer::timeout,[&] {
        if(owner.findChild<QMainWindow*>("nativePlay")) return;
        if(passes==2) {
            if(preview) return;
            preview=true;
            auto *page=new QWidget(&owner,Qt::Window);
            auto *layout=new QVBoxLayout(page);
            auto *status=new QLabel(page);
            auto *view=createNativeView(page,"../..","res://scenes/levels/test.tscn",status,-62,-62,125);
            if(!view) {app.exit(5);return;}
            layout->addWidget(view);
            layout->addWidget(status);
            page->resize(880,560);
            page->show();
            QTimer::singleShot(1800,page,[&,page,status]{
                const bool valid=status->text().contains("tiles");
                page->close();
                page->deleteLater();
                app.exit(valid?0:6);
            });
        }
        else run();
    });
    return app.exec();
}

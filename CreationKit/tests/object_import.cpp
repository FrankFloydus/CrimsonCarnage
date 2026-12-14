// Standalone Qt test, -fno-access-control, offscreen platform. Reuses one
// validated project texture in place. Does not stage or import new sources.
#include "MainWindow.h"
#include "EnvironmentDialog.h"
#include "PreviewWeatherState.h"
#include "WorldspaceDialog.h"

#include <QApplication>
#include <QCheckBox>
#include <QDragEnterEvent>
#include <QDropEvent>
#include <QElapsedTimer>
#include <QFileInfo>
#include <QLineEdit>
#include <QMimeData>
#include <QSettings>
#include <QTableView>
#include <QTemporaryDir>
#include <QTest>
#include <QTreeWidget>

#define CHECK(x) do { if (!(x)) { qCritical() << "FAIL" << __LINE__ << #x; return 1; } } while (false)

template <typename F> static bool until(F ready) {
    QElapsedTimer timer;
    timer.start();
    while (!ready() && timer.elapsed() < 15000) {
        QTest::qWait(10);
    }
    return ready();
}

int main(int argc, char **argv) {
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QApplication app(argc, argv);
    app.setQuitOnLastWindowClosed(false);
    QTemporaryDir preferences;
    CHECK(preferences.isValid());
    QSettings::setDefaultFormat(QSettings::IniFormat);
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, preferences.path());
    app.setApplicationName("ObjectImportTest");
    app.setOrganizationName("IsolatedDreadKitRegression");
    const auto args = app.arguments();
    CHECK(args.size() >= 3);
    const auto game = QFileInfo(args[args.size()-2]).canonicalFilePath();
    const auto engine = QFileInfo(args.last()).canonicalFilePath();
    CHECK(!game.isEmpty() && !engine.isEmpty());
    WorkspacePaths paths{game, engine, game + "/CreationKit/bridge/content_bridge.gd"};
    MainWindow window(paths);
    window.firstWorldRead_ = false;
    window.objectWindow_->show();
    CHECK(until([&] { return !window.busy_; }));
    auto *previous = window.objects_->currentItem();
    auto *world = window.objects_->findItems("World Objects", Qt::MatchExactly).value(0);
    CHECK(world);
    window.objects_->setCurrentItem(world);
    CHECK(window.table_->selectionMode() == QAbstractItemView::ExtendedSelection);
    window.search_->setText("shrub");
    if (window.table_->model()->rowCount() >= 2 && previous && previous != world) {
        auto *selection = window.table_->selectionModel();
        for (int i = 0; i < 2; ++i)
            selection->select(window.table_->model()->index(i, 0), QItemSelectionModel::Select | QItemSelectionModel::Rows);
        window.objects_->setCurrentItem(previous);
        CHECK(window.search_->text().isEmpty());
        window.objects_->setCurrentItem(world);
        CHECK(window.search_->text() == "shrub" && selection->selectedRows().size() == 2);
    }
    window.search_->clear();
    QString resource;
    for (const auto &record : std::as_const(window.records_)) {
        if (record.type != "Texture" || !record.path.endsWith(".png")) {
            continue;
        }
        const auto local = game + "/" + record.path.mid(6);
        if (!QFileInfo::exists(local)) {
            continue;
        }
        const auto sample = AssetImport::stage(paths, {local}, AssetImport::Kind::Texture);
        if (!sample.needsImport && sample.importedPaths.size() == 1 && sample.createdPaths.isEmpty()) {
            resource = record.path;
            if (resource.endsWith("sand_03.png")) {
                break;
            }
        }
    }
    CHECK(!resource.isEmpty());
    const QString file = game + "/" + resource.mid(6);
    auto checkImport = [&] {
        return !window.importJob_ && window.selectedRecord() && window.selectedRecord()->path == resource &&
                std::count_if(window.records_.cbegin(), window.records_.cend(), [&](const auto &r) {
                    return r.path == resource && r.type == "Texture";
                }) == 1;
    };
    window.search_->setText("no match 594a");
    window.editedOnly_->setChecked(true);
    window.importLocalFiles(AssetImport::Kind::Texture, {file, file});
    CHECK(window.importJob_ && window.table_->isEnabled());
    CHECK(until(checkImport));
    CHECK(window.currentType_ == "Texture" && window.table_->selectionModel()->hasSelection());
    window.table_->sortByColumn(0, Qt::DescendingOrder);
    window.search_->setText("no match 382f");
    QMimeData mime;
    mime.setUrls({QUrl::fromLocalFile(file)});
    QDragEnterEvent enter(QPoint(2, 2), Qt::CopyAction, &mime, Qt::LeftButton, Qt::NoModifier);
    QApplication::sendEvent(window.table_->viewport(), &enter);
    CHECK(enter.isAccepted());
    QDropEvent drop(QPointF(2, 2), Qt::CopyAction, &mime, Qt::LeftButton, Qt::NoModifier);
    QApplication::sendEvent(window.table_->viewport(), &drop);
    CHECK(drop.isAccepted());
    CHECK(until(checkImport));
    CHECK(window.table_->selectionModel()->hasSelection());
    window.refresh();
    CHECK(until([&] { return !window.busy_; }));
    CHECK(checkImport());
    const auto categories = window.objects_->findItems("Environment", Qt::MatchExactly | Qt::MatchRecursive);
    CHECK(categories.size() == 1);
    window.objects_->setCurrentItem(categories.first());
    CHECK(window.newAction_->isEnabled() && window.newAction_->text().contains("Environment"));
    CHECK(window.table_->model()->columnCount() == 4);
    qInfo() << "PASS import and drag select one row after filter, sort and full refresh" << resource
            << "and World Data Environment menu";
    return 0;
}

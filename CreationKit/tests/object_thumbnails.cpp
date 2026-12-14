// Standalone Qt test with -fno-access-control and the offscreen platform.
// A temporary mountain tests catalogue refresh. Synthetic thumbnails live in the table model.
#include <QTemporaryFile>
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
#include <QDialog>
#include <QDrag>
#include <QHeaderView>
#include <QJsonDocument>
#include <QScrollBar>
#include <memory>
#include "ImageInspectorDialog.h"
#include "MaterialThumbnails.h"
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
    app.setApplicationName("ObjectThumbnailTest");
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
    {
        QTemporaryFile mountain(game + "/models/environment/mountains/catalogue_XXXXXX.tscn");
        CHECK(mountain.open());
        CHECK(mountain.write("[gd_scene format=3]\n[node name=\"CatalogueFixture\" type=\"Node3D\"]\n") > 0);
        const auto path = QStringLiteral("res://models/environment/mountains/") + QFileInfo(mountain).fileName();
        mountain.close();
        window.search_->setText("no match 594a");
        window.editedOnly_->setChecked(true);
        window.focusPublishedRecord("Static", path, QFileInfo(path).completeBaseName());
        window.refresh();
        CHECK(until([&] { return !window.busy_ && window.selectedRecord() && window.selectedRecord()->path == path; }));
        CHECK(window.currentType_ == "Static" && !window.editedOnly_->isChecked() && window.search_->text().isEmpty());
    }
    QString png;
    QString surface;
    for (const auto &record : std::as_const(window.records_)) {
        if (record.type == "Texture" && record.path.endsWith(".png") && png.isEmpty()) {
            png = record.path;
        }
        if (record.type == "Material" && surface.isEmpty()) {
            surface = record.path;
        }
    }
    CHECK(!png.isEmpty() && !surface.isEmpty());
    auto *table = window.table_;
    auto *model = window.recordModel_;
    auto &service = MaterialThumbnails::instance();
    const int preview = RecordTableModel::PreviewColumn;
    window.records_.clear();
    for (int i = 0; i < 50000; ++i) {
        const auto key = QString::number((i * 15991) % 50000).rightJustified(5, '0');
        window.records_.append({"Texture", "Item " + key, "res://textures/" + key + ".png",
                {{"resource_type", "Texture2D"}, {"format", "PNG"}}});
    }
    window.currentType_ = "Texture";
    QElapsedTimer timer;
    timer.start();
    window.refillTable();
    const auto fill = timer.restart();
    table->sortByColumn(0, Qt::DescendingOrder);
    const auto sort = timer.restart();
    window.search_->setText("no match 594a");
    const auto filter = timer.restart();
    CHECK(model->rowCount() == 0);
    window.search_->clear();
    qInfo() << "50,000 rows, milliseconds: fill" << fill << "sort" << sort << "filter" << filter << "clear" << timer.elapsed();
    CHECK(table->model() == model && model->rowCount() == 50000 && model->columnCount() == 4);
    CHECK(model->headerData(preview, Qt::Horizontal).toString() == "Preview");
    CHECK(table->horizontalHeader()->visualIndex(preview) == 0);
    CHECK(model->index(0, 0).data() == "Item 49999");
    table->setCurrentIndex(model->index(49000, preview));
    const auto chosen = window.selectedRecord()->path;
    table->sortByColumn(0, Qt::AscendingOrder);
    CHECK(window.selectedRecord() && window.selectedRecord()->path == chosen);
    CHECK(table->currentIndex().row() == 999);
    table->setColumnWidth(0, 312);
    window.search_->setText("texture2d");
    CHECK(model->rowCount() == 50000 && window.selectedRecord()->path == chosen);
    window.search_->clear();
    CHECK(table->columnWidth(0) == 312);
    int decoded = 0;
    QObject::connect(&service, &MaterialThumbnails::iconReady, &window, [&](const QString &) { ++decoded; });
    table->scrollToBottom();
    table->viewport()->grab();
    QTest::qWait(100);
    const int visible = table->viewport()->height() / table->verticalHeader()->defaultSectionSize() + 2;
    CHECK(decoded <= visible * 2);
    qInfo() << "Maximum visible rows" << visible << "completed thumbnail requests" << decoded;
    auto change = [&](const QString &type, const QString &path, const QJsonObject &metadata) {
        window.currentType_ = type;
        window.records_ = {{type, "Preview fixture", path, metadata}};
        window.refillTable();
        table->scrollToTop();
        table->viewport()->repaint();
    };
    auto click = [&](int column) {
        const QPoint point = table->visualRect(model->index(0, column)).center();
        QTest::mouseClick(table->viewport(), Qt::LeftButton, Qt::NoModifier, point);
    };
    auto opened = [&] {
        auto *dialog = table->findChild<QDialog *>("imagePreviewDialog");
        return dialog && dialog->isVisible();
    };
    for (int i = 0; i < 4; ++i) {
        const QString type = i == 0 ? "Texture" : i == 1 ? "Image" : "Material";
        const bool image = type == "Texture" || type == "Image";
        const bool lazy = i == 2;
        const QString path = image ? png : surface;
        QJsonObject metadata;
        if (!lazy && type == "Material") {
            metadata.insert("albedo_color", QJsonArray{0.25, 0.6, 0.9, 1.0});
        }
        change(type, path, metadata);
        CHECK(model->previews() && table->rowHeight(0) >= 28 && model->rowCount() == 1);
        CHECK(table->visualRect(model->index(0, preview)).intersects(table->viewport()->rect()));
        click(preview);
        CHECK(until(opened));
        if (lazy) {
            CHECK(!service.lookup(path).isEmpty());
        }
        auto *dialog = table->findChild<QDialog *>("imagePreviewDialog");
        CHECK(dialog->windowTitle().contains("Preview fixture") && window.materialEditors_.isEmpty());
        CHECK(window.selectedRecord() && window.selectedRecord()->path == path);
        if (image) {
            CHECK(until([&] { return !service.icon({{"albedo", path}}).isNull(); }));
        }
        if (!lazy && type == "Material") {
            const auto shot = table->viewport()->grab();
            const auto center = table->visualRect(model->index(0, preview)).center() * shot.devicePixelRatio();
            const QColor expected = MaterialThumbnails::baseColor(metadata.value("albedo_color").toArray());
            CHECK(shot.toImage().pixelColor(center).rgb() == expected.rgb());
        }
        dialog->close();
        QTest::qWait(25);
        if (type == "Image") {
            click(0);
            QTest::mouseDClick(table->viewport(), Qt::LeftButton, Qt::NoModifier, table->visualRect(model->index(0, 0)).center());
            CHECK(window.imageInspector_ && window.imageInspector_->isVisible());
            window.imageInspector_->close();
            QTest::qWait(25);
        }
    }
    change("Static", "res://synthetic/counter.tscn", {{"asset_kind", "Static"}});
    window.records_[0].name = "Wooden Counter";
    window.refillTable();
    CHECK(!model->previews() && table->horizontalHeader()->visualIndex(0) == 0 && table->dragEnabled());
    std::unique_ptr<QDrag> drag(model->createDrag(table, model->index(0, 0)));
    CHECK(drag && drag->pixmap().size() == QSize(1, 1));
    CHECK(drag->pixmap().toImage().pixelColor(0, 0).alpha() == 0);
    const auto *mime = drag->mimeData();
    CHECK(mime->text() == "res://synthetic/counter.tscn");
    CHECK(mime->data("application/x-dread-resource-paths") == mime->text().toUtf8());
    const auto asset = QJsonDocument::fromJson(mime->data("application/x-dread-origin-asset")).object();
    CHECK(asset.value("name") == "Wooden Counter" && asset.value("type") == "Static" && asset.value("path") == mime->text());
    window.currentType_ = "Climate";
    window.records_ = {{"Climate", "Ten", "res://ten", {{"weather_count", 10}}},
                       {"Climate", "Two", "res://two", {{"weather_count", 2}}}};
    window.refillTable();
    table->sortByColumn(3, Qt::AscendingOrder);
    CHECK(model->index(0, 0).data() == "Two");
    table->sortByColumn(3, Qt::DescendingOrder);
    CHECK(model->index(0, 0).data() == "Ten");
    qInfo() << "PASS visible thumbnails, click preview, double-click inspector, numeric sort and transparent asset drag";
    return 0;
}

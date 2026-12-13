// Standalone Qt test. Link against the production objects using -fno-access-control.
#include "EnvironmentDialog.h"
#include "WeatherPreviewPane.h"
#include "WorldspaceDialog.h"

#include <QApplication>
#include <QCheckBox>
#include <QComboBox>
#include <QDebug>
#include <QDoubleSpinBox>
#include <QLineEdit>
#include <QListWidget>
#include <QPushButton>
#include <QScrollArea>
#include <QSettings>
#include <QTemporaryDir>
#include <QToolButton>
#include <QtTest/QTest>

#define VERIFY(e) do { if (!(e)) { qCritical() << "FAIL" << __LINE__ << #e; return 2; } } while (false)

int main(int argc, char **argv) {
    QApplication app(argc, argv);
    QTemporaryDir preferences;
    QSettings::setDefaultFormat(QSettings::IniFormat);
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, preferences.path());
    app.setApplicationName("EnvironmentDialogCheck");
    app.setOrganizationName("IsolatedDreadKitRegression");
    const auto args = app.arguments();
    VERIFY(args.size() >= 3);
    const auto game = args.at(args.size() - 2);
    const auto engine = args.last();
    WorkspacePaths paths{game, engine, game + "/CreationKit/bridge/content_bridge.gd"};
    WorldspaceDialog world(paths, {}, {});
    world.setEnvironments({QJsonObject{{"path","res://data/environments/ridge.tres"},{"name","Ridge"}}});
    VERIFY(world.environment_->count() == 2);
    world.environment_->setCurrentIndex(1);
    world.setEnvironments({QJsonObject{{"path","res://data/environments/ridge.tres"},{"name","Another name"}}});
    VERIFY(world.environment_->currentIndex() == 1 && world.environment_->currentText() == "Another name");
    EnvironmentDialog dialog(paths, {});
    // This test checks form bindings. The GPU test has a real native viewport.
    dialog.preview_->expanded_ = false;
    dialog.preview_->hide();
    dialog.resize(970, 580);
    dialog.show();
    for (int i = 0; dialog.busy_ && i < 250; ++i) QTest::qWait(40);
    VERIFY(!dialog.busy_ && dialog.categories_->count() >= 17);
    VERIFY(dialog.preview_->configurationPreview_ && !dialog.modified());
    dialog.name_->setText("Ridge Overlook");
    VERIFY(dialog.id_->text() == "ridge_overlook" && dialog.save_->isEnabled());
    for (int i = 0; i < dialog.categories_->count(); ++i) {
        dialog.categories_->setCurrentRow(i);
        QCoreApplication::processEvents();
        VERIFY(dialog.scroll_->widget() && dialog.save_->isVisible());
    }
    const auto select = [&](const QString &title) {
        const auto group = dialog.categories_->findItems(title, Qt::MatchExactly);
        if (!group.isEmpty()) dialog.categories_->setCurrentItem(group.front());
        QCoreApplication::processEvents();
    };
    select("Climate and Automation");
    auto *climate = dialog.scroll_->widget()->findChild<QComboBox *>("env/climate");
    VERIFY(climate && climate->count() >= 2);
    climate->setCurrentIndex(1);
    const auto chosen = climate->currentData().toString();
    VERIFY(dialog.changes_.value("climate").toString() == chosen);
    select("Directional Lighting");
    auto *solar = dialog.scroll_->widget()->findChild<QDoubleSpinBox *>("env/sun_energy");
    VERIFY(solar);
    solar->setValue(2.17);
    VERIFY(dialog.changes_.value("sun_energy").toDouble() == 2.17);
    VERIFY(dialog.preview_->data_.value("changes").toObject() == dialog.changes_);
    dialog.undoButton_->click();
    VERIFY(!dialog.changes_.contains("sun_energy") && dialog.changes_.value("climate").toString() == chosen);
    dialog.redoButton_->click();
    VERIFY(dialog.changes_.value("sun_energy").toDouble() == 2.17);
    dialog.search_->setText("astronomy");
    QCoreApplication::processEvents();
    auto *astronomy = dialog.scroll_->widget()->findChild<QCheckBox *>("env/astronomy");
    VERIFY(astronomy);
    astronomy->setChecked(true);
    auto *year = dialog.scroll_->widget()->findChild<QDoubleSpinBox *>("env/astronomy/year");
    VERIFY(year && year->isEnabled());
    year->setValue(2025);
    VERIFY(dialog.changes_.value("astronomy/year").toInt() == 2025);
    dialog.search_->clear();
    VERIFY(dialog.preview_->process_.state() == QProcess::NotRunning);
    qInfo() << "PASS Environment groups, search, climate, nested settings, draft, undo/redo, world selector" << dialog.size();
    return 0;
}

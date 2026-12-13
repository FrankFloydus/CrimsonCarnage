// Standalone Qt Widgets + Qt Test check. Never submits a world creation request.
#include "WorldspaceDialog.h"

#include <QApplication>
#include <QComboBox>
#include <QDebug>
#include <QFontDatabase>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QPushButton>
#include <QScrollArea>
#include <QScrollBar>
#include <QStyle>
#include <QStyleOptionViewItem>
#include <QToolButton>
#include <QtTest/QTest>

namespace {

bool checkMaterial(QListWidget *list, QListWidgetItem *item) {
    list->scrollToItem(item);
    QApplication::processEvents();
    auto *viewport = list->viewport();
    QStyleOptionViewItem option;
    option.initFrom(list);
    option.widget = list;
    option.rect = list->visualItemRect(item);
    option.features = QStyleOptionViewItem::HasDisplay | QStyleOptionViewItem::HasCheckIndicator;
    const auto box = list->style()->subElementRect(QStyle::SE_ItemViewItemCheckIndicator, &option, list);
    if (box.isEmpty() || !viewport->visibleRegion().contains(box.center())
            || list->itemAt(box.center()) != item) {
        qCritical() << "Unreachable checkbox" << item->text() << box;
        return false;
    }
    QTest::mouseClick(viewport, Qt::LeftButton, Qt::NoModifier, box.center());
    return item->checkState() == Qt::Checked;
}

bool exercise(const QJsonArray &levels, bool minimum) {
    QStringList names{"Desert Gravel", "Frozen Glacier Ice", "Frozen Frost Shale", "Desert Salt Clay",
                      "Desert Dune Sand", "Frozen Powder Snow"};
    for (int i = 0; i < 24; ++i) {
        names.append(QStringLiteral("Material %1").arg(i));
    }
    QJsonArray materials;
    for (const auto &name : names) {
        materials.append(QJsonObject{{"name", name}, {"path", "res://materials/" + name + ".tres"}});
    }
    WorldspaceDialog dialog({}, levels, materials);
    auto *name = dialog.findChild<QLineEdit *>("worldName");
    auto *base = dialog.findChild<QComboBox *>("worldBaseMaterial");
    auto *filter = dialog.findChild<QLineEdit *>("worldPaintFilter");
    auto *list = dialog.findChild<QListWidget *>("worldPaintMaterials");
    auto *create = dialog.findChild<QPushButton *>("createWorldspace");
    auto *options = dialog.findChild<QToolButton *>("worldGridOptions");
    auto *geometry = dialog.findChild<QScrollArea *>("worldGridScroll");
    if (!name || !base || !filter || !list || !create || !options || !geometry || list->count() != names.size()
            || dialog.findChild<QComboBox *>("worldAutoProfile")) {
        qCritical() << "Worldspace controls missing";
        return false;
    }
    dialog.resize(levels.isEmpty() ? 695 : 874, 590);
    dialog.show();
    name->setText("Frontiera");
    if (create->isEnabled() || base->currentIndex() >= 0 || !base->currentText().isEmpty()) {
        return false;
    }
    base->setEditText("Unknown texture set");
    if (create->isEnabled()) {
        return false;
    }
    base->setCurrentIndex(4);
    QApplication::processEvents();
    if (minimum) {
        dialog.resize(dialog.minimumSizeHint());
        QApplication::processEvents();
    }
    options->click();
    QApplication::processEvents();
    if (!options->isChecked() || geometry->horizontalScrollBar()->maximum() > 0) {
        qCritical() << "Grid controls clipped" << geometry->size() << geometry->widget()->size();
        return false;
    }
    const QRect visible = list->viewport()->visibleRegion().boundingRect();
    int rows = 0;
    for (int i = 0; i < list->count(); ++i) {
        const QRect row = list->visualItemRect(list->item(i));
        if (row.isValid() && row.top() >= visible.top() && row.bottom() <= visible.bottom()) {
            ++rows;
        }
    }
    qInfo() << dialog.windowTitle() << base->currentText() << dialog.size()
            << "paint viewport" << visible.size() << "complete rows" << rows;
    if (rows < 4 || !create->isEnabled() || list->item(4)->flags().testFlag(Qt::ItemIsEnabled)
            || !checkMaterial(list, list->item(0))) {
        return false;
    }
    filter->setText("Glacier");
    if (!list->item(0)->isHidden() || !checkMaterial(list, list->item(1))) {
        return false;
    }
    filter->clear();
    if (list->item(0)->isHidden() || !checkMaterial(list, list->item(list->count() - 1))
            || list->item(0)->checkState() != Qt::Checked || list->item(1)->checkState() != Qt::Checked
            || !create->isEnabled()) {
        return false;
    }
    if (!checkMaterial(list, list->item(2)) || create->isEnabled()) {
        return false;
    }
    base->setCurrentIndex(2);
    if (list->item(2)->checkState() != Qt::Unchecked || list->item(2)->flags().testFlag(Qt::ItemIsEnabled)
            || !list->item(4)->flags().testFlag(Qt::ItemIsEnabled) || !create->isEnabled()) {
        return false;
    }
    const auto selected = base->currentData();
    filter->setText("Glacier");
    materials.prepend(QJsonObject{{"name", "New"}, {"path", "res://materials/new.tres"}});
    dialog.setTextureSets(materials);
    if (base->currentData() != selected || base->currentIndex() != 3 || !list->item(0)->isHidden()
            || !list->item(1)->isHidden() || list->item(2)->isHidden() || list->item(2)->checkState() != Qt::Checked
            || list->item(1)->checkState() != Qt::Checked || !create->isEnabled()) {
        return false;
    }
    materials.removeAt(3);
    dialog.setTextureSets(materials);
    return base->currentIndex() == -1 && !create->isEnabled();
}

} // namespace

int main(int argc, char **argv) {
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QApplication app(argc, argv);
    // Native Vista drawing requires an HWND. Use the Qt Windows fallback for
    // real checkbox geometry on the offscreen platform.
    app.setStyle("windows");
#ifdef Q_OS_WIN
    QFontDatabase::addApplicationFont(qEnvironmentVariable("SystemRoot") + "/Fonts/segoeui.ttf");
    app.setFont(QFont("Segoe UI", 9));
#endif
    const QJsonArray saved{QJsonObject{{"name", "Example"}, {"path", "res://scenes/levels/example.tscn"}}};
    WorldspaceDialog empty({}, {}, {});
    if (empty.findChild<QPushButton *>("createWorldspace")->isEnabled()
            || !empty.findChild<QLabel *>("worldStatus")->text().contains("Texture Set")) {
        qCritical() << "Missing first Texture Set guidance";
        return 1;
    }
    empty.setTextureSets({QJsonObject{{"name", "First"}, {"path", "res://materials/first.tres"}}});
    auto *first = empty.findChild<QComboBox *>("worldBaseMaterial");
    if (!first->isEnabled() || first->currentIndex() != -1 || first->count() != 1) {
        qCritical() << "First Texture Set not available after refresh";
        return 1;
    }
    for (const auto &levels : {QJsonArray{}, saved}) {
        for (bool minimum : {false, true}) {
            if (!exercise(levels, minimum)) {
                qCritical() << "Worldspace paint list regression";
                return 1;
            }
        }
    }
    return 0;
}

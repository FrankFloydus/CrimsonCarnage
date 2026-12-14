#include "MaterialRecipes.h"

#include "Appearance.h"
#include "MaterialStackPane.h"
#include <QComboBox>
#include <QDir>
#include <QFileDialog>
#include <QFileSystemWatcher>
#include <QHBoxLayout>
#include <QJsonDocument>
#include <QMessageBox>
#include <QSaveFile>
#include <QToolButton>
#include <QVBoxLayout>

namespace {

QJsonObject recipe(QJsonObject stack, bool includePaint) {
    auto groups = stack.value("layers").toArray();
    if (groups.isEmpty() || groups.size() > 8 ||
            !QStringList{"masks", "runtime", "material"}.contains(stack.value("mode").toString()) ||
            !QList<int>{256, 512, 1024}.contains(stack.value("resolution").toInt())) return {};
    for (auto &&value : groups) {
        auto group = value.toObject();
        if (!group.value("material").toString().startsWith("res://") ||
                (group.contains("operations") && !group.value("operations").isArray())) return {};
        auto operations = group.value("operations").toArray();
        for (auto &&item : operations) {
            if (!item.isObject()) return {};
            auto operation = item.toObject();
            if (!includePaint) operation.remove("strokes");
            item = operation;
        }
        if (!includePaint) group.remove("strokes");
        if (!operations.isEmpty()) group.insert("operations", operations);
        value = group;
    }
    stack.insert("layers", groups);
    return stack;
}
}

void MaterialRecipes::install(MaterialStackPane &pane, const QString &project) {
    auto *host = pane.findChild<QVBoxLayout *>("materialRecipeHost");
    Q_ASSERT(host);
    const QDir folder(QDir(project).filePath("data/creation_kit/material_recipes"));
    auto *container = new QWidget(&pane);
    auto *row = new QHBoxLayout(container);
    row->setContentsMargins(0, 0, 0, 0);
    host->addWidget(container);
    auto *picker = new QComboBox(&pane);
    picker->setObjectName("materialRecipePicker");
    picker->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    picker->setMinimumContentsLength(8);
    picker->setToolTip(MaterialStackPane::tr("Apply a recipe to the entire model. Undo restores the previous stack."));
    row->addWidget(picker, 1);
    auto button = [&](const char *id, const char *icon, const QString &label) {
        auto *tool = new QToolButton(&pane);
        tool->setObjectName(id);
        Appearance::iconButton(tool, icon, label);
        row->addWidget(tool);
        return tool;
    };
    auto *open = button("openRecipe", "Open", MaterialStackPane::tr("Open Recipe or legacy preset…"));
    auto *save = button("saveRecipe", "SaveRegions", MaterialStackPane::tr("Save Recipe…"));
    auto refresh = [folder, picker] {
        picker->clear();
        picker->addItem(MaterialStackPane::tr("Apply Recipe…"));
        for (const auto &file : folder.entryInfoList({"*.json"}, QDir::Files | QDir::NoSymLinks, QDir::Name)) {
            picker->addItem(file.completeBaseName(), file.absoluteFilePath());
        }
    };
    refresh();
    auto *watch = new QFileSystemWatcher(&pane);
    if (folder.exists()) watch->addPath(folder.absolutePath());
    QObject::connect(watch, &QFileSystemWatcher::directoryChanged, &pane, refresh);
    auto apply = [&pane](const QString &path) {
        if (path.isEmpty()) return;
        if (!pane.canApplyRecipe()) {
            pane.setFeedback(MaterialStackPane::tr("Select an editable surface before applying a recipe."));
            return;
        }
        QFile file(path);
        if (!file.open(QIODevice::ReadOnly) || file.size() > 16 * 1024 * 1024) {
            pane.setFeedback(MaterialStackPane::tr("Cannot read the recipe. Choose a file up to 16 MB."));
            return;
        }
        const auto data = QJsonDocument::fromJson(file.readAll()).object();
        const int version = data.value("version").toInt();
        const auto stack = recipe(data.value("stack").toObject(), version == 2);
        if ((version != 1 && version != 2) || stack.isEmpty()) {
            pane.setFeedback(MaterialStackPane::tr("Choose a valid material recipe or legacy preset."));
            return;
        }
        pane.applyRecipe(stack, data.value("map_settings"));
    };
    QObject::connect(picker, &QComboBox::activated, &pane, [apply, picker](int index) {
        const auto path = picker->itemData(index).toString();
        picker->setCurrentIndex(0);
        apply(path);
    });
    QObject::connect(open, &QToolButton::clicked, &pane, [apply, folder, &pane] {
        apply(QFileDialog::getOpenFileName(&pane, MaterialStackPane::tr("Open Recipe"), folder.absolutePath(),
                MaterialStackPane::tr("Material Recipe (*.json)")));
    });
    QObject::connect(save, &QToolButton::clicked, &pane, [folder, refresh, watch, &pane] {
        bool includePaint = false;
        if (pane.hasPaint()) {
            auto choice = QMessageBox::question(&pane, MaterialStackPane::tr("Save Recipe"),
                    MaterialStackPane::tr("Include paint strokes? Strokes use local mesh coordinates. Choose No for other shapes."),
                    QMessageBox::Yes | QMessageBox::No | QMessageBox::Cancel, QMessageBox::No);
            if (choice == QMessageBox::Cancel) return;
            includePaint = choice == QMessageBox::Yes;
        }
        const auto stack = recipe(pane.stack(), includePaint);
        if (stack.isEmpty()) {
            pane.setFeedback(MaterialStackPane::tr("Add at least one group and choose its material first."));
            return;
        }
        if (!QDir().mkpath(folder.absolutePath())) {
            pane.setFeedback(MaterialStackPane::tr("Cannot create the project recipe folder."));
            return;
        }
        const auto path = QFileDialog::getSaveFileName(&pane, MaterialStackPane::tr("Save Recipe"),
                folder.absolutePath() + "/", MaterialStackPane::tr("Material Recipe (*.json)"));
        if (path.isEmpty()) return;
        QJsonObject data{{"version", 2}, {"stack", stack}};
        if (pane.recipeMaps && (!pane.mapsAvailable || pane.mapsAvailable()) && !pane.recipeMaps().isEmpty()) data.insert("map_settings", pane.recipeMaps());
        const QByteArray json = QJsonDocument(data).toJson();
        QSaveFile file(path);
        if (json.size() > 16 * 1024 * 1024 || !file.open(QIODevice::WriteOnly) || file.write(json) != json.size() || !file.commit()) {
            pane.setFeedback(MaterialStackPane::tr("Cannot save this recipe. The maximum size is 16 MB."));
            return;
        }
        if (watch->directories().isEmpty()) watch->addPath(folder.absolutePath());
        refresh();
        pane.setFeedback(MaterialStackPane::tr("Recipe saved to %1").arg(QDir::toNativeSeparators(path)));
    });
}

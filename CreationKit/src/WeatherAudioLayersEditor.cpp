#include "WeatherAudioLayersEditor.h"

#include "AssetReferenceDrop.h"
#include "SoundAssetPicker.h"

#include <QFileInfo>
#include <QHBoxLayout>
#include <QJsonObject>
#include <QListWidget>
#include <QPushButton>
#include <QSignalBlocker>
#include <QVBoxLayout>

#include <utility>

WeatherAudioLayersEditor::WeatherAudioLayersEditor(const QJsonArray &layers, const QJsonArray &choices, QWidget *parent)
    : QGroupBox(tr("Audio Layers"), parent) {
    setObjectName(QStringLiteral("weatherAudioLayers"));
    setToolTip(tr("Choose the reusable audio layers included in this weather, in order."));
    for (const QJsonValue &entry : choices) {
        const QJsonObject choice = entry.toObject();
        const QString path = choice.value(QStringLiteral("path")).toString();
        if (!path.isEmpty()) {
            choices_.insert(path, choice.value(QStringLiteral("name")).toString(QFileInfo(path).completeBaseName()));
            tooltips_.insert(path, choice.value(QStringLiteral("tooltip")).toString());
        }
    }

    auto *layout = new QVBoxLayout(this);
    layout->setSpacing(4);
    list_ = new QListWidget(this);
    list_->setObjectName(QStringLiteral("weatherAudioLayerList"));
    list_->setAccessibleName(tr("Weather audio layer order"));
    list_->setToolTip(tr("Audio layers assigned to this preset. Drop a Weather Sound Layer to add it, or select a layer to move or remove it."));
    list_->setAlternatingRowColors(true);
    list_->setUniformItemSizes(true);
    list_->setVerticalScrollMode(QAbstractItemView::ScrollPerPixel);
    list_->setTextElideMode(Qt::ElideMiddle);
    layout->addWidget(list_);

    auto *actions = new QHBoxLayout;
    actions->setSpacing(4);
    add_ = new QPushButton(tr("Add Layer..."), this);
    add_->setObjectName(QStringLiteral("weatherAudioLayerAdd"));
    add_->setToolTip(choices_.isEmpty() ? tr("Create a Weather Audio Layer in the Object Window to add it here.") :
            tr("Search the project for a reusable layer to add. A weather preset supports up to 32 layers."));
    remove_ = new QPushButton(tr("Remove"), this);
    remove_->setObjectName(QStringLiteral("weatherAudioLayerRemove"));
    remove_->setToolTip(tr("Remove the selected layer reference. Embedded layers retain their saved positions."));
    up_ = new QPushButton(tr("Up"), this);
    up_->setAccessibleName(tr("Move layer up"));
    up_->setObjectName(QStringLiteral("weatherAudioLayerUp"));
    up_->setToolTip(tr("Move the selected audio layer earlier in the list."));
    down_ = new QPushButton(tr("Down"), this);
    down_->setAccessibleName(tr("Move layer down"));
    down_->setObjectName(QStringLiteral("weatherAudioLayerDown"));
    down_->setToolTip(tr("Move the selected audio layer later in the list."));
    for (auto *button : {add_, remove_, up_, down_}) {
        button->setAutoDefault(false);
        button->setMinimumWidth(button->fontMetrics().horizontalAdvance(button->text()) + 22);
        button->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Fixed);
        actions->addWidget(button);
    }
    actions->addStretch(1);
    layout->addLayout(actions);

    const auto canAssign = [this](const AssetReferenceDrop::Asset &asset) {
        return asset.type == QStringLiteral("Weather Sound Layer") && choices_.contains(asset.path) && list_->count() < 32;
    };
    const auto assign = [this](const AssetReferenceDrop::Asset &asset) { addLayerPath(asset.path); };
    AssetReferenceDrop::install(list_->viewport(), canAssign, assign);
    AssetReferenceDrop::install(add_, canAssign, assign);
    connect(add_, &QPushButton::clicked, this, &WeatherAudioLayersEditor::addLayer);
    connect(remove_, &QPushButton::clicked, this, [this] {
        if (list_->currentRow() > lastEmbeddedRow()) {
            delete list_->takeItem(list_->currentRow());
            notifyChanged();
        }
    });
    connect(up_, &QPushButton::clicked, this, [this] { moveLayer(-1); });
    connect(down_, &QPushButton::clicked, this, [this] { moveLayer(1); });
    connect(list_, &QListWidget::currentRowChanged, this, &WeatherAudioLayersEditor::updateActions);
    setLayers(layers);
}

QJsonArray WeatherAudioLayersEditor::layers() const {
    QJsonArray refs;
    for (int row = 0; row < list_->count(); ++row) {
        const QVariant path = list_->item(row)->data(Qt::UserRole);
        refs.append(path.isValid() ? QJsonValue(path.toString()) : QJsonValue(QJsonValue::Null));
    }
    return refs;
}

void WeatherAudioLayersEditor::setLayers(const QJsonArray &layers) {
    if (layers == this->layers()) {
        updateActions();
        return;
    }
    const auto *selected = list_->currentItem();
    const QString selectedPath = selected ? selected->data(Qt::UserRole).toString() : QString();
    const QSignalBlocker block(list_);
    list_->clear();
    for (const QJsonValue &ref : layers) {
        const QString path = ref.toString();
        if (ref.isNull() || !path.isEmpty()) {
            appendLayer(ref);
            if (!path.isEmpty() && path == selectedPath) {
                list_->setCurrentRow(list_->count() - 1);
            }
        }
    }
    notifyChanged();
}

void WeatherAudioLayersEditor::setChangedCallback(std::function<void()> changed) {
    changed_ = std::move(changed);
}

void WeatherAudioLayersEditor::addLayer() {
    if (list_->count() >= 32) {
        return;
    }
    if (!picker_) {
        picker_ = new SoundAssetPicker(choices_, QStringLiteral("weatherAudioLayer"), tr("Choose Weather Audio Layer"), this);
    }
    addLayerPath(picker_->choosePath(QString()));
}

void WeatherAudioLayersEditor::addLayerPath(const QString &path) {
    if (!choices_.contains(path) || list_->count() >= 32) {
        return;
    }
    for (int row = 0; row < list_->count(); ++row) {
        if (list_->item(row)->data(Qt::UserRole).toString() == path) {
            list_->setCurrentRow(row);
            return;
        }
    }
    appendLayer(QJsonValue(path));
    list_->setCurrentRow(list_->count() - 1);
    notifyChanged();
}

void WeatherAudioLayersEditor::appendLayer(const QJsonValue &layer) {
    if (layer.isNull()) {
        auto *item = new QListWidgetItem(tr("Embedded layer"), list_);
        item->setToolTip(tr("An existing layer stored inside this weather preset. It retains its saved position."));
        return;
    }
    const QString path = layer.toString();
    auto *item = new QListWidgetItem(choices_.value(path, QFileInfo(path).completeBaseName()), list_);
    item->setData(Qt::UserRole, path);
    const QString description = tooltips_.value(path);
    item->setToolTip(description.isEmpty() ? path : description + u'\n' + path);
}

void WeatherAudioLayersEditor::moveLayer(int direction) {
    const int row = list_->currentRow();
    const int destination = row + direction;
    if (!canMoveLayer(row, destination)) {
        return;
    }
    auto *item = list_->takeItem(row);
    list_->insertItem(destination, item);
    list_->setCurrentItem(item);
    notifyChanged();
}

bool WeatherAudioLayersEditor::canMoveLayer(int row, int destination) const {
    return row >= 0 && destination >= 0 && destination < list_->count() &&
            list_->item(row)->data(Qt::UserRole).isValid() && list_->item(destination)->data(Qt::UserRole).isValid();
}

int WeatherAudioLayersEditor::lastEmbeddedRow() const {
    for (int row = list_->count() - 1; row >= 0; --row) {
        if (!list_->item(row)->data(Qt::UserRole).isValid()) {
            return row;
        }
    }
    return -1;
}

void WeatherAudioLayersEditor::updateActions() {
    const int row = list_->currentRow();
    const int count = list_->count();
    setTitle(tr("Audio Layers (%1)").arg(count));
    const int lineHeight = qMax(list_->sizeHintForRow(0), list_->fontMetrics().height() + 2);
    list_->setFixedHeight(qBound(2, count, 6) * lineHeight + 2 * list_->frameWidth());
    remove_->setVisible(count > 0);
    up_->setVisible(count > 1);
    down_->setVisible(count > 1);
    add_->setEnabled(!choices_.isEmpty() && list_->count() < 32);
    remove_->setEnabled(row > lastEmbeddedRow());
    up_->setEnabled(canMoveLayer(row, row - 1));
    down_->setEnabled(canMoveLayer(row, row + 1));
}

void WeatherAudioLayersEditor::notifyChanged() {
    updateActions();
    if (changed_) {
        changed_();
    }
}

#pragma once

#include <QGroupBox>
#include <QJsonArray>
#include <QMap>

#include <functional>

class QListWidget;
class QPushButton;
class SoundAssetPicker;

class WeatherAudioLayersEditor final : public QGroupBox {
public:
    WeatherAudioLayersEditor(const QJsonArray &layers, const QJsonArray &choices, QWidget *parent = nullptr);

    QJsonArray layers() const;
    void setLayers(const QJsonArray &layers);
    void setChangedCallback(std::function<void()> changed);

private:
    void addLayer();
    void addLayerPath(const QString &path);
    void appendLayer(const QJsonValue &layer);
    void moveLayer(int direction);
    bool canMoveLayer(int row, int destination) const;
    int lastEmbeddedRow() const;
    void updateActions();
    void notifyChanged();

    QMap<QString, QString> choices_;
    QMap<QString, QString> tooltips_;
    QListWidget *list_;
    QPushButton *add_;
    QPushButton *remove_;
    QPushButton *up_;
    QPushButton *down_;
    SoundAssetPicker *picker_ = nullptr;
    std::function<void()> changed_;
};

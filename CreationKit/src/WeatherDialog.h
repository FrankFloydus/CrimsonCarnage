#pragma once

#include <QDialog>
#include <QJsonObject>
#include <QList>
#include <QMap>

#include <functional>

class QCheckBox;
class QLineEdit;
class QSplitter;
class QTabWidget;
class QVBoxLayout;
class WeatherAudioLayersEditor;
class WeatherPreviewPane;
struct WorkspacePaths;

class WeatherDialog final : public QDialog {
public:
    WeatherDialog(const QJsonObject &data, bool creating, QWidget *parent = nullptr,
            const QMap<QString, QString> &sounds = {});

    QJsonObject weatherData() const;
    QString fileName() const;
    void setPreviewWorkspace(const WorkspacePaths &paths);
    void setAtmospherePreview(const WorkspacePaths &paths, const QString &presetPath);
    std::function<void()> saveRequested;
    std::function<void()> resetRequested;
    void recordSaved(const QString &resourcePath, const QString &name);
    void applyDefaults(const QJsonObject &data);
    void accept() override;

private:
    struct Field {
        QJsonObject definition;
        std::function<QJsonValue()> value;
        std::function<void(const QJsonValue &)> setValue;
    };

    struct Group {
        QJsonObject definition;
        QCheckBox *enabled = nullptr;
        QList<Field> fields;
    };

    const QJsonObject data_;
    QList<Group> groups_;
    QSplitter *body_ = nullptr;
    QTabWidget *tabs_ = nullptr;
    QVBoxLayout *sidebarLayout_ = nullptr;
    WeatherAudioLayersEditor *audioLayers_ = nullptr;
    WeatherPreviewPane *atmospherePreview_ = nullptr;
    std::function<void()> refreshPreview_;
    bool applyingDefaults_ = false;
    QLineEdit *name_;
    QLineEdit *fileName_ = nullptr;
};

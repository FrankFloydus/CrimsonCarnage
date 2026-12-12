#pragma once

#include "ContentBridge.h"

#include <QDialog>
#include <QHash>
#include <QJsonObject>
#include <QMap>
#include <QTimer>

#include <functional>

class AudioPreview;
class QCheckBox;
class QJsonArray;
class QLineEdit;
class QVBoxLayout;
class WeatherSoundPreview;

class AudioRecordDialog final : public QDialog {
public:
    using Catalogues = QHash<QString, QMap<QString, QString>>;

    AudioRecordDialog(QString type, const QJsonObject &data, Catalogues catalogues,
                      const WorkspacePaths &paths, bool creating, QWidget *parent = nullptr);

    QJsonObject audioData() const;
    QString fileName() const;
    void recordSaved(const QString &resourcePath, const QString &name);
    void applyDefaults(const QJsonObject &data);
    void accept() override;

    std::function<void()> saveRequested;
    std::function<void()> resetRequested;

private:
    struct Editor {
        std::function<QJsonValue()> get;
        std::function<void(const QJsonValue &)> set;
    };

    QWidget *createEditor(const QJsonObject &field, QWidget *parent);
    QWidget *createReference(const QJsonObject &field, Editor &editor, QWidget *parent);
    QWidget *createTracks(const QJsonObject &field, Editor &editor, QWidget *parent);
    QMap<QString, QString> choicesFor(const QJsonObject &field) const;
    bool acceptsReference(const QJsonArray &types, const QString &type, const QString &path) const;
    void addReverbPreview(QVBoxLayout &layout);
    void updateReverbPreview();
    void setTitle();

    const QString type_;
    const Catalogues catalogues_;
    const WorkspacePaths paths_;
    QHash<QString, Editor> editors_;
    QLineEdit *name_;
    QLineEdit *fileName_ = nullptr;
    AudioPreview *preview_ = nullptr;
    WeatherSoundPreview *weatherPreview_ = nullptr;
    QCheckBox *reverbEnabled_ = nullptr;
    QCheckBox *reverbLoop_ = nullptr;
    QString reverbSource_;
    QTimer reverbUpdate_;
};

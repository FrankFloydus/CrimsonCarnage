#pragma once

#include <QCoreApplication>
#include <QDir>
#include <QJsonArray>
#include <QJsonObject>
#include <QObject>
#include <QSettings>

#include <utility>

class PreviewWeatherState final : public QObject {
    Q_OBJECT

public:
    static PreviewWeatherState *instance() {
        static auto *state = new PreviewWeatherState(QCoreApplication::instance());
        return state;
    }

    static QString clearWeatherPath() { return QStringLiteral("res://addons/dynamic_sky/presets/clear.tres"); }

    QString weatherPath() const { return weather_; }
    int timeMinutes() const { return minutes_; }
    const QJsonArray &weatherCatalogue() const { return catalogue_; }

    void setWeatherPath(QString path) {
        if (!isWeatherPath(path) || path == weather_) {
            return;
        }
        weather_ = std::move(path);
        QSettings().setValue(QStringLiteral("previewWeather/weather"), weather_);
        emit changed();
    }

    void setTimeMinutes(int minutes) {
        minutes = qBound(0, minutes, 1439);
        if (minutes_ != minutes) {
            minutes_ = minutes;
            QSettings().setValue(QStringLiteral("previewWeather/timeMinutes"), minutes_);
            emit changed();
        }
    }

    void setWeatherCatalogue(const QJsonArray &choices) {
        if (catalogue_ == choices) {
            return;
        }
        catalogue_ = choices;
        QString fallback;
        bool selected = false;
        for (const QJsonValue &entry : catalogue_) {
            const QString path = entry.toObject().value(QStringLiteral("id")).toString();
            if (!isWeatherPath(path)) {
                continue;
            }
            selected |= path == weather_;
            if (fallback.isEmpty() || path == clearWeatherPath()) {
                fallback = path;
            }
        }
        if (!selected && !fallback.isEmpty()) {
            setWeatherPath(fallback);
        }
        emit catalogueChanged();
    }

signals:
    void changed();
    void catalogueChanged();

private:
    explicit PreviewWeatherState(QObject *parent) : QObject(parent) {
        const QSettings settings;
        const QString path = settings.value(QStringLiteral("previewWeather/weather"), clearWeatherPath()).toString();
        weather_ = isWeatherPath(path) ? path : clearWeatherPath();
        minutes_ = qBound(0, settings.value(QStringLiteral("previewWeather/timeMinutes"), 660).toInt(), 1439);
    }

    static bool isWeatherPath(const QString &path) {
        if (!path.startsWith(QStringLiteral("res://"))) {
            return false;
        }
        const QString relative = path.mid(6);
        return !relative.isEmpty() && !relative.startsWith(u'/') && !relative.contains(u'\\') &&
                !relative.contains(QStringLiteral("::")) && relative != QStringLiteral("..") &&
                !relative.startsWith(QStringLiteral("../")) && QDir::cleanPath(relative) == relative;
    }

    QString weather_;
    int minutes_ = 660;
    QJsonArray catalogue_;
};

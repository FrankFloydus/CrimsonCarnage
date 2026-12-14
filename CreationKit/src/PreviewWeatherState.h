#pragma once

#include <QCoreApplication>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLabel>
#include <QObject>
#include <QPainter>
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

    // Only the world viewport has geographic weather zones. Standalone previews
    // use a neutral Clear preset when the toolbar follows the active world.
    QString weatherPath() const { return weather_.isEmpty() ? clearWeatherPath() : weather_; }
    const QString &worldWeatherPath() const { return weather_; }
    bool effectsEnabled() const { return effects_; }
    bool gameAccumulation() const { return gameAccumulation_; }
    bool playing() const { return playing_; }
    int timeMinutes() const { return minutes_; }
    const QJsonArray &weatherCatalogue() const { return catalogue_; }

    void setWeatherPath(QString path) {
        if ((!path.isEmpty() && !isWeatherPath(path)) || path == weather_) {
            return;
        }
        weather_ = std::move(path);
        QSettings().setValue(QStringLiteral("previewWeather/worldWeather"), weather_);
        emit changed();
    }

    void setEffectsEnabled(bool enabled) {
        if (effects_ != enabled) {
            effects_ = enabled;
            QSettings().setValue(QStringLiteral("previewWeather/worldEffects"), effects_);
            emit worldChanged();
        }
    }

    void setGameAccumulation(bool enabled) {
        if (gameAccumulation_ != enabled) {
            gameAccumulation_ = enabled;
            QSettings().setValue(QStringLiteral("previewWeather/gameAccumulation"), enabled);
            emit worldChanged();
        }
    }

    void setPlaying(bool playing) {
        if (playing_ == playing) {
            return;
        }
        playing_ = playing;
        if (!playing_) {
            // Adopt the time last reported by the world on pause. Clock ticks
            // never enqueue new preview requests or rewrite user preferences.
            QSettings().setValue(QStringLiteral("previewWeather/timeMinutes"), minutes_);
            emit changed();
        }
        emit worldChanged();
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
        bool selected = weather_.isEmpty();
        for (const QJsonValue &entry : catalogue_) {
            selected |= entry.toObject().value(QStringLiteral("id")).toString() == weather_;
        }
        if (!selected && !catalogue_.isEmpty()) {
            setWeatherPath({});
        }
        emit catalogueChanged();
    }

    // Revisions travel with the debounced environment request. Several saves
    // during a brush stroke are delivered together after the stroke completes.
    void regionsPublished(const QString &level) {
        ++regionRevisions_[level];
        emit worldChanged();
    }

    void weatherPublished(const QString &path) {
        weatherRevisions_.insert(path, ++recordRevision_);
        emit worldChanged();
    }

    void environmentPublished(const QString &level, const QString &path) {
        if (!level.isEmpty()) {
            assignments_.insert(level, path);
        }
        ++environmentRevision_;
        emit worldChanged();
    }

    QJsonObject worldEnvironment(const QString &level, QJsonObject request) const {
        request.insert(QStringLiteral("weather_effects"), effects_);
        request.insert(QStringLiteral("game_accumulation"), gameAccumulation_);
        request.insert(QStringLiteral("play_time"), playing_ && request.value(QStringLiteral("follow_global")).toBool(true));
        request.insert(QStringLiteral("region_revision"), regionRevisions_.value(level));
        request.insert(QStringLiteral("weather_revisions"), weatherRevisions_);
        request.insert(QStringLiteral("environment_revision"), environmentRevision_);
        request.insert(QStringLiteral("environment_path"), assignments_.value(level));
        return request;
    }

    static void readWorldStatus(QLabel *label, const QString &session) {
        auto *state = instance();
        if (state->statusRead_.isValid() && state->statusRead_.elapsed() < 200) {
            return;
        }
        state->statusRead_.start();
        QFile file(QDir(session).filePath(QStringLiteral("world_weather.json")));
        if (!file.open(QIODevice::ReadOnly)) {
            return;
        }
        const auto info = QJsonDocument::fromJson(file.readAll()).object();
        if (info.isEmpty()) {
            return;
        }
        if (state->playing_ && info.value(QStringLiteral("playing")).toBool()) {
            const int minutes = info.value(QStringLiteral("time_minutes")).toInt(-1);
            if (minutes >= 0 && minutes < 1440 && minutes != state->minutes_) {
                state->minutes_ = minutes;
                emit state->clockTick();
            }
        }
        const QString description = info.value(QStringLiteral("description")).toString();
        if (label->property("worldWeather").toString() != description) {
            label->setProperty("worldWeather", description);
            label->update();
        }
    }

    static void paintWorldStatus(QPainter &painter, const QRect &bounds, const QFontMetrics &metrics,
                                 const QString &message, const QString &weather) {
        const int right = qMin(bounds.width() / 2, metrics.horizontalAdvance(weather));
        const int left = qMax(0, bounds.width() - right - (right > 0 ? 14 : 0));
        painter.drawText(bounds, Qt::AlignVCenter | Qt::AlignLeft, metrics.elidedText(message, Qt::ElideRight, left));
        painter.drawText(bounds, Qt::AlignVCenter | Qt::AlignRight, metrics.elidedText(weather, Qt::ElideRight, right));
    }

signals:
    void changed();
    void catalogueChanged();
    void worldChanged();
    void clockTick();

private:
    explicit PreviewWeatherState(QObject *parent) : QObject(parent) {
        const QSettings settings;
        // The former toolbar always supplied a preset. That value is not a
        // deliberate override of the new World mode.
        const QString path = settings.value(QStringLiteral("previewWeather/worldWeather")).toString();
        weather_ = isWeatherPath(path) ? path : QString{};
        effects_ = settings.value(QStringLiteral("previewWeather/worldEffects"), true).toBool();
        gameAccumulation_ = settings.value(QStringLiteral("previewWeather/gameAccumulation"), false).toBool();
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
    bool effects_ = true;
    bool gameAccumulation_ = false;
    bool playing_ = false;
    QJsonArray catalogue_;
    QHash<QString, int> regionRevisions_;
    QHash<QString, QString> assignments_;
    QJsonObject weatherRevisions_;
    int recordRevision_ = 0;
    int environmentRevision_ = 0;
    QElapsedTimer statusRead_;
};

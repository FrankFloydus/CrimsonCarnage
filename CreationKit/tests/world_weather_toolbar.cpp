// Standalone Qt Widgets test. Compile with moc output for PreviewWeatherState.h.
#include "PreviewWeatherToolBar.h"

#include <QApplication>
#include <QTemporaryDir>

#define REQUIRE(test) do { if (!(test)) { qCritical() << "FAIL" << __LINE__ << #test; return 1; } } while (false)

int main(int argc, char **argv) {
    QApplication app(argc, argv);
    QTemporaryDir preferences;
    REQUIRE(preferences.isValid());
    QSettings::setDefaultFormat(QSettings::IniFormat);
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, preferences.path());
    app.setOrganizationName("IsolatedDreadKitRegression");
    app.setApplicationName("WeatherToolbar");
    auto *state = PreviewWeatherState::instance();
    PreviewWeatherToolBar toolbar;
    toolbar.show();
    const auto *playTime = toolbar.findChild<QTimeEdit *>("globalPreviewTime");
    auto *effects = toolbar.findChild<QCheckBox *>("globalWeatherEffects");
    auto *play = toolbar.findChild<QToolButton *>("globalPreviewPlay");
    auto *weather = toolbar.findChild<QComboBox *>("globalPreviewWeather");
    REQUIRE(effects && play && weather && playTime);
    const QString snow = "res://addons/dynamic_sky/presets/snow.tres";
    const QString level = "res://scenes/levels/fixture.tscn";
    const QString other = "res://scenes/levels/second.tscn";
    const QString env = "res://data/environments/test.tres";
    state->setWeatherCatalogue({QJsonObject{{"id", snow}, {"name", "Snow"}}});
    REQUIRE(weather->currentText() == "World" && state->worldWeatherPath().isEmpty());
    REQUIRE(state->weatherPath() == PreviewWeatherState::clearWeatherPath());
    REQUIRE(effects->isChecked() && !play->isChecked());
    weather->setCurrentIndex(weather->findData(snow));
    REQUIRE(state->worldWeatherPath() == snow && state->weatherPath() == snow);
    effects->click();
    REQUIRE(!state->worldEnvironment(level, {}).value("weather_effects").toBool());
    REQUIRE(state->worldWeatherPath() == snow);
    effects->click();
    weather->setCurrentIndex(0);
    REQUIRE(state->worldWeatherPath().isEmpty());
    int edits = 0;
    QObject::connect(state, &PreviewWeatherState::changed, &toolbar, [&edits] { ++edits; });
    play->click();
    REQUIRE(state->playing() && !playTime->isEnabled());
    REQUIRE(state->worldEnvironment(level, {}).value("play_time").toBool());
    REQUIRE(!state->worldEnvironment(level, {{"follow_global", false}}).value("play_time").toBool());
    QLabel line;
    QFile report(preferences.filePath("world_weather.json"));
    REQUIRE(report.open(QIODevice::WriteOnly));
    report.write(R"({"description":"Frozen", "playing":true, "time_minutes":730})");
    report.close();
    PreviewWeatherState::readWorldStatus(&line, preferences.path());
    REQUIRE(line.property("worldWeather").toString() == "Frozen");
    REQUIRE(playTime->time() == QTime(12, 10) && edits == 0);
    play->click();
    REQUIRE(!state->playing() && playTime->isEnabled() && edits == 1);
    state->regionsPublished(level);
    state->weatherPublished(snow);
    state->environmentPublished(level, env);
    const auto changed = state->worldEnvironment(level, {});
    REQUIRE(changed.value("region_revision").toInt() > 0);
    REQUIRE(changed.value("weather_revisions").toObject().contains(snow));
    REQUIRE(changed.value("environment_path").toString() == env);
    const auto unrelated = state->worldEnvironment(other, {});
    REQUIRE(unrelated.value("region_revision").toInt() == 0);
    REQUIRE(unrelated.value("environment_path").toString().isEmpty());
    qInfo() << "PASS World weather, named override, effects, clock, isolated status and publication revisions";
    return 0;
}

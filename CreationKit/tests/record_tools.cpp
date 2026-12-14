// Standalone Qt Widgets + Qt Test check. No Godot workers or project writes.
#include "Appearance.h"
#include "AudioRecordDialog.h"
#include "ClimateDialog.h"
#include "SoundDialog.h"
#include "WeatherDialog.h"

#include <QApplication>
#include <QCheckBox>
#include <QCompleter>
#include <QFontDatabase>
#include <QJsonArray>
#include <QLineEdit>
#include <QTableWidget>
#include <QTabWidget>
#include <QTest>
#include <QToolButton>

#define CHECK(condition) do { if (!(condition)) { qCritical() << __LINE__ << #condition; return 1; } } while (false)

static bool capture(QWidget &widget, const QString &name) {
    const auto prefix = qEnvironmentVariable("DREAD_CAPTURE_TOOLS");
    if (prefix.isEmpty()) return true;
    for (int width : {470, 840}) {
        widget.resize(width, 488);
        widget.show();
        QApplication::processEvents();
        const auto file = prefix + qEnvironmentVariable("QT_SCALE_FACTOR") + "-" + name + "-" + QString::number(width) + ".png";
        if (!widget.grab().save(file)) return false;
    }
    return true;
}

int main(int argc, char **argv) {
    QApplication app(argc, argv);
    Appearance::apply(app);
    if (qEnvironmentVariableIsSet("DREAD_CAPTURE_TOOLS")) {
        QFontDatabase::addApplicationFont("C:/Windows/Fonts/segoeui.ttf");
        app.setFont(QFont("Segoe UI", 9));
    }
    const QString a = "res://sounds/light.ogg";
    const QString b = "res://sounds/rain.ogg";
    const QMap<QString, QString> clips{{a, "Light Rain"}, {b, "Rain"}};
    const QJsonArray rows{QJsonObject{{"path", a}, {"weight", 2}}, QJsonObject{{"path", b}, {"weight", 1}}};
    SoundDialog sound({{"name", "Summer Rain"}, {"streams", rows}}, clips, false);
    auto *table = sound.findChild<QTableWidget *>("soundClips");
    auto *down = sound.findChild<QToolButton *>("soundMoveDown");
    auto *remove = sound.findChild<QToolButton *>("soundRemoveClip");
    CHECK(table && down && remove && !down->isEnabled() && !remove->isEnabled());
    CHECK(!down->icon().isNull() && !down->shortcut().isEmpty() && !remove->accessibleName().isEmpty());
    table->selectRow(0);
    CHECK(down->isEnabled() && remove->isEnabled());
    down->click();
    CHECK(sound.soundData()["streams"].toArray().at(1) == rows.at(0));
    CHECK(capture(sound, "sound"));
    remove->click();
    CHECK(table->rowCount() == 1 && sound.soundData()["streams"].toArray().at(0) == rows.at(1));

    const QJsonArray fields{
        QJsonObject{{"kind","weighted"},{"id","tracks"},{"label","Music tracks"},{"references", QJsonArray{"Sound Clip"}}},
        QJsonObject{{"kind","resource"},{"id","source"},{"label","Source"},{"references", QJsonArray{"Sound Clip"}}}};
    AudioRecordDialog audio("Music Type", {{"name","Forest"}, {"fields",fields},
            {"values", QJsonObject{{"tracks",rows}, {"source",a}}}}, {{"Sound Clip", clips}}, {}, false);
    auto *clear = audio.findChild<QToolButton *>("clear_source");
    auto *removeTrack = audio.findChild<QToolButton *>("musicRemoveTrack");
    auto *tracks = audio.findChild<QTableWidget *>();
    CHECK(clear && removeTrack && tracks && !removeTrack->isEnabled());
    tracks->selectRow(1);
    CHECK(removeTrack->isEnabled() && capture(audio, "music"));
    removeTrack->click();
    clear->click();
    CHECK(tracks->rowCount() == 1 && !clear->isEnabled() && audio.audioData()["values"].toObject()["source"].toString().isEmpty());

    ClimateDialog climate({{"name", "Coastal"}}, {{"res://weather/rain.tres", "Rain"}}, false);
    auto *addWeather = climate.findChild<QToolButton *>("spring_weatherAdd");
    auto *removeWeather = climate.findChild<QToolButton *>("spring_weatherRemove");
    auto *presets = climate.findChild<QTableWidget *>("spring_weather");
    CHECK(addWeather && removeWeather && presets && !removeWeather->isEnabled());
    climate.findChild<QTabWidget *>("climateTabs")->setCurrentIndex(1);
    addWeather->click();
    CHECK(presets->rowCount() == 1 && removeWeather->isEnabled() && capture(climate, "climate"));
    removeWeather->click();
    CHECK(presets->rowCount() == 0);

    const QJsonObject amount{{"key","amount"},{"kind","number"},{"label","Snow intensity"},{"value",0.7}};
    const QJsonObject clip{{"key","rain"},{"kind","sound"},{"label","Rain"},{"value",b},{"inherited_path",a}};
    const QJsonArray groups{
        QJsonObject{{"id","general"},{"label","General"},{"fields",QJsonArray{}}},
        QJsonObject{{"id","snow_module"},{"label","Snow"},{"optional",true},{"enabled",false},{"fields",QJsonArray{amount}}},
        QJsonObject{{"id","audio"},{"label","Sound"},{"fields",QJsonArray{clip}}}};
    WeatherDialog weather({{"name","Snowstorm"},{"groups",groups}}, false, nullptr, clips);
    auto *find = weather.findChild<QLineEdit *>("weatherFindSetting");
    auto *tabs = weather.findChild<QTabWidget *>("weatherTabs");
    auto *expanded = weather.findChild<QToolButton *>("weatherExpand_snow_module");
    const auto draft = weather.weatherData();
    CHECK(find && find->completer() && tabs && expanded && !expanded->isChecked());
    find->setText("intensity");
    find->completer()->setCompletionPrefix(find->text());
    QTest::keyClick(find, Qt::Key_Return);
    CHECK(tabs->currentIndex() == 1 && expanded->isChecked() && weather.weatherData() == draft);
    CHECK(capture(weather, "weather"));
    tabs->setCurrentIndex(2);
    auto *inherit = weather.findChild<QToolButton *>("weather_audio_rain_inherit");
    CHECK(inherit && inherit->isEnabled() && capture(weather, "weather-sound"));
    inherit->click();
    CHECK(!inherit->isEnabled() && weather.weatherData() != draft);
    return 0;
}

#pragma once

#include "PreviewWeatherState.h"

#include <QCheckBox>
#include <QComboBox>
#include <QCoreApplication>
#include <QLabel>
#include <QSignalBlocker>
#include <QSlider>
#include <QTimeEdit>
#include <QToolBar>
#include <QToolButton>
#include <QStyle>

class PreviewWeatherToolBar final : public QToolBar {
public:
    explicit PreviewWeatherToolBar(QWidget *parent = nullptr) : QToolBar(text("Preview Weather"), parent) {
        setObjectName(QStringLiteral("previewWeatherToolbar"));
        setAllowedAreas(Qt::TopToolBarArea | Qt::BottomToolBarArea);
        setMovable(true);
        setToolTip(text("Choose weather and time for linked 3D previews. These settings apply to previews only."));
        auto *state = PreviewWeatherState::instance();

        auto *effects = new QCheckBox(text("Weather Effects"), this);
        effects->setObjectName(QStringLiteral("globalWeatherEffects"));
        effects->setToolTip(text("Show weather in the 3D Render Window. Turn off for clear working conditions without changing the saved world."));
        addWidget(effects);

        auto *weather = new QComboBox(this);
        weather->setObjectName(QStringLiteral("globalPreviewWeather"));
        weather->setAccessibleName(text("Preview Weather"));
        weather->setToolTip(text("World follows the saved weather regions at the camera. Choose a preset to override all regions. Other linked previews use Clear in World mode."));
        weather->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
        weather->setMinimumContentsLength(14);
        addWidget(weather);
        addSeparator();

        auto *slider = new QSlider(Qt::Horizontal, this);
        slider->setObjectName(QStringLiteral("globalPreviewTimeSlider"));
        slider->setAccessibleName(text("Preview time"));
        slider->setRange(0, 1439);
        slider->setPageStep(60);
        slider->setFixedWidth(100);
        slider->setToolTip(text("Time of day shared by linked 3D previews, adjustable in one-minute steps."));
        auto *time = new QTimeEdit(this);
        time->setObjectName(QStringLiteral("globalPreviewTime"));
        time->setAccessibleName(text("Preview time"));
        time->setDisplayFormat(QStringLiteral("HH:mm"));
        time->setKeyboardTracking(false);
        time->setToolTip(slider->toolTip());
        auto *timeLabel = new QLabel(text("Time"), this);
        timeLabel->setBuddy(time);
        timeLabel->setToolTip(time->toolTip());
        addWidget(timeLabel);
        addWidget(slider);
        addWidget(time);

        auto *play = new QToolButton(this);
        play->setObjectName(QStringLiteral("globalPreviewPlay"));
        play->setCheckable(true);
        play->setAutoRaise(true);
        addWidget(play);

        const auto syncPlayback = [state, effects, play, slider, time] {
            const QSignalBlocker effectsBlock(effects);
            const QSignalBlocker playBlock(play);
            effects->setChecked(state->effectsEnabled());
            play->setChecked(state->playing());
            play->setIcon(play->style()->standardIcon(state->playing() ? QStyle::SP_MediaPause : QStyle::SP_MediaPlay));
            play->setAccessibleName(state->playing() ? text("Pause world clock") : text("Play world clock"));
            play->setToolTip(state->playing() ? text("Pause the world clock at this time. Weather particles keep moving.") :
                    text("Play the 3D world's clock at 360x. Follow Global must be active. One simulated hour takes 10 seconds."));
            slider->setEnabled(!state->playing());
            time->setEnabled(!state->playing());
        };
        const auto syncValue = [state, weather, slider, time] {
            const QSignalBlocker weatherBlock(weather);
            const QSignalBlocker sliderBlock(slider);
            const QSignalBlocker timeBlock(time);
            weather->setCurrentIndex(weather->findData(state->worldWeatherPath()));
            const int minutes = state->timeMinutes();
            slider->setValue(minutes);
            time->setTime(QTime(minutes / 60, minutes % 60));
        };
        const auto syncCatalogue = [state, weather, syncValue] {
            const QSignalBlocker block(weather);
            weather->clear();
            weather->addItem(text("World"), QString{});
            for (const QJsonValue &entry : state->weatherCatalogue()) {
                const QJsonObject choice = entry.toObject();
                const QString path = choice.value(QStringLiteral("id")).toString();
                if (!path.isEmpty()) {
                    weather->addItem(choice.value(QStringLiteral("name")).toString(path), path);
                }
            }
            syncValue();
        };
        connect(effects, &QCheckBox::toggled, state, &PreviewWeatherState::setEffectsEnabled);
        connect(play, &QToolButton::toggled, state, &PreviewWeatherState::setPlaying);
        connect(state, &PreviewWeatherState::worldChanged, this, syncPlayback);
        connect(state, &PreviewWeatherState::clockTick, this, syncValue);
        connect(state, &PreviewWeatherState::changed, this, syncValue);
        connect(state, &PreviewWeatherState::catalogueChanged, this, syncCatalogue);
        connect(weather, &QComboBox::currentIndexChanged, this, [state, weather] {
            state->setWeatherPath(weather->currentData().toString());
        });
        connect(slider, &QSlider::valueChanged, state, &PreviewWeatherState::setTimeMinutes);
        connect(time, &QTimeEdit::timeChanged, this, [state](const QTime &value) {
            state->setTimeMinutes(value.hour() * 60 + value.minute());
        });
        syncPlayback();
        syncCatalogue();
    }

private:
    static QString text(const char *text) { return QCoreApplication::translate("PreviewWeatherToolBar", text); }
};

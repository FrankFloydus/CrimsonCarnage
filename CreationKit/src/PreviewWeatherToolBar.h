#pragma once

#include "PreviewWeatherState.h"

#include <QComboBox>
#include <QCoreApplication>
#include <QLabel>
#include <QSignalBlocker>
#include <QSlider>
#include <QTimeEdit>
#include <QToolBar>

class PreviewWeatherToolBar final : public QToolBar {
public:
    explicit PreviewWeatherToolBar(QWidget *parent = nullptr) : QToolBar(text("Preview Weather"), parent) {
        setObjectName(QStringLiteral("previewWeatherToolbar"));
        setAllowedAreas(Qt::TopToolBarArea | Qt::BottomToolBarArea);
        setMovable(true);
        setToolTip(text("Choose weather and time for linked 3D previews. These settings apply to previews only."));
        auto *state = PreviewWeatherState::instance();

        auto *weather = new QComboBox(this);
        weather->setObjectName(QStringLiteral("globalPreviewWeather"));
        weather->setAccessibleName(text("Preview Weather"));
        weather->setToolTip(text("Weather used in 3D windows that follow the global preview."));
        weather->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
        weather->setMinimumContentsLength(14);
        auto *weatherLabel = new QLabel(text("Preview Weather"), this);
        weatherLabel->setBuddy(weather);
        weatherLabel->setToolTip(weather->toolTip());
        addWidget(weatherLabel);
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

        const auto syncValue = [state, weather, slider, time] {
            const QSignalBlocker weatherBlock(weather);
            const QSignalBlocker sliderBlock(slider);
            const QSignalBlocker timeBlock(time);
            weather->setCurrentIndex(weather->findData(state->weatherPath()));
            const int minutes = state->timeMinutes();
            slider->setValue(minutes);
            time->setTime(QTime(minutes / 60, minutes % 60));
        };
        const auto syncCatalogue = [state, weather, syncValue] {
            const QSignalBlocker block(weather);
            weather->clear();
            for (const QJsonValue &entry : state->weatherCatalogue()) {
                const QJsonObject choice = entry.toObject();
                const QString path = choice.value(QStringLiteral("id")).toString();
                if (!path.isEmpty()) {
                    weather->addItem(choice.value(QStringLiteral("name")).toString(path), path);
                }
            }
            weather->setEnabled(weather->count() > 0);
            syncValue();
        };
        connect(state, &PreviewWeatherState::changed, this, syncValue);
        connect(state, &PreviewWeatherState::catalogueChanged, this, syncCatalogue);
        connect(weather, &QComboBox::currentIndexChanged, this, [state, weather] {
            state->setWeatherPath(weather->currentData().toString());
        });
        connect(slider, &QSlider::valueChanged, state, &PreviewWeatherState::setTimeMinutes);
        connect(time, &QTimeEdit::timeChanged, this, [state](const QTime &value) {
            state->setTimeMinutes(value.hour() * 60 + value.minute());
        });
        syncCatalogue();
    }

private:
    static QString text(const char *text) { return QCoreApplication::translate("PreviewWeatherToolBar", text); }
};

#pragma once

#include "AuthoringNumberBox.h"
#include "Appearance.h"
#include "PreviewWeatherState.h"

#include <QCheckBox>
#include <QComboBox>
#include <QCoreApplication>
#include <QFormLayout>
#include <QHBoxLayout>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLabel>
#include <QMenu>
#include <QResizeEvent>
#include <QSaveFile>
#include <QScopedValueRollback>
#include <QSignalBlocker>
#include <QSlider>
#include <QTimeEdit>
#include <QToolButton>
#include <QVBoxLayout>
#include <QWidgetAction>

#include <functional>
#include <utility>

class PreviewEnvironmentPanel final : public QWidget {
public:
    explicit PreviewEnvironmentPanel(QWidget *parent = nullptr) : QWidget(parent) {
        setObjectName(QStringLiteral("previewEnvironment"));
        setToolTip(label("Lighting changes apply to the preview session. Hold Shift before right-drag to scrub local time without moving the camera. Studio Lighting rotates the light instead."));
        setSizePolicy(QSizePolicy::Preferred, QSizePolicy::Maximum);
        layout_ = new QVBoxLayout(this);
        layout_->setContentsMargins(0, 0, 0, 0);
        layout_->setSpacing(4);
        quickRow_ = new QHBoxLayout;
        quickRow_->setSpacing(6);
        layout_->addLayout(quickRow_);
        source_ = new QComboBox(this);
        source_->setObjectName(QStringLiteral("previewWeatherSource"));
        source_->setAccessibleName(label("Preview weather source"));
        source_->setToolTip(label("Follow the main Kit's weather and time, or set both here for this preview only."));
        source_->addItem(label("Follow Global"));
        source_->addItem(label("Override"));
        quickRow_->addWidget(source_);

        lighting_ = new QComboBox(this);
        lighting_->setObjectName(QStringLiteral("previewLightingMode"));
        lighting_->setAccessibleName(label("Lighting mode"));
        lighting_->setToolTip(label("Choose project weather or neutral studio lighting. Hold Shift before right-drag to scrub local time or rotate the studio light. Press Shift after starting flight to accelerate."));
        lighting_->addItem(label("Weather System"), QStringLiteral("weather"));
        lighting_->addItem(label("Studio Lighting"), QStringLiteral("studio"));
        quickRow_->addWidget(lighting_);

        weatherControls_ = new QWidget(this);
        auto *weatherFields = new QHBoxLayout(weatherControls_);
        weatherFields->setContentsMargins(0, 0, 0, 0);
        weatherFields->setSpacing(6);
        weather_ = new QComboBox(weatherControls_);
        weather_->setObjectName(QStringLiteral("previewWeather"));
        weather_->setAccessibleName(label("Preview weather"));
        weather_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
        weather_->setMinimumContentsLength(9);
        weather_->setMaximumWidth(185);
        weather_->setToolTip(label("Preview a project weather preset, including its clouds, lighting, precipitation and wind."));
        auto *weatherLabel = new QLabel(label("Weather"), weatherControls_);
        weatherLabel->setBuddy(weather_);
        weatherLabel->setToolTip(weather_->toolTip());
        weatherFields->addWidget(weatherLabel);
        weatherFields->addWidget(weather_, 1);
        connect(weather_, &QComboBox::currentIndexChanged, this, [this] { notifyChanged(); });

        auto *timeRow = new QWidget(weatherControls_);
        auto *timeLayout = new QHBoxLayout(timeRow);
        timeLayout->setContentsMargins(0, 0, 0, 0);
        const auto timeHelp = label("Preview the selected time of day as a fixed hour and minute, from 00:00 to 23:59.");
        timeRow->setToolTip(timeHelp);
        time_ = new QSlider(Qt::Horizontal, timeRow);
        time_->setObjectName(QStringLiteral("previewTime"));
        time_->setAccessibleName(label("Preview time"));
        time_->setToolTip(timeHelp);
        time_->setRange(0, 1439);
        time_->setPageStep(60);
        time_->setValue(660);
        time_->setMinimumWidth(44);
        time_->setMaximumWidth(110);
        timeValue_ = new QTimeEdit(QTime(11, 0), timeRow);
        timeValue_->setObjectName(QStringLiteral("previewTimeValue"));
        timeValue_->setDisplayFormat(QStringLiteral("HH:mm"));
        timeValue_->setKeyboardTracking(false);
        timeValue_->setButtonSymbols(QAbstractSpinBox::NoButtons);
        timeValue_->setToolTip(timeHelp);
        timeValue_->setAccessibleName(label("Preview time"));
        timeRow->setFocusProxy(timeValue_);
        timeLayout->addWidget(time_, 1);
        timeLayout->addWidget(timeValue_);
        auto *timeLabel = new QLabel(label("Time"), weatherControls_);
        timeLabel->setBuddy(timeValue_);
        timeLabel->setToolTip(timeHelp);
        weatherFields->addWidget(timeLabel);
        weatherFields->addWidget(timeRow);
        connect(time_, &QSlider::valueChanged, this, [this](int minutes) {
            const QSignalBlocker block(timeValue_);
            timeValue_->setTime(QTime(minutes / 60, minutes % 60));
            notifyChanged();
        });
        connect(timeValue_, &QTimeEdit::timeChanged, this, [this](QTime time) {
            time_->setValue(time.hour() * 60 + time.minute());
        });

        advanced_ = new QToolButton(this);
        advanced_->setObjectName(QStringLiteral("previewEnvironmentOverrides"));
        Appearance::iconButton(advanced_,"Environment",label("Preview lighting controls"));
        advanced_->setPopupMode(QToolButton::InstantPopup);
        advanced_->setToolTip(label("Adjust the preview's manual Sun and Wind, or the studio key light."));
        quickRow_->addStretch(1);
        quickRow_->addWidget(advanced_);
        auto *menu = new QMenu(advanced_);
        menu->setObjectName(QStringLiteral("previewEnvironmentOptions"));
        advanced_->setMenu(menu);
        auto *action = new QWidgetAction(menu);
        auto *options = new QWidget(menu);
        auto *optionsLayout = new QVBoxLayout(options);
        optionsLayout->setContentsMargins(10, 8, 10, 8);
        options->setMinimumWidth(252);
        action->setDefaultWidget(options);
        menu->addAction(action);

        weatherOptions_ = new QWidget(options);
        fields_ = new QFormLayout(weatherOptions_);
        fields_->setContentsMargins(0, 0, 0, 0);
        fields_->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
        optionsLayout->addWidget(weatherOptions_);
        manualSun_ = new QCheckBox(label("Manual Sun"), weatherOptions_);
        manualSun_->setToolTip(label("Override the Sun's direction. Clear this to follow the selected time of day."));
        fields_->addRow(manualSun_);
        sunAzimuth_ = addSlider(manualSun_, "Azimuth", 0, 359, 1, 135, QString::fromUtf8("°"),
                "Compass direction of the Sun in degrees. North is 0, east is 90, south is 180, and west is 270.");
        sunElevation_ = addSlider(manualSun_, "Elevation", -90, 90, 1, 45, QString::fromUtf8("°"),
                "Sun angle above the horizon in degrees. A negative angle puts the Sun below the horizon.");
        manualWind_ = new QCheckBox(label("Manual Wind"), weatherOptions_);
        manualWind_->setToolTip(label("Override the selected weather's wind for this preview."));
        fields_->addRow(manualWind_);
        windHeading_ = addSlider(manualWind_, "Heading", 0, 359, 1, 90, QString::fromUtf8("°"),
                "Compass direction the wind blows towards in degrees. North is 0 and east is 90.");
        windSpeed_ = addSlider(manualWind_, "Speed", 0, 60, 10, 10, label(" m/s"),
                "Mean preview wind speed in meters per second. Zero uses still air.");
        for (auto *toggle : {manualSun_, manualWind_}) {
            connect(toggle, &QCheckBox::toggled, this, [this] { notifyChanged(); });
        }
        studioOptions_ = new QWidget(options);
        fields_ = new QFormLayout(studioOptions_);
        fields_->setContentsMargins(0, 0, 0, 0);
        fields_->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
        optionsLayout->addWidget(studioOptions_);
        studioAzimuth_ = addSlider(nullptr, "Azimuth", 0, 359, 1, 135, QString::fromUtf8("°"),
                "Compass direction of the neutral studio's key light. Shift+right-drag also changes this angle.");
        studioElevation_ = addSlider(nullptr, "Elevation", -90, 90, 1, 45, QString::fromUtf8("°"),
                "Studio key-light angle above the horizon. Shift+right-drag also changes this angle.");
        auto *global = PreviewWeatherState::instance();
        connect(global, &PreviewWeatherState::changed, this, [this] {
            if (source_->currentIndex() == 0) {
                notifyChanged();
            }
        });
        connect(global, &PreviewWeatherState::catalogueChanged, this, [this] {
            const QString previous = weather_->currentData().toString();
            updateWeatherItems();
            if (source_->currentIndex() != 0 && weather_->currentData().toString() != previous) {
                notifyChanged();
            }
        });
        connect(source_, &QComboBox::currentIndexChanged, this, [this, global] {
            if (source_->currentIndex() != 0 && !hasLocalWeather_) {
                const QScopedValueRollback synchronization(synchronizing_, true);
                const int oldIndex = weather_->findData(global->weatherPath());
                if (oldIndex >= 0) {
                    weather_->setCurrentIndex(oldIndex);
                }
                time_->setValue(global->timeMinutes());
                hasLocalWeather_ = true;
            }
            updateControls();
            notifyChanged();
        });
        connect(lighting_, &QComboBox::currentIndexChanged, this, [this] {
            updateControls();
            notifyChanged();
        });
        setWeatherItems(global->weatherCatalogue());
        updateControls();
    }

    void setChangedCallback(std::function<void()> changed) {
        changed_ = std::move(changed);
    }

    void setWeatherCatalogue(const QJsonArray &choices) {
        nativeWeatherCatalogue_ = choices;
        updateWeatherItems();
    }

    void applyLightingSnapshot(const QJsonObject &snapshot) {
        const QScopedValueRollback synchronization(synchronizing_, true);
        const auto mode = snapshot.value(QStringLiteral("lighting")).toString();
        if (mode == QStringLiteral("studio")) {
            studioAzimuth_->setValue(snapshot.value(QStringLiteral("studio_azimuth")).toDouble(studioAzimuth_->value()));
            studioElevation_->setValue(snapshot.value(QStringLiteral("studio_elevation")).toDouble(studioElevation_->value()));
        } else if (mode == QStringLiteral("weather")) {
            const int minutes = snapshot.value(QStringLiteral("time_minutes")).toInt(-1);
            if (minutes >= 0 && minutes < 1440 && !time_->isSliderDown()) {
                if (source_->currentIndex() == 0) {
                    // Scrubbing is a local override. Keep the current global weather.
                    hasLocalWeather_ = false;
                    source_->setCurrentIndex(1);
                }
                time_->setValue(minutes);
            }
            manualSun_->setChecked(snapshot.value(QStringLiteral("manual_sun")).toBool(manualSun_->isChecked()));
            sunAzimuth_->setValue(snapshot.value(QStringLiteral("sun_azimuth")).toDouble(sunAzimuth_->value()));
            sunElevation_->setValue(snapshot.value(QStringLiteral("sun_elevation")).toDouble(sunElevation_->value()));
        }
    }

    QJsonObject environment() const {
        const auto *global = PreviewWeatherState::instance();
        const bool followsGlobal = source_->currentIndex() == 0;
        const QString localWeather = weather_->currentData().toString();
        return {
            {QStringLiteral("lighting"), lighting_->currentData().toString()},
            {QStringLiteral("studio_azimuth"), studioAzimuth_->value()},
            {QStringLiteral("studio_elevation"), studioElevation_->value()},
            {QStringLiteral("weather"), followsGlobal || localWeather.isEmpty() ? global->weatherPath() : localWeather},
            {QStringLiteral("time_minutes"), followsGlobal ? global->timeMinutes() : time_->value()},
            {QStringLiteral("manual_sun"), manualSun_->isChecked()},
            {QStringLiteral("sun_azimuth"), sunAzimuth_->value()},
            {QStringLiteral("sun_elevation"), sunElevation_->value()},
            {QStringLiteral("manual_wind"), manualWind_->isChecked()},
            {QStringLiteral("wind_heading"), windHeading_->value()},
            {QStringLiteral("wind_speed"), windSpeed_->value()}
        };
    }

    bool writeStartupEnvironment(const QDir &session) const {
        const QByteArray snapshot = QJsonDocument(environment()).toJson(QJsonDocument::Compact);
        QSaveFile file(session.filePath(QStringLiteral("initial_environment.json")));
        return file.open(QIODevice::WriteOnly) && file.write(snapshot) == snapshot.size() && file.commit();
    }

    QSize minimumSizeHint() const override {
        const int row = source_->minimumSizeHint().width() + lighting_->minimumSizeHint().width() +
                advanced_->minimumSizeHint().width() + 3 * quickRow_->spacing();
        const int weatherWidth = weatherControls_->isHidden() ? 0 : weatherControls_->minimumSizeHint().width();
        return {qMax(row, weatherWidth), QWidget::minimumSizeHint().height()};
    }

protected:
    void resizeEvent(QResizeEvent *event) override {
        QWidget::resizeEvent(event);
        arrangeWeatherFields();
    }

private:
    static QString label(const char *text) {
        return QCoreApplication::translate("PreviewEnvironmentPanel", text);
    }

    void updateWeatherItems() {
        const auto &globalChoices = PreviewWeatherState::instance()->weatherCatalogue();
        setWeatherItems(globalChoices.isEmpty() ? nativeWeatherCatalogue_ : globalChoices);
    }

    void setWeatherItems(const QJsonArray &choices) {
        const QString current = weather_->currentData().toString();
        const QSignalBlocker block(weather_);
        weather_->clear();
        for (const QJsonValue &entry : choices) {
            const QJsonObject option = entry.toObject();
            const QString path = entry.isString() ? entry.toString() : option.value(QStringLiteral("id")).toString();
            if (!path.isEmpty()) {
                weather_->addItem(entry.isString() ? path : option.value(QStringLiteral("name")).toString(path), path);
            }
        }
        int index = weather_->findData(current);
        if (index < 0) {
            index = weather_->findData(PreviewWeatherState::instance()->weatherPath());
        }
        weather_->setCurrentIndex(qMax(0, index));
    }

    void updateControls() {
        const bool studio = lighting_->currentData().toString() == QStringLiteral("studio");
        studioOptions_->setVisible(studio);
        weatherOptions_->setVisible(!studio);
        advanced_->setToolTip(studio ? label("Studio Light") : label("Sun / Wind"));
        weatherControls_->setVisible(!studio && source_->currentIndex() != 0);
        arrangeWeatherFields();
    }

    void arrangeWeatherFields() {
        const int comfortableWidth = source_->sizeHint().width() + lighting_->sizeHint().width() +
                advanced_->sizeHint().width() + weatherControls_->sizeHint().width() + 5 * quickRow_->spacing();
        const bool secondRow = width() < comfortableWidth;
        const bool arranged = layout_->indexOf(weatherControls_) >= 0 || quickRow_->indexOf(weatherControls_) >= 0;
        if (arranged && secondRow == weatherOnSecondRow_) {
            return;
        }
        quickRow_->removeWidget(weatherControls_);
        layout_->removeWidget(weatherControls_);
        if (secondRow) {
            layout_->addWidget(weatherControls_);
        } else {
            quickRow_->insertWidget(2, weatherControls_);
        }
        weatherOnSecondRow_ = secondRow;
    }

    QLabel *addField(const char *title, QWidget &control) {
        auto *caption = new QLabel(label(title), fields_->parentWidget());
        caption->setBuddy(&control);
        caption->setToolTip(control.toolTip());
        fields_->addRow(caption, &control);
        return caption;
    }

    QDoubleSpinBox *addSlider(QCheckBox *enabled, const char *title, int minimum, int maximum,
            int stepsPerUnit, double initial, const QString &suffix, const char *description) {
        auto *row = new QWidget(fields_->parentWidget());
        row->setToolTip(label(description));
        auto *layout = new QHBoxLayout(row);
        layout->setContentsMargins(0, 0, 0, 0);
        auto *slider = new QSlider(Qt::Horizontal, row);
        slider->setAccessibleName(label(title));
        slider->setToolTip(row->toolTip());
        slider->setRange(minimum * stepsPerUnit, maximum * stepsPerUnit);
        slider->setPageStep(qMax(1, (slider->maximum() - slider->minimum()) / 10));
        slider->setValue(qRound(initial * stepsPerUnit));
        layout->addWidget(slider, 1);
        auto *value = new AuthoringNumberBox(row);
        value->setAccessibleName(label(title));
        value->setToolTip(row->toolTip());
        value->setRange(minimum, maximum);
        value->setDecimals(stepsPerUnit == 1 ? 0 : 1);
        value->setSingleStep(1.0 / stepsPerUnit);
        value->setKeyboardTracking(false);
        value->setSuffix(suffix);
        value->setValue(initial);
        const QString largest = QString::number(maximum - value->singleStep(), 'f', value->decimals()) + suffix;
        value->setFixedWidth(value->fontMetrics().horizontalAdvance(largest) + 32);
        layout->addWidget(value);
        row->setFocusProxy(value);
        addField(title, *row);
        if (enabled) {
            row->setEnabled(enabled->isChecked());
            connect(enabled, &QCheckBox::toggled, row, &QWidget::setEnabled);
        }
        connect(slider, &QSlider::valueChanged, value, [value, stepsPerUnit](int position) {
            value->setValue(double(position) / stepsPerUnit);
        });
        connect(value, &QDoubleSpinBox::valueChanged, this, [this, slider, stepsPerUnit](double number) {
            const QSignalBlocker block(slider);
            slider->setValue(qRound(number * stepsPerUnit));
            notifyChanged();
        });
        return value;
    }

    void notifyChanged() const {
        if (!synchronizing_ && changed_) {
            changed_();
        }
    }

    QFormLayout *fields_ = nullptr;
    QVBoxLayout *layout_ = nullptr;
    QHBoxLayout *quickRow_ = nullptr;
    QWidget *weatherControls_ = nullptr;
    QWidget *weatherOptions_ = nullptr;
    QWidget *studioOptions_ = nullptr;
    QComboBox *source_ = nullptr;
    QComboBox *lighting_ = nullptr;
    QToolButton *advanced_ = nullptr;
    QComboBox *weather_ = nullptr;
    QSlider *time_ = nullptr;
    QTimeEdit *timeValue_ = nullptr;
    QCheckBox *manualSun_ = nullptr;
    QDoubleSpinBox *sunAzimuth_ = nullptr;
    QDoubleSpinBox *sunElevation_ = nullptr;
    QCheckBox *manualWind_ = nullptr;
    QDoubleSpinBox *windHeading_ = nullptr;
    QDoubleSpinBox *windSpeed_ = nullptr;
    QDoubleSpinBox *studioAzimuth_ = nullptr;
    QDoubleSpinBox *studioElevation_ = nullptr;
    QJsonArray nativeWeatherCatalogue_;
    bool hasLocalWeather_ = false;
    bool weatherOnSecondRow_ = false;
    bool synchronizing_ = false;
    std::function<void()> changed_;
};

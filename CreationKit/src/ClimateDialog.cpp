#include "ClimateDialog.h"
#include "RecordTools.h"
#include "EnvironmentForm.h"

#include "AssetReferenceDrop.h"
#include "AuthoringNumberBox.h"
#include "AuthoringSlider.h"

#include <QCheckBox>
#include <QComboBox>
#include <QDialogButtonBox>
#include <QFileInfo>
#include <QFormLayout>
#include <QGridLayout>
#include <QGroupBox>
#include <QHeaderView>
#include <QJsonArray>
#include <QLabel>
#include <QLineEdit>
#include <QMessageBox>
#include <QPushButton>
#include <QRegularExpression>
#include <QSet>
#include <QSpinBox>
#include <QStackedWidget>
#include <QTabWidget>
#include <QTableWidget>
#include <QVBoxLayout>

#include <algorithm>
#include <limits>

namespace {

const std::array<QString, 4> seasonNames = {
    QStringLiteral("Spring"), QStringLiteral("Summer"), QStringLiteral("Autumn"), QStringLiteral("Winter")
};
const std::array<QString, 4> weatherKeys = {
    QStringLiteral("spring_weather"), QStringLiteral("summer_weather"),
    QStringLiteral("autumn_weather"), QStringLiteral("winter_weather")
};
const std::array<QString, 12> monthNames = {
    QStringLiteral("January"), QStringLiteral("February"), QStringLiteral("March"),
    QStringLiteral("April"), QStringLiteral("May"), QStringLiteral("June"),
    QStringLiteral("July"), QStringLiteral("August"), QStringLiteral("September"),
    QStringLiteral("October"), QStringLiteral("November"), QStringLiteral("December"),
};
const std::array<QString, 4> phaseNames = {
    QStringLiteral("Night"), QStringLiteral("Dawn"), QStringLiteral("Day"), QStringLiteral("Dusk"),
};
const std::array<QString, 4> phaseTimes = {
    QStringLiteral("02:00"), QStringLiteral("06:00"), QStringLiteral("14:00"), QStringLiteral("20:00"),
};
constexpr std::array<std::array<double, 2>, 4> defaultTemperatures = {{{5, 9}, {6, 12}, {15, 21}, {8, 15}}};
constexpr std::array<double, 3> defaultTemperatureWeights = {1, 3, 1};
constexpr double maximumForecastWeight = 10000.0;

QString weatherPathKey(bool monthly) {
    return monthly ? QStringLiteral("path") : QStringLiteral("weather");
}

void setNumberValue(QDoubleSpinBox &input, double value) {
    input.setValue(value);
    input.setProperty("authoredValue", value);
    input.setProperty("displayedValue", input.value());
}

QDoubleSpinBox *addNumber(QWidget *parent, double minimum, double maximum, double value,
        double step, const QString &suffix = {}, int precision = 2) {
    auto *input = new AuthoringNumberBox(parent);
    input->setDecimals(precision);
    input->setRange(minimum, maximum);
    input->setSingleStep(step);
    input->setKeyboardTracking(false);
    input->setSuffix(suffix);
    setNumberValue(*input, value);
    return input;
}

double numberValue(const QDoubleSpinBox &input) {
    double value = input.value();
    if (value == input.property("displayedValue").toDouble()) {
        return input.property("authoredValue").toDouble();
    }
    return value;
}

QJsonArray weatherEntries(const QTableWidget &table, bool monthly) {
    QJsonArray entries;
    const QString pathKey = weatherPathKey(monthly);
    for (int row = 0; row < table.rowCount(); ++row) {
        const auto *weather = qobject_cast<QComboBox *>(table.cellWidget(row, 0));
        const auto *weight = table.cellWidget(row, 1)->findChild<QDoubleSpinBox *>();
        QJsonObject entry = weight->property("authoredEntry").toJsonObject();
        entry.insert(pathKey, weather->currentData().toString());
        entry.insert(QStringLiteral("weight"), numberValue(*weight));
        entries.append(entry);
    }
    return entries;
}

QLabel *formLabel(const QString &text, QWidget &field, QWidget *parent) {
    auto *label = new QLabel(text, parent);
    label->setBuddy(&field);
    label->setToolTip(field.toolTip());
    return label;
}

QString suggestFileName(const QString &name) {
    static const QRegularExpression separators(QStringLiteral("[^a-z0-9]+"));
    QString filename = name.normalized(QString::NormalizationForm_D).toLower();
    filename.remove(QRegularExpression(QStringLiteral("\\p{M}")));
    filename.replace(separators, QStringLiteral("_"));
    if (filename.startsWith(u'_')) {
        filename.remove(0, 1);
    }
    if (filename.endsWith(u'_')) {
        filename.chop(1);
    }
    return filename;
}

double forecastTemperature(const QJsonArray &ranges, int phase, int boundary) {
    const QJsonArray pair = phase < ranges.size() ? ranges.at(phase).toArray() : QJsonArray();
    return pair.size() == 2 ? pair.at(boundary).toDouble() : defaultTemperatures[phase][boundary];
}

double forecastWeight(const QJsonArray &weights, int band) {
    return band < weights.size() ? weights.at(band).toDouble() : defaultTemperatureWeights[band];
}

} // namespace

ClimateDialog::ClimateDialog(const QJsonObject &data, const QMap<QString, QString> &weatherNamesByPath,
        bool creating, QWidget *parent)
    : QDialog(parent), m_data(data), m_weatherNamesByPath(weatherNamesByPath) {
    setObjectName(QStringLiteral("climateDialog"));
    setWindowTitle(creating ? tr("New Climate") : tr("Edit Climate"));
    resize(690, 610);

    auto *layout = new QVBoxLayout(this);
    layout->setContentsMargins(9, 9, 9, 9);
    layout->setSpacing(5);
    auto *identity = new QFormLayout;
    identity->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    layout->addLayout(identity);

    m_name = new QLineEdit(data.value(QStringLiteral("name")).toString(), this);
    m_name->setObjectName(QStringLiteral("climateName"));
    m_name->setAccessibleName(tr("Climate name"));
    m_name->setToolTip(tr("Display name of the climate in the catalogue and region climate selector."));
    identity->addRow(formLabel(tr("&Name"), *m_name, this), m_name);

    if (creating) {
        m_fileName = new QLineEdit(suggestFileName(m_name->text()), this);
        m_fileName->setObjectName(QStringLiteral("climateFileName"));
        m_fileName->setAccessibleName(tr("File name"));
        m_fileName->setToolTip(tr("Base name for the Godot .tres resource. Use letters, digits, underscores or hyphens."));
        identity->addRow(formLabel(tr("&File name"), *m_fileName, this), m_fileName);
        connect(m_name, &QLineEdit::textChanged, this, [this](const QString &name) {
            if (!m_fileName->isReadOnly() && !m_fileName->isModified()) {
                m_fileName->setText(suggestFileName(name));
            }
        });
    }

    m_tabs = new QTabWidget(this);
    m_tabs->setObjectName(QStringLiteral("climateTabs"));
    m_tabs->addTab(environmentScroll(buildSettingsPage()), tr("General"));
    m_tabs->setTabToolTip(0, tr("Set the weather schedule, transition duration and season selection for this climate."));
    for (int season = 0; season < int(seasonNames.size()); ++season) {
        m_tabs->addTab(buildSeasonPage(season), seasonNames[season]);
        m_tabs->setTabToolTip(season + 1, tr("Edit the %1 temperature offset and weather weights.").arg(seasonNames[season]));
    }
    m_forecastTab = m_tabs->addTab(environmentScroll(buildForecastPage()), tr("Monthly Forecast"));
    m_tabs->setTabToolTip(m_forecastTab, tr("Set absolute temperature ranges and weather probabilities for each calendar month."));
    layout->addWidget(m_tabs, 1);

    auto *buttons = new QDialogButtonBox(QDialogButtonBox::Save | QDialogButtonBox::Reset | QDialogButtonBox::Close, this);
    buttons->button(QDialogButtonBox::Save)->setObjectName(QStringLiteral("climateSave"));
    buttons->button(QDialogButtonBox::Save)->setToolTip(tr("Validate and save this climate to the project."));
    auto *reset = buttons->button(QDialogButtonBox::Reset);
    reset->setText(tr("Reset Defaults"));
    reset->setObjectName(QStringLiteral("climateResetDefaults"));
    reset->setToolTip(tr("Restore the default weather schedule, seasonal settings and forecast in this draft."));
    reset->setAutoDefault(false);
    buttons->button(QDialogButtonBox::Close)->setToolTip(tr("Close the editor and discard any changes made since the last save."));
    layout->addWidget(buttons);
    connect(buttons, &QDialogButtonBox::accepted, this, &ClimateDialog::accept);
    connect(buttons, &QDialogButtonBox::rejected, this, &QDialog::reject);
    connect(reset, &QPushButton::clicked, this, [this] {
        if (resetRequested) {
            resetRequested();
        }
    });
    m_name->setFocus();
}

QWidget *ClimateDialog::buildSettingsPage() {
    auto *page = new QWidget(this);
    auto *layout = new QVBoxLayout(page);
    const auto section = [page, layout](const QString &title) {
        auto *group = new EnvironmentSection(title, page);
        layout->addWidget(group);
        auto *fields = new QFormLayout(group->content);
        fields->setContentsMargins(6, 0, 0, 3);
        fields->setVerticalSpacing(4);
        fields->setRowWrapPolicy(QFormLayout::WrapLongRows);
        fields->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
        return fields;
    };
    auto *form = section(tr("Weather Schedule"));

    m_automaticWeather = new QCheckBox(tr("Choose weather automatically"), page);
    m_automaticWeather->setObjectName(QStringLiteral("climateAutomaticWeather"));
    m_automaticWeather->setChecked(m_data.value(QStringLiteral("automatic_weather_enabled")).toBool(true));
    m_automaticWeather->setToolTip(tr("Allow the climate to choose and blend weather profiles on its schedule. The clock and seasonal temperatures remain active when disabled."));
    form->addRow(formLabel(tr("Weather changes"), *m_automaticWeather, page), m_automaticWeather);

    m_schedule = new QComboBox(page);
    m_schedule->setObjectName(QStringLiteral("climateSchedule"));
    m_schedule->addItems({ tr("Real Seconds"), tr("Simulated Hour"), tr("Simulated Day") });
    m_schedule->setToolTip(tr("Choose when the climate checks for a weather change. Requires automatic weather."));
    m_schedule->setItemData(0, tr("Check after a random real-time interval between the minimum and maximum."), Qt::ToolTipRole);
    m_schedule->setItemData(1, tr("Check at each in-game hour."), Qt::ToolTipRole);
    m_schedule->setItemData(2, tr("Check at in-game midnight."), Qt::ToolTipRole);
    m_schedule->setCurrentIndex(m_data.value(QStringLiteral("schedule")).toInt());
    form->addRow(formLabel(tr("Schedule"), *m_schedule, page), m_schedule);

    const QString seconds = tr(" s");
    m_minimumInterval = addNumber(page, 1.0, 1.0e12,
            m_data.value(QStringLiteral("minimum_interval")).toDouble(50.0), 1.0, seconds);
    m_minimumInterval->setObjectName(QStringLiteral("climateMinimumInterval"));
    m_minimumInterval->setToolTip(tr("Shortest wait in real seconds before the next weather check. Applies to the Real Seconds schedule."));
    form->addRow(formLabel(tr("Minimum interval"), *m_minimumInterval, page),
            authoringSlider(m_minimumInterval, page, {1, 600, 1, 106}));
    m_maximumInterval = addNumber(page, 1.0, 1.0e12,
            m_data.value(QStringLiteral("maximum_interval")).toDouble(110.0), 1.0, seconds);
    m_maximumInterval->setObjectName(QStringLiteral("climateMaximumInterval"));
    m_maximumInterval->setToolTip(tr("Longest wait in real seconds before the next weather check. Applies to the Real Seconds schedule."));
    form->addRow(formLabel(tr("Maximum interval"), *m_maximumInterval, page),
            authoringSlider(m_maximumInterval, page, {1, 600, 1, 106}));
    m_intervalHint = new QLabel(page);
    m_intervalHint->setObjectName(QStringLiteral("climateIntervalHint"));
    m_intervalHint->setWordWrap(true);
    form->addRow(m_intervalHint);
    m_blendSeconds = addNumber(page, 0.0, 1.0e12,
            m_data.value(QStringLiteral("blend_seconds")).toDouble(9.0), 0.1, seconds);
    m_blendSeconds->setObjectName(QStringLiteral("blendSeconds"));
    m_blendSeconds->setAccessibleName(tr("Blend seconds"));
    m_blendSeconds->setToolTip(tr("Duration of a scheduled weather transition in real seconds. Zero changes weather immediately."));
    form->addRow(formLabel(tr("Transition time"), *m_blendSeconds, page),
            authoringSlider(m_blendSeconds, page, {0, 60, 0.1, 106}));

    form = section(tr("Seasons"));
    m_seasonMode = new QComboBox(page);
    m_seasonMode->setObjectName(QStringLiteral("climateSeasonMode"));
    m_seasonMode->addItems({ tr("Calendar"), tr("Calendar Blend"), tr("Manual") });
    m_seasonMode->setToolTip(tr("Choose how the climate combines seasonal weather probabilities and temperatures."));
    m_seasonMode->setItemData(0, tr("Use the season assigned to the current in-game calendar date."), Qt::ToolTipRole);
    m_seasonMode->setItemData(1, tr("Blend adjacent seasons using the current in-game calendar date."), Qt::ToolTipRole);
    m_seasonMode->setItemData(2, tr("Use the selected season and the authored blend into its successor."), Qt::ToolTipRole);
    m_seasonMode->setCurrentIndex(m_data.value(QStringLiteral("season_mode")).toInt());
    form->addRow(formLabel(tr("Season mode"), *m_seasonMode, page), m_seasonMode);

    m_season = new QComboBox(page);
    m_season->setObjectName(QStringLiteral("climateSeason"));
    for (const QString &season : seasonNames) {
        m_season->addItem(season);
    }
    m_season->setCurrentIndex(m_data.value(QStringLiteral("season")).toInt(1));
    m_season->setToolTip(tr("Base season in Manual mode and fallback season when the calendar is unavailable."));
    form->addRow(formLabel(tr("Season"), *m_season, page), m_season);

    m_manualSeasonBlend = addNumber(page, 0.0, 1.0,
            m_data.value(QStringLiteral("manual_season_blend")).toDouble(), 0.01);
    m_manualSeasonBlend->setObjectName(QStringLiteral("climateNextSeasonBlend"));
    m_manualSeasonBlend->setToolTip(tr("Fraction of the following season to include in Manual mode. 0 uses the selected season and 1 uses the next season. Winter wraps to spring."));
    form->addRow(formLabel(tr("Next season blend"), *m_manualSeasonBlend, page),
            authoringSlider(m_manualSeasonBlend, page, {0, 1, 0.01, 106}));
    m_seasonBlendHint = new QLabel(page);
    m_seasonBlendHint->setObjectName(QStringLiteral("climateSeasonBlendHint"));
    m_seasonBlendHint->setWordWrap(true);
    form->addRow(m_seasonBlendHint);

    connect(m_automaticWeather, &QCheckBox::toggled, this, &ClimateDialog::updateSettingsAvailability);
    connect(m_schedule, &QComboBox::currentIndexChanged, this, &ClimateDialog::updateSettingsAvailability);
    connect(m_seasonMode, &QComboBox::currentIndexChanged, this, &ClimateDialog::updateSettingsAvailability);
    updateSettingsAvailability();
    layout->addStretch();
    return page;
}

QWidget *ClimateDialog::buildSeasonPage(int season) {
    auto *page = new QWidget(this);
    auto *layout = new QVBoxLayout(page);
    auto *form = new QFormLayout;
    form->setFieldGrowthPolicy(QFormLayout::FieldsStayAtSizeHint);
    layout->addLayout(form);
    const QJsonArray offsets = m_data.value(QStringLiteral("seasonal_temperature_offsets")).toArray();
    const double offset = season < offsets.size() ? offsets.at(season).toDouble() : 0.0;
    m_temperatures[season] = addNumber(page, -1.0e12, 1.0e12, offset, 0.1, tr(" °C"), 1);
    m_temperatures[season]->setToolTip(tr("Add this many degrees Celsius to the baseline clear-weather temperature in %1, during both day and night.").arg(seasonNames[season]));
    form->addRow(formLabel(tr("Temperature offset"), *m_temperatures[season], page),
            authoringSlider(m_temperatures[season], page, {-40, 40, 0.1, 106}));

    m_weatherTables[season] = addWeatherTable(*layout, page, seasonNames[season], weatherKeys[season],
            m_data.value(weatherKeys[season]).toArray(), false);

    auto *hint = new QLabel(tr("Weights are relative. An empty table uses the climate's shared weather probabilities."), page);
    hint->setWordWrap(true);
    layout->addWidget(hint);
    return page;
}

QWidget *ClimateDialog::buildForecastPage() {
    auto *page = new QWidget(this);
    auto *layout = new QVBoxLayout(page);
    auto *settings = new QGridLayout;
    settings->setColumnStretch(1, 1);
    layout->addLayout(settings);

    const QJsonObject forecast = m_data.value(QStringLiteral("monthly_forecast")).toObject();
    m_forecastEnabled = new QCheckBox(tr("Enable Monthly Forecast"), page);
    m_forecastEnabled->setObjectName(QStringLiteral("climateForecastEnabled"));
    m_forecastEnabled->setChecked(forecast.value(QStringLiteral("enabled")).toBool());
    m_forecastEnabled->setToolTip(tr("Use monthly temperature ranges. When automatic weather is enabled, the forecast also uses each month's weather probabilities."));
    settings->addWidget(m_forecastEnabled, 0, 0, 1, 2);

    m_forecastSeed = new QSpinBox(page);
    m_forecastSeed->setRange(0, std::numeric_limits<int>::max());
    m_forecastSeed->setKeyboardTracking(false);
    m_forecastSeed->setObjectName(QStringLiteral("climateForecastSeed"));
    m_forecastSeed->setValue(forecast.value(QStringLiteral("seed")).toInt());
    m_forecastSeed->setToolTip(tr("Seed for repeatable daily temperatures and weather. A different seed changes the forecast for the same dates and settings."));
    settings->addWidget(formLabel(tr("Seed"), *m_forecastSeed, page), 1, 0);
    settings->addWidget(authoringSlider(m_forecastSeed, page, {0, 1000000, 1, 105}), 1, 1, 1, 3);

    m_forecastMonth = new QComboBox(page);
    m_forecastMonth->setObjectName(QStringLiteral("climateForecastMonth"));
    m_forecastMonth->setToolTip(tr("Choose a calendar month to author its temperature ranges and weather probabilities."));
    m_forecastMonth->setAccessibleName(tr("Calendar month"));
    settings->addWidget(formLabel(tr("Month"), *m_forecastMonth, page), 0, 2);
    settings->addWidget(m_forecastMonth, 0, 3);

    m_forecastPages = new QStackedWidget(page);
    layout->addWidget(m_forecastPages, 1);
    const QJsonArray records = forecast.value(QStringLiteral("months")).toArray();
    for (int month = 0; month < static_cast<int>(monthNames.size()); ++month) {
        m_forecastMonth->addItem(monthNames[month]);
        m_forecastPages->addWidget(buildMonthPage(month, month < records.size() ? records.at(month).toObject() : QJsonObject()));
    }
    connect(m_forecastMonth, &QComboBox::currentIndexChanged, m_forecastPages, &QStackedWidget::setCurrentIndex);
    return page;
}

QWidget *ClimateDialog::buildMonthPage(int month, const QJsonObject &record) {
    auto *page = new QWidget(m_forecastPages);
    auto *layout = new QVBoxLayout(page);
    layout->setContentsMargins(0, 0, 0, 0);
    auto *section = new EnvironmentSection(tr("Temperature Forecast"), page);
    layout->addWidget(section);
    auto *temperature = section->content;
    auto *grid = new QGridLayout(temperature);
    grid->setContentsMargins(6, 0, 6, 4);
    grid->setVerticalSpacing(4);
    grid->setColumnStretch(1, 1);
    grid->setColumnStretch(2, 1);
    grid->addWidget(new QLabel(tr("Minimum"), temperature), 0, 1);
    grid->addWidget(new QLabel(tr("Maximum"), temperature), 0, 2);

    Month &fields = m_months[month];
    const QJsonArray ranges = record.value(QStringLiteral("temperature_ranges")).toArray();
    const QString monthPrefix = QStringLiteral("climateForecast_%1_").arg(month + 1);
    for (int phase = 0; phase < static_cast<int>(phaseNames.size()); ++phase) {
        const double minimum = forecastTemperature(ranges, phase, 0);
        const double maximum = forecastTemperature(ranges, phase, 1);
        auto *label = new QLabel(QStringLiteral("%1 (%2)").arg(phaseNames[phase], phaseTimes[phase]), temperature);
        label->setToolTip(tr("The forecast blends between these temperature anchors over the in-game day."));
        grid->addWidget(label, phase + 1, 0);

        auto *minControl = addNumber(temperature, -120.0, 100.0, minimum, 0.1, tr(" °C"), 1);
        minControl->setObjectName(monthPrefix + phaseNames[phase] + QStringLiteral("Minimum"));
        minControl->setAccessibleName(tr("%1 minimum temperature").arg(phaseNames[phase]));
        minControl->setToolTip(tr("Lowest daily forecast temperature in degrees Celsius at %1 in %2.")
                .arg(phaseTimes[phase], monthNames[month]));
        grid->addWidget(authoringSlider(minControl, temperature, {-120, 100, 0.1, 76}), phase + 1, 1);
        fields.minimum[phase] = minControl;

        auto *maxControl = addNumber(temperature, -120.0, 100.0, maximum, 0.1, tr(" °C"), 1);
        maxControl->setObjectName(monthPrefix + phaseNames[phase] + QStringLiteral("Maximum"));
        maxControl->setAccessibleName(tr("%1 maximum temperature").arg(phaseNames[phase]));
        maxControl->setToolTip(tr("Highest daily forecast temperature in degrees Celsius at %1 in %2.")
                .arg(phaseTimes[phase], monthNames[month]));
        grid->addWidget(authoringSlider(maxControl, temperature, {-120, 100, 0.1, 76}), phase + 1, 2);
        fields.maximum[phase] = maxControl;
    }

    auto *weightSection = new EnvironmentSection(tr("Temperature Weights"), page, false);
    layout->addWidget(weightSection);
    auto *distribution = new QFormLayout(weightSection->content);
    distribution->setContentsMargins(6, 0, 6, 4);
    distribution->setVerticalSpacing(4);
    const std::array<QString, 3> bands = {tr("Cool"), tr("Typical"), tr("Warm")};
    const QJsonArray weights = record.value(QStringLiteral("temperature_weights")).toArray();
    for (int band = 0; band < static_cast<int>(bands.size()); ++band) {
        const double weight = forecastWeight(weights, band);
        auto *control = addNumber(temperature, 0.0, maximumForecastWeight, weight, 0.1);
        control->setObjectName(monthPrefix + QStringLiteral("Weight%1").arg(band));
        control->setAccessibleName(tr("%1 temperature weight").arg(bands[band]));
        control->setToolTip(tr("Relative probability of a %1 day within %2's ranges. Zero excludes that band.")
                .arg(bands[band].toLower(), monthNames[month]));
        distribution->addRow(formLabel(bands[band], *control, temperature),
                authoringSlider(control, temperature, {0, 10, 0.1, 76}));
        fields.temperatureWeights[band] = control;
    }
    auto *weather = new QGroupBox(tr("Weather Forecast"), page);
    auto *weatherLayout = new QVBoxLayout(weather);
    fields.weather = addWeatherTable(*weatherLayout, weather, monthNames[month],
            monthPrefix + QStringLiteral("Weather"), record.value(QStringLiteral("weather")).toArray(), true);
    auto *hint = new QLabel(tr("Seasonal weather probabilities apply when no preset has a positive weight."), weather);
    hint->setWordWrap(true);
    weatherLayout->addWidget(hint);
    layout->addWidget(weather, 1);
    return page;
}

QTableWidget *ClimateDialog::addWeatherTable(QVBoxLayout &layout, QWidget *parent, const QString &period,
        const QString &name, const QJsonArray &entries, bool monthly) {
    auto *table = new EnvironmentTable(parent, 175, [](const QTableWidget &view, int row, int column) -> QVariant {
        if (column == 1) {
            return numberValue(*view.cellWidget(row, 1)->findChild<QDoubleSpinBox *>());
        }
        return static_cast<QComboBox *>(view.cellWidget(row, 0))->currentText();
    });
    table->setObjectName(name);
    table->setAccessibleName(tr("%1 weather table").arg(period));
    table->setToolTip(monthly ?
            tr("Weather presets that can be chosen in %1. Seasonal probabilities apply when no preset has a positive weight.").arg(period) :
            tr("Weather presets that can be chosen in %1. An empty table uses the climate's shared weather probabilities.").arg(period));
    table->setHorizontalHeaderLabels({ tr("Weather preset"), tr("Relative weight") });
    table->horizontalHeaderItem(0)->setToolTip(tr("Weather resource that can be selected in %1.").arg(period));
    table->horizontalHeaderItem(1)->setToolTip(tr("Relative chance among the presets eligible in %1. Zero excludes the preset.").arg(period));
    table->setSelectionBehavior(QAbstractItemView::SelectRows);
    table->setSelectionMode(QAbstractItemView::SingleSelection);
    table->setAlternatingRowColors(true);
    table->verticalHeader()->setSectionResizeMode(QHeaderView::Fixed);
    table->verticalHeader()->setFixedWidth(32);
    table->verticalHeader()->setDefaultSectionSize(34);
    table->horizontalHeader()->setToolTip(tr("Click a heading to sort. A third click restores the original order. Drag a divider to resize."));
    table->setMinimumHeight(98);
    auto *controls = new QHBoxLayout;
    controls->setSpacing(2);
    auto *add = recordTool(parent, "AreaAdd", tr("Add Weather to %1").arg(period), name + "Add");
    auto *remove = recordTool(parent, "AreaRemove", tr("Remove Weather from %1").arg(period), name + "Remove");
    add->setToolTip(tr("Add a new weather preset entry to the probabilities for %1, or drop a Weather record.").arg(period));
    remove->setToolTip(tr("Remove the selected entry from the probabilities for %1.").arg(period));
    controls->addWidget(new QLabel(tr("Weather presets"), parent));
    controls->addStretch();
    controls->addWidget(add);
    controls->addWidget(remove);
    layout.addLayout(controls);
    layout.addWidget(table, 1);

    const auto append = [this, table, monthly](const QString &path) {
        const int row = table->rowCount();
        addWeatherRow(*table, {{weatherPathKey(monthly), path}}, monthly);
        table->selectRow(row);
        table->cellWidget(row, 0)->setFocus();
    };
    const auto acceptsWeather = [this](const AssetReferenceDrop::Asset &asset) {
        return asset.type == QStringLiteral("Weather") && m_weatherNamesByPath.contains(asset.path);
    };
    const auto assign = [append](const AssetReferenceDrop::Asset &asset) { append(asset.path); };
    AssetReferenceDrop::install(table->viewport(), acceptsWeather, assign);
    AssetReferenceDrop::install(add, acceptsWeather, assign);
    connect(add, &QToolButton::clicked, this, [append] { append({}); });
    connect(remove, &QToolButton::clicked, this, [table] {
        if (table->currentRow() >= 0) {
            table->removeRow(table->currentRow());
        }
    });
    connect(table, &QTableWidget::currentCellChanged, this, [remove](int row) {
        remove->setEnabled(row >= 0);
    });
    remove->setEnabled(false);

    for (const QJsonValue &entry : entries) {
        addWeatherRow(*table, entry.toObject(), monthly);
    }
    return table;
}

void ClimateDialog::addWeatherRow(QTableWidget &table, const QJsonObject &entry, bool monthly) {
    const int row = table.rowCount();
    table.insertRow(row);

    auto *weather = new QComboBox(&table);
    weather->setAccessibleName(tr("Weather preset"));
    weather->setToolTip(tr("Choose or drop the project weather preset for this row."));
    weather->setMinimumContentsLength(12);
    weather->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    weather->addItem(tr("Choose a weather preset"), QString());
    for (auto iter = m_weatherNamesByPath.cbegin(); iter != m_weatherNamesByPath.cend(); ++iter) {
        weather->addItem(iter.value(), iter.key());
        weather->setItemData(weather->count() - 1, iter.key(), Qt::ToolTipRole);
    }
    const QString path = entry.value(weatherPathKey(monthly)).toString();
    int index = weather->findData(path);
    if (!path.isEmpty() && index == -1) {
        weather->addItem(QFileInfo(path).completeBaseName(), path);
        index = weather->count() - 1;
        weather->setItemData(index, path, Qt::ToolTipRole);
    }
    weather->setCurrentIndex(std::max(index, 0));
    table.setCellWidget(row, 0, weather);

    auto *weight = addNumber(&table, 0.0, monthly ? maximumForecastWeight : 1.0e12,
            entry.value(QStringLiteral("weight")).toDouble(1.0), 0.1);
    weight->setAccessibleName(tr("Relative weight"));
    weight->setToolTip(tr("Relative chance of choosing this preset. For example, weights of 1 and 3 give 25% and 75% when they are the only two choices."));
    weight->setProperty("authoredEntry", entry);
    auto *weightControl = authoringSlider(weight, &table, {0, 10, 0.1, 75});
    table.setCellWidget(row, 1, weightControl);

    // Qt's cell widgets take pointer and keyboard focus before the table receives it.
    const auto selectOwnRow = [&table, weather] {
        const QModelIndex cell = table.indexAt(weather->geometry().center());
        if (cell.isValid()) {
            table.selectRow(cell.row());
        }
    };
    AssetReferenceDrop::install(weather, [this](const AssetReferenceDrop::Asset &asset) {
        return asset.type == QStringLiteral("Weather") && m_weatherNamesByPath.contains(asset.path);
    }, [weather, selectOwnRow](const AssetReferenceDrop::Asset &asset) {
        weather->setCurrentIndex(weather->findData(asset.path));
        selectOwnRow();
    });
    connect(weather, &QComboBox::activated, &table, selectOwnRow);
    connect(weight, &QDoubleSpinBox::editingFinished, &table, selectOwnRow);
    connect(weightControl->findChild<QSlider *>(), &QSlider::sliderPressed, &table, selectOwnRow);
}

void ClimateDialog::updateSettingsAvailability() {
    const bool automatic = m_automaticWeather->isChecked();
    const int schedule = m_schedule->currentIndex();
    const bool bySeconds = automatic && schedule == 0;
    m_schedule->setEnabled(automatic);
    m_minimumInterval->parentWidget()->setEnabled(bySeconds);
    m_maximumInterval->parentWidget()->setEnabled(bySeconds);
    m_blendSeconds->parentWidget()->setEnabled(automatic);

    if (!automatic) {
        m_intervalHint->setText(tr("Enable automatic weather and choose Real Seconds to edit these limits."));
    } else if (bySeconds) {
        m_intervalHint->setText(tr("Weather is checked after a random wait between these limits."));
    } else if (schedule == 1) {
        m_intervalHint->setText(tr("Weather is checked each in-game hour. Choose Real Seconds to edit these limits."));
    } else {
        m_intervalHint->setText(tr("Weather is checked at in-game midnight. Choose Real Seconds to edit these limits."));
    }

    const int seasonMode = m_seasonMode->currentIndex();
    m_manualSeasonBlend->parentWidget()->setEnabled(seasonMode == 2);
    if (seasonMode == 2) {
        m_seasonBlendHint->setText(tr("0 uses the selected season, 1 uses the next season."));
    } else if (seasonMode == 1) {
        m_seasonBlendHint->setText(tr("The in-game date blends adjacent seasons. Choose Manual to set this blend."));
    } else {
        m_seasonBlendHint->setText(tr("The in-game date selects the season. Choose Manual to set a blend."));
    }
}

QJsonObject ClimateDialog::climateData() const {
    QJsonObject result = m_data;
    result.insert(QStringLiteral("name"), m_name->text().trimmed());
    result.insert(QStringLiteral("automatic_weather_enabled"), m_automaticWeather->isChecked());
    result.insert(QStringLiteral("schedule"), m_schedule->currentIndex());
    result.insert(QStringLiteral("minimum_interval"), numberValue(*m_minimumInterval));
    result.insert(QStringLiteral("maximum_interval"), numberValue(*m_maximumInterval));
    result.insert(QStringLiteral("blend_seconds"), numberValue(*m_blendSeconds));
    result.insert(QStringLiteral("season_mode"), m_seasonMode->currentIndex());
    result.insert(QStringLiteral("season"), m_season->currentIndex());
    result.insert(QStringLiteral("manual_season_blend"), numberValue(*m_manualSeasonBlend));
    QJsonArray temperatures;
    for (int season = 0; season < int(seasonNames.size()); ++season) {
        temperatures.append(numberValue(*m_temperatures[season]));
        result.insert(weatherKeys[season], weatherEntries(*m_weatherTables[season], false));
    }
    result.insert(QStringLiteral("seasonal_temperature_offsets"), temperatures);
    result.insert(QStringLiteral("monthly_forecast"), forecastData());
    return result;
}

QJsonObject ClimateDialog::forecastData() const {
    QJsonObject forecast = m_data.value(QStringLiteral("monthly_forecast")).toObject();
    forecast.insert(QStringLiteral("enabled"), m_forecastEnabled->isChecked());
    forecast.insert(QStringLiteral("seed"), m_forecastSeed->value());
    const QJsonArray original = forecast.value(QStringLiteral("months")).toArray();
    bool includeMonths = m_forecastEnabled->isChecked() || !original.isEmpty();
    QJsonArray records;
    for (int index = 0; index < static_cast<int>(m_months.size()); ++index) {
        QJsonObject record = index < original.size() ? original.at(index).toObject() : QJsonObject();
        const Month &month = m_months[index];
        QJsonArray ranges;
        for (int phase = 0; phase < static_cast<int>(phaseNames.size()); ++phase) {
            const double minimum = numberValue(*month.minimum[phase]);
            const double maximum = numberValue(*month.maximum[phase]);
            ranges.append(QJsonArray{minimum, maximum});
            includeMonths |= minimum != defaultTemperatures[phase][0] || maximum != defaultTemperatures[phase][1];
        }
        QJsonArray weights;
        for (int band = 0; band < static_cast<int>(defaultTemperatureWeights.size()); ++band) {
            const double weight = numberValue(*month.temperatureWeights[band]);
            weights.append(weight);
            includeMonths |= weight != defaultTemperatureWeights[band];
        }
        const QJsonArray weather = weatherEntries(*month.weather, true);
        includeMonths |= !weather.isEmpty();
        record.insert(QStringLiteral("temperature_ranges"), ranges);
        record.insert(QStringLiteral("temperature_weights"), weights);
        record.insert(QStringLiteral("weather"), weather);
        records.append(record);
    }
    forecast.insert(QStringLiteral("months"), includeMonths ? records : QJsonArray());
    return forecast;
}

bool ClimateDialog::validateForecast() {
    const auto warn = [this](int month, QWidget &control, const QString &message) {
        m_tabs->setCurrentIndex(m_forecastTab);
        m_forecastMonth->setCurrentIndex(month);
        for (auto *parent = control.parentWidget(); parent; parent = parent->parentWidget()) {
            if (auto *section = dynamic_cast<EnvironmentSection *>(parent)) {
                section->toggle->setChecked(true);
            }
        }
        QMessageBox::warning(this, windowTitle(), message);
        control.setFocus();
        return false;
    };
    for (int index = 0; index < static_cast<int>(m_months.size()); ++index) {
        const Month &month = m_months[index];
        for (int phase = 0; phase < static_cast<int>(phaseNames.size()); ++phase) {
            if (numberValue(*month.minimum[phase]) > numberValue(*month.maximum[phase])) {
                return warn(index, *month.maximum[phase], tr("The %1 maximum for %2 must be at least its minimum.")
                        .arg(phaseNames[phase].toLower(), monthNames[index]));
            }
        }
        if (m_forecastEnabled->isChecked() && std::none_of(month.temperatureWeights.cbegin(), month.temperatureWeights.cend(),
                [](const QDoubleSpinBox *weight) { return numberValue(*weight) > 0.0; })) {
            return warn(index, *month.temperatureWeights[0], tr("Give at least one temperature band a positive weight for %1.")
                    .arg(monthNames[index]));
        }

        QSet<QString> usedPaths;
        for (int row = 0; row < month.weather->rowCount(); ++row) {
            auto *weather = qobject_cast<QComboBox *>(month.weather->cellWidget(row, 0));
            const QString path = weather->currentData().toString();
            if (path.isEmpty()) {
                month.weather->selectRow(row);
                return warn(index, *weather, tr("Choose a weather preset for row %1 in %2.").arg(row + 1).arg(monthNames[index]));
            }
            if (usedPaths.contains(path)) {
                month.weather->selectRow(row);
                return warn(index, *weather, tr("%1 already includes %2. Each preset can appear once per month.")
                        .arg(monthNames[index], weather->currentText()));
            }
            usedPaths.insert(path);
        }
    }
    return true;
}

QString ClimateDialog::fileName() const {
    return m_fileName ? m_fileName->text().trimmed() : QString();
}

void ClimateDialog::recordSaved(const QString &resourcePath, const QString &name) {
    setWindowTitle(tr("Edit Climate — %1").arg(name));
    if (m_fileName) {
        m_fileName->setText(QFileInfo(resourcePath).completeBaseName());
        m_fileName->setReadOnly(true);
        m_fileName->setToolTip(tr("Current project resource %1.").arg(resourcePath));
    }
}

void ClimateDialog::applyDefaults(const QJsonObject &data) {
    m_automaticWeather->setChecked(data.value(QStringLiteral("automatic_weather_enabled")).toBool(true));
    m_schedule->setCurrentIndex(data.value(QStringLiteral("schedule")).toInt());
    setNumberValue(*m_minimumInterval, data.value(QStringLiteral("minimum_interval")).toDouble(50.0));
    setNumberValue(*m_maximumInterval, data.value(QStringLiteral("maximum_interval")).toDouble(110.0));
    setNumberValue(*m_blendSeconds, data.value(QStringLiteral("blend_seconds")).toDouble(9.0));
    m_seasonMode->setCurrentIndex(data.value(QStringLiteral("season_mode")).toInt());
    m_season->setCurrentIndex(data.value(QStringLiteral("season")).toInt(1));
    setNumberValue(*m_manualSeasonBlend, data.value(QStringLiteral("manual_season_blend")).toDouble());

    const auto replaceWeather = [this](QTableWidget &table, const QJsonArray &entries, bool monthly) {
        table.setRowCount(0);
        for (const QJsonValue &entry : entries) {
            addWeatherRow(table, entry.toObject(), monthly);
        }
    };
    const QJsonArray offsets = data.value(QStringLiteral("seasonal_temperature_offsets")).toArray();
    for (int season = 0; season < static_cast<int>(seasonNames.size()); ++season) {
        setNumberValue(*m_temperatures[season], season < offsets.size() ? offsets.at(season).toDouble() : 0.0);
        replaceWeather(*m_weatherTables[season], data.value(weatherKeys[season]).toArray(), false);
    }

    const QJsonObject forecast = data.value(QStringLiteral("monthly_forecast")).toObject();
    m_data.insert(QStringLiteral("monthly_forecast"), forecast);
    m_forecastEnabled->setChecked(forecast.value(QStringLiteral("enabled")).toBool());
    m_forecastSeed->setValue(forecast.value(QStringLiteral("seed")).toInt());
    const QJsonArray records = forecast.value(QStringLiteral("months")).toArray();
    for (int index = 0; index < static_cast<int>(m_months.size()); ++index) {
        const QJsonObject record = index < records.size() ? records.at(index).toObject() : QJsonObject();
        const QJsonArray ranges = record.value(QStringLiteral("temperature_ranges")).toArray();
        const QJsonArray weights = record.value(QStringLiteral("temperature_weights")).toArray();
        const Month &month = m_months[index];
        for (int phase = 0; phase < static_cast<int>(phaseNames.size()); ++phase) {
            setNumberValue(*month.minimum[phase], forecastTemperature(ranges, phase, 0));
            setNumberValue(*month.maximum[phase], forecastTemperature(ranges, phase, 1));
        }
        for (int band = 0; band < static_cast<int>(defaultTemperatureWeights.size()); ++band) {
            setNumberValue(*month.temperatureWeights[band], forecastWeight(weights, band));
        }
        replaceWeather(*month.weather, record.value(QStringLiteral("weather")).toArray(), true);
    }
    updateSettingsAvailability();
}

void ClimateDialog::accept() {
    if (m_name->text().trimmed().isEmpty()) {
        QMessageBox::warning(this, windowTitle(), tr("Enter a name for the climate."));
        m_name->setFocus();
        return;
    }

    if (m_fileName && !m_fileName->isReadOnly()) {
        static const QRegularExpression filePattern(QStringLiteral("^[a-zA-Z0-9_][a-zA-Z0-9_-]*$"));
        if (!filePattern.match(fileName()).hasMatch()) {
            QMessageBox::warning(this, windowTitle(),
                    tr("Enter a file name using letters, numbers, underscores, or hyphens."));
            m_fileName->setFocus();
            return;
        }
    }

    if (numberValue(*m_minimumInterval) > numberValue(*m_maximumInterval)) {
        QMessageBox::warning(this, windowTitle(), tr("Maximum interval must be at least the minimum interval."));
        m_tabs->setCurrentIndex(0);
        for (auto *parent = m_maximumInterval->parentWidget(); parent; parent = parent->parentWidget()) {
            if (auto *section = dynamic_cast<EnvironmentSection *>(parent)) {
                section->toggle->setChecked(true);
            }
        }
        m_maximumInterval->setFocus();
        return;
    }

    for (int season = 0; season < int(seasonNames.size()); ++season) {
        auto &table = *m_weatherTables[season];
        for (int row = 0; row < table.rowCount(); ++row) {
            auto *weather = qobject_cast<QComboBox *>(table.cellWidget(row, 0));
            if (weather->currentData().toString().isEmpty()) {
                QMessageBox::warning(this, windowTitle(), tr("Choose a weather preset for row %1 in %2.")
                        .arg(row + 1).arg(seasonNames[season]));
                m_tabs->setCurrentIndex(season + 1);
                table.selectRow(row);
                weather->setFocus();
                return;
            }
        }
    }

    if (validateForecast()) {
        if (saveRequested) {
            saveRequested();
        } else {
            QDialog::accept();
        }
    }
}

#pragma once

#include <QDialog>
#include <QJsonObject>
#include <QMap>

#include <array>
#include <functional>

class QCheckBox;
class QComboBox;
class QDoubleSpinBox;
class QLabel;
class QLineEdit;
class QSpinBox;
class QStackedWidget;
class QTabWidget;
class QTableWidget;
class QVBoxLayout;

class ClimateDialog final : public QDialog {
public:
    ClimateDialog(const QJsonObject &data, const QMap<QString, QString> &weatherNamesByPath,
            bool creating, QWidget *parent = nullptr);

    QJsonObject climateData() const;
    QString fileName() const;

    std::function<void()> saveRequested;
    std::function<void()> resetRequested;
    void recordSaved(const QString &resourcePath, const QString &name);
    void applyDefaults(const QJsonObject &data);
    void accept() override;

private:
    QWidget *buildSettingsPage();
    QWidget *buildSeasonPage(int season);
    QWidget *buildForecastPage();
    QWidget *buildMonthPage(int month, const QJsonObject &record);
    QTableWidget *addWeatherTable(QVBoxLayout &layout, QWidget *parent, const QString &period,
            const QString &name, const QJsonArray &entries, bool monthly);
    void addWeatherRow(QTableWidget &table, const QJsonObject &entry, bool monthly);
    QJsonObject forecastData() const;
    bool validateForecast();
    void updateSettingsAvailability();

    struct Month {
        std::array<QDoubleSpinBox *, 4> minimum{};
        std::array<QDoubleSpinBox *, 4> maximum{};
        std::array<QDoubleSpinBox *, 3> temperatureWeights{};
        QTableWidget *weather = nullptr;
    };

    QJsonObject m_data;
    const QMap<QString, QString> m_weatherNamesByPath;
    QLineEdit *m_name = nullptr;
    QLineEdit *m_fileName = nullptr;
    QCheckBox *m_automaticWeather = nullptr;
    QComboBox *m_schedule = nullptr;
    QDoubleSpinBox *m_minimumInterval = nullptr;
    QDoubleSpinBox *m_maximumInterval = nullptr;
    QLabel *m_intervalHint = nullptr;
    QDoubleSpinBox *m_blendSeconds = nullptr;
    QComboBox *m_seasonMode = nullptr;
    QComboBox *m_season = nullptr;
    QDoubleSpinBox *m_manualSeasonBlend = nullptr;
    QLabel *m_seasonBlendHint = nullptr;
    QTabWidget *m_tabs = nullptr;
    std::array<QDoubleSpinBox *, 4> m_temperatures{};
    std::array<QTableWidget *, 4> m_weatherTables{};
    QCheckBox *m_forecastEnabled = nullptr;
    QSpinBox *m_forecastSeed = nullptr;
    QComboBox *m_forecastMonth = nullptr;
    QStackedWidget *m_forecastPages = nullptr;
    int m_forecastTab = 0;
    std::array<Month, 12> m_months{};
};

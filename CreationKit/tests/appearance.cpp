// Standalone test. Link with Appearance.cpp and use the windows platform.
#include "Appearance.h"

#include <QApplication>
#include <QCheckBox>
#include <QComboBox>
#include <QDialog>
#include <QDialogButtonBox>
#include <QDoubleSpinBox>
#include <QLineEdit>
#include <QPushButton>
#include <QSettings>
#include <QSlider>
#include <QSpinBox>
#include <QStyle>
#include <QTemporaryDir>
#ifdef Q_OS_WIN
#include <windows.h>
#endif

#define CHECK(test) do { if (!(test)) { qCritical() << "FAIL" << __LINE__ << #test; return 1; } } while (false)

int main(int argc, char **argv) {
#ifdef Q_OS_WIN
    const auto name = QStringLiteral("KitAppearanceTest-%1").arg(GetCurrentProcessId()).toStdWString();
    const auto desktop = CreateDesktopW(name.c_str(), nullptr, nullptr, 0, GENERIC_ALL, nullptr);
    CHECK(desktop && SetThreadDesktop(desktop));
#endif
    QApplication app(argc, argv);
    QTemporaryDir preferences;
    CHECK(preferences.isValid());
    QSettings::setDefaultFormat(QSettings::IniFormat);
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, preferences.path());
    app.setApplicationName("AppearanceCheck");
    app.setOrganizationName("IsolatedDreadKitRegression");
    CHECK(QSettings().fileName().startsWith(preferences.path()));
    const auto key = QStringLiteral("appearance/theme");
    const auto brand = app.style()->standardIcon(QStyle::SP_ComputerIcon);
    app.setWindowIcon(brand);
    Appearance::apply(app);
    CHECK(app.style()->name() == "fusion");
    QLineEdit draft;
    draft.setText("Unsaved work");
    draft.setModified(true);
    draft.show();
    const auto icon = Appearance::recordIcon("Regions");
    const auto original = icon.pixmap(20).toImage();
    CHECK(!original.isNull());
    const QJsonObject defaults{{"opacity", 0.7}, {"borders", true}, {"border_width", 0.75}};
    CHECK(Appearance::regionOverlaySettings() == defaults);
    QList<QJsonObject> changes;
    Appearance::watchRegionOverlay(&draft, [&] { changes.append(Appearance::regionOverlaySettings()); });

    QDialog *dialog = nullptr;
    QComboBox *theme = nullptr;
    QDialogButtonBox *buttons = nullptr;
    QSlider *opacity = nullptr;
    QCheckBox *borders = nullptr;
    QDoubleSpinBox *width = nullptr;
    auto open = [&] {
        QApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
        Appearance::showPreferences(&draft);
        Appearance::showPreferences(&draft);
        const auto dialogs = draft.findChildren<QDialog *>();
        if (dialogs.size() != 1) return false;
        dialog = dialogs.first();
        theme = dialog->findChild<QComboBox *>();
        buttons = dialog->findChild<QDialogButtonBox *>();
        opacity = dialog->findChild<QSlider *>("regionOverlayOpacity_slider");
        borders = dialog->findChild<QCheckBox *>("regionOverlayBorders");
        width = dialog->findChild<QDoubleSpinBox *>("regionOverlayBorderWidth");
        return dialog->isVisible() && !dialog->isModal() && theme && buttons && opacity && borders && width;
    };
    auto select = [&](const QString &name) {
        theme->setCurrentText(name);
        QApplication::processEvents();
        return theme->currentText() == name && dialog->isVisible()
            && dialog->windowIcon().cacheKey() == brand.cacheKey()
            && draft.isVisible() && draft.isModified() && draft.text() == "Unsaved work";
    };

    CHECK(open() && theme->currentText() == "Fusion Dark");
    CHECK(select("Windows Light"));
    CHECK(app.style()->name().startsWith("windows"));
    CHECK(icon.pixmap(20).toImage() != original);
    CHECK(changes.isEmpty() && opacity->value() == 70 && borders->isChecked() && width->value() == 0.75);
    CHECK(width->minimum() == 0.1 && width->maximum() == 10);
    int observed = 0;
    {
        QObject temporaryView;
        Appearance::watchRegionOverlay(&temporaryView, [&] { ++observed; });
        opacity->setValue(0);
        CHECK(changes.size() == 1 && changes.last().value("opacity") == 0.0);
    }
    width->setValue(1.25);
    borders->click();
    CHECK(!width->isEnabled() && observed == 1);
    CHECK(changes.size() == 3 && changes.last().value("border_width") == 1.25);
    CHECK(!changes.last().value("borders").toBool());
    CHECK(QSettings().allKeys().isEmpty());
    buttons->button(QDialogButtonBox::Cancel)->click();
    CHECK(app.style()->name() == "fusion" && !QSettings().contains(key));
    CHECK(icon.pixmap(20).toImage() == original);
    CHECK(changes.size() == 4 && changes.last() == defaults);

    CHECK(open() && select("Windows Light"));
    opacity->setValue(95);
    width->setValue(2.15);
    borders->click();
    buttons->button(QDialogButtonBox::Ok)->click();
    CHECK(QSettings().value(key) == "windowsLight");
    CHECK(QSettings().value("appearance/regionOverlayOpacity").toInt() == 95);
    CHECK(QSettings().value("appearance/regionOverlayBorderWidth").toDouble() == 2.15);
    CHECK(!QSettings().value("appearance/regionOverlayBorders", true).toBool());
    Appearance::apply(app);
    CHECK(open() && theme->currentText() == "Windows Light");
    CHECK(opacity->value() == 95 && !borders->isChecked() && !width->isEnabled() && width->value() == 2.15);
    borders->click();
    CHECK(width->isEnabled());
    CHECK(select("Fusion Dark"));
    dialog->close();
    CHECK(app.style()->name().startsWith("windows"));
    CHECK(!changes.last().value("borders").toBool() && changes.last().value("opacity") == 0.95);
    CHECK(QSettings().value(key) == "windowsLight");
    CHECK(open() && select("Fusion Dark"));
    buttons->button(QDialogButtonBox::Ok)->click();
    CHECK(QSettings().value(key) == "fusionDark");
    CHECK(draft.isModified() && draft.text() == "Unsaved work");
    CHECK(app.windowIcon().cacheKey() == brand.cacheKey());
    qInfo() << "PASS theme and region overlay preview, cancellation, restore, persistence, branding and draft preservation";
}

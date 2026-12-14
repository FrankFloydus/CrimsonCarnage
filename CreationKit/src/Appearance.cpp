#include "Appearance.h"
#include "AuthoringNumberBox.h"
#include "AuthoringSlider.h"

#include <QApplication>
#include <QCheckBox>
#include <QComboBox>
#include <QDialog>
#include <QDialogButtonBox>
#include <QFormLayout>
#include <QGroupBox>
#include <QHash>
#include <QIconEngine>
#include <QPainter>
#include <QPointer>
#include <QProperty>
#include <QPushButton>
#include <QSettings>
#include <QSpinBox>
#include <QStyleFactory>
#include <QStyleHints>
#include <QSvgRenderer>
#include <QToolButton>
#include <QVBoxLayout>
#include <QWidget>

#include <utility>

#ifdef Q_OS_WIN
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <dwmapi.h>
#endif

namespace {
const QString themeKey = QStringLiteral("appearance/theme");
const QString fusionDark = QStringLiteral("fusionDark");
const QString windowsLight = QStringLiteral("windowsLight");
const QString opacityKey = QStringLiteral("appearance/regionOverlayOpacity");
const QString bordersKey = QStringLiteral("appearance/regionOverlayBorders");
const QString widthKey = QStringLiteral("appearance/regionOverlayBorderWidth");

QJsonObject overlayValues(int opacityPercent, bool borders, double widthMetres) {
    return {{QStringLiteral("opacity"), qBound(0, opacityPercent, 100) / 100.0},
            {QStringLiteral("borders"), borders},
            {QStringLiteral("border_width"), qBound(0.1, widthMetres, 10.0)}};
}

QProperty<QJsonObject> &overlayState() {
    // The preview is shared by all viewports. Settings are written only on OK.
    static QProperty<QJsonObject> state{[] {
        const QSettings settings;
        return overlayValues(settings.value(opacityKey, 70).toInt(), settings.value(bordersKey, true).toBool(),
                             settings.value(widthKey, 0.75).toDouble());
    }()};
    return state;
}

class OverlayObserver final : public QObject {
public:
    OverlayObserver(QObject *context, std::function<void()> callback)
        : QObject(context), notifier_(overlayState(), std::move(callback)) {}
private:
    QPropertyNotifier notifier_;
};

bool darkPalette() {
    return QApplication::palette().color(QPalette::Window).lightness() < 128;
}

QPalette fusionPalette() {
    QPalette palette;
    palette.setColor(QPalette::Window, QColor(41, 45, 51));
    palette.setColor(QPalette::Base, QColor(29, 32, 37));
    palette.setColor(QPalette::AlternateBase, QColor(36, 40, 46));
    palette.setColor(QPalette::Button, QColor(53, 59, 67));
    palette.setColor(QPalette::Light, QColor(88, 97, 109));
    palette.setColor(QPalette::Midlight, QColor(71, 79, 89));
    palette.setColor(QPalette::Mid, QColor(57, 64, 74));
    palette.setColor(QPalette::Dark, QColor(26, 29, 34));
    palette.setColor(QPalette::Shadow, QColor(13, 15, 18));
    for (auto role : {QPalette::Text, QPalette::WindowText, QPalette::ButtonText, QPalette::ToolTipText}) {
        palette.setColor(role, QColor(232, 236, 242));
        palette.setColor(QPalette::Disabled, role, QColor(151, 160, 173));
    }
    palette.setColor(QPalette::PlaceholderText, QColor(164, 174, 188));
    palette.setColor(QPalette::BrightText, Qt::white);
    palette.setColor(QPalette::Highlight, QColor(39, 101, 159));
    palette.setColor(QPalette::Inactive, QPalette::Highlight, QColor(56, 83, 112));
    palette.setColor(QPalette::Disabled, QPalette::Highlight, QColor(56, 64, 75));
    palette.setColor(QPalette::HighlightedText, Qt::white);
    palette.setColor(QPalette::Disabled, QPalette::HighlightedText, QColor(174, 183, 197));
    palette.setColor(QPalette::ToolTipBase, QColor(55, 62, 72));
    palette.setColor(QPalette::Link, QColor(131, 197, 255));
    palette.setColor(QPalette::LinkVisited, QColor(194, 169, 245));
#if QT_VERSION >= QT_VERSION_CHECK(6, 6, 0)
    palette.setColor(QPalette::Accent, QColor(83, 158, 229));
#endif
    return palette;
}

void setTheme(QApplication &application, const QString &theme) {
    const bool dark = theme != windowsLight;
#if QT_VERSION >= QT_VERSION_CHECK(6, 8, 0)
    application.styleHints()->setColorScheme(dark ? Qt::ColorScheme::Dark : Qt::ColorScheme::Light);
#endif
    auto *style = QStyleFactory::create(dark ? QStringLiteral("Fusion") : QStringLiteral("windowsvista"));
    application.setStyle(style ? style : QStyleFactory::create(QStringLiteral("windows")));
    application.setPalette(dark ? fusionPalette() : QPalette());
    for (auto *window : application.topLevelWidgets()) {
        if (window->testAttribute(Qt::WA_WState_Created)) {
            Appearance::applyTitleBarTheme(*window);
        }
    }
}

// Keep both variants in the same icon so existing actions and tree items follow
// a theme change without rebuilding their models or losing their selection.
class RecordIconEngine final : public QIconEngine {
public:
    explicit RecordIconEngine(QByteArray svg) : light_(render(svg)) {
        // Reverse the glyph's tonal range while retaining its category hue.
        for (auto pos = svg.indexOf('#'); pos >= 0; pos = svg.indexOf('#', pos + 1)) {
            const auto color = QColor::fromString(svg.mid(pos, 7));
            if (color.isValid()) {
                const auto tint = QColor::fromHslF(color.hslHueF(), color.hslSaturationF(),
                                                    1.0f - color.lightnessF() * 0.75f);
                svg.replace(pos, 7, tint.name().toLatin1());
            }
        }
        dark_ = render(svg);
    }
    QIconEngine *clone() const override { return new RecordIconEngine(*this); }
    QList<QSize> availableSizes(QIcon::Mode mode, QIcon::State state) override {
        return icon().availableSizes(mode, state);
    }
    void paint(QPainter *painter, const QRect &rect, QIcon::Mode mode, QIcon::State state) override {
        icon().paint(painter, rect, Qt::AlignCenter, mode, state);
    }
    QPixmap scaledPixmap(const QSize &size, QIcon::Mode mode, QIcon::State state, qreal scale) override {
        return icon().pixmap(size, scale, mode, state);
    }
    QPixmap pixmap(const QSize &size, QIcon::Mode mode, QIcon::State state) override {
        return icon().pixmap(size, mode, state);
    }
private:
    const QIcon &icon() const { return darkPalette() ? dark_ : light_; }
    static QIcon render(const QByteArray &svg) {
        QSvgRenderer renderer(svg);
        QPixmap pixmap(36, 36);
        pixmap.setDevicePixelRatio(2);
        pixmap.fill(Qt::transparent);
        QPainter painter(&pixmap);
        renderer.render(&painter, QRectF(QPointF(), pixmap.deviceIndependentSize()));
        return QIcon(pixmap);
    }
    QIcon light_, dark_;
};
} // namespace

void Appearance::apply(QApplication &application) {
    setTheme(application, QSettings().value(themeKey, fusionDark).toString());
}

QJsonObject Appearance::regionOverlaySettings() {
    return overlayState().value();
}

void Appearance::watchRegionOverlay(QObject *context, std::function<void()> changed) {
    if (context && changed) {
        new OverlayObserver(context, std::move(changed));
    }
}

void Appearance::showPreferences(QWidget *parent) {
    static QPointer<QDialog> preferences;
    if (preferences && preferences->isVisible()) {
        preferences->raise();
        preferences->activateWindow();
        return;
    }
    auto *dialog = new QDialog(parent);
    preferences = dialog;
    dialog->setAttribute(Qt::WA_DeleteOnClose);
    dialog->setWindowTitle(QStringLiteral("Preferences"));
    auto *layout = new QVBoxLayout(dialog);
    auto *form = new QFormLayout;
    auto *theme = new QComboBox(dialog);
    theme->addItem(QStringLiteral("Fusion Dark"), fusionDark);
    theme->addItem(QStringLiteral("Windows Light"), windowsLight);
    const QString originalTheme = darkPalette() ? fusionDark : windowsLight;
    theme->setCurrentIndex(theme->findData(originalTheme));
    theme->setToolTip(QStringLiteral("Preview the theme in all Kit windows. Fusion Dark is the default. "
                                     "Windows Light restores the original Windows style."));
    form->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    form->addRow(QStringLiteral("&Theme"), theme);
    layout->addLayout(form);

    const auto originalOverlay = regionOverlaySettings();
    auto *overlay = new QGroupBox(QStringLiteral("3D Region Overlay"), dialog);
    overlay->setToolTip(QStringLiteral("Press R in the 3D Render Window to toggle the region overlay. "
                                       "These settings affect the editor only."));
    auto *fields = new QFormLayout(overlay);
    fields->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    auto *opacity = new QSpinBox(overlay);
    opacity->setObjectName(QStringLiteral("regionOverlayOpacity"));
    opacity->setAccessibleName(QStringLiteral("Color opacity"));
    opacity->setRange(0, 100);
    opacity->setSuffix(QStringLiteral(" %"));
    opacity->setValue(qRound(originalOverlay.value("opacity").toDouble() * 100));
    opacity->setToolTip(QStringLiteral("Strength of region colors over the terrain. Default 70%. "
                                       "Set to 0% to see just the borders when enabled."));
    fields->addRow(QStringLiteral("Color &opacity"), authoringSlider(opacity, overlay, {0, 100, 1, 76}));
    auto *borders = new QCheckBox(QStringLiteral("Show &borders"), overlay);
    borders->setObjectName(QStringLiteral("regionOverlayBorders"));
    borders->setChecked(originalOverlay.value("borders").toBool());
    borders->setToolTip(QStringLiteral("Draw outlines around regions in 3D. Enabled by default."));
    fields->addRow(QString{}, borders);
    auto *width = new AuthoringNumberBox(overlay);
    width->setObjectName(QStringLiteral("regionOverlayBorderWidth"));
    width->setAccessibleName(QStringLiteral("Border width"));
    width->setDecimals(2);
    width->setRange(0.1, 10.0);
    width->setSingleStep(0.05);
    width->setSuffix(QStringLiteral(" m"));
    width->setValue(originalOverlay.value("border_width").toDouble());
    width->setToolTip(QStringLiteral("Width of the visible outline in metres, from 0.1 to 10. "
                                     "Default 0.75 m. Does not change the region transition."));
    auto *widthField = authoringSlider(width, overlay, {0.1, 10.0, 0.05, 76});
    fields->addRow(QStringLiteral("Border &width"), widthField);
    fields->labelForField(widthField)->setToolTip(width->toolTip());
    widthField->setEnabled(borders->isChecked());
    QObject::connect(borders, &QCheckBox::toggled, widthField, &QWidget::setEnabled);
    const auto preview = [opacity, borders, width] {
        overlayState().setValue(overlayValues(opacity->value(), borders->isChecked(), width->value()));
    };
    QObject::connect(opacity, &QSpinBox::valueChanged, dialog, preview);
    QObject::connect(borders, &QCheckBox::toggled, dialog, preview);
    QObject::connect(width, &QDoubleSpinBox::valueChanged, dialog, preview);
    layout->addWidget(overlay);

    auto *buttons = new QDialogButtonBox(QDialogButtonBox::Ok | QDialogButtonBox::Cancel, dialog);
    buttons->button(QDialogButtonBox::Ok)->setToolTip(QStringLiteral("Keep these preferences for future Kit sessions."));
    buttons->button(QDialogButtonBox::Cancel)->setToolTip(QStringLiteral("Restore the previous theme and overlay settings."));
    layout->addWidget(buttons);
    dialog->setMinimumWidth(380);
    QObject::connect(buttons, &QDialogButtonBox::accepted, dialog, &QDialog::accept);
    QObject::connect(buttons, &QDialogButtonBox::rejected, dialog, &QDialog::reject);
    // Let the combo popup finish processing its click before replacing its style.
    QObject::connect(theme, &QComboBox::currentIndexChanged, dialog, [dialog, theme] {
        if (dialog->isVisible()) {
            setTheme(*qApp, theme->currentData().toString());
        }
    }, Qt::QueuedConnection);
    QObject::connect(dialog, &QDialog::finished, dialog, [=](int result) {
        const auto choice = result == QDialog::Accepted ? theme->currentData().toString() : originalTheme;
        if (result == QDialog::Accepted) {
            QSettings settings;
            settings.setValue(themeKey, choice);
            settings.setValue(opacityKey, opacity->value());
            settings.setValue(bordersKey, borders->isChecked());
            settings.setValue(widthKey, width->value());
        } else {
            overlayState().setValue(originalOverlay);
        }
        if (darkPalette() != (choice == fusionDark)) {
            setTheme(*qApp, choice);
        }
    });
    dialog->show();
    applyTitleBarTheme(*dialog);
}

void Appearance::applyTitleBarTheme(QWidget &widget) {
#ifdef Q_OS_WIN
    const BOOL useDarkMode = darkPalette() ? TRUE : FALSE;
    constexpr DWORD darkMode = 20;
    DwmSetWindowAttribute(reinterpret_cast<HWND>(widget.winId()), darkMode, &useDarkMode, sizeof(useDarkMode));
#else
    Q_UNUSED(widget);
#endif
}

void Appearance::iconButton(QToolButton *button, const QString &name, const QString &label) {
    button->setAccessibleName(label);
    button->setToolTip(label);
    button->setAutoRaise(true);
    button->setToolButtonStyle(Qt::ToolButtonIconOnly);
    button->setFixedSize(26, 26);
    button->setIconSize(QSize(16, 16));
    button->setIcon(recordIcon(name));
}

QIcon Appearance::recordIcon(const QString &type) {
    struct Glyph {
        const char *stroke;
        const char *paths;
    };
    static constexpr Glyph plant = {"#316f57", "<path d='M12 20v-8m0 4c0-5-4-7-8-7 0 4 3 7 8 7zm0-4c0-5 4-7 8-8 0 5-3 8-8 8z' fill='#e0f2e8'/>"};
    static const QHash<QString, Glyph> glyphs = {
        {QStringLiteral("Project"), {"#936327", "<path d='M4 8l8-5 8 5v8l-8 5-8-5zm0 0 8 5 8-5m-8 5v8'/>"}},
        {QStringLiteral("World"), {"#25766a", "<circle cx='12' cy='12' r='8.5'/><ellipse cx='12' cy='12' rx='4' ry='8.5'/><path d='M4 12h16'/>"}},
        {QStringLiteral("World Objects"), {"#8a622f", "<path d='m3.5 8.5 5.5-3 5.5 3v6L9 17.5l-5.5-3z' fill='#fff0d3'/><path d='m3.5 8.5 5.5 3 5.5-3M9 11.5v6'/><path d='m15.5 17.5 1-4.5 3.5-1 2 5.5z' fill='#edcea0'/><path d='M2.5 20h19'/>"}},
        {QStringLiteral("Static"), {"#4d637d", "<path d='m4 8 8-4.5L20 8v8l-8 4.5L4 16z' fill='#e7edf5'/><path d='m12 12.5 8-4.5v8l-8 4.5z' fill='#bacbdd'/><path d='m4 8 8 4.5L20 8'/>"}},
        {QStringLiteral("Environment"), {"#236a83", "<circle cx='16' cy='7' r='3.4' fill='#ffe497'/><path d='M2 19l7-12 6 12zM12 14l3.5-2 6 7H14M7 11l2 1 2-1'/>"}},
        {QStringLiteral("Climate"), {"#25766a", "<circle cx='12' cy='12' r='8.5'/><ellipse cx='12' cy='12' rx='4' ry='8.5'/><path d='M4 12h16m-14-4h12M6 16h12'/>"}},
        {QStringLiteral("Weather"), {"#365f9a", "<path d='M7 17.5a3.7 3.7 0 1 1 .3-7.4 4.7 4.7 0 0 1 8.6-.6 4 4 0 0 1 .9 8z' fill='#e8f2ff'/><path d='M14 6V3m3.3 4.3 2-2m-8.5 1L9 4.5'/>"}},
        {QStringLiteral("Audio"), {"#765397", "<path d='M4 10v4m4-7v10m4-13v16m4-13v10m4-7v4'/>"}},
        {QStringLiteral("Sound Descriptor"), {"#765397", "<path d='M5 8V5h14m-17 6V8h14'/><rect x='4' y='11' width='16' height='9' rx='2' fill='#f1eafb'/><path d='M8 16v-1m4 2v-3m4 2v-1'/>"}},
        {QStringLiteral("Sound Clip"), {"#765397", "<rect x='3' y='5' width='18' height='14' rx='2' fill='#f1eafb'/><path d='M6 12h3l2-4 2 8 2-4h3'/>"}},
        {QStringLiteral("Open"), {"#936327", "<path d='M3 17.5V6a1 1 0 0 1 1-1h5l2 2h7a1 1 0 0 1 1 1v2m-16 7.5L6 10h14.2a1 1 0 0 1 .9 1.4l-2.4 6.1a1 1 0 0 1-.9.5H4a1 1 0 0 1-1-.5z' fill='#fff4db'/>"}},
        {QStringLiteral("New"), {"#25766a", "<path d='M7 20h10a1 1 0 0 0 1-1V8l-5-4H7a1 1 0 0 0-1 1v14a1 1 0 0 0 1 1zm6-16v5h5m-9 5h6m-3-3v6'/>"}},
        {QStringLiteral("Undo"), {"#466181", "<path d='m10 5-5 5 5 5m-5-5h8a6 6 0 0 1 6 6v2'/>"}},
        {QStringLiteral("Redo"), {"#466181", "<path d='m14 5 5 5-5 5m5-5h-8a6 6 0 0 0-6 6v2'/>"}},
        {QStringLiteral("Refresh"), {"#466181", "<path d='M19 11a7 7 0 1 0-1.6 6.1M19 5v6h-6'/>"}},
        {QStringLiteral("Objects"), {"#466181", "<rect x='4' y='4' width='16' height='16' rx='2'/><path d='M9 4v16m3-11h5m-5 3h5m-5 3h5m-11-6h1m-1 3h1m-1 3h1'/>"}},
        {QStringLiteral("Render"), {"#365f9a", "<rect x='4' y='4' width='16' height='13' rx='2'/><path d='M9 20h6m-3-3v3M7 14l3-4 3 3 2-2 2 3'/>"}},
        {QStringLiteral("Cells"), {"#466181", "<rect x='4' y='4' width='16' height='16' rx='2'/><path d='M4 9.5h16M4 14.5h16M9.5 4v16m5-16v16'/>"}},
        {QStringLiteral("Plant"), plant},
        {QStringLiteral("Grass"), plant},
        {QStringLiteral("Flora"), {"#37785b", "<path d='M6.5 17c-2-4 0-8 3.7-10 2.4-1.3 6-1.5 9.7-3-1.1 8.8-4.9 14.6-10 14.6-1.3 0-2.4-.5-3.4-1.6z' fill='#dcf0d7'/><path d='m4.5 20 9-9'/>"}},
        {QStringLiteral("Tree"), {"#316f57", "<path d='M9.5 16v4.5h5V16' fill='#e8cfaa'/><path d='M7 16.5a3.5 3.5 0 0 1-.2-7A5.2 5.2 0 0 1 17 9a3.8 3.8 0 0 1 .2 7.5z' fill='#d1eacb'/>"}},
        {QStringLiteral("Image"), {"#365f9a", "<rect x='3.5' y='4.5' width='17' height='15' rx='1.5' fill='#ebf3fc'/><circle cx='8' cy='9' r='1.3' fill='#365f9a' stroke='none'/><path d='m5.5 17 4-4.5 2.6 2.4 3.4-4.3 3 6.4z' fill='#b9d1ef'/>"}},
        {QStringLiteral("Material"), {"#715592", "<defs><radialGradient id='material' cx='.31' cy='.28' r='.78'><stop stop-color='#faf3ff'/><stop offset='.38' stop-color='#d8c6ec'/><stop offset='1' stop-color='#9379b6'/></radialGradient></defs><circle cx='12' cy='12' r='8.3' fill='url(#material)'/>"}},
        {QStringLiteral("Texture"), {"#287b77", "<rect x='4' y='4' width='16' height='16' rx='1' fill='#e6f4f1'/><path d='M5 5h7v7H5zm7 7h7v7h-7z' fill='#78b3aa' stroke='none'/>"}},
        {QStringLiteral("Regions"), {"#386886", "<path d='M3 5l6-2 6 3 6-2v15l-6 2-6-3-6 2z' fill='#e8f4fd'/><path d='M9 3v15l6 3V6z' fill='#9ed7bf'/><path d='M3 12l6-2 6 3 6-2'/>"}},
        {QStringLiteral("RegionOverlay"), {"#3b6d5e", "<path d='m3 7 9-4 9 4-9 5z' fill='#abe0c2'/><path d='m3 12 9 5 9-5M3 16l9 5 9-5'/>"}},
        {QStringLiteral("AreaAdd"), {"#1f774c", "<circle cx='12' cy='12' r='9' fill='#e7f8eb'/><path d='M7.5 12h9M12 7.5v9' stroke-width='2.6'/>"}},
        {QStringLiteral("Move"), {"#386886", "<path d='M3 12h18M12 3v18M6 9l-3 3 3 3m12-6 3 3-3 3M9 6l3-3 3 3M9 18l3 3 3-3'/>"}},
        {QStringLiteral("Rotate"), {"#287b77", "<path d='M5 10a7.5 7.5 0 1 1 1 8M3 5l2 5 5-2'/><circle cx='12' cy='12' r='2' fill='#9ed7bf'/>"}},
        {QStringLiteral("Scale"), {"#386886", "<path d='M4 10V4h6m4 0h6v6m0 4v6h-6M10 14 20 4'/><rect x='4' y='13' width='7' height='7' fill='#b9d1ef'/>"}},
        {QStringLiteral("Duplicate"), {"#466181", "<rect x='4' y='3' width='12' height='14' rx='1.5' fill='#b9d1ef'/><rect x='8' y='7' width='12' height='14' rx='1.5' fill='#ebf3fc'/>"}},
        {QStringLiteral("Snap"), {"#386886", "<path d='M4 4h5v9a3 3 0 0 0 6 0V4h5v9a8 8 0 0 1-16 0z' fill='#acd6ee'/><path d='M4 9h5m6 0h5'/>"}},
        {QStringLiteral("Delete"), {"#a04639", "<path d='M6 7h12l-1 14H7z' fill='#ffede8'/><path d='M4 7h16M9 7V4h6v3m-5 4v6m4-6v6'/>"}},
        {QStringLiteral("Replace"), {"#287b77", "<path d='M3 8h17l-4-4m4 4-4 4m5 4H4l4 4m-4-4 4-4'/>"}},
        {QStringLiteral("Play"), {"#1f774c", "<path d='M6 3l15 9-15 9z' fill='#abe0c2'/>"}},
        {QStringLiteral("MoveEarlier"), {"#466181", "<path d='M12 19V5m-6 6 6-6 6 6' stroke-width='2.2'/>"}},
        {QStringLiteral("MoveLater"), {"#466181", "<path d='M12 5v14m-6-6 6 6 6-6' stroke-width='2.2'/>"}},
        {QStringLiteral("AreaMerge"), {"#216581", "<path d='M3 4h10v6h8v10H10v-6H3z' fill='#c9eaf6'/><path d='M10 10h3v4h-3z' fill='#64afce' stroke='none'/><path d='M6 7l3 3m6 4 3 3'/>"}},
        {QStringLiteral("AreaRemove"), {"#a04639", "<circle cx='12' cy='12' r='9' fill='#ffede8'/><path d='M7.5 12h9' stroke-width='2.6'/>"}},
        {QStringLiteral("BoundaryDraw"), {"#89561a", "<path d='M3 21l1.5-6L17 2.5a1 1 0 0 1 1.5 0l3 3a1 1 0 0 1 0 1.5L9 19.5z' fill='#ffda81'/><path d='m14.5 5 4.5 4.5M4.5 15 9 19.5'/><path d='m3 21 2.5-.6-1.9-1.9z' fill='#89561a'/>"}},
        {QStringLiteral("BoundaryEdit"), {"#356994", "<path d='M5 18 9 5l11 9z' fill='#dbedfb'/><path d='M2.5 15.5h5v5h-5zM6.5 2.5h5v5h-5zM17.5 11.5h5v5h-5z' fill='#f4fbff'/>"}},
        {QStringLiteral("BoundaryClear"), {"#974440", "<path d='M5.5 7h13l-1 13a1 1 0 0 1-1 1h-9a1 1 0 0 1-1-1z' fill='#fbe2dc'/><path d='M3.5 6.5h17M9 6V3h6v3m-5.5 5 .4 6m4.6-6-.4 6'/>"}},
        {QStringLiteral("BoundaryFinish"), {"#167744", "<path d='M3.5 12.5 9 18 20.5 6' stroke-width='3.2'/>"}},
        {QStringLiteral("BoundaryCancel"), {"#b43234", "<path d='M5.5 5.5l13 13m0-13-13 13' stroke-width='3'/>"}},
        {QStringLiteral("MapFit"), {"#395f89", "<path d='M3 8V3h5m8 0h5v5m0 8v5h-5m-8 0H3v-5' stroke-width='2.2'/><rect x='7.5' y='8.5' width='9' height='7' rx='1' fill='#d1e5fa'/>"}},
        {QStringLiteral("RegionColors"), {"#5d547c", "<path d='M12 3a9 9 0 1 0 0 18c1.8 0 2.3-1.4 1.7-2.7-1-2.2.1-3.6 2.3-3.6h1.7c2.4 0 3.8-1.5 3.5-4A9.2 9.2 0 0 0 12 3z' fill='#f4f4f4'/><g stroke='none'><circle cx='7.4' cy='14.2' r='1.8' fill='#257fb5'/><circle cx='8' cy='8.6' r='1.8' fill='#268c52'/><circle cx='13.1' cy='7' r='1.8' fill='#db8c20'/><circle cx='17.2' cy='10.2' r='1.8' fill='#c34443'/></g>"}},
        {QStringLiteral("Navigate"), {"#395f89", "<path d='M4 3l16.5 10-7 1.1 3.2 6-3.5 1.6-3.1-6-4.3 4z' fill='#d1e5fa'/>"}},
        {QStringLiteral("MaskErase"), {"#974440", "<path d='m3 14 11-11 7 7-10 10H8z' fill='#fbe2dc'/><path d='m8 9 6-6 7 7-6 6z' fill='#efa094'/><path d='M10 20h11'/>"}},
        {QStringLiteral("MaskSmooth"), {"#25766a", "<path d='M3 9q4-5 9-1t9-1v7q-4 5-9 1t-9 1z' fill='#abe0c2'/><path d='M3 12.5q4-5 9-1t9-1'/>"}},
        {QStringLiteral("MaskRound"), {"#5d547c", "<circle cx='12' cy='12' r='8.5' fill='#f1eafb'/><circle cx='12' cy='12' r='5' fill='#b9b2df' stroke='none'/>"}},
        {QStringLiteral("MaskFill"), {"#89561a", "<path d='M3 13 13 3l7 7-10 10z' fill='#fff0d3'/><path d='M3 13h14l-7 7z' fill='#ffda81'/><path d='m5 3 7 7'/><path d='M20 14q-4 7 0 7t0-7z' fill='#84c5df' stroke='#236a83'/>"}},
        {QStringLiteral("MaskInvert"), {"#4e528b", "<circle cx='12' cy='12' r='9' fill='#f1eafb'/><path d='M12 3a9 9 0 0 1 0 18z' fill='#4e528b'/>"}},
        {QStringLiteral("MaskReset"), {"#386886", "<path d='M3 10a9 9 0 1 1 2 8M3 4v6h6'/><path d='m13 8 5 5-5 5-5-5z' fill='#9ed7bf'/>"}},
        {QStringLiteral("RegionBrush"), {"#4e528b", "<path d='M9 12 18.5 3c1.7-1.5 4 1 2.5 2.7L13 16z' fill='#d6d3fa'/><path d='M9 12c-6.5.2-2.5 5.6-6.8 8.3 6.2 1.8 10.1-.4 10.8-4.3z' fill='#84c5df'/><path d='m12 9.3 3.3 3.3'/>"}},
        {QStringLiteral("Landscape"), {"#356947", "<path d='M2 19h20M2 15l4-6 4 5 3-3 5 4' fill='#dcf4ce'/><path d='m12 13 6-10 3 2-7 9-4 2z' fill='#f1d89b'/>"}},
        {QStringLiteral("Grid"), {"#60618a", "<path d='M3 4h18v16H3zM9 4v16m6-16v16M3 12h18'/><path fill='#b9ccf4' d='M9 4h6v8H9z'/>"}},
        {QStringLiteral("SaveTerrain"), {"#3c5a75", "<path d='M3 3h14l4 4v14H3z' fill='#dee9fc'/><path d='M8 3v6h8V3M6 17l4-5 3 3 2-2 3 4'/>"}},
        {QStringLiteral("SaveRegions"), {"#3e725f", "<path d='M3 3h14l4 4v14H3z' fill='#dbf4ea'/><path d='M8 3v6h8V3M7 16l4-4 6 2-2 4H9z'/>"}},
        {QStringLiteral("Validate"), {"#386b49", "<rect x='4' y='3' width='16' height='18' rx='2' fill='#ebfaec'/><path d='m7 12 3.5 3.5L17 8' stroke-width='2.5'/>"}},
        {QStringLiteral("Warnings"), {"#935e21", "<path d='M12 3 2 20h20Z' fill='#ffedb3'/><path d='M12 9v4m0 3v.15' stroke-width='2.4'/>"}},
        {QStringLiteral("Mountain"), {"#486984", "<path d='m3 18 7-11 3 5 3-4 5 10z' fill='#e9eff4'/><path d='m7 12 3 2 2-3m2 2 2-1 2 2'/>"}},
    };
    const QString key = glyphs.contains(type) ? type : QStringLiteral("Project");
    static QHash<QString, QIcon> icons;
    if (const auto it = icons.constFind(key); it != icons.cend()) {
        return it.value();
    }
    const Glyph glyph = glyphs.value(key);
    const QByteArray svg = QByteArray("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'>"
        "<g fill='none' stroke-linecap='round' stroke-linejoin='round' stroke-width='1.8' stroke='") +
        glyph.stroke + "'>" + glyph.paths + "</g></svg>";
    return icons.insert(key, QIcon(new RecordIconEngine(svg))).value();
}

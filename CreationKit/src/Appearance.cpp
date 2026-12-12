#include "Appearance.h"

#include <QApplication>
#include <QHash>
#include <QPainter>
#include <QStyleFactory>
#include <QStyleHints>
#include <QSvgRenderer>
#include <QWidget>

#ifdef Q_OS_WIN
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <dwmapi.h>
#endif

void Appearance::apply(QApplication &application) {
#if QT_VERSION >= QT_VERSION_CHECK(6, 8, 0)
    application.styleHints()->setColorScheme(Qt::ColorScheme::Light);
#endif
    auto *style = QStyleFactory::create(QStringLiteral("windowsvista"));
    application.setStyle(style ? style : QStyleFactory::create(QStringLiteral("windows")));
}

void Appearance::applyTitleBarTheme(QWidget &widget) {
#ifdef Q_OS_WIN
    const BOOL useDarkMode = FALSE;
    constexpr DWORD darkMode = 20;
    DwmSetWindowAttribute(reinterpret_cast<HWND>(widget.winId()), darkMode, &useDarkMode, sizeof(useDarkMode));
#else
    Q_UNUSED(widget);
#endif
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
        {QStringLiteral("Texture Set"), {"#287b77", "<path d='M8 3.5h12.5V16' stroke='#4c8585'/><rect x='3.5' y='7' width='13.5' height='13.5' rx='1' fill='#e6f4f1'/><path d='M4.5 8h5.75v5.75H4.5zm5.75 5.75H16v5.75h-5.75z' fill='#78b3aa' stroke='none'/>"}},
        {QStringLiteral("Mountain"), {"#486984", "<path d='m3 18 7-11 3 5 3-4 5 10z' fill='#e9eff4'/><path d='m7 12 3 2 2-3m2 2 2-1 2 2'/>"}},
    };
    const Glyph glyph = glyphs.value(type, glyphs.value(QStringLiteral("Project")));
    const QByteArray svg = QByteArray("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'>"
        "<g fill='none' stroke-linecap='round' stroke-linejoin='round' stroke-width='1.8' stroke='") +
        glyph.stroke + "'>" + glyph.paths + "</g></svg>";
    QSvgRenderer renderer(svg);
    QPixmap pixmap(36, 36);
    pixmap.setDevicePixelRatio(2);
    pixmap.fill(Qt::transparent);
    QPainter painter(&pixmap);
    renderer.render(&painter, QRectF(QPointF(), pixmap.deviceIndependentSize()));
    return QIcon(pixmap);
}

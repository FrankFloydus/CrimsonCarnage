#pragma once

#include <QIcon>
#include <QJsonObject>

#include <functional>

class QApplication;
class QToolButton;
class QObject;
class QWidget;

namespace Appearance {
void apply(QApplication &application);
void applyTitleBarTheme(QWidget &widget);
void showPreferences(QWidget *parent);
QJsonObject regionOverlaySettings();
void watchRegionOverlay(QObject *context, std::function<void()> changed);
void iconButton(QToolButton *button, const QString &name, const QString &label);
QIcon recordIcon(const QString &type);
}

#pragma once

#include <QIcon>

class QApplication;
class QWidget;

namespace Appearance {
void apply(QApplication &application);
void applyTitleBarTheme(QWidget &widget);
QIcon recordIcon(const QString &type);
}

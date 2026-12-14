#pragma once
#include <QString>
class QWidget;
class QLabel;
QWidget *createNativeView(QWidget *owner, const QString &project, const QString &level, QLabel *status,
                          float centerX, float centerZ, float size);
void openNativePlay(QWidget *owner, const QString &project, const QString &level);

#pragma once

#include "Appearance.h"

#include <QKeySequence>
#include <QToolButton>

inline QToolButton *recordTool(QWidget *parent, const QString &icon, const QString &label, const QString &name) {
    auto *button = new QToolButton(parent);
    button->setObjectName(name);
    button->setFocusPolicy(Qt::StrongFocus);
    Appearance::iconButton(button, icon, QString(label).remove(u'&'));
    const auto mnemonic = QKeySequence::mnemonic(label);
    if (!mnemonic.isEmpty()) button->setShortcut(mnemonic);
    return button;
}

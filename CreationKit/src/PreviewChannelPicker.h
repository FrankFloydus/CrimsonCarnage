#pragma once

#include <QComboBox>
#include <QCoreApplication>

namespace PreviewChannels {

inline QComboBox *makePicker(QWidget *parent) {
    auto *picker = new QComboBox(parent);
    picker->setObjectName(QStringLiteral("previewChannel"));
    picker->setAccessibleName(QCoreApplication::translate("PreviewChannelPicker", "Preview channel"));
    picker->setToolTip(QCoreApplication::translate("PreviewChannelPicker",
            "Choose Lit for the original material and lighting, or inspect a surface map on its own. "
            "A material value is shown for an unassigned map."));
    picker->addItem(QCoreApplication::translate("PreviewChannelPicker", "Lit"), QStringLiteral("lit"));
    picker->addItem(QCoreApplication::translate("PreviewChannelPicker", "Albedo"), QStringLiteral("albedo"));
    picker->addItem(QCoreApplication::translate("PreviewChannelPicker", "Normal"), QStringLiteral("normal"));
    picker->addItem(QCoreApplication::translate("PreviewChannelPicker", "Roughness"), QStringLiteral("roughness"));
    picker->addItem(QCoreApplication::translate("PreviewChannelPicker", "Metallic"), QStringLiteral("metallic"));
    picker->addItem(QCoreApplication::translate("PreviewChannelPicker", "Ambient Occlusion"), QStringLiteral("ao"));
    return picker;
}

inline QString currentChannel(const QComboBox &picker) {
    return picker.currentData().toString();
}

} // namespace PreviewChannels

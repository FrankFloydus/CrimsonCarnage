#pragma once

#include <QString>
#include <QStringList>

namespace TextureAuthoring {

QString preparePrompt(const QString &brief, bool seamless);
QStringList styleReferences(const QString &brief);
QString textureOutputDirectory(const QString &projectRoot);
bool openStyleInCode(QString *error = nullptr);

} // namespace TextureAuthoring

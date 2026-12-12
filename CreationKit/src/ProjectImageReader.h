#pragma once

#include <QImage>

class QString;

namespace ProjectImageReader {

QImage read(const QString &path, const QSize &previewSize = {});

}

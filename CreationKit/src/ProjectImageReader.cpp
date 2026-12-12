#include "ProjectImageReader.h"

#include <QFile>
#include <QFileInfo>
#include <QImageReader>
#include <QProcess>
#include <QStandardPaths>
#include <QtEndian>

#ifdef Q_OS_WIN
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#endif

namespace {

constexpr qint64 MAX_IMAGE_PIXELS = 128'000'000LL;

bool supportedSize(const QSize &size) {
    return !size.isEmpty() && qint64(size.width()) * size.height() <= MAX_IMAGE_PIXELS;
}

bool isWebpFile(const QFileInfo &source) {
    if (source.suffix().compare(QStringLiteral("webp"), Qt::CaseInsensitive) != 0) {
        return false;
    }
    QFile content(source.absoluteFilePath());
    if (!content.open(QIODevice::ReadOnly)) {
        return false;
    }
    const QByteArray header = content.read(20);
    if (header.size() != 20 || !header.startsWith("RIFF") || header.mid(8, 4) != "WEBP") {
        return false;
    }
    const quint64 containerLength = 8ULL + qFromLittleEndian<quint32>(header.constData() + 4);
    const quint64 firstChunkEnd = 20ULL + qFromLittleEndian<quint32>(header.constData() + 16);
    const QByteArray firstChunk = header.mid(12, 4);
    return firstChunkEnd <= containerLength && firstChunkEnd > 20 && containerLength <= quint64(content.size()) &&
            (firstChunk == "VP8 " || firstChunk == "VP8L" || firstChunk == "VP8X");
}

QImage readWebp(const QFileInfo &source, const QSize &previewSize) {
    const QString ffmpeg = QStandardPaths::findExecutable(QStringLiteral("ffmpeg"));
    if (ffmpeg.isEmpty() || !isWebpFile(source)) {
        return {};
    }
    QProcess decoder;
#ifdef Q_OS_WIN
    decoder.setCreateProcessArgumentsModifier([](QProcess::CreateProcessArguments *arguments) {
        arguments->flags |= CREATE_NO_WINDOW;
    });
#endif
    // Decode one local WebP frame to memory. Keep the original file available for authoring.
    QStringList arguments{QStringLiteral("-nostdin"), QStringLiteral("-loglevel"), QStringLiteral("error"),
            QStringLiteral("-max_alloc"), QStringLiteral("536870912"), QStringLiteral("-protocol_whitelist"),
            QStringLiteral("file,pipe"), QStringLiteral("-max_pixels"), QString::number(MAX_IMAGE_PIXELS),
            QStringLiteral("-f"), QStringLiteral("webp_pipe"), QStringLiteral("-i"), source.absoluteFilePath(),
            QStringLiteral("-frames:v"), QStringLiteral("1")};
    if (!previewSize.isEmpty()) {
        arguments.append({QStringLiteral("-vf"), QStringLiteral("scale=%1:%2:force_original_aspect_ratio=decrease")
                .arg(previewSize.width()).arg(previewSize.height())});
    }
    arguments.append({QStringLiteral("-c:v"), QStringLiteral("png"), QStringLiteral("-f"),
            QStringLiteral("image2pipe"), QStringLiteral("pipe:1")});
    decoder.start(ffmpeg, arguments);
    if (!decoder.waitForFinished(7000)) {
        decoder.kill();
        decoder.waitForFinished(1000);
        return {};
    }
    if (decoder.exitStatus() != QProcess::NormalExit || decoder.exitCode() != 0) {
        return {};
    }
    return QImage::fromData(decoder.readAllStandardOutput(), "PNG");
}

}

QImage ProjectImageReader::read(const QString &path, const QSize &previewSize) {
    const QFileInfo source(path);
    if (!source.isFile() || !source.isReadable()) {
        return {};
    }
    QImageReader reader(source.absoluteFilePath());
    reader.setAutoTransform(true);
    const QSize dimensions = reader.size();
    if (supportedSize(dimensions)) {
        if (!previewSize.isEmpty()) {
            reader.setScaledSize(dimensions.scaled(previewSize, Qt::KeepAspectRatio));
        }
        const QImage image = reader.read();
        if (!image.isNull()) {
            return image;
        }
    }
    return readWebp(source, previewSize);
}

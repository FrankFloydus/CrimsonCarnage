#pragma once

#include <QDialog>
#include <QString>

struct WorkspacePaths;
class QImage;
class QLabel;
class QPushButton;
class QStackedWidget;
class TextureCanvas;

class ImageInspectorDialog final : public QDialog {
    Q_OBJECT

public:
    ImageInspectorDialog(const WorkspacePaths &paths, const QString &path, const QString &name,
            QWidget *parent = nullptr);

signals:
    void useAsReferenceRequested(const QString &resourcePath);

private:
    void loadImage(const QString &project);
    void showImage(const QImage &image, const QString &format);

    const QString resourcePath_;
    QStackedWidget *view_ = nullptr;
    TextureCanvas *canvas_ = nullptr;
    QLabel *message_ = nullptr;
    QLabel *details_ = nullptr;
    QPushButton *fit_ = nullptr;
    QPushButton *tiled_ = nullptr;
    QPushButton *useReference_ = nullptr;
};

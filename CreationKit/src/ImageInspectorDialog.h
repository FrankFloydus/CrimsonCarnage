#pragma once

#include <QDialog>
#include <QString>

struct WorkspacePaths;

class ImageInspectorDialog final : public QDialog {
    Q_OBJECT

public:
    ImageInspectorDialog(const WorkspacePaths &paths, const QString &path, const QString &name,
            QWidget *parent = nullptr);

signals:
    void useAsReferenceRequested(const QString &resourcePath);

private:
    const QString resourcePath_;
};

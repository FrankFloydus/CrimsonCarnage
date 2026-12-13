#include "ImageInspectorDialog.h"

#include "ContentBridge.h"
#include "ImagePreview.h"

#include <QDialogButtonBox>
#include <QFileInfo>
#include <QPushButton>
#include <QVBoxLayout>

ImageInspectorDialog::ImageInspectorDialog(const WorkspacePaths &paths, const QString &path, const QString &name,
        QWidget *parent) : QDialog(parent, Qt::Window), resourcePath_(path) {
    const QString title = name.trimmed().isEmpty() ? QFileInfo(path).fileName() : name;
    const bool referenceImage = path.startsWith(QStringLiteral("res://data/art/references/"));
    setObjectName(QStringLiteral("imageInspectorDialog"));
    setWindowTitle(referenceImage ? tr("Image — %1").arg(title) : tr("Texture — %1").arg(title));
    setWindowModality(Qt::NonModal);
    setWindowFlag(Qt::WindowMinMaxButtonsHint);
    resize(760, 560);
    setMinimumSize(420, 290);

    auto *layout = new QVBoxLayout(this);
    layout->setContentsMargins(8, 8, 8, 8);
    layout->setSpacing(6);
    auto *preview = new ImagePreview(this);
    layout->addWidget(preview, 1);

    auto *buttons = new QDialogButtonBox(QDialogButtonBox::Close, this);
    auto *useReference = buttons->addButton(tr("Use as Reference"), QDialogButtonBox::ActionRole);
    useReference->setObjectName(QStringLiteral("imageInspectorUseReference"));
    useReference->setToolTip(tr("Queue this source image as a reference in Texture Lab."));
    useReference->setAutoDefault(false);
    useReference->setEnabled(false);
    buttons->button(QDialogButtonBox::Close)->setAutoDefault(false);
    connect(buttons, &QDialogButtonBox::rejected, this, &QDialog::reject);
    connect(useReference, &QPushButton::clicked, this, [this] { emit useAsReferenceRequested(resourcePath_); });
    layout->addWidget(buttons);

    preview->imageLoaded = [useReference] { useReference->setEnabled(true); };
    preview->loadImage(paths.project, resourcePath_);
}

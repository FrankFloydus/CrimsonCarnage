#include "TextureLabPane.h"

#include "Appearance.h"
#include "AuthoringSection.h"
#include "CodexImageSession.h"
#include "ProjectImageReader.h"
#include "TextureAuthoring.h"
#include "TextureCanvas.h"

#include <QAction>
#include <QComboBox>
#include <QDir>
#include <QFileDialog>
#include <QFileInfo>
#include <QHBoxLayout>
#include <QIcon>
#include <QLabel>
#include <QListWidget>
#include <QMimeDatabase>
#include <QPlainTextEdit>
#include <QPixmap>
#include <QProgressBar>
#include <QPushButton>
#include <QSaveFile>
#include <QShortcut>
#include <QSignalBlocker>
#include <QSplitter>
#include <QStyle>
#include <QTemporaryDir>
#include <QTextBrowser>
#include <QTextCursor>
#include <QToolBar>
#include <QToolButton>
#include <QVBoxLayout>

namespace {

QPushButton *toolButton(QWidget *parent, const QString &name, const QString &label, const QString &tip) {
    auto *button = new QPushButton(label, parent);
    button->setObjectName(name);
    button->setToolTip(tip);
    button->setAutoDefault(false);
    return button;
}

QAction *addTool(QToolBar &bar, const QString &name, const QString &label, const QString &tip) {
    auto *action = bar.addAction(label);
    action->setObjectName(name);
    action->setToolTip(tip);
    action->setStatusTip(tip);
    return action;
}

bool isInProject(const QString &projectRoot, const QString &folder) {
    const QString root = QFileInfo(projectRoot).canonicalFilePath();
    const QString destination = QFileInfo(folder).canonicalFilePath();
    if (root.isEmpty() || destination.isEmpty()) {
        return false;
    }
    const QString relative = QDir(root).relativeFilePath(destination);
    return !QDir::isAbsolutePath(relative) && relative != QStringLiteral("..") &&
            !relative.startsWith(QStringLiteral("../"));
}

bool ensureProjectFolder(const QString &projectRoot, const QString &folder) {
    QString ancestor = folder;
    while (!QFileInfo::exists(ancestor)) {
        const QString parent = QFileInfo(ancestor).absolutePath();
        if (ancestor == parent) {
            return false;
        }
        ancestor = parent;
    }
    return isInProject(projectRoot, ancestor) && QDir().mkpath(folder) && isInProject(projectRoot, folder);
}

}

TextureLabPane::TextureLabPane(const QString &projectRoot, QWidget *parent) :
        QWidget(parent), projectRoot_(projectRoot), session_(std::make_unique<CodexImageSession>(projectRoot_, this)) {
    setObjectName(QStringLiteral("textureLabPane"));
    auto *layout = new QVBoxLayout(this);
    layout->setContentsMargins(6, 3, 6, 6);
    layout->setSpacing(4);
    auto *splitter = new QSplitter(Qt::Horizontal, this);
    splitter->setChildrenCollapsible(false);
    splitter->addWidget(buildConversation());
    splitter->addWidget(buildPreview());
    splitter->setStretchFactor(1, 1);
    splitter->setSizes({362, 738});
    layout->addWidget(buildToolbar());
    layout->addWidget(splitter, 1);

    connect(session_.get(), &CodexImageSession::assistantText, this, [this](const QString &message) {
        appendMessage(tr("Codex"), message);
    });
    connect(session_.get(), &CodexImageSession::imageReady, this, &TextureLabPane::receiveImage);
    connect(session_.get(), &CodexImageSession::statusChanged, this, &TextureLabPane::setStatus);
    connect(session_.get(), &CodexImageSession::failed, this, [this](const QString &message) {
        setStatus({});
        appendMessage(tr("Generation failed"), message);
    });
    connect(session_.get(), &CodexImageSession::busyChanged, this, [this](bool busy) {
        busy_ = busy;
        updateActions();
        emit tabChanged();
        if (!busy) {
            emit generationFinished();
        }
    });
    updateActions();
    setFocusProxy(prompt_);
}

TextureLabPane::~TextureLabPane() {
    session_->disconnect(this);
    session_.reset();
}

QIcon TextureLabPane::resultIcon() const {
    return lastGeneratedIndex_ < 0 ? QIcon() : images_->itemIcon(lastGeneratedIndex_);
}

QStringList TextureLabPane::protectedPaths() const {
    QStringList paths = sentReferences_;
    if (!referencePath_.isEmpty()) {
        paths.append(referencePath_);
    }
    for (int i = 0; i < images_->count(); ++i) {
        paths.append(images_->itemData(i).toString());
    }
    for (int i = 0; i < references_->count(); ++i) {
        paths.append(references_->item(i)->data(Qt::UserRole).toString());
    }
    return paths;
}

QToolBar *TextureLabPane::buildToolbar() {
    auto *bar = new QToolBar(tr("Conversation"), this);
    bar->setObjectName(QStringLiteral("textureConversationTools"));
    bar->setToolButtonStyle(Qt::ToolButtonTextBesideIcon);
    bar->setIconSize(QSize(16, 16));
    bar->setMovable(false);

    save_ = addTool(*bar, QStringLiteral("textureSave"), tr("Save…"),
            tr("Save the selected original PNG to the project without marks or the tile outline (Ctrl+Shift+S)."));
    save_->setIcon(style()->standardIcon(QStyle::SP_DialogSaveButton));
    attach_ = addTool(*bar, QStringLiteral("textureAttach"), tr("Attach…"),
            tr("Queue PNG, JPEG or WebP references for the next message."));
    attach_->setIcon(Appearance::recordIcon(QStringLiteral("Open")));
    removeReference_ = addTool(*bar, QStringLiteral("textureRemoveReference"), tr("Remove"),
            tr("Remove the selected reference from the next message."));
    references_->addAction(removeReference_);
    references_->setContextMenuPolicy(Qt::ActionsContextMenu);

    bar->addSeparator();
    seamless_ = addTool(*bar, QStringLiteral("textureRequestSeamless"), tr("Seamless"),
            tr("Ask Codex for matching opposite edges. Repeat controls only the preview."));
    seamless_->setCheckable(true);
    seamless_->setChecked(true);

    bar->addSeparator();
    draw_ = addTool(*bar, QStringLiteral("textureDraw"), tr("Marker"),
            tr("Draw instructions over the image. In Repeat mode the marks wrap at each tile edge."));
    draw_->setIcon(Appearance::recordIcon(QStringLiteral("Landscape")));
    draw_->setCheckable(true);
    undoMark_ = addTool(*bar, QStringLiteral("textureUndoMark"), tr("Undo"),
            tr("Remove the last annotation stroke."));
    clearMarks_ = addTool(*bar, QStringLiteral("textureClearMarks"), tr("Clear Marks"),
            tr("Remove all annotations from the current view."));
    bar->addSeparator();
    useClean_ = addTool(*bar, QStringLiteral("textureUseClean"), tr("Use Clean"),
            tr("Queue the selected generated image without annotations."));
    useMarked_ = addTool(*bar, QStringLiteral("textureUseMarked"), tr("Use Marked"),
            tr("Queue a snapshot of the image with its current marks for the next message."));

    connect(attach_, &QAction::triggered, this, &TextureLabPane::browseReferences);
    connect(save_, &QAction::triggered, this, &TextureLabPane::saveTexture);
    connect(draw_, &QAction::toggled, this, [this](bool drawing) {
        canvas_->setDrawing(drawing && !busy_);
        if (drawing && !busy_) {
            canvas_->setFocus(Qt::ShortcutFocusReason);
        }
    });
    connect(undoMark_, &QAction::triggered, canvas_, &TextureCanvas::undoMark);
    connect(clearMarks_, &QAction::triggered, canvas_, &TextureCanvas::clearMarks);
    connect(useMarked_, &QAction::triggered, this, &TextureLabPane::useMarkedReference);
    connect(useClean_, &QAction::triggered, this, [this] {
        if (queueReference(images_->currentData().toString(), tr("%1 (clean)").arg(images_->currentText()), currentImage_)) {
            setStatus({});
        } else {
            setStatus(tr("The clean reference is no longer readable."));
        }
    });
    connect(removeReference_, &QAction::triggered, this, [this] {
        const QSignalBlocker block(references_);
        auto *item = references_->takeItem(references_->currentRow());
        if (item && item->data(Qt::UserRole).toString() == referencePath_) {
            restoreGeneratedImage();
        }
        delete item;
        setStatus({});
        updateActions();
    });

    return bar;
}

QWidget *TextureLabPane::buildConversation() {
    auto *panel = new QWidget(this);
    panel->setMinimumWidth(265);
    auto *column = new QVBoxLayout(panel);
    column->setContentsMargins(0, 0, 0, 0);
    auto *title = new QLabel(tr("Conversation"), panel);
    column->addWidget(title);

    conversation_ = new QTextBrowser(panel);
    conversation_->setObjectName(QStringLiteral("textureConversation"));
    conversation_->setToolTip(tr("Instructions and Codex replies from the current conversation."));
    title->setBuddy(conversation_);
    column->addWidget(conversation_, 1);

    references_ = new QListWidget(panel);
    references_->setObjectName(QStringLiteral("textureQueuedReferences"));
    references_->setAccessibleName(tr("References for next message"));
    references_->setToolTip(tr("Images queued for the next message. Select a reference to preview or annotate it."));
    references_->setIconSize(QSize(30, 30));
    references_->setMaximumHeight(104);
    references_->setMinimumHeight(44);
    referenceSection_ = authoringSection(references_, QStringLiteral("textureReferenceSection"), tr("Queued References"),
            tr("Show or hide the images included in the next message. Right-click a reference to remove it."), true);
    column->addWidget(referenceSection_, 0, Qt::AlignLeft);
    column->addWidget(references_);
    connect(references_, &QListWidget::currentItemChanged, this, [this](QListWidgetItem *item) {
        showReference(item);
        updateActions();
    });
    connect(references_, &QListWidget::itemClicked, this, &TextureLabPane::showReference);

    prompt_ = new QPlainTextEdit(panel);
    prompt_->setObjectName(QStringLiteral("texturePrompt"));
    prompt_->setAccessibleName(tr("Texture instructions"));
    prompt_->setPlaceholderText(tr("Describe the texture or the changes you want..."));
    prompt_->setToolTip(tr("Describe the material or revision. Ctrl+Enter sends the message with the queued images."));
    prompt_->setMinimumHeight(52);
    prompt_->setMaximumHeight(102);
    column->addWidget(prompt_);
    connect(prompt_, &QPlainTextEdit::textChanged, this, [this] { updateActions(); });

    auto *sendActions = new QHBoxLayout;
    sendActions->addStretch();
    cancel_ = toolButton(panel, QStringLiteral("textureCancel"), tr("Cancel"),
            tr("Stop the generation in progress."));
    send_ = toolButton(panel, QStringLiteral("textureSend"), tr("Send"),
            tr("Send your instructions and any queued references to Codex."));
    sendActions->addWidget(cancel_);
    sendActions->addWidget(send_);
    column->addLayout(sendActions);
    connect(send_, &QPushButton::clicked, this, &TextureLabPane::sendPrompt);
    connect(cancel_, &QPushButton::clicked, session_.get(), &CodexImageSession::cancel);
    auto *sendShortcut = new QShortcut(QKeySequence(QStringLiteral("Ctrl+Return")), panel);
    sendShortcut->setContext(Qt::WidgetWithChildrenShortcut);
    connect(sendShortcut, &QShortcut::activated, this, &TextureLabPane::sendPrompt);

    status_ = new QLabel(panel);
    status_->hide();
    status_->setObjectName(QStringLiteral("textureLabStatus"));
    status_->setTextFormat(Qt::PlainText);
    status_->setWordWrap(true);
    status_->setMaximumHeight(status_->fontMetrics().lineSpacing() * 3);
    status_->setTextInteractionFlags(Qt::TextSelectableByMouse);
    status_->setToolTip(tr("Status of the current request or file operation."));
    progress_ = new QProgressBar(panel);
    progress_->setObjectName(QStringLiteral("textureGenerationProgress"));
    progress_->setAccessibleName(tr("Texture generation in progress"));
    progress_->setToolTip(tr("Codex is generating the texture. Use Cancel to stop the request."));
    progress_->setRange(0, 0);
    progress_->setTextVisible(false);
    column->addWidget(progress_);
    column->addWidget(status_);
    return panel;
}

QWidget *TextureLabPane::buildPreview() {
    auto *panel = new QWidget(this);
    auto *column = new QVBoxLayout(panel);
    column->setContentsMargins(6, 0, 0, 0);
    auto *viewActions = new QHBoxLayout;

    images_ = new QComboBox(panel);
    images_->setObjectName(QStringLiteral("textureGeneratedImages"));
    images_->setAccessibleName(tr("Generated image"));
    images_->setIconSize(QSize(28, 28));
    images_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    images_->setMinimumContentsLength(10);
    images_->setPlaceholderText(tr("No generated image"));
    images_->setToolTip(tr("Select an earlier image to view, save or reuse as a reference. Changing the image clears unsent marks."));
    viewActions->addWidget(images_, 1);
    imageInfo_ = new QLabel(panel);
    imageInfo_->setToolTip(tr("Original image dimensions in pixels."));
    imageInfo_->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Fixed);
    imageInfo_->setAlignment(Qt::AlignRight | Qt::AlignVCenter);
    fit_ = toolButton(panel, QStringLiteral("textureFit"), tr("Fit"),
            tr("Recenter the image and restore its default zoom. You can also double-click the preview."));
    repeat_ = toolButton(panel, QStringLiteral("textureRepeatView"), tr("Repeat"),
            tr("Fill the canvas with repeats. The red outline marks the original tile and is excluded from all files."));
    repeat_->setCheckable(true);
    repeat_->setChecked(true);
    viewActions->addWidget(fit_);
    viewActions->addWidget(repeat_);
    column->addLayout(viewActions);

    canvas_ = new TextureCanvas(panel);
    canvas_->setObjectName(QStringLiteral("textureCanvas"));
    canvas_->setAccessibleName(tr("Texture viewport"));
    canvas_->setToolTip(tr("Use the wheel to zoom. Drag to pan or enable Marker to annotate a tile. Hold Space to pan while marking."));
    canvas_->setTiled(repeat_->isChecked());
    column->addWidget(canvas_->createChannelBar(panel));
    column->addWidget(canvas_, 1);
    column->addWidget(imageInfo_);
    connect(fit_, &QPushButton::clicked, canvas_, &TextureCanvas::fitImage);
    connect(repeat_, &QPushButton::toggled, canvas_, &TextureCanvas::setTiled);
    connect(images_, &QComboBox::currentIndexChanged, this, &TextureLabPane::showImage);

    connect(canvas_, &TextureCanvas::marksChanged, this, [this] { updateActions(); });
    return panel;
}

void TextureLabPane::browseReferences() {
    if (busy_) {
        return;
    }
    const QStringList paths = QFileDialog::getOpenFileNames(this, tr("Attach Image References"), projectRoot_,
            tr("Images (*.png *.jpg *.jpeg *.webp)"));
    if (paths.size() == 1) {
        attachReference(paths.first());
        return;
    }
    QStringList invalid;
    for (const QString &path : paths) {
        if (!queueReference(path, QFileInfo(path).fileName())) {
            invalid.append(QFileInfo(path).fileName());
        }
    }
    if (paths.size() > invalid.size()) {
        showReference(references_->currentItem());
    }
    if (!invalid.isEmpty()) {
        setStatus(tr("Could not read: %1").arg(invalid.join(QStringLiteral(", "))));
    } else if (!paths.isEmpty()) {
        setStatus({});
    }
}

void TextureLabPane::attachReference(const QString &path) {
    if (busy_) {
        return;
    }
    const QString localPath = path.startsWith(QStringLiteral("res://")) ?
            QDir(projectRoot_).absoluteFilePath(path.sliced(6)) : path;
    const bool alreadyVisible = !referencePath_.isEmpty() && QFileInfo(localPath) == QFileInfo(referencePath_);
    const QImage image = alreadyVisible ? currentImage_ : ProjectImageReader::read(localPath);
    if (!image.isNull() && queueReference(localPath, QFileInfo(localPath).fileName(), image)) {
        if (!alreadyVisible) {
            displayReference(references_->currentItem(), image);
        }
        setStatus({});
    } else {
        setStatus(tr("Could not read this image: %1").arg(QDir::toNativeSeparators(localPath)));
    }
}

bool TextureLabPane::queueReference(const QString &path, const QString &label, const QImage &loaded) {
    const QFileInfo file(path);
    const QString canonical = file.canonicalFilePath();
    if (canonical.isEmpty() || !file.isFile() || !file.isReadable()) {
        return false;
    }
    const QString mime = QMimeDatabase().mimeTypeForFile(canonical, QMimeDatabase::MatchContent).name();
    if (mime != QStringLiteral("image/png") && mime != QStringLiteral("image/jpeg") &&
            mime != QStringLiteral("image/webp")) {
        return false;
    }

    const QSignalBlocker block(references_);
    for (int row = 0; row < references_->count(); ++row) {
        auto *item = references_->item(row);
        if (QFileInfo(item->data(Qt::UserRole).toString()) == file) {
            references_->setCurrentItem(item);
            updateActions();
            return true;
        }
    }
    const QImage preview = loaded.isNull() ? ProjectImageReader::read(canonical, references_->iconSize()) :
            loaded.scaled(references_->iconSize(), Qt::KeepAspectRatio, Qt::SmoothTransformation);
    if (preview.isNull()) {
        return false;
    }
    auto *item = new QListWidgetItem(QIcon(QPixmap::fromImage(preview)), label, references_);
    item->setData(Qt::UserRole, canonical);
    item->setToolTip(QDir::toNativeSeparators(canonical));
    references_->setCurrentItem(item);
    updateActions();
    return true;
}

void TextureLabPane::useMarkedReference() {
    if (busy_ || !canvas_->hasMarks()) {
        return;
    }
    if (!markedReferences_) {
        markedReferences_ = std::make_unique<QTemporaryDir>();
    }
    if (!markedReferences_->isValid()) {
        setStatus(tr("Could not create a temporary folder for marked references."));
        return;
    }

    const int number = ++markedReferenceCount_;
    const QString path = markedReferences_->filePath(QStringLiteral("marked-%1.png").arg(number));
    QSaveFile file(path);
    const QImage snapshot = canvas_->annotatedImage();
    const QString label = referencePath_.isEmpty() ? images_->currentText() : referenceName_;
    if (!file.open(QIODevice::WriteOnly) || !snapshot.save(&file, "PNG") || !file.commit() ||
            !queueReference(path, tr("%1 (marked %2)").arg(label).arg(number), snapshot)) {
        setStatus(tr("Could not queue the marked image."));
        return;
    }
    setStatus({});
}

void TextureLabPane::sendPrompt() {
    const QString brief = prompt_->toPlainText().trimmed();
    if (brief.isEmpty() || busy_) {
        return;
    }

    QStringList paths;
    QStringList names;
    for (int row = 0; row < references_->count(); ++row) {
        const auto *item = references_->item(row);
        const QString path = item->data(Qt::UserRole).toString();
        if (!QFileInfo(path).isReadable()) {
            references_->setCurrentRow(row);
            setStatus(tr("This reference is no longer readable: %1").arg(item->text()));
            return;
        }
        paths.append(path);
        names.append(item->text());
    }

    const QStringList styleReferences = TextureAuthoring::styleReferences(brief);
    for (const QString &path : styleReferences) {
        const QFileInfo file(path);
        const QString canonical = file.canonicalFilePath();
        if (!canonical.isEmpty() && file.isReadable() && !paths.contains(canonical)) {
            paths.append(canonical);
            names.append(tr("%1 (style)").arg(file.fileName()));
        }
    }

    if (!session_->start(TextureAuthoring::preparePrompt(brief, seamless_->isChecked()), paths)) {
        return;
    }
    const QString message = names.isEmpty() ? brief : brief + tr("\nReferences: %1").arg(names.join(QStringLiteral(", ")));
    if (subject_.isEmpty()) {
        subject_ = brief.simplified().left(120);
        emit tabChanged();
    }
    sentReferences_.append(paths);
    appendMessage(tr("You"), message);
    prompt_->clear();
    references_->clear();
    updateActions();
}

void TextureLabPane::receiveImage(const QString &path) {
    const QFileInfo file(path);
    for (int i = 0; i < images_->count(); ++i) {
        if (QFileInfo(images_->itemData(i).toString()) == file) {
            images_->setCurrentIndex(i);
            return;
        }
    }

    // Decode the original once. The same image supplies the canvas, export and thumbnail.
    QImage original = ProjectImageReader::read(path);
    if (original.isNull()) {
        setStatus(tr("The generated image could not be opened."));
        return;
    }
    const QImage preview = original.scaled(images_->iconSize(), Qt::KeepAspectRatio, Qt::SmoothTransformation);
    const QString label = tr("Image %1").arg(images_->count() + 1);
    {
        const QSignalBlocker block(images_);
        images_->addItem(QIcon(QPixmap::fromImage(preview)), label, path);
        images_->setCurrentIndex(images_->count() - 1);
    }
    setStatus({});
    displayGeneratedImage(images_->currentIndex(), original);
    emit tabChanged();
}

void TextureLabPane::showImage(int index) {
    displayGeneratedImage(index, index < 0 ? QImage() : ProjectImageReader::read(images_->itemData(index).toString()));
}

void TextureLabPane::displayGeneratedImage(int index, const QImage &image) {
    referencePath_.clear();
    referenceName_.clear();
    if (index >= 0) {
        lastGeneratedIndex_ = index;
    }
    currentImage_ = image;
    imageInfo_->setToolTip(tr("Original image dimensions in pixels."));
    draw_->setChecked(false);
    canvas_->setImage(currentImage_);
    imageInfo_->setText(currentImage_.isNull() ? QString() :
            tr("%1 × %2 px").arg(currentImage_.width()).arg(currentImage_.height()));
    if (currentImage_.isNull() && index >= 0) {
        setStatus(tr("The selected image could not be opened."));
    }
    updateActions();
}

void TextureLabPane::showReference(QListWidgetItem *item) {
    if (busy_ || !item) {
        return;
    }
    const QString path = item->data(Qt::UserRole).toString();
    if (path == referencePath_) {
        return;
    }
    const QImage image = ProjectImageReader::read(path);
    if (image.isNull()) {
        setStatus(tr("The selected reference could not be opened."));
        return;
    }

    displayReference(item, image);
}

void TextureLabPane::displayReference(QListWidgetItem *item, const QImage &image) {
    referencePath_ = item->data(Qt::UserRole).toString();
    referenceName_ = item->text();
    const QSignalBlocker block(images_);
    images_->setCurrentIndex(-1);
    draw_->setChecked(false);
    currentImage_ = image;
    canvas_->setImage(currentImage_);
    imageInfo_->setText(tr("Reference · %1 × %2 px").arg(image.width()).arg(image.height()));
    imageInfo_->setToolTip(referenceName_);
    updateActions();
}

void TextureLabPane::restoreGeneratedImage() {
    if (lastGeneratedIndex_ >= 0) {
        images_->setCurrentIndex(lastGeneratedIndex_);
    } else {
        showImage(-1);
    }
}

void TextureLabPane::saveTexture() {
    const QImage original = currentImage_;
    if (busy_ || original.isNull() || !referencePath_.isEmpty()) {
        return;
    }
    const QString directory = TextureAuthoring::textureOutputDirectory(projectRoot_);
    if (directory.isEmpty() || !ensureProjectFolder(projectRoot_, directory)) {
        setStatus(tr("Could not open the project texture folder."));
        return;
    }

    QFileDialog picker(this, tr("Save Texture"), directory, tr("PNG image (*.png)"));
    picker.setAcceptMode(QFileDialog::AcceptSave);
    picker.setDefaultSuffix(QStringLiteral("png"));
    picker.selectFile(QStringLiteral("texture.png"));
    if (picker.exec() != QDialog::Accepted || picker.selectedFiles().isEmpty()) {
        return;
    }
    const QString path = picker.selectedFiles().first();
    const QFileInfo destination(path);
    if (!isInProject(projectRoot_, destination.absolutePath()) || destination.isSymLink()) {
        setStatus(tr("Choose a destination inside the project."));
        return;
    }
    if (destination.suffix().compare(QStringLiteral("png"), Qt::CaseInsensitive) != 0) {
        setStatus(tr("Use the .png extension to save this texture."));
        return;
    }
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly) || !original.save(&file, "PNG") || !file.commit()) {
        setStatus(tr("Could not save the PNG: %1").arg(file.errorString()));
        return;
    }
    setStatus(tr("Saved %1.").arg(QDir::toNativeSeparators(QDir(projectRoot_).relativeFilePath(path))));
    emit textureSaved(destination.absoluteFilePath());
}

void TextureLabPane::appendMessage(const QString &speaker, const QString &message) {
    if (message.trimmed().isEmpty()) {
        return;
    }
    QTextCursor cursor = conversation_->textCursor();
    cursor.movePosition(QTextCursor::End);
    if (!conversation_->document()->isEmpty()) {
        cursor.insertBlock();
        cursor.insertBlock();
    }
    QTextCharFormat author;
    author.setFontWeight(QFont::Bold);
    cursor.insertText(speaker, author);
    cursor.insertBlock();
    cursor.insertText(message, QTextCharFormat());
    conversation_->setTextCursor(cursor);
    conversation_->ensureCursorVisible();
}

void TextureLabPane::setStatus(const QString &message) {
    status_->setText(message);
    status_->setToolTip(message);
    status_->setVisible(!message.isEmpty());
}

void TextureLabPane::updateActions() {
    const bool editing = !busy_;
    send_->setEnabled(editing && !prompt_->toPlainText().trimmed().isEmpty());
    cancel_->setEnabled(busy_);
    progress_->setVisible(busy_);

    prompt_->setEnabled(editing);
    const int count = references_->count();
    if (count && referenceSection_->isHidden()) {
        referenceSection_->setChecked(true);
    }
    referenceSection_->setVisible(count > 0);
    referenceSection_->setText(tr("Queued References (%1)").arg(count));
    references_->setVisible(count > 0 && referenceSection_->isChecked());
    references_->setEnabled(editing);
    images_->setEnabled(editing && images_->count() > 0);
    attach_->setEnabled(editing);
    seamless_->setEnabled(editing);
    removeReference_->setVisible(count > 0);
    removeReference_->setEnabled(editing && references_->currentRow() >= 0);

    const bool hasImage = !currentImage_.isNull();
    const bool canMark = editing && hasImage;
    const bool hasEditableMarks = canMark && canvas_->hasMarks();
    canvas_->setEditingEnabled(editing);
    canvas_->setDrawing(canMark && draw_->isChecked());
    fit_->setEnabled(hasImage);
    repeat_->setEnabled(hasImage);
    draw_->setEnabled(canMark);
    undoMark_->setEnabled(hasEditableMarks);
    clearMarks_->setEnabled(hasEditableMarks);
    useMarked_->setEnabled(hasEditableMarks);
    const bool generatedImage = canMark && referencePath_.isEmpty();
    useClean_->setEnabled(generatedImage);
    save_->setEnabled(generatedImage);
}

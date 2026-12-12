#include "TextureLabDialog.h"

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
#include <QMenu>
#include <QMenuBar>
#include <QMimeDatabase>
#include <QPlainTextEdit>
#include <QPixmap>
#include <QProgressBar>
#include <QPushButton>
#include <QSaveFile>
#include <QShortcut>
#include <QSignalBlocker>
#include <QSplitter>
#include <QTemporaryDir>
#include <QTextBrowser>
#include <QTextCursor>
#include <QVBoxLayout>

namespace {

QPushButton *toolButton(QWidget *parent, const QString &name, const QString &label, const QString &tip) {
    auto *button = new QPushButton(label, parent);
    button->setObjectName(name);
    button->setToolTip(tip);
    button->setAutoDefault(false);
    return button;
}

QAction *menuAction(QMenu &menu, const QString &name, const QString &label, const QString &tip) {
    auto *action = menu.addAction(label);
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

TextureLabDialog::TextureLabDialog(const QString &projectRoot, QWidget *parent) :
        QDialog(parent), projectRoot_(projectRoot), session_(std::make_unique<CodexImageSession>(projectRoot_, this)) {
    setObjectName(QStringLiteral("textureLab"));
    setWindowTitle(tr("Texture Lab"));
    resize(1120, 720);

    auto *layout = new QVBoxLayout(this);
    auto *splitter = new QSplitter(Qt::Horizontal, this);
    splitter->setChildrenCollapsible(false);
    splitter->addWidget(buildConversation());
    splitter->addWidget(buildPreview());
    splitter->setStretchFactor(1, 1);
    splitter->setSizes({362, 738});
    layout->addWidget(splitter, 1);
    layout->setMenuBar(buildMenu());

    connect(session_.get(), &CodexImageSession::assistantText, this, [this](const QString &message) {
        appendMessage(tr("Codex"), message);
    });
    connect(session_.get(), &CodexImageSession::imageReady, this, &TextureLabDialog::receiveImage);
    connect(session_.get(), &CodexImageSession::statusChanged, this, &TextureLabDialog::setStatus);
    connect(session_.get(), &CodexImageSession::failed, this, [this](const QString &message) {
        setStatus(message);
        appendMessage(tr("Generation failed"), message);
    });
    connect(session_.get(), &CodexImageSession::busyChanged, this, [this](bool busy) {
        busy_ = busy;
        updateActions();
    });
    updateActions();
    prompt_->setFocus();
}

TextureLabDialog::~TextureLabDialog() {
    session_->disconnect(this);
    session_.reset();
}

QMenuBar *TextureLabDialog::buildMenu() {
    auto *bar = new QMenuBar(this);
    auto *file = bar->addMenu(tr("&File"));
    auto *edit = bar->addMenu(tr("&Edit"));
    auto *view = bar->addMenu(tr("&View"));
    for (auto *menu : {file, edit, view}) {
        menu->setToolTipsVisible(true);
    }

    newConversation_ = menuAction(*file, QStringLiteral("textureNewConversation"), tr("&New Conversation"),
            tr("Start a fresh Codex conversation and clear the draft and queued references. Generated images stay in the image list."));
    attach_ = menuAction(*file, QStringLiteral("textureAttach"), tr("&Attach References..."),
            tr("Queue one or more PNG, JPEG or WebP images for the next message."));
    save_ = menuAction(*file, QStringLiteral("textureSave"), tr("&Save Texture..."),
            tr("Save the original generated image as a PNG in the project. Annotations are excluded."));
    file->addSeparator();
    auto *close = menuAction(*file, QStringLiteral("textureClose"), tr("&Close"),
            tr("Close the Texture Lab. Any running request is canceled."));
    connect(newConversation_, &QAction::triggered, this, &TextureLabDialog::newConversation);
    connect(attach_, &QAction::triggered, this, &TextureLabDialog::browseReferences);
    connect(save_, &QAction::triggered, this, &TextureLabDialog::saveTexture);
    connect(close, &QAction::triggered, this, &TextureLabDialog::close);

    editArtDirection_ = menuAction(*edit, QStringLiteral("textureEditArtDirection"), tr("Edit &Art Direction"),
            tr("Open the art direction skill in Visual Studio Code. Saved edits will be used in the next request."));
    seamless_ = menuAction(*edit, QStringLiteral("textureRequestSeamless"), tr("&Seamless Generation"),
            tr("Ask Codex to produce a texture whose opposite edges match. The repeat preview is controlled separately."));
    seamless_->setCheckable(true);
    seamless_->setChecked(true);
    edit->addSeparator();

    draw_ = menuAction(*edit, QStringLiteral("textureDraw"), tr("&Marker"),
            tr("Draw annotations over the center tile. Marks are separate from the generated image."));
    draw_->setCheckable(true);
    undoMark_ = menuAction(*edit, QStringLiteral("textureUndoMark"), tr("&Undo Mark"),
            tr("Remove the last annotation stroke."));
    clearMarks_ = menuAction(*edit, QStringLiteral("textureClearMarks"), tr("&Clear Marks"),
            tr("Remove all annotations from the current view."));
    edit->addSeparator();
    useClean_ = menuAction(*edit, QStringLiteral("textureUseClean"), tr("Use Clean &Reference"),
            tr("Queue the selected generated image without annotations."));
    useMarked_ = menuAction(*edit, QStringLiteral("textureUseMarked"), tr("Use Mar&ked Reference"),
            tr("Queue a snapshot of the image with its current marks for the next message."));
    removeReference_ = menuAction(*edit, QStringLiteral("textureRemoveReference"), tr("Remove Queued Re&ference"),
            tr("Remove the selected image from the next message."));
    references_->addAction(removeReference_);
    references_->setContextMenuPolicy(Qt::ActionsContextMenu);

    connect(editArtDirection_, &QAction::triggered, this, [this] {
        QString error;
        if (TextureAuthoring::openStyleInCode(&error)) {
            setStatus(tr("Art direction opened in Visual Studio Code."));
        } else {
            setStatus(error.isEmpty() ? tr("Could not open the art direction skill in Visual Studio Code.") : error);
        }
    });
    connect(draw_, &QAction::toggled, this, [this](bool drawing) {
        canvas_->setDrawing(drawing && !busy_);
        if (drawing && !busy_) {
            canvas_->setFocus(Qt::ShortcutFocusReason);
        }
    });
    connect(undoMark_, &QAction::triggered, canvas_, &TextureCanvas::undoMark);
    connect(clearMarks_, &QAction::triggered, canvas_, &TextureCanvas::clearMarks);
    connect(useMarked_, &QAction::triggered, this, &TextureLabDialog::useMarkedReference);
    connect(useClean_, &QAction::triggered, this, [this] {
        if (queueReference(images_->currentData().toString(), tr("%1 (clean)").arg(images_->currentText()))) {
            setStatus(tr("Clean reference queued."));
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
        updateActions();
    });

    fit_ = menuAction(*view, QStringLiteral("textureFit"), tr("&Fit Image"),
            tr("Fit the current image or repeated tiles inside the viewport."));
    auto *tiled = menuAction(*view, QStringLiteral("textureRepeatView"), tr("&Repeat 3 × 3"),
            tr("Repeat the image in a 3 × 3 grid to inspect seams. This changes only the preview."));
    tiled->setCheckable(true);
    tiled->setChecked(true);
    connect(fit_, &QAction::triggered, canvas_, &TextureCanvas::fitImage);
    connect(tiled, &QAction::toggled, canvas_, &TextureCanvas::setTiled);
    return bar;
}

QWidget *TextureLabDialog::buildConversation() {
    auto *panel = new QWidget(this);
    panel->setMinimumWidth(300);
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
    references_->setMaximumHeight(112);
    column->addWidget(references_);
    connect(references_, &QListWidget::currentItemChanged, this, [this](QListWidgetItem *item) {
        showReference(item);
        updateActions();
    });
    connect(references_, &QListWidget::itemClicked, this, &TextureLabDialog::showReference);

    prompt_ = new QPlainTextEdit(panel);
    prompt_->setObjectName(QStringLiteral("texturePrompt"));
    prompt_->setAccessibleName(tr("Texture instructions"));
    prompt_->setPlaceholderText(tr("Describe the texture or the changes you want..."));
    prompt_->setToolTip(tr("Describe the material or revision. Ctrl+Enter sends the message with the queued images."));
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
    connect(send_, &QPushButton::clicked, this, &TextureLabDialog::sendPrompt);
    connect(cancel_, &QPushButton::clicked, session_.get(), &CodexImageSession::cancel);
    auto *sendShortcut = new QShortcut(QKeySequence(QStringLiteral("Ctrl+Return")), panel);
    sendShortcut->setContext(Qt::WidgetWithChildrenShortcut);
    connect(sendShortcut, &QShortcut::activated, this, &TextureLabDialog::sendPrompt);

    status_ = new QLabel(tr("Ready"), panel);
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

QWidget *TextureLabDialog::buildPreview() {
    auto *panel = new QWidget(this);
    auto *column = new QVBoxLayout(panel);
    column->setContentsMargins(6, 0, 0, 0);
    auto *viewActions = new QHBoxLayout;

    images_ = new QComboBox(panel);
    images_->setObjectName(QStringLiteral("textureGeneratedImages"));
    images_->setAccessibleName(tr("Generated image"));
    images_->setIconSize(QSize(28, 28));
    images_->setPlaceholderText(tr("No generated image"));
    images_->setToolTip(tr("Select an earlier image to view, save or reuse as a reference. Changing the image clears unsent marks."));
    viewActions->addWidget(images_, 1);
    imageInfo_ = new QLabel(panel);
    imageInfo_->setToolTip(tr("Original image dimensions in pixels."));
    viewActions->addWidget(imageInfo_);
    column->addLayout(viewActions);

    canvas_ = new TextureCanvas(panel);
    canvas_->setObjectName(QStringLiteral("textureCanvas"));
    canvas_->setAccessibleName(tr("Texture viewport"));
    canvas_->setToolTip(tr("Use the wheel to zoom. Drag to pan, or enable Mark to draw on the center tile."));
    canvas_->setTiled(true);
    column->addWidget(canvas_, 1);
    connect(images_, &QComboBox::currentIndexChanged, this, &TextureLabDialog::showImage);

    connect(canvas_, &TextureCanvas::marksChanged, this, [this] { updateActions(); });
    return panel;
}

void TextureLabDialog::browseReferences() {
    if (busy_) {
        return;
    }
    const QStringList paths = QFileDialog::getOpenFileNames(this, tr("Attach Image References"), projectRoot_,
            tr("Images (*.png *.jpg *.jpeg *.webp)"));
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
        setStatus(tr("References queued."));
    }
}

void TextureLabDialog::attachReference(const QString &path) {
    if (busy_) {
        return;
    }
    const QString localPath = path.startsWith(QStringLiteral("res://")) ?
            QDir(projectRoot_).absoluteFilePath(path.sliced(6)) : path;
    if (queueReference(localPath, QFileInfo(localPath).fileName())) {
        showReference(references_->currentItem());
        setStatus(tr("Reference queued."));
    } else {
        setStatus(tr("Could not read this image: %1").arg(QDir::toNativeSeparators(localPath)));
    }
}

bool TextureLabDialog::queueReference(const QString &path, const QString &label) {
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
        if (item->data(Qt::UserRole).toString() == canonical) {
            references_->setCurrentItem(item);
            updateActions();
            return true;
        }
    }
    const QImage preview = ProjectImageReader::read(canonical, references_->iconSize());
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

void TextureLabDialog::useMarkedReference() {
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
            !queueReference(path, tr("%1 (marked %2)").arg(label).arg(number))) {
        setStatus(tr("Could not queue the marked image."));
        return;
    }
    setStatus(tr("Marked reference queued."));
}

void TextureLabDialog::sendPrompt() {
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
    appendMessage(tr("You"), message);
    prompt_->clear();
    references_->clear();
    updateActions();
}

void TextureLabDialog::newConversation() {
    if (busy_) {
        return;
    }
    session_->reset();
    conversation_->clear();
    prompt_->clear();
    references_->clear();
    if (!referencePath_.isEmpty()) {
        restoreGeneratedImage();
    }
    setStatus(tr("New conversation ready."));
    updateActions();
    prompt_->setFocus();
}

void TextureLabDialog::receiveImage(const QString &path) {
    const int previous = images_->findData(path);
    if (previous >= 0) {
        images_->setCurrentIndex(previous);
        return;
    }
    const QImage preview = ProjectImageReader::read(path, images_->iconSize());
    if (preview.isNull()) {
        setStatus(tr("The generated image could not be opened."));
        return;
    }
    const QString label = tr("Image %1").arg(images_->count() + 1);
    images_->addItem(QIcon(QPixmap::fromImage(preview)), label, path);
    images_->setCurrentIndex(images_->count() - 1);
    appendMessage(tr("Image ready"), label);
}

void TextureLabDialog::showImage(int index) {
    referencePath_.clear();
    referenceName_.clear();
    if (index >= 0) {
        lastGeneratedIndex_ = index;
    }
    currentImage_ = ProjectImageReader::read(images_->itemData(index).toString());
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

void TextureLabDialog::showReference(QListWidgetItem *item) {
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

    referencePath_ = path;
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

void TextureLabDialog::restoreGeneratedImage() {
    if (lastGeneratedIndex_ >= 0) {
        images_->setCurrentIndex(lastGeneratedIndex_);
    } else {
        showImage(-1);
    }
}

void TextureLabDialog::saveTexture() {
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

void TextureLabDialog::appendMessage(const QString &speaker, const QString &message) {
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

void TextureLabDialog::setStatus(const QString &message) {
    status_->setText(message);
    status_->setToolTip(message);
}

void TextureLabDialog::updateActions() {
    const bool editing = !busy_;
    send_->setEnabled(editing && !prompt_->toPlainText().trimmed().isEmpty());
    cancel_->setEnabled(busy_);
    progress_->setVisible(busy_);

    prompt_->setEnabled(editing);
    references_->setVisible(references_->count() > 0);
    references_->setEnabled(editing);
    images_->setEnabled(editing && images_->count() > 0);
    attach_->setEnabled(editing);
    newConversation_->setEnabled(editing);
    editArtDirection_->setEnabled(editing);
    seamless_->setEnabled(editing);
    removeReference_->setEnabled(editing && references_->currentRow() >= 0);

    const bool hasImage = !currentImage_.isNull();
    const bool canMark = editing && hasImage;
    const bool hasEditableMarks = canMark && canvas_->hasMarks();
    canvas_->setEditingEnabled(editing);
    canvas_->setDrawing(canMark && draw_->isChecked());
    fit_->setEnabled(hasImage);
    draw_->setEnabled(canMark);
    undoMark_->setEnabled(hasEditableMarks);
    clearMarks_->setEnabled(hasEditableMarks);
    useMarked_->setEnabled(hasEditableMarks);
    const bool generatedImage = canMark && referencePath_.isEmpty();
    useClean_->setEnabled(generatedImage);
    save_->setEnabled(generatedImage);
}

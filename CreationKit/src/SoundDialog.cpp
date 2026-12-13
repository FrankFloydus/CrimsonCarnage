#include "SoundDialog.h"
#include "EnvironmentForm.h"

#include "AssetReferenceDrop.h"
#include "AudioPreview.h"
#include "AudioKnob.h"
#include "SoundAssetPicker.h"

#include <QComboBox>
#include <QDialogButtonBox>
#include <QDir>
#include <QDragEnterEvent>
#include <QDragMoveEvent>
#include <QDropEvent>
#include <QFileInfo>
#include <QFormLayout>
#include <QGridLayout>
#include <QGroupBox>
#include <QHeaderView>
#include <QHBoxLayout>
#include <QJsonArray>
#include <QLabel>
#include <QLineEdit>
#include <QMessageBox>
#include <QMimeData>
#include <QPushButton>
#include <QRegularExpression>
#include <QSignalBlocker>
#include <QTableWidget>
#include <QUrl>
#include <QVBoxLayout>

namespace {

QLabel *fieldLabel(const QString &text, QWidget &field, QWidget *parent) {
    auto *label = new QLabel(text, parent);
    label->setBuddy(&field);
    label->setToolTip(field.toolTip());
    return label;
}

QString suggestFileName(const QString &name) {
    static const QRegularExpression marks(QStringLiteral("\\p{M}"));
    static const QRegularExpression separators(QStringLiteral("[^a-z0-9]+"));
    static const QRegularExpression edgeSeparators(QStringLiteral("^_|_$"));
    QString fileName = name.normalized(QString::NormalizationForm_D).toLower();
    fileName.remove(marks);
    fileName.replace(separators, QStringLiteral("_"));
    fileName.remove(edgeSeparators);
    return fileName;
}

} // namespace

SoundDialog::SoundDialog(QJsonObject data, const QMap<QString, QString> &clips, bool creating, QWidget *parent)
    : QDialog(parent), clips_(clips) {
    setObjectName(QStringLiteral("soundDialog"));
    setWindowTitle(creating ? tr("New Sound Set") : tr("Edit Sound Set"));
    setAcceptDrops(true);
    resize(710, 490);

    auto *layout = new QVBoxLayout(this);
    layout->setContentsMargins(9, 9, 9, 9);
    layout->setSpacing(5);
    auto *form = new QFormLayout;
    form->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    layout->addLayout(form);

    name_ = new QLineEdit(data.value(QStringLiteral("name")).toString(), this);
    name_->setObjectName(QStringLiteral("soundName"));
    name_->setAcceptDrops(false);
    name_->setToolTip(tr("Display name used in the Sound Sets list and audio pickers."));
    form->addRow(fieldLabel(tr("&Name"), *name_, this), name_);
    if (creating) {
        fileName_ = new QLineEdit(suggestFileName(name_->text()), this);
        fileName_->setObjectName(QStringLiteral("soundFileName"));
        fileName_->setAcceptDrops(false);
        fileName_->setToolTip(tr("Base name for the .tres file. Use lowercase letters, digits, underscores, or hyphens."));
        form->addRow(fieldLabel(tr("&File name"), *fileName_, this), fileName_);
        connect(name_, &QLineEdit::textChanged, this, [this](const QString &name) {
            if (!fileName_->isReadOnly() && !fileName_->isModified()) {
                fileName_->setText(suggestFileName(name));
            }
        });
    }

    auto *section = new EnvironmentSection(tr("Playback"), this);
    auto *playback = section->content;
    auto *playbackFields = new QGridLayout(playback);
    playbackFields->setContentsMargins(6, 0, 6, 4);
    playbackFields->setVerticalSpacing(3);
    playbackFields->setColumnStretch(0, 2);
    playbackFields->setColumnStretch(1, 1);
    playbackFields->setColumnStretch(2, 1);
    layout->addWidget(section);

    mode_ = new QComboBox(playback);
    mode_->setObjectName(QStringLiteral("soundPlaybackMode"));
    mode_->addItems({ tr("Random, avoid repeats"), tr("Random"), tr("Sequential") });
    mode_->setCurrentIndex(data.value(QStringLiteral("playback_mode")).toInt());
    mode_->setToolTip(tr("How the next clip is selected each time this Sound Set plays."));
    mode_->setItemData(0, tr("Choose by relative weight and avoid replaying the previous clip when another is available."), Qt::ToolTipRole);
    mode_->setItemData(1, tr("Choose by relative weight, including the clip played last time."), Qt::ToolTipRole);
    mode_->setItemData(2, tr("Play clips in table order, returning to the first after the last."), Qt::ToolTipRole);
    playbackFields->addWidget(fieldLabel(tr("&Mode"), *mode_, playback), 0, 0);
    playbackFields->addWidget(mode_, 1, 0);

    pitch_ = new AudioKnob(tr("Pitch variation"), 0.0, 120.0, 0.1, 2, tr(" st"), playback);
    pitch_->setObjectName(QStringLiteral("soundPitch"));
    pitch_->setDialRange(0.0, 24.0);
    pitch_->setValue(data.value(QStringLiteral("random_pitch_semitones")).toDouble());
    pitch_->setToolTip(tr("Maximum pitch change in semitones above or below the clip's original pitch. Zero keeps the original pitch."));
    playbackFields->addWidget(pitch_, 0, 1, 2, 1);

    volume_ = new AudioKnob(tr("Gain variation"), 0.0, 40.0, 0.1, 2, tr(" dB"), playback);
    volume_->setObjectName(QStringLiteral("soundVolume"));
    volume_->setDialRange(0.0, 24.0);
    volume_->setValue(data.value(QStringLiteral("random_volume_offset_db")).toDouble());
    volume_->setToolTip(tr("Maximum random gain change in decibels in either direction. Zero keeps the original volume."));
    playbackFields->addWidget(volume_, 0, 2, 2, 1);

    auto *clipsLabel = new QLabel(tr("&Audio clips"), this);
    table_ = new EnvironmentTable(this, 134, [](const QTableWidget &table, int row, int column) -> QVariant {
        if (column == 1) {
            return static_cast<AudioKnob *>(table.cellWidget(row, 1))->value();
        }
        return table.item(row, 0)->text();
    });
    table_->setObjectName(QStringLiteral("soundClips"));
    table_->setToolTip(tr("Edit the clips this Sound Set can play. Drop a Sound Clip from the Object Window or an imported project WAV, OGG, or MP3 file."));
    table_->setHorizontalHeaderLabels({tr("Clip"), tr("Weight")});
    table_->horizontalHeaderItem(0)->setToolTip(tr("Imported project audio. Double-click a clip to choose a replacement."));
    table_->horizontalHeaderItem(1)->setToolTip(tr("Relative chance in Random modes. Zero excludes that clip. Sequential mode ignores weights."));
    table_->horizontalHeader()->setToolTip(tr("Click a heading to sort the view. A third click restores playback order. Drag a divider to resize."));
    table_->verticalHeader()->setDefaultSectionSize(34);
    table_->setAlternatingRowColors(true);
    table_->setSelectionBehavior(QAbstractItemView::SelectRows);
    table_->setSelectionMode(QAbstractItemView::SingleSelection);
    table_->setAcceptDrops(false);
    table_->viewport()->setAcceptDrops(false);
    clipsLabel->setBuddy(table_);
    clipsLabel->setToolTip(tr("Sound Descriptors add spatial and mixer settings when the set is used in the world."));
    auto *clipHeader = new QHBoxLayout;
    clipHeader->addWidget(clipsLabel);
    clipHeader->addStretch();
    auto *restore = new QToolButton(this);
    restore->setText(tr("Playback order"));
    restore->setToolTip(tr("Return to the saved clip sequence without changing any weights."));
    restore->hide();
    connect(restore, &QToolButton::clicked, this, [this] { static_cast<EnvironmentTable *>(table_)->restoreOrder(); });
    connect(table_->horizontalHeader(), &QHeaderView::sortIndicatorChanged, restore, [restore](int column) {
        restore->setVisible(column >= 0);
    });
    clipHeader->addWidget(restore);
    layout->addLayout(clipHeader);
    layout->addWidget(table_, 1);

    auto *rowButtons = new QHBoxLayout;
    auto *add = new QPushButton(tr("&Add Clip..."), this);
    replace_ = new QPushButton(tr("Re&place Clip..."), this);
    remove_ = new QPushButton(tr("&Remove Clip"), this);
    up_ = new QPushButton(tr("Move &Up"), this);
    down_ = new QPushButton(tr("Move &Down"), this);
    add->setObjectName(QStringLiteral("soundAddClip"));
    replace_->setObjectName(QStringLiteral("soundReplaceClip"));
    remove_->setObjectName(QStringLiteral("soundRemoveClip"));
    up_->setObjectName(QStringLiteral("soundMoveUp"));
    down_->setObjectName(QStringLiteral("soundMoveDown"));
    add->setToolTip(tr("Search for an imported audio clip to add to this Sound Set."));
    replace_->setToolTip(tr("Choose a different source clip for the selected row while keeping its weight."));
    remove_->setToolTip(tr("Remove the highlighted row from this Sound Set."));
    up_->setToolTip(tr("Move the selected clip earlier in the playback sequence."));
    down_->setToolTip(tr("Move the selected clip later in the playback sequence."));
    for (QPushButton *button : {add, replace_, remove_, up_, down_}) {
        button->setAutoDefault(false);
        rowButtons->addWidget(button);
    }
    rowButtons->addStretch();
    layout->addLayout(rowButtons);
    previewLayout_ = new QVBoxLayout;
    layout->addLayout(previewLayout_);
    connect(add, &QPushButton::clicked, this, [this] {
        const QString path = chooseClip();
        if (!path.isEmpty()) {
            addClips({path});
            table_->setFocus();
        }
    });
    connect(replace_, &QPushButton::clicked, this, [this] { replaceClip(table_->currentRow()); });
    connect(table_, &QTableWidget::cellDoubleClicked, this, [this](int row, int column) {
        if (column == 0) {
            replaceClip(row);
        }
    });
    connect(remove_, &QPushButton::clicked, this, [this] {
        if (table_->currentRow() >= 0) {
            table_->removeRow(table_->currentRow());
        }
        updateRows();
    });
    connect(up_, &QPushButton::clicked, this, [this] { moveRow(-1); });
    connect(down_, &QPushButton::clicked, this, [this] { moveRow(1); });
    connect(table_, &QTableWidget::currentCellChanged, this, &SoundDialog::updateRows);
    connect(mode_, &QComboBox::currentIndexChanged, this, &SoundDialog::updateRows);
    for (const QJsonValue &entry : data.value(QStringLiteral("streams")).toArray()) {
        addRow(entry.toObject());
    }
    updateRows();

    auto *buttons = new QDialogButtonBox(QDialogButtonBox::Save | QDialogButtonBox::Reset | QDialogButtonBox::Close, this);
    buttons->button(QDialogButtonBox::Save)->setObjectName(QStringLiteral("soundSave"));
    buttons->button(QDialogButtonBox::Save)->setToolTip(tr("Validate and save this native Godot audio resource."));
    auto *reset = buttons->button(QDialogButtonBox::Reset);
    reset->setText(tr("Reset Defaults"));
    reset->setObjectName(QStringLiteral("soundResetDefaults"));
    reset->setToolTip(tr("Restore the default playback settings and clear the clip list in this draft."));
    reset->setAutoDefault(false);
    buttons->button(QDialogButtonBox::Close)->setToolTip(tr("Close the editor and discard any changes made since the last save."));
    layout->addWidget(buttons);
    connect(buttons, &QDialogButtonBox::accepted, this, &SoundDialog::accept);
    connect(buttons, &QDialogButtonBox::rejected, this, &QDialog::reject);
    connect(reset, &QPushButton::clicked, this, [this] {
        if (resetRequested) {
            resetRequested();
        }
    });
    name_->setFocus();
}

void SoundDialog::addRow(const QJsonObject &entry, int row) {
    if (row < 0) {
        row = table_->rowCount();
    }
    table_->insertRow(row);
    auto *clip = new QTableWidgetItem;
    clip->setFlags(clip->flags() & ~Qt::ItemIsEditable);
    setClipPath(*clip, entry.value(QStringLiteral("path")).toString());
    table_->setItem(row, 0, clip);

    auto *weight = new AudioKnob({}, 0.0, 3.402823466e38, 0.1, 2, {}, table_);
    weight->setDialRange(0.0, 10.0);
    weight->setValue(entry.value(QStringLiteral("weight")).toDouble(1.0));
    weight->setObjectName(QStringLiteral("soundClipWeight"));
    weight->setToolTip(tr("Relative probability in Random modes. Zero excludes this clip."));
    table_->setCellWidget(row, 1, weight);
}

QString SoundDialog::chooseClip(const QString &initialPath) {
    if (!picker_) {
        picker_ = new SoundAssetPicker(clips_, QStringLiteral("soundClip"), tr("Choose Audio Clip"), this);
    }
    return picker_->choosePath(initialPath);
}

void SoundDialog::replaceClip(int row) {
    auto *item = table_->item(row, 0);
    if (!item) {
        return;
    }
    const QString replacement = chooseClip(item->data(Qt::UserRole).toString());
    if (!replacement.isEmpty()) {
        setClipPath(*item, replacement);
        table_->selectRow(row);
        updateRows();
    }
}

void SoundDialog::setClipPath(QTableWidgetItem &item, const QString &path) {
    const QString label = clips_.value(path, path);
    item.setText(label.isEmpty() ? path : label);
    item.setData(Qt::UserRole, path);
    item.setToolTip(path + u'\n' + tr("Double-click to replace this clip."));
}

QJsonObject SoundDialog::rowData(int row) const {
    const auto *clip = table_->item(row, 0);
    const auto *weight = qobject_cast<AudioKnob *>(table_->cellWidget(row, 1));
    return {{QStringLiteral("path"), clip->data(Qt::UserRole).toString()},
            {QStringLiteral("weight"), weight->value()}};
}

void SoundDialog::moveRow(int direction) {
    static_cast<EnvironmentTable *>(table_)->restoreOrder();
    const int source = table_->currentRow();
    const int target = source + direction;
    if (source < 0 || target < 0 || target >= table_->rowCount()) {
        return;
    }
    const QJsonObject entry = rowData(source);
    table_->removeRow(source);
    addRow(entry, target);
    table_->selectRow(target);
    updateRows();
}

void SoundDialog::updateRows() {
    const int current = table_->currentRow();
    const bool sequential = mode_->currentIndex() == 2;
    auto *view = static_cast<EnvironmentTable *>(table_);
    if (sequential && table_->horizontalHeader()->sortIndicatorSection() == 1) {
        view->restoreOrder();
    }
    table_->setColumnHidden(1, sequential);
    view->fitColumns();
    const auto *clip = table_->item(current, 0);
    replace_->setEnabled(clip != nullptr);
    remove_->setEnabled(clip != nullptr);
    up_->setEnabled(current > 0);
    down_->setEnabled(current >= 0 && current + 1 < table_->rowCount());
    if (preview_) {
        const QString path = clip ? clip->data(Qt::UserRole).toString() : QString();
        preview_->setSource(clips_.contains(path) ? path : QString());
    }
}

QJsonObject SoundDialog::soundData() const {
    QJsonArray rows;
    for (int row = 0; row < table_->rowCount(); ++row) {
        rows.append(rowData(row));
    }
    return {
        {QStringLiteral("name"), name_->text().trimmed()},
        {QStringLiteral("playback_mode"), mode_->currentIndex()},
        {QStringLiteral("random_pitch_semitones"), pitch_->value()},
        {QStringLiteral("random_volume_offset_db"), volume_->value()},
        {QStringLiteral("streams"), rows},
    };
}

QString SoundDialog::fileName() const {
    return fileName_ ? fileName_->text().trimmed() : QString();
}

void SoundDialog::recordSaved(const QString &resourcePath, const QString &name) {
    setWindowTitle(tr("Edit Sound Set — %1").arg(name));
    if (fileName_) {
        fileName_->setText(QFileInfo(resourcePath).completeBaseName());
        fileName_->setReadOnly(true);
        fileName_->setToolTip(tr("Current project resource %1.").arg(resourcePath));
    }
}

void SoundDialog::applyDefaults(const QJsonObject &data) {
    const QSignalBlocker blockMode(mode_);
    const QSignalBlocker blockTable(table_);
    mode_->setCurrentIndex(data.value(QStringLiteral("playback_mode")).toInt());
    pitch_->setValue(data.value(QStringLiteral("random_pitch_semitones")).toDouble());
    volume_->setValue(data.value(QStringLiteral("random_volume_offset_db")).toDouble());
    table_->setRowCount(0);
    const auto streams = data.value(QStringLiteral("streams")).toArray();
    for (const QJsonValue &entry : streams) {
        addRow(entry.toObject());
    }
    updateRows();
}

void SoundDialog::accept() {
    static const QRegularExpression allowedFileName(QStringLiteral("^[a-z0-9][a-z0-9_-]*$"));
    QString error;
    if (name_->text().trimmed().isEmpty()) {
        error = tr("Enter a Sound Set name.");
    } else if (fileName_ && !fileName_->isReadOnly() && !allowedFileName.match(fileName()).hasMatch()) {
        error = tr("Enter a file name using lowercase letters, digits, underscores, or hyphens.");
    } else if (table_->rowCount() == 0) {
        error = tr("Add at least one audio clip.");
    } else {
        bool positiveWeight = false;
        for (int row = 0; row < table_->rowCount(); ++row) {
            const QJsonObject entry = rowData(row);
            if (!clips_.contains(entry.value(QStringLiteral("path")).toString())) {
                error = tr("Select an imported project clip in row %1.").arg(row + 1);
                break;
            }
            positiveWeight = positiveWeight || entry.value(QStringLiteral("weight")).toDouble() > 0.0;
        }
        if (error.isEmpty() && mode_->currentIndex() != 2 && !positiveWeight) {
            error = tr("Set a positive weight for at least one clip.");
        }
    }
    if (!error.isEmpty()) {
        QMessageBox::warning(this, windowTitle(), error);
        return;
    }
    if (saveRequested) {
        saveRequested();
    } else {
        QDialog::accept();
    }
}

void SoundDialog::setProjectPath(const QString &projectPath) {
    projectPath_ = QFileInfo(projectPath).canonicalFilePath();
}

void SoundDialog::setPreviewWorkspace(const WorkspacePaths &paths) {
    if (preview_) {
        return;
    }
    preview_ = new AudioPreview(paths, this);
    preview_->setToolTip(tr("Audition the source clip selected in the table."));
    previewLayout_->addWidget(preview_);
    if (!picker_) {
        picker_ = new SoundAssetPicker(clips_, QStringLiteral("soundClip"), tr("Choose Audio Clip"), this);
    }
    picker_->setPreviewWorkspace(paths);
    updateRows();
}

QStringList SoundDialog::clipPaths(const QMimeData &mime) const {
    if (mime.hasFormat(QString::fromLatin1(AssetReferenceDrop::mimeType))) {
        const auto asset = AssetReferenceDrop::read(mime);
        if (asset && asset->type == QStringLiteral("Sound Clip") && clips_.contains(asset->path)) {
            return {asset->path};
        }
        return {};
    }
    QStringList matches;
    if (projectPath_.isEmpty()) {
        return matches;
    }
    const QDir root(projectPath_);
    for (const QUrl &url : mime.urls()) {
        if (!url.isLocalFile()) {
            continue;
        }
        const QString filePath = QFileInfo(url.toLocalFile()).canonicalFilePath();
        const QString candidate = QStringLiteral("res://") + QDir::fromNativeSeparators(root.relativeFilePath(filePath));
        if (!filePath.isEmpty() && clips_.contains(candidate) && !matches.contains(candidate)) {
            matches.append(candidate);
        }
    }
    return matches;
}

void SoundDialog::dragEnterEvent(QDragEnterEvent *event) {
    dragMoveEvent(event);
}

void SoundDialog::dragMoveEvent(QDragMoveEvent *event) {
    if (event->possibleActions().testFlag(Qt::CopyAction) && !clipPaths(*event->mimeData()).isEmpty()) {
        event->setDropAction(Qt::CopyAction);
        event->accept();
    } else {
        event->ignore();
    }
}

void SoundDialog::dropEvent(QDropEvent *event) {
    const QStringList paths = clipPaths(*event->mimeData());
    if (!event->possibleActions().testFlag(Qt::CopyAction) || paths.isEmpty()) {
        event->ignore();
        return;
    }
    addClips(paths);
    event->setDropAction(Qt::CopyAction);
    event->accept();
}

void SoundDialog::addClips(const QStringList &paths) {
    for (const QString &path : paths) {
        addRow({{QStringLiteral("path"), path}, {QStringLiteral("weight"), 1.0}});
    }
    table_->selectRow(table_->rowCount() - 1);
    updateRows();
}

#include "WeatherDialog.h"
#include "RecordTools.h"
#include "EnvironmentForm.h"

#include "AssetReferenceDrop.h"
#include "AudioKnob.h"
#include "AudioPreview.h"
#include "AuthoringNumberBox.h"
#include "AuthoringSlider.h"
#include "SoundAssetPicker.h"
#include "WeatherAudioLayersEditor.h"
#include "WeatherPreviewPane.h"

#include <QCheckBox>
#include <QColorDialog>
#include <QComboBox>
#include <QCompleter>
#include <QKeyEvent>
#include <QShortcut>
#include <QTimer>
#include <QDialogButtonBox>
#include <QFileInfo>
#include <QFormLayout>
#include <QGridLayout>
#include <QGroupBox>
#include <QHash>
#include <QHBoxLayout>
#include <QJsonArray>
#include <QLabel>
#include <QLineEdit>
#include <QMessageBox>
#include <QPainter>
#include <QPointer>
#include <QPushButton>
#include <QRegularExpression>
#include <QScreen>
#include <QScopedValueRollback>
#include <QScrollArea>
#include <QSignalBlocker>
#include <QSlider>
#include <QSpinBox>
#include <QSplitter>
#include <QTabWidget>
#include <QVBoxLayout>

#include <algorithm>
#include <array>
#include <cmath>
#include <optional>
#include <utility>

namespace {

constexpr int modifierColorsRole = Qt::UserRole + 1;

// Do not let an unmatched search trigger the dialog's default Save button.
class SettingSearch final : public QLineEdit {
public:
    using QLineEdit::QLineEdit;

protected:
    void keyPressEvent(QKeyEvent *event) override {
        if (event->key() == Qt::Key_Return || event->key() == Qt::Key_Enter) {
            if (completer() && !text().trimmed().isEmpty() && completer()->setCurrentRow(0)) {
                emit completer()->activated(completer()->currentCompletion());
            }
            event->accept();
            return;
        }
        if (event->key() == Qt::Key_Escape && !text().isEmpty()) {
            clear();
            event->accept();
            return;
        }
        QLineEdit::keyPressEvent(event);
    }
};

struct FieldEditor {
    QWidget *widget;
    std::function<QJsonValue()> value;
    std::function<void(const QJsonValue &)> setValue;
};

bool isSoundPath(const QString &path) {
    static const QStringList extensions = {QStringLiteral(".wav"), QStringLiteral(".ogg"), QStringLiteral(".mp3")};
    if (!path.startsWith(QStringLiteral("res://"))) {
        return false;
    }
    if (path.startsWith(QStringLiteral("res://data/audio/descriptors/")) && path.endsWith(QStringLiteral(".tres"))) {
        return true;
    }
    return std::any_of(extensions.cbegin(), extensions.cend(), [&path](const QString &extension) {
        return path.endsWith(extension, Qt::CaseInsensitive);
    });
}

class WeatherSoundBox final : public QWidget {
public:
    WeatherSoundBox(const QJsonValue &initial, const QString &name, const QString &title,
            const QString &tooltip, const QString &inheritedPath, QWidget *parent)
        : QWidget(parent), value_(initial), inheritedPath_(inheritedPath) {
        const QString instructions = WeatherDialog::tr("Browse or drop a project audio entry here. A Sound Set is a reusable group of clips with weighted variations.");
        QString hint = tooltip;
        hint.replace(QStringLiteral("Sound Descriptor"), WeatherDialog::tr("Sound Set"), Qt::CaseInsensitive);
        hint = hint.isEmpty() ? instructions : hint + u' ' + instructions;
        setObjectName(name);
        setAccessibleName(title);
        setToolTip(hint);
        auto *row = new QHBoxLayout(this);
        row->setContentsMargins(0, 0, 0, 0);
        row->setSpacing(4);

        display_ = new QLineEdit(this);
        display_->setObjectName(name + QStringLiteral("_input"));
        display_->setAccessibleName(title);
        display_->setReadOnly(true);
        display_->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Fixed);
        display_->setMinimumWidth(75);
        auto *browse = recordTool(this, "Open", WeatherDialog::tr("Browse %1").arg(title), name + "_browse");
        browse->setToolTip(WeatherDialog::tr("Find a clip or Sound Set by name or project path."));
        inherit_ = recordTool(this, "Undo", WeatherDialog::tr("Inherit %1").arg(title), name + "_inherit");
        inherit_->setToolTip(WeatherDialog::tr("Clear this override and use the audio inherited from Dynamic Sky."));
        browse->installEventFilter(this);
        inherit_->installEventFilter(this);
        display_->installEventFilter(this);
        row->addWidget(display_, 1);
        row->addWidget(browse);
        row->addWidget(inherit_);
        setFocusProxy(display_);
        connect(browse, &QToolButton::clicked, this, [this] {
            if (browse_) {
                browse_(*this);
            }
        });
        connect(inherit_, &QToolButton::clicked, this, [this] { setPath({}); });
        const auto canAssign = [this](const AssetReferenceDrop::Asset &asset) {
            const bool sound = asset.type == QStringLiteral("Sound Clip") || asset.type == QStringLiteral("Sound Descriptor");
            return sound && sounds_ && sounds_->contains(asset.path) && isSoundPath(asset.path);
        };
        const auto assign = [this](const AssetReferenceDrop::Asset &asset) { setPath(asset.path); };
        AssetReferenceDrop::install(this, canAssign, assign);
        AssetReferenceDrop::install(display_, canAssign, assign);
        refresh();
    }

    QJsonValue value() const {
        const QString path = value_.toString();
        return !path.isEmpty() && !isSoundPath(path) ? QJsonValue(QJsonValue::Null) : value_;
    }

    QString effectivePath() const {
        if (value_.isNull()) {
            return {};
        }
        const QString path = value_.toString();
        return path.isEmpty() ? inheritedPath_ : path;
    }

    bool inherits() const { return value_.isString() && value_.toString().isEmpty(); }

    void setPath(const QString &path) {
        const bool changed = value_ != QJsonValue(path);
        setValue(QJsonValue(path));
        if (select_) {
            select_(*this);
        }
        if (changed && changed_) {
            changed_();
        }
    }

    void setValue(const QJsonValue &value) {
        value_ = value;
        refresh();
    }

    void setCatalog(const QMap<QString, QString> &sounds, std::function<void(WeatherSoundBox &)> browse,
            std::function<void(WeatherSoundBox &)> select) {
        sounds_ = &sounds;
        browse_ = std::move(browse);
        select_ = std::move(select);
        refresh();
    }

    void setChangedCallback(std::function<void()> changed) {
        changed_ = std::move(changed);
    }

protected:
    bool eventFilter(QObject *watched, QEvent *event) override {
        if ((event->type() == QEvent::FocusIn || event->type() == QEvent::MouseButtonPress) && select_) {
            select_(*this);
        }
        return QWidget::eventFilter(watched, event);
    }

private:
    void refresh() {
        inherit_->setEnabled(!inherits());
        const QString path = value_.toString();
        const QString name = sounds_ ? sounds_->value(path) : QString();
        if (inherits()) {
            const QString inheritedName = sounds_ ? sounds_->value(inheritedPath_) : QString();
            display_->setText(inheritedPath_.isEmpty() ? WeatherDialog::tr("Inherited (no recording)") :
                WeatherDialog::tr("Inherited — %1").arg(inheritedName.isEmpty() ? QFileInfo(inheritedPath_).completeBaseName() : inheritedName));
        } else {
            display_->setText(value_.isNull() ? WeatherDialog::tr("Embedded audio") : name.isEmpty() ? path : name);
        }
        display_->setCursorPosition(0);
        const QString source = effectivePath();
        display_->setToolTip(source.isEmpty() ? toolTip() : toolTip() + u'\n' + source);
    }

    QJsonValue value_;
    const QString inheritedPath_;
    QLineEdit *display_;
    QToolButton *inherit_;
    const QMap<QString, QString> *sounds_ = nullptr;
    std::function<void(WeatherSoundBox &)> browse_;
    std::function<void(WeatherSoundBox &)> select_;
    std::function<void()> changed_;
};

class WeatherSoundPanel final : public QWidget {
public:
    WeatherSoundPanel(const QMap<QString, QString> &sounds, const QJsonObject &audio, QWidget *parent)
        : QWidget(parent), sounds_(sounds),
          defaultCutoff_(audio.value(QStringLiteral("shelter_default_cutoff_hz")).toDouble(600.0)),
          defaultGain_(audio.value(QStringLiteral("shelter_default_gain_db")).toDouble(-8.0)) {
        setObjectName(QStringLiteral("weatherAudioPanel"));
        layout_ = new QVBoxLayout(this);
        layout_->setContentsMargins(0, 0, 0, 0);
        grid_ = new QGridLayout;
        grid_->setHorizontalSpacing(6);
        grid_->setVerticalSpacing(4);
        grid_->setColumnStretch(1, 1);
        layout_->addLayout(grid_);
        auto *hint = new QLabel(WeatherDialog::tr("Shelter filters the same recording. Use a Sound Set for weighted clip variations."), this);
        hint->setWordWrap(true);
        layout_->addWidget(hint);
    }

    void addSound(const QString &key, const QString &label, WeatherSoundBox &sound) {
        static const QStringList keys = {QStringLiteral("rain"), QStringLiteral("snow"), QStringLiteral("wind"),
            QStringLiteral("dust"), QStringLiteral("close_rain"), QStringLiteral("whistle"), QStringLiteral("thunder")};
        const QString base = key == QStringLiteral("thunder_sound") ? QStringLiteral("thunder") : key;
        const int index = static_cast<int>(keys.indexOf(base));
        const QStringList names = {WeatherDialog::tr("Rain"), WeatherDialog::tr("Snow"), WeatherDialog::tr("Wind"),
            WeatherDialog::tr("Dust"), WeatherDialog::tr("Close Rain"), WeatherDialog::tr("Whistle"), WeatherDialog::tr("Thunder")};
        const QString name = names.value(index, label);
        const int row = index >= 0 ? index : grid_->rowCount();
        auto *caption = new QLabel(name, this);
        caption->setWordWrap(true);
        caption->setAccessibleName(name);
        caption->setToolTip(sound.toolTip());
        caption->setBuddy(&sound);
        grid_->addWidget(caption, row, 0);
        grid_->addWidget(&sound, row, 1);
        auto *play = recordTool(this, "Play", WeatherDialog::tr("Play %1").arg(name), sound.objectName() + "_play");
        grid_->addWidget(play, row, 2);
        roles_.append({&sound, play});
        connect(play, &QToolButton::clicked, this, [this, &sound, name] {
            select(sound, name);
            audition();
        });
        sound.setCatalog(sounds_, [this](WeatherSoundBox &target) {
            if (!picker_) {
                picker_ = new SoundAssetPicker(sounds_, QStringLiteral("weatherSound"), WeatherDialog::tr("Choose Weather Audio"),
                        this, isSoundPath);
                if (previewPaths_) {
                    picker_->setPreviewWorkspace(*previewPaths_);
                }
            }
            const QString path = picker_->choosePath(target.effectivePath(), true);
            if (!path.isNull()) {
                target.setPath(path);
            }
        }, [this, name](WeatherSoundBox &target) { select(target, name); });
        if (!selected_ || (selected_->effectivePath().isEmpty() && !sound.effectivePath().isEmpty())) {
            select(sound, name);
        }
    }

    void addShelterField(const QJsonObject &definition, const FieldEditor &field) {
        if (!shelterForm_) {
            auto *group = new EnvironmentSection(WeatherDialog::tr("Shelter"), this);
            shelterForm_ = new QFormLayout(group->content);
            shelterForm_->setContentsMargins(6, 0, 0, 0);
            shelterForm_->setVerticalSpacing(4);
            shelterInherited_ = new QLabel(group->content);
            shelterInherited_->setWordWrap(true);
            shelterInherited_->setToolTip(WeatherDialog::tr("Cutoff and attenuation applied by the rig when this weather inherits its shelter settings."));
            shelterForm_->addRow(shelterInherited_);
            layout_->addWidget(group);
        }
        const QString key = definition.value(QStringLiteral("key")).toString();
        auto *caption = new QLabel(definition.value(QStringLiteral("label")).toString(), this);
        caption->setBuddy(field.widget);
        caption->setToolTip(definition.value(QStringLiteral("tooltip")).toString());
        shelterForm_->insertRow(shelterForm_->rowCount() - 1, caption, field.widget);
        if (key == QStringLiteral("shelter_override")) {
            shelterOverride_ = static_cast<QCheckBox *>(field.widget);
            connect(shelterOverride_, &QCheckBox::toggled, this, [this] { updateShelterPreview(); });
        } else {
            shelterValues_.append(field.widget);
            if (key == QStringLiteral("shelter_cutoff_hz")) {
                defaultCutoff_ = definition.value(QStringLiteral("default")).toDouble(defaultCutoff_);
                shelterCutoff_ = field.value;
            } else if (key == QStringLiteral("shelter_gain_db")) {
                defaultGain_ = definition.value(QStringLiteral("default")).toDouble(defaultGain_);
                shelterGain_ = field.value;
            }
            if (auto *knob = qobject_cast<AudioKnob *>(field.widget)) {
                connect(knob, &AudioKnob::valueChanged, this, [this] { updateShelterPreview(); });
            }
        }
        updateShelterPreview();
    }

    void setPreviewWorkspace(const WorkspacePaths &paths) {
        previewPaths_ = paths;
        if (picker_) {
            picker_->setPreviewWorkspace(paths);
        }
        if (preview_) {
            return;
        }
        previewLabel_ = new QLabel(this);
        previewLabel_->setWordWrap(true);
        previewLabel_->setObjectName(QStringLiteral("weatherAudioPreviewSource"));
        previewLabel_->setToolTip(WeatherDialog::tr("Audio field selected for audition. Select a different field to change the preview source."));
        auto *transportHeader = new QHBoxLayout;
        transportHeader->addWidget(previewLabel_, 1);
        shelteredPreview_ = new QCheckBox(WeatherDialog::tr("Sheltered preview"), this);
        shelteredPreview_->setObjectName(QStringLiteral("weatherAudioShelteredPreview"));
        shelteredPreview_->setToolTip(WeatherDialog::tr("Audition the selected recording through the current shelter filter."));
        transportHeader->addWidget(shelteredPreview_);
        layout_->addLayout(transportHeader);
        preview_ = new AudioPreview(paths, this);
        layout_->addWidget(preview_);
        connect(shelteredPreview_, &QCheckBox::toggled, this, [this] { updateShelterPreview(); });
        updatePreview();
    }

    void refreshSelection() { updatePreview(); }

private:
    struct Role {
        WeatherSoundBox *sound;
        QToolButton *play;
    };

    void select(WeatherSoundBox &sound, const QString &description) {
        selected_ = &sound;
        selectedDescription_ = description;
        updatePreview();
    }

    void updatePreview() {
        for (const Role &role : roles_) {
            const bool playable = !role.sound->effectivePath().isEmpty();
            role.play->setEnabled(preview_ && playable);
            role.play->setToolTip(playable ? WeatherDialog::tr("Play this role's assigned or inherited recording.") :
                    WeatherDialog::tr("This role has no previewable recording."));
        }
        if (!preview_ || !selected_) {
            return;
        }
        const QString path = selected_->effectivePath();
        previewLabel_->setText(path.isEmpty() ? WeatherDialog::tr("%1 has no recording to preview.").arg(selectedDescription_) :
                WeatherDialog::tr("Preview %1 (%2)").arg(selectedDescription_, selected_->inherits() ?
                        WeatherDialog::tr("inherited") : WeatherDialog::tr("assigned")));
        updateShelterPreview();
    }

    void audition() {
        if (preview_ && selected_) {
            preview_->play(selected_->effectivePath(), previewCutoff_, previewGain_);
        }
    }

    void updateShelterPreview() {
        const bool overridden = shelterOverride_ && shelterOverride_->isChecked();
        for (auto *editor : shelterValues_) {
            editor->setEnabled(overridden);
        }
        if (shelterInherited_) {
            shelterInherited_->setText(WeatherDialog::tr("Inherited cutoff %1 Hz, gain %2 dB")
                    .arg(defaultCutoff_, 0, 'g', 6).arg(defaultGain_, 0, 'g', 6));
            shelterInherited_->setVisible(!overridden);
        }
        if (!preview_ || !selected_) {
            return;
        }
        const bool sheltered = shelteredPreview_ && shelteredPreview_->isChecked();
        previewCutoff_ = sheltered ? (overridden && shelterCutoff_ ? shelterCutoff_().toDouble(defaultCutoff_) : defaultCutoff_) : 20000.0;
        previewGain_ = sheltered ? (overridden && shelterGain_ ? shelterGain_().toDouble(defaultGain_) : defaultGain_) : 0.0;
        preview_->setSource(selected_->effectivePath(), previewCutoff_, previewGain_);
    }

    const QMap<QString, QString> sounds_;
    double defaultCutoff_;
    double defaultGain_;
    double previewCutoff_ = 20000.0;
    double previewGain_ = 0.0;
    QGridLayout *grid_;
    QVBoxLayout *layout_;
    QList<Role> roles_;
    QFormLayout *shelterForm_ = nullptr;
    QLabel *shelterInherited_ = nullptr;
    QCheckBox *shelterOverride_ = nullptr;
    QCheckBox *shelteredPreview_ = nullptr;
    QList<QWidget *> shelterValues_;
    std::function<QJsonValue()> shelterCutoff_;
    std::function<QJsonValue()> shelterGain_;
    SoundAssetPicker *picker_ = nullptr;
    std::optional<WorkspacePaths> previewPaths_;
    WeatherSoundBox *selected_ = nullptr;
    QString selectedDescription_;
    QLabel *previewLabel_ = nullptr;
    AudioPreview *preview_ = nullptr;
};

class WeatherColorBox final : public QGroupBox {
public:
    WeatherColorBox(const QJsonValue &initial, const QString &name, const QString &title,
                    const QString &tooltip, QWidget *parent)
        : QGroupBox(title, parent), value_(initial) {
        setObjectName(name);
        setAccessibleName(title);
        setToolTip(tooltip);
        auto *content = new QHBoxLayout(this);
        content->setContentsMargins(5, 6, 5, 6);
        content->setSpacing(6);
        auto *channels = new QGridLayout;
        channels->setHorizontalSpacing(3);
        channels->setVerticalSpacing(3);
        content->addLayout(channels, 0);
        auto *actions = new QVBoxLayout;
        actions->setSpacing(3);
        content->addLayout(actions, 1);

        swatch_ = new QLabel(this);
        swatch_->setObjectName(name + QStringLiteral("_swatch"));
        swatch_->setFrameShape(QFrame::StyledPanel);
        swatch_->setFixedHeight(34);
        swatch_->setMinimumWidth(64);
        swatch_->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Fixed);
        swatch_->setAlignment(Qt::AlignCenter);
        swatch_->setScaledContents(true);
        actions->addWidget(swatch_);

        const std::array<QString, 3> names = {WeatherDialog::tr("Red"), WeatherDialog::tr("Green"), WeatherDialog::tr("Blue")};
        const std::array<QString, 3> descriptions = {
            WeatherDialog::tr("Red channel, from 0 to 255."),
            WeatherDialog::tr("Green channel, from 0 to 255."),
            WeatherDialog::tr("Blue channel, from 0 to 255."),
        };
        const QString letters = QStringLiteral("RGB");
        for (int channel = 0; channel < static_cast<int>(channels_.size()); ++channel) {
            auto *editor = new QSpinBox(this);
            channels_[channel] = editor;
            editor->setObjectName(name + u'_' + letters.at(channel).toLower());
            editor->setRange(0, 255);
            editor->setAlignment(Qt::AlignRight);
            editor->setKeyboardTracking(false);
            editor->setToolTip(descriptions[channel]);
            editor->setAccessibleName(WeatherDialog::tr("%1 %2").arg(title, names[channel]));
            auto *label = new QLabel(letters.mid(channel, 1), this);
            label->setBuddy(editor);
            label->setToolTip(descriptions[channel]);
            channels->addWidget(label, channel, 0);
            channels->addWidget(authoringSlider(editor, this, {0, 255, 1, 53}), channel, 1);
            connect(editor, &QSpinBox::valueChanged, this, [this, channel](int number) {
                if (picker_ && picker_->isVisible()) {
                    const QColor current = picker_->currentColor();
                    std::array<int, 3> rgb = {current.red(), current.green(), current.blue()};
                    rgb[channel] = number;
                    picker_->setCurrentColor(QColor::fromRgb(rgb[0], rgb[1], rgb[2], current.alpha()));
                    return;
                }
                QJsonArray rgba = value_.toArray();
                if (rgba.size() == 4) {
                    rgba.replace(channel, number / 255.0);
                    value_ = rgba;
                    updateSwatch();
                    notifyChanged();
                }
            });
        }

        auto *choose = new QPushButton(WeatherDialog::tr("Color..."), this);
        choose->setObjectName(name + QStringLiteral("_choose"));
        choose->setAccessibleName(WeatherDialog::tr("Select %1 color").arg(title));
        choose->setToolTip(WeatherDialog::tr("Open the color picker to edit this weather color override."));
        inherit_ = new QPushButton(WeatherDialog::tr("Inherit"), this);
        inherit_->setObjectName(name + QStringLiteral("_inherit"));
        inherit_->setToolTip(WeatherDialog::tr("Remove this override and use the current sky color."));
        inherit_->setAccessibleName(WeatherDialog::tr("Inherit %1 color").arg(title));
        for (auto *button : {choose, inherit_}) {
            button->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Fixed);
        }
        actions->addWidget(choose);
        actions->addWidget(inherit_);
        setFocusProxy(choose);

        connect(choose, &QPushButton::clicked, this, [this, choose, title] { openColorPicker(*choose, title); });
        connect(inherit_, &QPushButton::clicked, this, [this] {
            setValue(QJsonValue(QJsonValue::Null));
        });
        updateControls();
    }

    QJsonValue value() const { return value_; }

    void setValue(const QJsonValue &value) {
        if (picker_ && picker_->isVisible()) {
            picker_->reject();
        }
        applyValue(value);
    }

    void setValueChangedCallback(std::function<void()> changed) { changed_ = std::move(changed); }

private:
    void applyValue(const QJsonValue &value) {
        if (value_ == value) {
            return;
        }
        value_ = value;
        updateControls();
        notifyChanged();
    }

    void openColorPicker(QWidget &anchor, const QString &title) {
        if (picker_ && picker_->isVisible()) {
            picker_->raise();
            picker_->activateWindow();
            return;
        }
        const QString pickerName = QStringLiteral("weatherColorPicker");
        for (auto *existing : window()->findChildren<QColorDialog *>(pickerName)) {
            if (existing->isVisible()) {
                existing->reject();
            }
        }
        const QJsonValue original = value_;
        const QColor originalColor = color();
        auto *picker = new QColorDialog(this);
        picker_ = picker;
        picker->setObjectName(pickerName);
        picker->setOptions(QColorDialog::DontUseNativeDialog | QColorDialog::ShowAlphaChannel);
        picker->setWindowFlag(Qt::Tool);
        picker->setWindowModality(Qt::NonModal);
        picker->setAttribute(Qt::WA_DeleteOnClose);
        picker->setWindowTitle(WeatherDialog::tr("Select %1 Color").arg(title));
        picker->setCurrentColor(originalColor.isValid() ? originalColor : QColor(Qt::white));

        const auto updateColor = [this, original, originalColor](const QColor &selected) {
            if (!selected.isValid()) {
                return;
            }
            const std::array<double, 4> replacement = {selected.redF(), selected.greenF(), selected.blueF(), selected.alphaF()};
            QJsonArray rgba = original.toArray();
            if (originalColor.isValid()) {
                // Preserve the full authored channel value when the picker leaves its visible 8-bit value unchanged.
                const std::array<int, 4> before = {originalColor.red(), originalColor.green(), originalColor.blue(), originalColor.alpha()};
                const std::array<int, 4> after = {selected.red(), selected.green(), selected.blue(), selected.alpha()};
                for (int channel = 0; channel < static_cast<int>(replacement.size()); ++channel) {
                    if (after[channel] != before[channel]) {
                        rgba.replace(channel, replacement[channel]);
                    }
                }
            } else {
                for (double component : replacement) {
                    rgba.append(component);
                }
            }
            applyValue(rgba);
        };
        connect(picker, &QColorDialog::currentColorChanged, this, updateColor);
        connect(picker, &QColorDialog::accepted, this, [picker, updateColor] { updateColor(picker->currentColor()); });
        connect(picker, &QColorDialog::rejected, this, [this, original] { applyValue(original); });

        picker->adjustSize();
        placeColorPicker(*picker, anchor);
        picker->show();
    }

    void placeColorPicker(QColorDialog &picker, QWidget &anchor) const {
        QScreen *screen = anchor.screen();
        if (!screen) {
            return;
        }
        const QRect available = screen->availableGeometry();
        const QSize footprint = picker.frameSize().expandedTo(picker.sizeHint()) + QSize(12, 12);
        QRect placement = available;
        const auto *renderView = anchor.window()->findChild<QWidget *>(QStringLiteral("weatherPreviewViewport"));
        const QRect viewport = renderView && renderView->isVisible() ?
                QRect(renderView->mapToGlobal(QPoint()), renderView->size()).intersected(available) : QRect{};
        if (!viewport.isEmpty()) {
            const std::array<QRect, 4> beside = {
                QRect(available.topLeft(), QPoint(viewport.left() - 6, available.bottom())),
                QRect(QPoint(viewport.right() + 6, available.top()), available.bottomRight()),
                QRect(available.topLeft(), QPoint(available.right(), viewport.top() - 6)),
                QRect(QPoint(available.left(), viewport.bottom() + 6), available.bottomRight()),
            };
            for (const QRect &area : beside) {
                if (area.width() >= footprint.width() && area.height() >= footprint.height()) {
                    placement = area;
                    break;
                }
            }
        }
        const QPoint preferred = anchor.mapToGlobal(QPoint(0, anchor.height() + 6));
        picker.move(qBound(placement.left(), preferred.x(), qMax(placement.left(), placement.right() - footprint.width() + 1)),
                    qBound(placement.top(), preferred.y(), qMax(placement.top(), placement.bottom() - footprint.height() + 1)));
    }

    void notifyChanged() const {
        if (changed_) {
            changed_();
        }
    }

    QColor color() const {
        const QJsonArray rgba = value_.toArray();
        if (rgba.size() != 4) {
            return {};
        }
        return QColor::fromRgbF(qBound(0.0, rgba.at(0).toDouble(), 1.0),
            qBound(0.0, rgba.at(1).toDouble(), 1.0), qBound(0.0, rgba.at(2).toDouble(), 1.0),
            qBound(0.0, rgba.at(3).toDouble(), 1.0));
    }

    void updateSwatch() {
        const QColor current = color();
        if (!current.isValid()) {
            swatch_->setText(WeatherDialog::tr("Inherited"));
            swatch_->setToolTip(WeatherDialog::tr("Inherited from Dynamic Sky. Select a color to add an override."));
            swatch_->setAccessibleName(swatch_->toolTip());
            return;
        }

        constexpr int cell = 6;
        const QColor base = palette().color(QPalette::Base);
        const QColor alternate = palette().color(QPalette::Mid);
        QPixmap preview(84, 32);
        preview.fill(base);
        QPainter painter(&preview);
        for (int y = 0; y < preview.height(); y += cell) {
            for (int x = (y / cell % 2) * cell; x < preview.width(); x += 2 * cell) {
                painter.fillRect(x, y, cell, cell, alternate);
            }
        }
        painter.fillRect(preview.rect(), current);
        painter.end();
        swatch_->setPixmap(preview);
        swatch_->setToolTip(WeatherDialog::tr("Current override %1 (ARGB).").arg(current.name(QColor::HexArgb)));
        swatch_->setAccessibleName(swatch_->toolTip());
    }

    void updateControls() {
        const QJsonArray rgba = value_.toArray();
        const bool active = rgba.size() == 4;
        for (int channel = 0; channel < static_cast<int>(channels_.size()); ++channel) {
            QSpinBox *editor = channels_[channel];
            const QSignalBlocker blocker(editor);
            auto *control = editor->parentWidget();
            auto *slider = control->findChild<QSlider *>();
            const QSignalBlocker sliderBlocker(slider);
            control->setEnabled(active);
            editor->setSpecialValueText(active ? QString() : QStringLiteral("—"));
            editor->setValue(active ? qRound(255 * qBound(0.0, rgba.at(channel).toDouble(), 1.0)) : 0);
            slider->setValue(editor->value());
        }
        inherit_->setEnabled(active);
        updateSwatch();
    }

    QJsonValue value_;
    std::function<void()> changed_;
    QPointer<QColorDialog> picker_;
    std::array<QSpinBox *, 3> channels_;
    QLabel *swatch_;
    QPushButton *inherit_;
};

class WeatherColorGrid final : public QLayout {
public:
    WeatherColorGrid() {
        setContentsMargins(0, 0, 0, 0);
        setSpacing(7);
    }

    ~WeatherColorGrid() override {
        while (QLayoutItem *item = takeAt(0)) {
            delete item;
        }
    }

    int count() const override { return static_cast<int>(cards_.size()); }
    void addItem(QLayoutItem *item) override { cards_.append(item); }
    QLayoutItem *itemAt(int index) const override { return cards_.value(index); }
    QLayoutItem *takeAt(int index) override {
        return index >= 0 && index < count() ? cards_.takeAt(index) : nullptr;
    }

    QSize minimumSize() const override { return cardSize(); }
    QSize sizeHint() const override {
        const int columns = qMin(4, count());
        const int width = columns * cardSize().width() + qMax(0, columns - 1) * spacing();
        return {width, heightForWidth(width)};
    }

    bool hasHeightForWidth() const override { return true; }
    int heightForWidth(int width) const override {
        const QSize card = cardSize();
        const int columns = columnsForWidth(width, card.width());
        const int rows = (count() + columns - 1) / columns;
        return rows * card.height() + qMax(0, rows - 1) * spacing();
    }

    void setGeometry(const QRect &rect) override {
        QLayout::setGeometry(rect);
        const QSize card = cardSize();
        const int columns = columnsForWidth(rect.width(), card.width());
        const int available = rect.width() - (columns - 1) * spacing();
        for (int index = 0; index < count(); ++index) {
            const int column = index % columns;
            const int row = index / columns;
            const int x = column * available / columns;
            const int width = (column + 1) * available / columns - x;
            cards_[index]->setGeometry(QRect(rect.x() + x + column * spacing(),
                rect.y() + row * (card.height() + spacing()), width, card.height()));
        }
    }

private:
    int columnsForWidth(int width, int cardWidth) const {
        return qBound(1, (width + spacing()) / qMax(1, cardWidth + spacing()), 4);
    }

    QSize cardSize() const {
        QSize size(0, 0);
        for (const QLayoutItem *card : cards_) {
            size = size.expandedTo(card->minimumSize());
        }
        return size;
    }

    QList<QLayoutItem *> cards_;
};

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

QLabel *fieldLabel(const QString &text, QWidget &editor, QWidget *parent) {
    auto *label = new QLabel(text, parent);
    label->setBuddy(&editor);
    return label;
}

struct HorizontalRange {
    double minimum;
    double maximum;
    double sliderStep;
    double inputStep;
    int decimals;
    double unitsPerNative = 1.0;
    QString suffix = {};
};

FieldEditor horizontalNumberField(const QJsonObject &field, const QString &name, QWidget *parent,
        const HorizontalRange &range) {
    auto *container = new QWidget(parent);
    auto *layout = new QHBoxLayout(container);
    layout->setContentsMargins(0, 0, 0, 0);
    layout->setSpacing(6);
    auto *slider = new QSlider(Qt::Horizontal, container);
    auto *number = new AuthoringNumberBox(container);
    const QString title = field.value(QStringLiteral("label")).toString();
    const QString tooltip = field.value(QStringLiteral("tooltip")).toString();
    const QString suffix = range.suffix.isEmpty() ? field.value(QStringLiteral("suffix")).toString() : range.suffix;
    slider->setObjectName(name + QStringLiteral("_slider"));
    slider->setAccessibleName(title);
    slider->setToolTip(tooltip + u' ' + WeatherDialog::tr("Use the arrow keys to adjust by %1%2. Type a precise value in the input.")
            .arg(QString::number(range.sliderStep), suffix));
    const int steps = qRound((range.maximum - range.minimum) / range.sliderStep);
    slider->setRange(0, steps);
    slider->setPageStep(qBound(1, steps / 100, 10));
    number->setObjectName(name);
    number->setAccessibleName(title);
    number->setToolTip(tooltip + (range.unitsPerNative == 1.0 ? QString() :
            u' ' + WeatherDialog::tr("Shown per kilometer and saved per meter.")));
    number->setDecimals(range.decimals);
    number->setRange(field.value(QStringLiteral("min")).toDouble(-1.0e12) * range.unitsPerNative,
                     field.value(QStringLiteral("max")).toDouble(1.0e12) * range.unitsPerNative);
    number->setSingleStep(range.inputStep);
    number->setSuffix(suffix);
    number->setKeyboardTracking(false);
    number->setFixedWidth(106);
    layout->addWidget(slider, 1);
    layout->addWidget(number);
    container->setFocusProxy(number);
    container->setMaximumWidth(420);

    const auto setPosition = [slider, range](double displayValue) {
        const QSignalBlocker block(slider);
        const double clamped = qBound(range.minimum, displayValue, range.maximum);
        slider->setValue(qRound((clamped - range.minimum) / range.sliderStep));
    };
    const auto writeValue = [number, range, setPosition](const QJsonValue &value) {
        const QSignalBlocker block(number);
        number->setValue(value.toDouble() * range.unitsPerNative);
        number->setProperty("nativeAuthoredValue", value.toDouble());
        number->setProperty("initialValue", number->value());
        setPosition(number->value());
    };
    writeValue(field.value(QStringLiteral("value")));
    QObject::connect(slider, &QSlider::valueChanged, number, [number, range](int position) {
        number->setValue(range.minimum + range.sliderStep * position);
    });
    QObject::connect(number, &QDoubleSpinBox::valueChanged, slider, setPosition);
    return {container, [number, unitsPerNative = range.unitsPerNative] {
        const double shown = number->value();
        return shown == number->property("initialValue").toDouble() ?
            number->property("nativeAuthoredValue").toDouble() : shown / unitsPerNative;
    }, writeValue};
}

void bindModuleToggle(QCheckBox *toggle, QWidget &control) {
    if (toggle) {
        control.setEnabled(toggle->isChecked());
        QObject::connect(toggle, &QCheckBox::toggled, &control, &QWidget::setEnabled);
    }
}

FieldEditor makeField(const QJsonObject &field, const QString &name, QWidget *parent) {
    const QString kind = field.value(QStringLiteral("kind")).toString();
    const QString key = field.value(QStringLiteral("key")).toString();
    const QJsonValue original = field.value(QStringLiteral("value"));
    const QString title = field.value(QStringLiteral("label")).toString();
    const QString tooltip = field.value(QStringLiteral("tooltip")).toString();

    if (kind == QStringLiteral("color")) {
        auto *editor = new WeatherColorBox(original, name, title, tooltip, parent);
        return {editor, [editor] { return editor->value(); },
                [editor](const QJsonValue &value) { editor->setValue(value); }};
    }

    if (kind == QStringLiteral("sound")) {
        auto *editor = new WeatherSoundBox(original, name, title, tooltip,
                field.value(QStringLiteral("inherited_path")).toString(), parent);
        return {editor, [editor] { return editor->value(); },
                [editor](const QJsonValue &value) { editor->setValue(value); }};
    }

    if (kind == QStringLiteral("number")) {
        if (key == QStringLiteral("fog_height_falloff")) {
            return horizontalNumberField(field, name, parent, {0.0, 5.0, 0.001, 0.0001, 4, 1000.0, QStringLiteral(" km⁻¹")});
        }
        if (key == QStringLiteral("fog_density")) {
            return horizontalNumberField(field, name, parent, {0.0, 30.0, 0.01, 0.0001, 4, 1000.0, QStringLiteral(" km⁻¹")});
        }
        if (key == QStringLiteral("fog_amount") || key == QStringLiteral("gustiness")) {
            return horizontalNumberField(field, name, parent, {0.0, 1.0, 0.01, 0.01, 3});
        }
        if (key == QStringLiteral("fog_start_distance")) {
            return horizontalNumberField(field, name, parent, {0.0, 500.0, 0.5, 0.01, 2});
        }
        const double step = field.value(QStringLiteral("step")).toDouble(0.1);
        const double minimum = field.value(QStringLiteral("min")).toDouble(-100.0);
        const double maximum = field.value(QStringLiteral("max")).toDouble(100.0);
        const int decimals = key == QStringLiteral("temperature_offset") ? 1 :
                qBound(0, static_cast<int>(std::ceil(-std::log10(qMax(step, 1.0e-8)))) + 1, 8);
        if (key == QStringLiteral("shelter_cutoff_hz") || key == QStringLiteral("shelter_gain_db")) {
            const bool cutoff = key == QStringLiteral("shelter_cutoff_hz");
            auto *knob = new AudioKnob(QString(), minimum, maximum, cutoff ? 1.0 : 0.1,
                    cutoff ? 0 : 2, field.value(QStringLiteral("suffix")).toString(), parent);
            knob->setObjectName(name);
            knob->setAccessibleName(title);
            knob->setToolTip(tooltip);
            knob->setDialRange(cutoff ? 200.0 : -24.0, cutoff ? 5000.0 : 0.0);
            knob->setValue(original.toDouble());
            return {knob, [knob] { return knob->value(); },
                    [knob](const QJsonValue &value) { knob->setValue(value.toDouble()); }};
        }
        return horizontalNumberField(field, name, parent, {minimum, maximum,
                qMax(step, (maximum - minimum) / 10000.0), step, decimals});
    }

    if (kind == QStringLiteral("vector2")) {
        auto *container = new QWidget(parent);
        auto *layout = new QGridLayout(container);
        layout->setContentsMargins(0, 0, 0, 0);
        layout->setHorizontalSpacing(6);
        layout->setVerticalSpacing(3);
        const QJsonArray initial = original.toArray();
        const std::array<QString, 2> axes = {QStringLiteral("X"), QStringLiteral("Z")};
        std::array<FieldEditor, 2> components;
        for (int axis = 0; axis < static_cast<int>(axes.size()); ++axis) {
            QJsonObject definition = field;
            definition.insert(QStringLiteral("label"), WeatherDialog::tr("%1 %2").arg(title, axes[axis]));
            definition.insert(QStringLiteral("value"), axis < initial.size() ? initial.at(axis) : QJsonValue(0.0));
            components[axis] = horizontalNumberField(definition, name + u'_' + axes[axis].toLower(), container,
                    {-30.0, 30.0, 0.1, 0.1, 2});
            layout->addWidget(fieldLabel(axes[axis], *components[axis].widget, container), axis, 0);
            layout->addWidget(components[axis].widget, axis, 1);
        }
        container->setFocusProxy(components[0].widget);
        return {container, [components] { return QJsonArray{components[0].value(), components[1].value()}; },
                [components](const QJsonValue &value) {
                    const QJsonArray vector = value.toArray();
                    if (vector.size() == 2) {
                        components[0].setValue(vector.at(0));
                        components[1].setValue(vector.at(1));
                    }
                }};
    }

    if (kind == QStringLiteral("resource")) {
        auto *container = new QWidget(parent);
        auto *row = new QHBoxLayout(container);
        row->setContentsMargins(0, 0, 0, 0);
        auto *editor = new QComboBox(container);
        editor->setObjectName(name);
        editor->setAccessibleName(title);
        editor->setToolTip(tooltip);
        editor->setEditable(false);
        editor->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
        editor->setMinimumContentsLength(18);
        auto *clear = recordTool(container, "AreaRemove", WeatherDialog::tr("Clear %1").arg(title), name + "_clear");
        clear->setToolTip(WeatherDialog::tr("Clear the sky modifier and its color settings."));

        const auto addOption = [editor](const QString &label, const QJsonValue &value, const QJsonObject &colors) {
            editor->addItem(label, QVariant::fromValue(value));
            const int index = editor->count() - 1;
            editor->setItemData(index, colors, modifierColorsRole);
            if (!value.toString().isEmpty()) {
                editor->setItemData(index, value.toString(), Qt::ToolTipRole);
            }
            return index;
        };
        addOption(WeatherDialog::tr("No modifier"), QJsonValue(QString()), {});
        const QJsonObject activeColors = field.value(QStringLiteral("colors")).toObject();
        for (const QJsonValue &entry : field.value(QStringLiteral("choices")).toArray()) {
            const QJsonObject option = entry.toObject();
            const QString path = option.value(QStringLiteral("path")).toString();
            if (!path.isEmpty()) {
                addOption(option.value(QStringLiteral("name")).toString(QFileInfo(path).completeBaseName()),
                        QJsonValue(path), option.value(QStringLiteral("colors")).toObject());
            }
        }
        const auto restore = [editor, clear, addOption, activeColors](const QJsonValue &value) {
            const QSignalBlocker blocker(editor);
            int index = editor->findData(QVariant::fromValue(value));
            if (index < 0) {
                const QString label = value.isNull() ? WeatherDialog::tr("Embedded modifier") :
                        QFileInfo(value.toString()).completeBaseName();
                index = addOption(label, value, activeColors);
            }
            editor->setCurrentIndex(index);
            clear->setEnabled(index > 0);
        };
        restore(original);
        QObject::connect(editor, &QComboBox::currentIndexChanged, clear, [clear](int index) {
            clear->setEnabled(index > 0);
        });
        QObject::connect(clear, &QToolButton::clicked, editor, [editor] { editor->setCurrentIndex(0); });
        row->addWidget(editor, 1);
        row->addWidget(clear);
        container->setFocusProxy(editor);
        return {container, [editor] { return editor->currentData().value<QJsonValue>(); }, restore};
    }

    if (kind == QStringLiteral("bool")) {
        auto *editor = new QCheckBox(parent);
        editor->setChecked(original.toBool());
        editor->setObjectName(name);
        editor->setAccessibleName(title);
        editor->setToolTip(tooltip);
        return {editor, [editor] { return editor->isChecked(); },
                [editor](const QJsonValue &value) { editor->setChecked(value.toBool()); }};
    }

    return {new QLabel(WeatherDialog::tr("Unsupported field"), parent), [original] { return original; }, {}};
}

QString pageId(const QString &group) {
    if (group == QStringLiteral("general") || group == QStringLiteral("clouds") || group == QStringLiteral("fog")) {
        return QStringLiteral("atmosphere");
    }
    if (group == QStringLiteral("rain_module") || group == QStringLiteral("snow_module") ||
        group == QStringLiteral("dust_module")) {
        return QStringLiteral("precipitation");
    }
    if (group == QStringLiteral("wind_module") || group == QStringLiteral("lightning")) {
        return QStringLiteral("effects");
    }
    return group;
}

QString pageTitle(const QString &page, const QString &groupTitle) {
    if (page == QStringLiteral("atmosphere")) {
        return WeatherDialog::tr("Atmosphere");
    }
    if (page == QStringLiteral("colors")) {
        return WeatherDialog::tr("Colors");
    }
    if (page == QStringLiteral("precipitation")) {
        return WeatherDialog::tr("Precipitation");
    }
    if (page == QStringLiteral("effects")) {
        return WeatherDialog::tr("Wind && Lightning");
    }
    if (page == QStringLiteral("audio")) {
        return WeatherDialog::tr("Sound");
    }
    return groupTitle;
}

} // namespace

WeatherDialog::WeatherDialog(const QJsonObject &data, bool creating, QWidget *parent, const QMap<QString, QString> &sounds)
    : QDialog(parent), data_(data) {
    setObjectName(QStringLiteral("weatherDialog"));
    setWindowTitle(creating ? tr("New Weather") : tr("Edit Weather"));
    resize(740, 460);

    auto *layout = new QVBoxLayout(this);
    layout->setContentsMargins(9, 9, 9, 9);
    layout->setSpacing(6);
    body_ = new QSplitter(Qt::Horizontal, this);
    body_->setChildrenCollapsible(false);
    layout->addWidget(body_, 1);

    auto *sidebar = new QWidget(body_);
    sidebar->setObjectName(QStringLiteral("weatherSidebar"));
    sidebarLayout_ = new QVBoxLayout(sidebar);
    sidebarLayout_->setContentsMargins(0, 0, 0, 0);
    sidebarLayout_->setSpacing(6);
    body_->addWidget(sidebar);

    auto *identity = new QFormLayout;
    identity->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    sidebarLayout_->addLayout(identity);

    name_ = new QLineEdit(data.value(QStringLiteral("name")).toString(), sidebar);
    name_->setObjectName(QStringLiteral("weatherName"));
    name_->setAccessibleName(tr("Weather name"));
    name_->setToolTip(tr("Display name of this preset in the Weather catalogue and climate weather lists."));
    identity->addRow(fieldLabel(tr("&Name"), *name_, sidebar), name_);

    if (creating) {
        const QString initial = data.value(QStringLiteral("file_name")).toString(suggestFileName(name_->text()));
        fileName_ = new QLineEdit(initial, sidebar);
        fileName_->setObjectName(QStringLiteral("weatherFileName"));
        fileName_->setAccessibleName(tr("File name"));
        fileName_->setToolTip(tr("Base name for the Godot .tres resource. Use lowercase letters, digits, underscores or hyphens."));
        fileName_->setModified(initial != suggestFileName(name_->text()));
        identity->addRow(fieldLabel(tr("&File name"), *fileName_, sidebar), fileName_);
        connect(name_, &QLineEdit::textChanged, this, [this](const QString &name) {
            if (!fileName_->isReadOnly() && !fileName_->isModified()) {
                fileName_->setText(suggestFileName(name));
            }
        });
    }

    auto *find = new SettingSearch(sidebar);
    find->setObjectName("weatherFindSetting");
    find->setAccessibleName(tr("Find a setting"));
    find->setPlaceholderText(tr("Find a setting (Ctrl+F)"));
    find->setToolTip(tr("Search all weather tabs. Choose a match to jump to it without changing module settings."));
    find->setClearButtonEnabled(true);
    sidebarLayout_->addWidget(find);
    connect(new QShortcut(QKeySequence::Find, this), &QShortcut::activated, find, [find] {
        find->setFocus(Qt::ShortcutFocusReason);
        find->selectAll();
    });
    QMap<QString, QWidget *> targets;
    tabs_ = new QTabWidget(sidebar);
    tabs_->setObjectName(QStringLiteral("weatherTabs"));
    sidebarLayout_->addWidget(tabs_, 1);

    QHash<QString, QVBoxLayout *> pages;
    const auto sourceGroups = data.value(QStringLiteral("groups")).toArray();
    for (const QJsonValue &sourceGroup : sourceGroups) {
        Group group;
        group.definition = sourceGroup.toObject();
        const QString id = group.definition.value(QStringLiteral("id")).toString();
        const QString title = group.definition.value(QStringLiteral("label")).toString(id);
        const QString tabId = pageId(id);
        QVBoxLayout *page = pages.value(tabId);
        if (!page) {
            auto *scroll = new QScrollArea(tabs_);
            scroll->setObjectName(QStringLiteral("weatherPage_") + tabId);
            scroll->setFrameShape(QFrame::NoFrame);
            scroll->setWidgetResizable(true);
            auto *content = new QWidget;
            scroll->setWidget(content);
            page = new QVBoxLayout(content);
            page->setContentsMargins(5, 5, 6, 5);
            page->setSpacing(6);
            page->setAlignment(Qt::AlignTop);
            pages.insert(tabId, page);
            tabs_->addTab(scroll, pageTitle(tabId, title));
        }

        const bool optional = group.definition.value(QStringLiteral("optional")).toBool();
        const bool enabled = group.definition.value(QStringLiteral("enabled")).toBool();
        auto *panel = new EnvironmentSection(id == QStringLiteral("general") ? tr("General") : title,
                page->parentWidget(), !optional || enabled || tabId != QStringLiteral("precipitation"));
        panel->setObjectName(QStringLiteral("weatherGroup_") + id);
        panel->toggle->setObjectName(QStringLiteral("weatherExpand_") + id);
        page->addWidget(panel);

        if (optional) {
            group.enabled = new QCheckBox(tr("Enable"), panel);
            group.enabled->setObjectName(QStringLiteral("weatherModule_") + id);
            group.enabled->setAccessibleName(tr("Enable %1").arg(title));
            group.enabled->setToolTip(tr("Include the %1 settings in this weather preset.").arg(title));
            group.enabled->setChecked(enabled);
            panel->header->addWidget(group.enabled);
            connect(group.enabled, &QCheckBox::toggled, panel->toggle, [toggle = panel->toggle](bool checked) {
                if (checked) {
                    toggle->setChecked(true);
                }
            });
        }
        auto *fields = panel->content;
        auto *fieldLayout = new QVBoxLayout(fields);
        fieldLayout->setContentsMargins(6, 0, 0, 3);
        fieldLayout->setSpacing(4);
        auto *form = new QFormLayout;
        form->setVerticalSpacing(4);
        form->setRowWrapPolicy(QFormLayout::WrapLongRows);
        form->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
        const auto sourceFields = group.definition.value(QStringLiteral("fields")).toArray();
        auto *soundPanel = id == QStringLiteral("audio") ? new WeatherSoundPanel(sounds, group.definition, fields) : nullptr;
        if (soundPanel) {
            fieldLayout->addWidget(soundPanel);
        }
        auto *colorGrid = id == QStringLiteral("colors") ? new WeatherColorGrid : nullptr;
        if (colorGrid) {
            fieldLayout->addLayout(colorGrid);
        }
        fieldLayout->addLayout(form);
        if (soundPanel && (data.contains(QStringLiteral("audio_layer_choices")) || data.contains(QStringLiteral("audio_layers")))) {
            audioLayers_ = new WeatherAudioLayersEditor(data.value(QStringLiteral("audio_layers")).toArray(),
                    data.value(QStringLiteral("audio_layer_choices")).toArray(), fields);
            audioLayers_->setChangedCallback([this] {
                if (refreshPreview_) {
                    refreshPreview_();
                }
            });
            fieldLayout->addWidget(audioLayers_);
        }
        for (const QJsonValue &sourceField : sourceFields) {
            const QJsonObject definition = sourceField.toObject();
            const QString key = definition.value(QStringLiteral("key")).toString();
            if (soundPanel && (key.endsWith(QStringLiteral("_sheltered")) || key.startsWith(QStringLiteral("shelter_default_")))) {
                continue;
            }
            const QString editorName = QStringLiteral("weather_") + id + u'_' + key;
            FieldEditor editor = makeField(definition, editorName, fields);
            const QString label = definition.value(QStringLiteral("label")).toString(key);
            const QString tooltip = definition.value(QStringLiteral("tooltip")).toString();
            if (soundPanel && definition.value(QStringLiteral("kind")).toString() == QStringLiteral("sound")) {
                auto &sound = *static_cast<WeatherSoundBox *>(editor.widget);
                sound.setChangedCallback([this] {
                    if (refreshPreview_) {
                        refreshPreview_();
                    }
                });
                soundPanel->addSound(key, label, sound);
                bindModuleToggle(group.enabled, *editor.widget);
            } else if (soundPanel && (key == QStringLiteral("shelter_override") ||
                    key == QStringLiteral("shelter_cutoff_hz") || key == QStringLiteral("shelter_gain_db"))) {
                soundPanel->addShelterField(definition, editor);
            } else if (colorGrid && definition.value(QStringLiteral("kind")).toString() == QStringLiteral("color")) {
                colorGrid->addWidget(editor.widget);
                bindModuleToggle(group.enabled, *editor.widget);
            } else {
                auto *caption = fieldLabel(label, *editor.widget, fields);
                caption->setToolTip(tooltip);
                form->addRow(caption, editor.widget);
                bindModuleToggle(group.enabled, *editor.widget);
            }
            auto match = tr("%1 / %2").arg(title, label);
            if (targets.contains(match)) match += tr(" (%1)").arg(key);
            targets.insert(match, editor.widget);
            group.fields.append({definition, std::move(editor.value), std::move(editor.setValue)});
        }
        groups_.append(std::move(group));
    }

    auto *matches = new QCompleter(targets.keys(), find);
    matches->setCaseSensitivity(Qt::CaseInsensitive);
    matches->setFilterMode(Qt::MatchContains);
    find->setCompleter(matches);
    connect(matches, qOverload<const QString &>(&QCompleter::activated), this, [this, targets](const QString &name) {
        auto *target = targets.value(name);
        if (!target) return;
        for (auto *parent = target->parentWidget(); parent; parent = parent->parentWidget()) {
            if (auto *section = dynamic_cast<EnvironmentSection *>(parent)) {
                section->toggle->setChecked(true);
                if (!target->isEnabled()) target = section->toggle;
            }
            if (auto *scroll = qobject_cast<QScrollArea *>(parent); scroll && tabs_->indexOf(scroll) >= 0) {
                tabs_->setCurrentWidget(scroll);
                QTimer::singleShot(0, target, [scroll, target] {
                    scroll->ensureWidgetVisible(target, 10, 32);
                    target->setFocus(Qt::ShortcutFocusReason);
                });
                break;
            }
        }
    });
    if (auto *modifier = tabs_->findChild<QComboBox *>(QStringLiteral("weather_general_sky_modifier"))) {
        connect(modifier, &QComboBox::currentIndexChanged, this, [this, modifier] {
            const QJsonObject colors = modifier->currentData(modifierColorsRole).toJsonObject();
            {
                const QScopedValueRollback guard(applyingDefaults_, true);
                for (const Group &group : groups_) {
                    if (group.definition.value(QStringLiteral("id")).toString() != QStringLiteral("colors")) {
                        continue;
                    }
                    for (const Field &field : group.fields) {
                        if (field.setValue) {
                            const QJsonValue color = colors.value(field.definition.value(QStringLiteral("key")).toString());
                            field.setValue(color.isUndefined() ? QJsonValue(QJsonValue::Null) : color);
                        }
                    }
                    break;
                }
            }
            if (refreshPreview_) {
                refreshPreview_();
            }
        });
    }

    auto *buttons = new QDialogButtonBox(QDialogButtonBox::Save | QDialogButtonBox::Reset | QDialogButtonBox::Close, sidebar);
    buttons->button(QDialogButtonBox::Save)->setObjectName(QStringLiteral("weatherSave"));
    buttons->button(QDialogButtonBox::Save)->setToolTip(tr("Validate and save this weather preset to the project."));
    auto *reset = buttons->button(QDialogButtonBox::Reset);
    reset->setText(tr("Reset Defaults"));
    reset->setObjectName(QStringLiteral("weatherResetDefaults"));
    reset->setToolTip(tr("Restore the default weather settings in this draft."));
    reset->setAutoDefault(false);
    buttons->button(QDialogButtonBox::Close)->setToolTip(tr("Close the editor and discard any changes made since the last save."));
    sidebarLayout_->addWidget(buttons);
    connect(buttons, &QDialogButtonBox::accepted, this, &WeatherDialog::accept);
    connect(buttons, &QDialogButtonBox::rejected, this, &QDialog::reject);
    connect(reset, &QPushButton::clicked, this, [this] {
        if (resetRequested) {
            resetRequested();
        }
    });
    name_->setFocus();
}

void WeatherDialog::setAtmospherePreview(const WorkspacePaths &paths, const QString &presetPath) {
    auto *preview = new WeatherPreviewPane(paths, sidebarLayout_->parentWidget(), body_);
    atmospherePreview_ = preview;
    preview->setPresetPath(presetPath);
    sidebarLayout_->insertWidget(1, preview->controls());
    body_->addWidget(preview);
    body_->setStretchFactor(1, 1);
    resize(1120, 640);
    body_->setSizes({520, 580});

    const auto refresh = [this, preview] {
        if (applyingDefaults_) {
            return;
        }
        auto draft = weatherData();
        if (draft.value(QStringLiteral("name")).toString().isEmpty()) {
            draft.insert(QStringLiteral("name"), tr("Weather Preview"));
        }
        preview->setWeather(draft);
    };
    refreshPreview_ = refresh;
    for (auto *slider : tabs_->findChildren<QSlider *>()) {
        connect(slider, &QSlider::valueChanged, preview, refresh);
    }
    for (auto *number : tabs_->findChildren<QDoubleSpinBox *>()) {
        connect(number, &QDoubleSpinBox::valueChanged, preview, refresh);
    }
    for (auto *number : tabs_->findChildren<QSpinBox *>()) {
        connect(number, &QSpinBox::valueChanged, preview, refresh);
    }
    for (auto *group : tabs_->findChildren<QGroupBox *>()) {
        if (auto *color = dynamic_cast<WeatherColorBox *>(group)) {
            color->setValueChangedCallback(refresh);
        }
    }
    for (auto *toggle : tabs_->findChildren<QCheckBox *>()) {
        connect(toggle, &QCheckBox::toggled, preview, refresh);
    }
    for (auto *input : tabs_->findChildren<QLineEdit *>()) {
        connect(input, &QLineEdit::editingFinished, preview, refresh);
    }
    for (auto *button : tabs_->findChildren<QPushButton *>()) {
        connect(button, &QPushButton::clicked, preview, refresh, Qt::QueuedConnection);
    }
    refresh();
}

QJsonObject WeatherDialog::weatherData() const {
    QJsonObject result = data_;
    result.remove(QStringLiteral("audio_layer_choices"));
    if (audioLayers_) {
        result.insert(QStringLiteral("audio_layers"), audioLayers_->layers());
    }
    result.insert(QStringLiteral("name"), name_->text().trimmed());
    if (fileName_) {
        result.insert(QStringLiteral("file_name"), fileName());
    }
    QJsonArray groups;
    for (const Group &group : groups_) {
        QJsonObject record = group.definition;
        if (group.enabled) {
            record.insert(QStringLiteral("enabled"), group.enabled->isChecked());
        }
        QJsonArray fields;
        for (const Field &field : group.fields) {
            QJsonObject entry = field.definition;
            if (entry.value(QStringLiteral("key")).toString() == QStringLiteral("sky_modifier")) {
                entry.remove(QStringLiteral("choices"));
                entry.remove(QStringLiteral("colors"));
            }
            entry.insert(QStringLiteral("value"), field.value());
            fields.append(entry);
        }
        record.insert(QStringLiteral("fields"), fields);
        groups.append(record);
    }
    result.insert(QStringLiteral("groups"), groups);
    return result;
}

QString WeatherDialog::fileName() const {
    return fileName_ ? fileName_->text().trimmed() : QString();
}

void WeatherDialog::setPreviewWorkspace(const WorkspacePaths &paths) {
    if (auto *panel = findChild<QWidget *>(QStringLiteral("weatherAudioPanel"))) {
        static_cast<WeatherSoundPanel *>(panel)->setPreviewWorkspace(paths);
    }
}

void WeatherDialog::recordSaved(const QString &resourcePath, const QString &name) {
    setWindowTitle(tr("Edit Weather — %1").arg(name));
    if (fileName_) {
        fileName_->setText(QFileInfo(resourcePath).completeBaseName());
        fileName_->setReadOnly(true);
        fileName_->setToolTip(tr("Current project resource %1.").arg(resourcePath));
    }
    if (atmospherePreview_) {
        atmospherePreview_->recordSaved(resourcePath, weatherData());
    }
}

void WeatherDialog::applyDefaults(const QJsonObject &data) {
    {
        const QScopedValueRollback guard(applyingDefaults_, true);
        if (audioLayers_) {
            audioLayers_->setLayers(data.value(QStringLiteral("audio_layers")).toArray());
        }
        QHash<QString, QJsonObject> defaults;
        const auto sourceGroups = data.value(QStringLiteral("groups")).toArray();
        for (const QJsonValue &sourceGroup : sourceGroups) {
            const auto group = sourceGroup.toObject();
            defaults.insert(group.value(QStringLiteral("id")).toString(), group);
        }
        for (const Group &group : groups_) {
            const auto entry = defaults.constFind(group.definition.value(QStringLiteral("id")).toString());
            if (entry == defaults.cend()) {
                continue;
            }
            if (group.enabled) {
                group.enabled->setChecked(entry->value(QStringLiteral("enabled")).toBool());
            }
            QHash<QString, QJsonValue> values;
            const auto sourceFields = entry->value(QStringLiteral("fields")).toArray();
            for (const QJsonValue &sourceField : sourceFields) {
                const auto field = sourceField.toObject();
                values.insert(field.value(QStringLiteral("key")).toString(), field.value(QStringLiteral("value")));
            }
            for (const Field &field : group.fields) {
                const auto value = values.constFind(field.definition.value(QStringLiteral("key")).toString());
                if (field.setValue && value != values.cend()) {
                    field.setValue(*value);
                }
            }
        }
    }
    if (auto *panel = findChild<QWidget *>(QStringLiteral("weatherAudioPanel"))) {
        static_cast<WeatherSoundPanel *>(panel)->refreshSelection();
    }
    if (refreshPreview_) {
        refreshPreview_();
    }
}

void WeatherDialog::accept() {
    if (name_->text().trimmed().isEmpty()) {
        QMessageBox::warning(this, windowTitle(), tr("Enter a weather name."));
        name_->setFocus();
        return;
    }
    if (fileName_ && !fileName_->isReadOnly()) {
        static const QRegularExpression pattern(QStringLiteral("^[a-z0-9][a-z0-9_-]*$"));
        if (!pattern.match(fileName()).hasMatch()) {
            QMessageBox::warning(this, windowTitle(),
                tr("Use lowercase letters, digits, underscores or hyphens in the file name."));
            fileName_->setFocus();
            return;
        }
    }
    for (const Group &group : groups_) {
        if (group.enabled && !group.enabled->isChecked()) {
            continue;
        }
        for (const Field &field : group.fields) {
            const QString kind = field.definition.value(QStringLiteral("kind")).toString();
            if (kind == QStringLiteral("sound")) {
                const QString path = field.value().toString();
                if (!path.isEmpty() && !isSoundPath(path)) {
                    QMessageBox::warning(this, windowTitle(),
                            tr("Choose a Sound Set or an imported project audio clip."));
                    return;
                }
            }
        }
    }
    if (saveRequested) {
        saveRequested();
    } else {
        QDialog::accept();
    }
}

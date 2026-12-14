#include "AudioRecordDialog.h"
#include "RecordTools.h"
#include "EnvironmentForm.h"

#include "AssetReferenceDrop.h"
#include "AudioPreview.h"
#include "AudioKnob.h"
#include "SoundAssetPicker.h"
#include "WeatherSoundPreview.h"

#include <QCheckBox>
#include <QComboBox>
#include <QDialogButtonBox>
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
#include <QPushButton>
#include <QRegularExpression>
#include <QScrollArea>
#include <QStandardItemModel>
#include <QTableWidget>
#include <QVBoxLayout>

namespace {

QLabel *fieldLabel(const QString &name, QWidget *editor, QWidget *parent) {
    auto *label = new QLabel(name, parent);
    label->setBuddy(editor);
    label->setToolTip(editor->toolTip());
    return label;
}

QString suggestFileName(QString name) {
    static const QRegularExpression marks(QStringLiteral("\\p{M}"));
    static const QRegularExpression separators(QStringLiteral("[^a-z0-9]+"));
    static const QRegularExpression edges(QStringLiteral("^_|_$"));
    name = name.normalized(QString::NormalizationForm_D).toLower();
    name.remove(marks);
    name.replace(separators, QStringLiteral("_"));
    return name.remove(edges);
}

struct MixerSection {
    QString name;
    QStringList fields;
    int row;
    int column;
    int columnSpan;
};

QList<MixerSection> mixerSections(const QString &type) {
    if (type == QStringLiteral("Reverb Profile")) {
        return {
            {QObject::tr("Predelay"), {QStringLiteral("predelay_msec"), QStringLiteral("predelay_feedback")}, 0, 0, 1},
            {QObject::tr("Mix"), {QStringLiteral("dry"), QStringLiteral("wet")}, 0, 1, 1},
            {QObject::tr("Reverb Tail"), {QStringLiteral("room_size"), QStringLiteral("damping"), QStringLiteral("spread"), QStringLiteral("hipass")}, 1, 0, 2}
        };
    }
    if (type == QStringLiteral("World Sound Descriptor")) {
        return {
            {QObject::tr("Playback"), {QStringLiteral("gain_db"), QStringLiteral("pitch_scale"), QStringLiteral("max_polyphony")}, 0, 0, 2},
            {QObject::tr("Spatial Attenuation"), {QStringLiteral("unit_size"), QStringLiteral("max_distance")}, 1, 0, 2}
        };
    }
    if (type == QStringLiteral("Music Type")) {
        return {
            {QObject::tr("Transitions"), {QStringLiteral("priority"), QStringLiteral("fade_seconds"), QStringLiteral("duck_db")}, 0, 0, 2},
            {QObject::tr("Silence Between Tracks"), {QStringLiteral("silence_min_seconds"), QStringLiteral("silence_max_seconds")}, 1, 0, 2}
        };
    }
    if (type == QStringLiteral("Weather Sound Layer")) {
        return {
            {QObject::tr("Activation"), {QStringLiteral("start_at"), QStringLiteral("full_at")}, 0, 0, 1},
            {QObject::tr("Levels"), {QStringLiteral("gain_db"), QStringLiteral("covered_gain_db")}, 0, 1, 1},
            {QObject::tr("One Shots"), {QStringLiteral("interval_min_seconds"), QStringLiteral("interval_max_seconds"), QStringLiteral("distance_m")}, 1, 0, 2}
        };
    }
    return {};
}

void addMixerSections(QFormLayout &form, const QString &type, const QStringList &order, QHash<QString, QWidget *> knobs) {
    if (knobs.isEmpty()) {
        return;
    }
    auto *mixer = new QWidget(form.parentWidget());
    auto *grid = new QGridLayout(mixer);
    grid->setContentsMargins(0, 4, 0, 0);
    grid->setColumnStretch(0, 1);
    grid->setColumnStretch(1, 1);
    int nextRow = 0;
    for (const MixerSection &section : mixerSections(type)) {
        auto *group = new EnvironmentSection(section.name, mixer);
        auto *controls = new QHBoxLayout(group->content);
        controls->setContentsMargins(4, 0, 4, 4);
        controls->setSpacing(7);
        for (const QString &field : section.fields) {
            if (QWidget *knob = knobs.take(field)) {
                controls->addWidget(knob, 0, Qt::AlignTop);
            }
        }
        if (controls->count() == 0) {
            delete group;
            continue;
        }
        controls->addStretch();
        grid->addWidget(group, section.row, section.column, 1, section.columnSpan);
        nextRow = qMax(nextRow, section.row + 1);
    }
    if (!knobs.isEmpty()) {
        auto *group = new EnvironmentSection(QObject::tr("Controls"), mixer);
        auto *controls = new QGridLayout(group->content);
        controls->setContentsMargins(4, 0, 4, 4);
        int index = 0;
        for (const QString &field : order) {
            if (auto *knob = knobs.value(field)) {
                controls->addWidget(knob, index / 4, index % 4, Qt::AlignTop);
                ++index;
            }
        }
        grid->addWidget(group, nextRow, 0, 1, 2);
    }
    form.addRow(mixer);
}

void setDialRange(AudioKnob &knob, const QString &id, double minimum) {
    if (id == QStringLiteral("priority")) {
        knob.setDialRange(-100, 100);
    } else if (id == QStringLiteral("fade_seconds") || id == QStringLiteral("start_at") || id == QStringLiteral("full_at")) {
        knob.setDialRange(minimum, 30);
    } else if (id.startsWith(QStringLiteral("silence_"))) {
        knob.setDialRange(minimum, 600);
    } else if (id.startsWith(QStringLiteral("interval_"))) {
        knob.setDialRange(minimum, 300);
    } else if (id == QStringLiteral("unit_size") || id == QStringLiteral("max_distance") || id == QStringLiteral("distance_m")) {
        knob.setDialRange(minimum, 1000);
    }
}

QString referenceName(const QJsonValue &value, const QMap<QString, QString> &choices) {
    if (value.isObject()) {
        const QString name = value.toObject().value(QStringLiteral("name")).toString();
        return name.isEmpty() ? QObject::tr("Embedded resource") : name;
    }
    const QString path = value.toString();
    return path.isEmpty() ? QObject::tr("None") : choices.value(path, QFileInfo(path).completeBaseName());
}

QString chooseReference(const QMap<QString, QString> &choices, const QString &initial, const WorkspacePaths &paths,
        QWidget *parent) {
    SoundAssetPicker picker(choices, QStringLiteral("audioRecordReference"), QObject::tr("Choose Audio Resource"), parent);
    picker.setPreviewWorkspace(paths);
    return picker.choosePath(initial);
}

}

AudioRecordDialog::AudioRecordDialog(QString type, const QJsonObject &data, Catalogues catalogues,
        const WorkspacePaths &paths, bool creating, QWidget *parent) :
    QDialog(parent), type_(std::move(type)), catalogues_(std::move(catalogues)), paths_(paths) {
    setObjectName(QStringLiteral("nativeAudioRecordDialog"));
    const bool reverb = type_ == QStringLiteral("Reverb Profile");
    resize(660, reverb ? 590 : 550);
    auto *layout = new QVBoxLayout(this);
    layout->setContentsMargins(9, 9, 9, 9);
    layout->setSpacing(5);
    auto *identity = new QFormLayout;
    layout->addLayout(identity);
    name_ = new QLineEdit(data.value(QStringLiteral("name")).toString(), this);
    name_->setObjectName(QStringLiteral("audioRecordName"));
    name_->setToolTip(tr("Display name used in the Object Window and resource pickers."));
    identity->addRow(fieldLabel(tr("&Name"), name_, this), name_);
    if (creating) {
        fileName_ = new QLineEdit(suggestFileName(name_->text()), this);
        fileName_->setObjectName(QStringLiteral("audioRecordFileName"));
        fileName_->setToolTip(tr("Permanent file name for the new Godot resource. Use lowercase letters, digits, underscores, or hyphens."));
        identity->addRow(fieldLabel(tr("&File name"), fileName_, this), fileName_);
        connect(name_, &QLineEdit::textChanged, fileName_, [this](const QString &name) {
            if (!fileName_->isReadOnly() && !fileName_->isModified()) {
                fileName_->setText(suggestFileName(name));
            }
        });
    }
    setTitle();
    const auto fields = data.value(QStringLiteral("fields")).toArray();
    auto *scroll = new QScrollArea(this);
    scroll->setFrameShape(QFrame::NoFrame);
    scroll->setWidgetResizable(true);
    auto *panel = new QWidget(scroll);
    auto *form = new QFormLayout(panel);
    form->setContentsMargins(0, 0, 8, 0);
    form->setVerticalSpacing(5);
    form->setRowWrapPolicy(QFormLayout::WrapLongRows);
    form->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    QHash<QString, QWidget *> knobs;
    QStringList knobOrder;
    for (const QJsonValue &definition : fields) {
        const QJsonObject field = definition.toObject();
        if (auto *editor = createEditor(field, panel)) {
            if (qobject_cast<AudioKnob *>(editor)) {
                const QString id = field.value(QStringLiteral("id")).toString();
                knobs.insert(id, editor);
                knobOrder.append(id);
            } else if (field.value("kind").toString() == "weighted") {
                form->addRow(editor);
            } else {
                form->addRow(fieldLabel(field.value(QStringLiteral("label")).toString(), editor, panel), editor);
            }
        }
    }
    addMixerSections(*form, type_, knobOrder, std::move(knobs));
    scroll->setWidget(panel);
    layout->addWidget(scroll, 1);
    if (reverb) {
        addReverbPreview(*layout);
    } else if (type_ == QStringLiteral("World Sound Descriptor")) {
        preview_ = new AudioPreview(paths, this);
        preview_->setToolTip(tr("Audition the selected source clip or Sound Set."));
        layout->addWidget(preview_);
    } else if (type_ == QStringLiteral("Weather Sound Layer")) {
        weatherPreview_ = new WeatherSoundPreview(paths_, data.value(QStringLiteral("path")).toString(), [this] {
            return audioData().value(QStringLiteral("values")).toObject();
        }, this);
        layout->addWidget(weatherPreview_);
    }
    applyDefaults(data);

    auto *buttons = new QDialogButtonBox(QDialogButtonBox::Save | QDialogButtonBox::Reset | QDialogButtonBox::Close, this);
    buttons->button(QDialogButtonBox::Save)->setToolTip(tr("Write the changes to the game resource and keep this record open."));
    auto *reset = buttons->button(QDialogButtonBox::Reset);
    reset->setText(tr("Reset Defaults"));
    reset->setToolTip(tr("Restore the editable properties to their baseline in this draft."));
    buttons->button(QDialogButtonBox::Close)->setToolTip(tr("Close the form and discard unsaved changes."));
    connect(buttons, &QDialogButtonBox::accepted, this, &AudioRecordDialog::accept);
    connect(buttons, &QDialogButtonBox::rejected, this, &AudioRecordDialog::reject);
    connect(reset, &QPushButton::clicked, this, [this] {
        if (resetRequested) {
            resetRequested();
        }
    });
    layout->addWidget(buttons);
}

QWidget *AudioRecordDialog::createEditor(const QJsonObject &field, QWidget *parent) {
    const QString id = field.value(QStringLiteral("id")).toString();
    const QString kind = field.value(QStringLiteral("kind")).toString();
    const QString tooltip = field.value(QStringLiteral("tooltip")).toString();
    Editor editor;
    QWidget *widget = nullptr;
    if (kind == QStringLiteral("bool")) {
        auto *box = new QCheckBox(parent);
        editor = {[box] { return QJsonValue(box->isChecked()); },
                  [box](const QJsonValue &value) { box->setChecked(value.toBool()); }};
        widget = box;
    } else if (kind == QStringLiteral("enum") || kind == QStringLiteral("bus")) {
        auto *box = new QComboBox(parent);
        const bool mixerBus = kind == QStringLiteral("bus");
        if (mixerBus) {
            box->addItem(tr("Default (Master)"), QString{});
        }
        for (const auto &choice : field.value(QStringLiteral("choices")).toArray()) {
            box->addItem(choice.toString(), choice.toString());
        }
        if (mixerBus) {
            editor = {[box] { return QJsonValue(box->currentData().toString()); },
                      [this, box](const QJsonValue &value) {
                const QString name = value.toString();
                int index = box->findData(name);
                if (index < 0 && !name.isEmpty()) {
                    box->addItem(tr("Unavailable: %1").arg(name), name);
                    index = box->count() - 1;
                    if (auto *model = qobject_cast<QStandardItemModel *>(box->model())) {
                        auto *item = model->item(index);
                        item->setEnabled(false);
                        item->setToolTip(tr("This bus was saved previously but is absent from the current mixer layout."));
                    }
                }
                box->setCurrentIndex(qMax(0, index));
            }};
        } else {
            editor = {[box] { return QJsonValue(box->currentIndex()); },
                      [box](const QJsonValue &value) { box->setCurrentIndex(value.toInt()); }};
        }
        connect(box, &QComboBox::currentIndexChanged, this, [this] {
            if (weatherPreview_) {
                weatherPreview_->draftChanged();
            }
        });
        widget = box;
    } else if (kind == QStringLiteral("int") || kind == QStringLiteral("number")) {
        const double minimum = field.value(QStringLiteral("min")).toDouble();
        const double maximum = field.value(QStringLiteral("max")).toDouble();
        const double step = field.value(QStringLiteral("step")).toDouble();
        const int decimals = step >= 1 ? 0 : step >= 0.1 ? 1 : 2;
        auto *knob = new AudioKnob(field.value(QStringLiteral("label")).toString(), minimum, maximum, step, decimals,
                                   field.value(QStringLiteral("suffix")).toString(), parent);
        setDialRange(*knob, id, minimum);
        if (type_ == QStringLiteral("Reverb Profile")) {
            connect(knob, &AudioKnob::valueChanged, this, [this] {
                if (reverbEnabled_ && reverbEnabled_->isChecked() && !reverbUpdate_.isActive()) {
                    reverbUpdate_.start();
                }
            });
        }
        connect(knob, &AudioKnob::valueChanged, this, [this] {
            if (weatherPreview_) {
                weatherPreview_->draftChanged();
            }
        });
        editor = {[knob] { return QJsonValue(knob->value()); },
                  [knob](const QJsonValue &value) { knob->setValue(value.toDouble()); }};
        widget = knob;
    } else if (kind == QStringLiteral("resource")) {
        widget = createReference(field, editor, parent);
    } else if (kind == QStringLiteral("weighted")) {
        widget = createTracks(field, editor, parent);
    }
    if (widget) {
        widget->setObjectName(QStringLiteral("audioRecord_") + id);
        widget->setToolTip(tooltip);
        editors_.insert(id, std::move(editor));
    }
    return widget;
}

QMap<QString, QString> AudioRecordDialog::choicesFor(const QJsonObject &field) const {
    QMap<QString, QString> result;
    for (const QJsonValue &type : field.value(QStringLiteral("references")).toArray()) {
        const auto catalogue = catalogues_.constFind(type.toString());
        if (catalogue != catalogues_.cend()) {
            result.insert(*catalogue);
        }
    }
    return result;
}

bool AudioRecordDialog::acceptsReference(const QJsonArray &types, const QString &type, const QString &path) const {
    const auto catalogue = catalogues_.constFind(type);
    return types.contains(QJsonValue(type)) && catalogue != catalogues_.cend() && catalogue->contains(path);
}

QWidget *AudioRecordDialog::createReference(const QJsonObject &field, Editor &editor, QWidget *parent) {
    auto *container = new QWidget(parent);
    auto *layout = new QHBoxLayout(container);
    layout->setContentsMargins(0, 0, 0, 0);
    auto *pick = new QPushButton(container);
    pick->setAutoDefault(false);
    pick->setToolTip(field.value(QStringLiteral("tooltip")).toString() + tr(" Click to search the catalogue or drop a matching record."));
    const auto title = field.value("label").toString(field.value("id").toString());
    auto *clear = recordTool(container, "AreaRemove", tr("Clear %1").arg(title), "clear_" + field.value("id").toString());
    pick->setIcon(Appearance::recordIcon("Open"));
    pick->setAccessibleName(tr("Choose %1").arg(title));
    pick->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Fixed);
    pick->setMinimumWidth(110);
    clear->setToolTip(tr("Remove the current resource assignment."));
    layout->addWidget(pick, 1);
    layout->addWidget(clear);
    container->setFocusProxy(pick);
    const auto choices = choicesFor(field);
    const bool audioSource = field.value(QStringLiteral("id")).toString() == QStringLiteral("stream");
    const auto set = [this, pick, clear, choices, audioSource](const QJsonValue &value) {
        pick->setProperty("referencePath", QVariant::fromValue(value));
        pick->setText(referenceName(value, choices));
        clear->setEnabled(value.isObject() || !value.toString().isEmpty());
        if (audioSource && preview_) {
            preview_->setSource(value.toString());
        }
        if (weatherPreview_) {
            weatherPreview_->draftChanged();
        }
    };
    const auto get = [pick] { return pick->property("referencePath").value<QJsonValue>(); };
    editor = {get, set};
    const QJsonArray types = field.value(QStringLiteral("references")).toArray();
    AssetReferenceDrop::install(pick, [this, types](const AssetReferenceDrop::Asset &asset) {
        return acceptsReference(types, asset.type, asset.path);
    }, [set](const AssetReferenceDrop::Asset &asset) { set(asset.path); });
    connect(pick, &QPushButton::clicked, this, [this, choices, get, set] {
        const QString path = chooseReference(choices, get().toString(), paths_, this);
        if (!path.isEmpty()) {
            set(path);
        }
    });
    connect(clear, &QToolButton::clicked, this, [set] { set(QString()); });
    return container;
}

QWidget *AudioRecordDialog::createTracks(const QJsonObject &field, Editor &editor, QWidget *parent) {
    auto *container = new QWidget(parent);
    auto *layout = new QVBoxLayout(container);
    layout->setContentsMargins(0, 0, 0, 0);
    auto *table = new EnvironmentTable(container, 138, [](const QTableWidget &view, int row, int column) -> QVariant {
        if (column == 1) {
            return static_cast<AudioKnob *>(view.cellWidget(row, 1))->value();
        }
        return view.item(row, 0)->text();
    });
    table->setMinimumHeight(135);
    table->setToolTip(field.value(QStringLiteral("tooltip")).toString());
    table->setHorizontalHeaderLabels({tr("Sound Descriptor"), tr("Weight")});
    table->horizontalHeaderItem(0)->setToolTip(tr("Double-click the track to assign another sound descriptor."));
    table->horizontalHeaderItem(1)->setToolTip(tr("Chance relative to other tracks. Weight 1 is the default and zero excludes it."));
    table->horizontalHeader()->setToolTip(tr("Click to sort the view or drag a divider to resize. A third click restores track order."));
    table->verticalHeader()->setVisible(false);
    table->setSelectionBehavior(QAbstractItemView::SelectRows);
    table->setSelectionMode(QAbstractItemView::SingleSelection);
    table->setEditTriggers(QAbstractItemView::NoEditTriggers);
    container->setFocusProxy(table);

    const auto choices = choicesFor(field);
    const auto setTrack = [choices](QTableWidgetItem *item, const QJsonValue &path) {
        item->setText(referenceName(path, choices));
        item->setData(Qt::UserRole, QVariant::fromValue(path));
        item->setToolTip(path.toString());
    };
    const auto append = [table, setTrack](const QJsonValue &path, double weight) {
        const int row = table->rowCount();
        table->insertRow(row);
        auto *track = new QTableWidgetItem;
        setTrack(track, path);
        table->setItem(row, 0, track);
        auto *weightKnob = new AudioKnob({}, 0.0, 3.402823466e38, 0.1, 2, {}, table);
        weightKnob->setCompact(true);
        weightKnob->setDialRange(0.0, 10.0);
        weightKnob->setToolTip(QObject::tr("Chance relative to the other tracks. Zero excludes this track."));
        weightKnob->setValue(weight);
        table->setRowHeight(row, qMax(42, weightKnob->sizeHint().height()));
        table->setCellWidget(row, 1, weightKnob);
    };
    editor = {
        [table] {
            QJsonArray rows;
            for (int row = 0; row < table->rowCount(); ++row) {
                const auto *knob = static_cast<AudioKnob *>(table->cellWidget(row, 1));
                rows.append(QJsonObject{{QStringLiteral("path"), table->item(row, 0)->data(Qt::UserRole).value<QJsonValue>()},
                                        {QStringLiteral("weight"), knob->value()}});
            }
            return QJsonValue(rows);
        },
        [table, append](const QJsonValue &value) {
            table->setRowCount(0);
            for (const auto &entry : value.toArray()) {
                const auto row = entry.toObject();
                append(row.value(QStringLiteral("path")), row.value(QStringLiteral("weight")).toDouble(1.0));
            }
        }
    };
    auto *buttons = new QHBoxLayout;
    buttons->setSpacing(2);
    buttons->addWidget(fieldLabel(field.value("label").toString(tr("Tracks")), table, container));
    buttons->addStretch();
    auto *add = recordTool(container, "AreaAdd", tr("Add Track"), "musicAddTrack");
    auto *replace = recordTool(container, "Replace", tr("Replace Track"), "musicReplaceTrack");
    auto *remove = recordTool(container, "AreaRemove", tr("Remove Track"), "musicRemoveTrack");
    add->setToolTip(tr("Find a sound descriptor to add to this music type, or drop it from the Object Window."));
    replace->setToolTip(tr("Choose another sound descriptor for the selected track and retain its weight."));
    remove->setToolTip(tr("Remove the selected track and its weight."));
    for (auto *button : {add, replace, remove}) buttons->addWidget(button);
    layout->addLayout(buttons);
    layout->addWidget(table, 1);
    const auto addTrack = [table, append](const QString &path) {
        if (!path.isEmpty()) {
            append(path, 1.0);
            table->setCurrentCell(table->rowCount() - 1, 0);
        }
    };
    const QJsonArray types = field.value(QStringLiteral("references")).toArray();
    const auto canAssign = [this, types](const AssetReferenceDrop::Asset &asset) {
        return acceptsReference(types, asset.type, asset.path);
    };
    const auto assign = [addTrack](const AssetReferenceDrop::Asset &asset) { addTrack(asset.path); };
    AssetReferenceDrop::install(table->viewport(), canAssign, assign);
    AssetReferenceDrop::install(add, canAssign, assign);
    connect(add, &QToolButton::clicked, this, [this, choices, addTrack] {
        const QString path = chooseReference(choices, {}, paths_, this);
        addTrack(path);
    });
    const auto replaceTrack = [this, table, choices, setTrack] {
        auto *item = table->item(table->currentRow(), 0);
        if (!item) {
            return;
        }
        const QString path = chooseReference(choices, item->data(Qt::UserRole).value<QJsonValue>().toString(), paths_, this);
        if (!path.isEmpty()) {
            setTrack(item, path);
        }
    };
    connect(replace, &QToolButton::clicked, table, replaceTrack);
    connect(table, &QTableWidget::cellDoubleClicked, table, [replaceTrack](int, int column) {
        if (column == 0) {
            replaceTrack();
        }
    });
    connect(remove, &QToolButton::clicked, table, [table] {
        if (table->currentRow() >= 0) {
            table->removeRow(table->currentRow());
        }
    });
    const auto updateButtons = [table, replace, remove] {
        const bool selected = table->currentRow() >= 0;
        replace->setEnabled(selected);
        remove->setEnabled(selected);
    };
    connect(table, &QTableWidget::itemSelectionChanged, table, updateButtons);
    updateButtons();
    return container;
}

void AudioRecordDialog::addReverbPreview(QVBoxLayout &layout) {
    auto *panel = new QGroupBox(tr("Reverb Preview"), this);
    auto *contents = new QVBoxLayout(panel);
    contents->setSpacing(4);
    auto *controls = new QHBoxLayout;
    auto *source = new QPushButton(Appearance::recordIcon("Open"), tr("Choose Sound..."), panel);
    source->setObjectName(QStringLiteral("reverbPreviewSource"));
    source->setAutoDefault(false);
    source->setToolTip(tr("Choose or drop a project sound source to audition with this reverb profile."));
    reverbEnabled_ = new QCheckBox(tr("Reverb Enabled"), panel);
    reverbEnabled_->setObjectName(QStringLiteral("reverbPreviewEnabled"));
    reverbEnabled_->setChecked(true);
    reverbEnabled_->setToolTip(tr("Bypass the reverb during the audition to compare with the dry sound. Playback and Loop continue."));
    reverbLoop_ = new QCheckBox(tr("Loop"), panel);
    reverbLoop_->setObjectName(QStringLiteral("reverbPreviewLoop"));
    reverbLoop_->setToolTip(tr("Repeat the sound while adjusting the reverb controls."));
    controls->addWidget(source, 1);
    controls->addWidget(reverbEnabled_);
    controls->addWidget(reverbLoop_);
    contents->addLayout(controls);
    preview_ = new AudioPreview(paths_, panel);
    preview_->setToolTip(tr("Play or stop the audition. Reverb controls update the same playback."));
    contents->addWidget(preview_);
    layout.addWidget(panel);

    const QJsonArray types{QStringLiteral("Sound Clip"), QStringLiteral("Sound Descriptor")};
    const auto choices = choicesFor({{QStringLiteral("references"), types}});
    const auto setSource = [this, source, choices](const QString &path) {
        if (!path.isEmpty() && path != reverbSource_) {
            reverbSource_ = path;
            source->setText(referenceName(QJsonValue(path), choices));
            preview_->setSource(path);
        }
    };
    AssetReferenceDrop::install(source, [this, types](const AssetReferenceDrop::Asset &asset) {
        return acceptsReference(types, asset.type, asset.path);
    }, [setSource](const AssetReferenceDrop::Asset &asset) { setSource(asset.path); });
    connect(source, &QPushButton::clicked, this, [this, choices, setSource] {
        setSource(chooseReference(choices, reverbSource_, paths_, this));
    });
    reverbUpdate_.setSingleShot(true);
    reverbUpdate_.setInterval(40);
    connect(&reverbUpdate_, &QTimer::timeout, this, &AudioRecordDialog::updateReverbPreview);
    connect(reverbEnabled_, &QCheckBox::toggled, this, &AudioRecordDialog::updateReverbPreview);
    connect(reverbLoop_, &QCheckBox::toggled, this, &AudioRecordDialog::updateReverbPreview);
}

void AudioRecordDialog::updateReverbPreview() {
    if (preview_ && reverbEnabled_ && reverbLoop_) {
        reverbUpdate_.stop();
        const QJsonObject parameters = reverbEnabled_->isChecked() ?
                audioData().value(QStringLiteral("values")).toObject() : QJsonObject{};
        preview_->setReverb(parameters, reverbLoop_->isChecked());
    }
}

QJsonObject AudioRecordDialog::audioData() const {
    QJsonObject values;
    for (auto it = editors_.cbegin(); it != editors_.cend(); ++it) {
        values.insert(it.key(), it.value().get());
    }
    return {{QStringLiteral("name"), name_->text().trimmed()}, {QStringLiteral("values"), values}};
}

QString AudioRecordDialog::fileName() const {
    return fileName_ ? fileName_->text().trimmed() : QString();
}

void AudioRecordDialog::setTitle() {
    const bool creating = fileName_ && !fileName_->isReadOnly();
    const QString name = name_->text().trimmed();
    setWindowTitle(creating ? tr("New %1").arg(type_) : name.isEmpty() ? tr("Edit %1").arg(type_) : tr("%1 — %2").arg(type_, name));
}

void AudioRecordDialog::recordSaved(const QString &resourcePath, const QString &name) {
    if (fileName_) {
        fileName_->setText(QFileInfo(resourcePath).completeBaseName());
        fileName_->setReadOnly(true);
    }
    if (weatherPreview_) {
        weatherPreview_->setRecordPath(resourcePath);
    }
    setWindowTitle(tr("%1 — %2").arg(type_, name));
}

void AudioRecordDialog::applyDefaults(const QJsonObject &data) {
    const QJsonObject values = data.value(QStringLiteral("values")).toObject();
    for (auto it = values.begin(); it != values.end(); ++it) {
        const auto editor = editors_.constFind(it.key());
        if (editor != editors_.cend()) {
            editor->set(it.value());
        }
    }
    updateReverbPreview();
}

void AudioRecordDialog::accept() {
    if (name_->text().trimmed().isEmpty()) {
        QMessageBox::information(this, tr("Record Name"), tr("Enter a display name for this audio record."));
        name_->setFocus();
        return;
    }
    static const QRegularExpression validName(QStringLiteral("^[a-z0-9_-]+$"));
    if (fileName_ && !fileName_->isReadOnly() && !validName.match(fileName()).hasMatch()) {
        QMessageBox::information(this, tr("File Name"), tr("Use lowercase letters, digits, underscores, or hyphens for the file name."));
        fileName_->setFocus();
        return;
    }
    if (saveRequested) {
        saveRequested();
    } else {
        QDialog::accept();
    }
}

#include "EnvironmentDialog.h"

#include "AssetReferenceDrop.h"
#include "AuthoringNumberBox.h"
#include "AuthoringSlider.h"
#include "EnvironmentForm.h"
#include "PreviewWeatherState.h"
#include "WeatherPreviewPane.h"

#include <QCheckBox>
#include <QColorDialog>
#include <QComboBox>
#include <QCompleter>
#include <QDir>
#include <QFileDialog>
#include <QFormLayout>
#include <QGridLayout>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QMessageBox>
#include <QPushButton>
#include <QRegularExpression>
#include <QScrollBar>
#include <QShortcut>
#include <QSignalBlocker>
#include <QSplitter>
#include <QToolButton>

#include <cmath>
#include <utility>

namespace {

QString display(const QString &id) {
    QString text = id;
    text.replace(u'_', u' ');
    if (!text.isEmpty()) text[0] = text.at(0).toUpper();
    return text;
}

QString stem(QString name) {
    name = name.normalized(QString::NormalizationForm_D).toLower();
    name.remove(QRegularExpression("\\p{Mn}"));
    name.replace(QRegularExpression("[^a-z0-9]+"), "_");
    return name.remove(QRegularExpression("^_+|_+$")).left(63);
}

QPushButton *button(QWidget *parent, const QString &label, const QString &tip) {
    auto *item = new QPushButton(label, parent);
    item->setAutoDefault(false);
    item->setToolTip(tip);
    return item;
}

QString tooltip(const QJsonObject &field) {
    const auto id = field.value("id").toString();
    if (id == "time_of_day") return QObject::tr("Starting hour of the game clock. 12 is noon. Local Time in the preview can be adjusted independently.");
    if (id == "day_length_seconds") return QObject::tr("Real seconds in one simulated cycle. Zero pauses it. Separate day and night speeds use Clock Settings.");
    if (id == "start_weather") return QObject::tr("Initial weather before climate changes. None uses the sky's own fallback. The preview can compare this with Global Weather.");
    if (id == "climate") return QObject::tr("Default weather schedule for the world. None keeps the starting weather. Regions may supply their own weather or climate.");
    if (id == "use_system_time") return QObject::tr("Use the system clock in game. The editor keeps its own preview time.");
    if (id == "north_rotation") return QObject::tr("Rotate geographic north in degrees around the world's up axis.");
    if (id == "latitude") return QObject::tr("Latitude in degrees for the Sun's path. Positive values are north of the equator.");
    if (id == "override_start_weather") return QObject::tr("Enable only the selected Start Weather Overrides at startup. The saved Weather preset is unchanged.");
    if (field.value("kind") == "settings")
        return QObject::tr("Enable custom %1 on this Environment. Turn off to clear the assignment and use the rig's fallback. Editing copies the settings locally.").arg(display(id).toLower());
    if (field.value("kind") == "Object")
        return QObject::tr("Choose a project %1 for %2. Clearing the reference leaves this slot unassigned.").arg(field.value("class").toString(), display(id).toLower());
    if (field.value("kind") == "Array")
        return QObject::tr("Edit %1 in order. Add appends an item. Remove Last drops the final item.").arg(display(id).toLower());
    const auto range = field.value("range").toString().split(',');
    QString text = QObject::tr("%1 in %2.").arg(display(id), field.value("section").toString().isEmpty()
            ? field.value("group").toString(QObject::tr("this Environment")) : field.value("section").toString());
    if (range.size() > 1) text += QObject::tr(" Slider range %1 to %2.").arg(range[0], range[1]);
    return text + QObject::tr(" Reset restores the value loaded for this draft.");
}

bool matches(const QJsonObject &field, const QString &query) {
    if (query.isEmpty()) return true;
    const auto info = field.value("group").toString() + ' ' + field.value("section").toString()
        + ' ' + display(field.value("id").toString());
    if (info.contains(query, Qt::CaseInsensitive)) return true;
    for (const auto &child : field.value("fields").toArray()) {
        if (matches(child.toObject(), query)) return true;
    }
    return false;
}

} // namespace

EnvironmentDialog::EnvironmentDialog(const WorkspacePaths &paths, const QString &path, QWidget *parent)
    : QDialog(parent, Qt::Window), paths_(paths) {
    setObjectName("environmentDialog");
    setWindowTitle(tr("Environment"));
    auto *outer = new QVBoxLayout(this);
    form_ = new QWidget(this);
    auto *layout = new QVBoxLayout(form_);
    layout->setContentsMargins(0, 0, 0, 0);
    outer->addWidget(form_, 1);

    auto *identity = new QHBoxLayout;
    name_ = new QLineEdit(form_);
    name_->setObjectName("environmentName");
    name_->setPlaceholderText(tr("Environment name"));
    name_->setToolTip(tr("Display name in the Object Window and in world settings."));
    name_->setMaxLength(128);
    id_ = new QLineEdit(form_);
    id_->setObjectName("environmentId");
    id_->setPlaceholderText(tr("Generated from name"));
    id_->setToolTip(tr("File name in data/environments. Start with a lowercase letter. Use lowercase letters, digits and underscores."));
    id_->setMaxLength(63);
    unique_ = button(form_, tr("Make Unique"), tr("Create a new independent record from the current settings. Save it before assigning it to a world."));
    identity->addWidget(new QLabel(tr("Name"), form_));
    identity->addWidget(name_, 3);
    identity->addWidget(new QLabel(tr("ID"), form_));
    identity->addWidget(id_, 2);
    identity->addWidget(unique_);
    layout->addLayout(identity);

    auto *worldRow = new QHBoxLayout;
    world_ = new QComboBox(form_);
    world_->setObjectName("environmentWorld");
    world_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    world_->setToolTip(tr("Select an existing world for capture or assignment. Selecting a world alone does not change it."));
    worldRow->addWidget(new QLabel(tr("Worldspace"), form_));
    worldRow->addWidget(world_, 1);
    capture_ = button(form_, tr("Create from World"), tr("Read the selected world's saved sky, clock, weather and settings into a new unsaved Environment."));
    assign_ = button(form_, tr("Assign to World"), tr("Save this Environment reference on the selected world. Global lighting and climate change. The terrain is unchanged."));
    worldRow->addWidget(capture_);
    worldRow->addWidget(assign_);
    usage_ = new QLabel(form_);
    usage_->setMinimumWidth(90);
    worldRow->addWidget(usage_);
    layout->addLayout(worldRow);

    auto *split = new QSplitter(Qt::Horizontal, form_);
    split->setChildrenCollapsible(false);
    auto *sidebar = new QWidget(split);
    auto *links = new QVBoxLayout(sidebar);
    links->setContentsMargins(0, 0, 0, 0);
    search_ = new QLineEdit(sidebar);
    search_->setClearButtonEnabled(true);
    search_->setPlaceholderText(tr("Find a setting"));
    search_->setToolTip(tr("Search all Dynamic Sky settings. Select a matching group to view its controls."));
    categories_ = new QListWidget(sidebar);
    categories_->setObjectName("environmentGroups");
    categories_->setToolTip(tr("Choose a Dynamic Sky group to edit. Unchanged settings retain their original values."));
    categories_->setWordWrap(true);
    links->addWidget(search_);
    links->addWidget(categories_, 1);
    sidebar->setMinimumWidth(144);
    scroll_ = new QScrollArea(split);
    scroll_->setWidgetResizable(true);
    scroll_->setFrameShape(QFrame::NoFrame);
    scroll_->setMinimumWidth(282);
    auto *right = new QWidget(split);
    auto *live = new QVBoxLayout(right);
    live->setContentsMargins(0, 0, 0, 0);
    preview_ = new WeatherPreviewPane(paths, right, right);
    live->addWidget(preview_->controls());
    live->addWidget(preview_, 1);
    split->setSizes({190, 363, 510});
    split->setStretchFactor(2, 1);
    layout->addWidget(split, 1);

    auto *bottom = new QHBoxLayout;
    status_ = new QLabel(this);
    status_->setTextFormat(Qt::PlainText);
    status_->setWordWrap(true);
    status_->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
    outer->addWidget(status_);
    undoButton_ = button(this, tr("Undo"), tr("Undo the last draft setting change (Ctrl+Z)."));
    redoButton_ = button(this, tr("Redo"), tr("Restore the last undone draft change (Ctrl+Y)."));
    reload_ = button(this, tr("Reload"), tr("Reload the saved source and refresh world assignments after external changes."));
    resetButton_ = button(this, tr("Reset Defaults"), tr("Restore the factory Dynamic Sky configuration to this draft, keeping its name and ID."));
    save_ = button(this, tr("Save"), tr("Publish the Environment to the project. Every world using this record will see the change."));
    save_->setObjectName("saveEnvironment");
    auto *close = button(this, tr("Close"), tr("Close this editor. You will be asked about unsaved changes."));
    bottom->addWidget(undoButton_);
    bottom->addWidget(redoButton_);
    bottom->addWidget(reload_);
    bottom->addWidget(resetButton_);
    bottom->addStretch();
    bottom->addWidget(save_);
    bottom->addWidget(close);
    outer->addLayout(bottom);
    connect(close, &QPushButton::clicked, this, &EnvironmentDialog::reject);
    connect(save_, &QPushButton::clicked, this, &EnvironmentDialog::save);
    connect(assign_, &QPushButton::clicked, this, &EnvironmentDialog::assign);
    connect(undoButton_, &QPushButton::clicked, this, [this] { history(-1); });
    connect(redoButton_, &QPushButton::clicked, this, [this] { history(1); });
    connect(new QShortcut(QKeySequence::Undo, this), &QShortcut::activated, undoButton_, &QPushButton::click);
    connect(new QShortcut(QKeySequence::Redo, this), &QShortcut::activated, redoButton_, &QPushButton::click);
    connect(reload_, &QPushButton::clicked, this, [this] { if (confirmDiscard()) load(source_); });
    connect(resetButton_, &QPushButton::clicked, this, [this] { load({}, true); });
    connect(capture_, &QPushButton::clicked, this, [this] {
        if (confirmDiscard()) load(world_->currentData().toJsonObject().value("path").toString());
    });
    connect(unique_, &QPushButton::clicked, this, [this] {
        path_.clear();
        id_->setReadOnly(false);
        id_->setModified(false);
        name_->setText(recordName().left(54) + tr(" Copy"));
        name_->selectAll();
        name_->setFocus();
        status_->setText(tr("Choose a new name and ID. Saving this copy leaves the original and its worlds unchanged."));
        updateActions();
    });
    connect(name_, &QLineEdit::textChanged, this, [this] {
        if (!id_->isReadOnly() && !id_->isModified()) id_->setText(stem(recordName()));
        updateActions();
    });
    connect(id_, &QLineEdit::textChanged, this, &EnvironmentDialog::updateActions);
    connect(world_, &QComboBox::currentIndexChanged, this, &EnvironmentDialog::updateActions);
    connect(categories_, &QListWidget::currentRowChanged, this, &EnvironmentDialog::showFields);
    connect(search_, &QLineEdit::textChanged, this, [this] {
        const auto text = search_->text().trimmed();
        int first = -1;
        for (int i = 0; i < categories_->count(); ++i) {
            auto *item = categories_->item(i);
            bool show = false;
            for (const auto &row : fields_) {
                const auto f = row.toObject();
                if (f.value("group").toString() == item->text() && matches(f, text)) {
                    show = true;
                    break;
                }
            }
            item->setHidden(!show);
            if (show && first < 0) first = i;
        }
        if (!categories_->currentItem() || categories_->currentItem()->isHidden()) categories_->setCurrentRow(first);
        showFields();
    });
    resize(1160, 726);
    load(path);
}

QString EnvironmentDialog::recordName() const {
    return name_->text().trimmed();
}

bool EnvironmentDialog::modified() const {
    return !changes_.isEmpty() || reset_ || recordName() != originalName_ ||
        (path_.isEmpty() && !id_->text().isEmpty());
}

void EnvironmentDialog::saveChanges(SaveResult done) {
    if (writing_) {
        saveResults_.append(std::move(done));
    } else if (!modified()) {
        done(true, {});
    } else if (busy_ || !save_->isEnabled()) {
        const auto error = busy_ ? tr("Wait for the Environment to finish loading.") :
                                  tr("Enter an Environment name and ID before saving.");
        status_->setText(error);
        done(false, error);
    } else {
        saveResults_.append(std::move(done));
        save();
    }
}

void EnvironmentDialog::discardChanges() {
    if (writing_) return;
    changes_ = {};
    reset_ = false;
    undo_.clear();
    redo_.clear();
    name_->setText(originalName_);
    id_->setText(QFileInfo(path_).baseName());
    updateActions();
}

bool EnvironmentDialog::confirmDiscard() {
    return !modified() || QMessageBox::question(this, tr("Unsaved Environment"), tr("Discard the unsaved Environment draft?"),
            QMessageBox::Discard | QMessageBox::Cancel, QMessageBox::Cancel) == QMessageBox::Discard;
}

void EnvironmentDialog::reject() {
    if (!writing_ && confirmDiscard()) QDialog::reject();
}

void EnvironmentDialog::updateActions() {
    const bool ready = !busy_ && !revision_.isEmpty();
    const auto world = world_->currentData().toJsonObject();
    form_->setEnabled(ready);
    capture_->setEnabled(ready && !world.isEmpty());
    unique_->setEnabled(ready && !path_.isEmpty());
    reload_->setEnabled(!busy_);
    resetButton_->setEnabled(ready);
    undoButton_->setEnabled(ready && !undo_.isEmpty());
    redoButton_->setEnabled(ready && !redo_.isEmpty());
    assign_->setEnabled(ready && !world.isEmpty() && !path_.isEmpty() && !modified() && world.value("environment").toString() != path_);
    save_->setEnabled(ready && modified() && !id_->text().isEmpty() && !recordName().isEmpty());
    const auto title = path_.isEmpty() ? tr("New Environment") : tr("Environment — %1").arg(recordName());
    setWindowTitle(title + (modified() ? " *" : ""));
    QStringList names;
    for (int i = 0; !path_.isEmpty() && i < world_->count(); ++i) {
        if (world_->itemData(i).toJsonObject().value("environment").toString() == path_) names.append(world_->itemText(i));
    }
    usage_->setText(tr("Used by %1").arg(names.size()));
    usage_->setToolTip(names.isEmpty() ? tr("No world currently references this Environment.") : names.join('\n'));
}

void EnvironmentDialog::submit(QJsonObject request, ContentBridge::Completion callback) {
    if (busy_) return;
    request.insert("action", "environment");
    busy_ = true;
    writing_ = request.value("operation") != "read";
    updateActions();
    const auto target = request.value("operation") == "save" ? request.value("path").toString() : QString{};
    bridge_.submit(paths_, request, [this, callback = std::move(callback), target](QJsonObject reply) {
        const auto results = std::exchange(saveResults_, {});
        busy_ = false;
        writing_ = false;
        if (reply.value("ok").toBool() && !target.isEmpty() &&
                (reply.value("source").toString() != target || reply.value("revision").toString().isEmpty())) {
            reply = {{"ok", false}, {"error", tr("Godot did not confirm the saved Environment and its revision.")}};
        }
        if (!reply.value("ok").toBool()) {
            status_->setText(reply.value("error").toString(tr("Environment request failed.")));
        }
        callback(reply);
        updateActions();
        const bool ok = reply.value("ok").toBool();
        const auto error = ok ? QString{} : status_->text();
        for (const auto &done : results) done(ok, error);
    });
}

void EnvironmentDialog::load(const QString &source, bool reset) {
    status_->setText(tr("Reading Dynamic Sky settings…"));
    if (revision_.isEmpty()) source_ = source;
    submit({{"operation", "read"}, {"path", source}}, [this, reset](const QJsonObject &reply) {
        if (reply.value("ok").toBool()) populate(reply, reset);
    });
}

void EnvironmentDialog::populate(const QJsonObject &reply, bool reset) {
    const auto group = categories_->currentItem() ? categories_->currentItem()->text() : QString{};
    if (!reset) {
        source_ = reply.value("source").toString();
        revision_ = reply.value("revision").toString();
        path_ = source_.endsWith(".tres") ? source_ : QString{};
        id_->setReadOnly(!path_.isEmpty());
        originalName_ = reply.value("name").toString();
        id_->setText(QFileInfo(path_).baseName());
        name_->setText(originalName_);
        undo_.clear();
    } else {
        undo_.append({{"fields", fields_}, {"changes", changes_}, {"reset", reset_}});
    }
    reset_ = reset;
    redo_.clear();
    mergeKey_.clear();
    fields_ = reply.value("fields").toArray();
    choices_ = reply.value("choices").toObject();
    changes_ = {};
    populateWorlds(reply.value("worlds").toArray());
    if (!reset && source_.endsWith(".tscn")) {
        name_->setText(world_->currentText() + tr(" Environment"));
    }
    {
        const QSignalBlocker blocker(categories_);
        categories_->clear();
        for (const auto &row : fields_) {
            const QString title = row.toObject().value("group").toString();
            if (categories_->findItems(title, Qt::MatchExactly).isEmpty()) categories_->addItem(title);
        }
        const auto previous = categories_->findItems(group, Qt::MatchExactly);
        categories_->setCurrentRow(previous.isEmpty() ? 0 : categories_->row(previous.first()));
    }
    search_->clear();
    showFields();
    updateDraft();
    status_->setText(reset ? tr("Factory settings loaded into the draft. Undo or save to continue.") :
            (path_.isEmpty() ? tr("Save a named Environment, then assign it to a world.") :
            tr("Editing the shared record. Use Make Unique to keep other worlds unchanged.")));
}

void EnvironmentDialog::populateWorlds(const QJsonArray &worlds) {
    const auto previous = world_->currentData().toJsonObject().value("path").toString();
    const QSignalBlocker blocker(world_);
    world_->clear();
    for (const auto &value : worlds) {
        const auto world = value.toObject();
        world_->addItem(world.value("name").toString(), world);
        if (world.value("path") == previous) world_->setCurrentIndex(world_->count() - 1);
    }
}

void EnvironmentDialog::save() {
    if (!save_->isEnabled()) return;
    const QString target = path_.isEmpty() ? "res://data/environments/" + id_->text().trimmed() + ".tres" : path_;
    status_->setText(tr("Saving Environment…"));
    submit({{"operation", "save"}, {"source", source_}, {"revision", revision_}, {"path", target},
            {"name", recordName()}, {"changes", changes_}, {"reset", reset_}}, [this](const QJsonObject &reply) {
        if (!reply.value("ok").toBool()) return;
        populate(reply);
        status_->setText(tr("Environment saved. Use Assign to World to change a world's profile."));
        PreviewWeatherState::instance()->environmentPublished({}, path_);
        if (published) published(path_);
    });
}

void EnvironmentDialog::assign() {
    if (!assign_->isEnabled()) return;
    auto world = world_->currentData().toJsonObject();
    const auto level = world.value("path").toString();
    if (QMessageBox::question(this, tr("Assign Environment"),
            tr("Use %1 for %2? This updates the saved world.").arg(recordName(), world_->currentText())) != QMessageBox::Yes) return;
    if (canAssign && !canAssign(level)) return;
    status_->setText(tr("Assigning Environment…"));
    submit({{"operation", "assign"}, {"path", path_}, {"revision", revision_}, {"level", level},
            {"level_revision", world.value("revision")}}, [this, level](const QJsonObject &reply) {
        if (reply.value("ok").toBool()) {
            populateWorlds(reply.value("worlds").toArray());
            status_->setText(tr("Assigned %1 to %2.").arg(recordName(), world_->currentText()));
            PreviewWeatherState::instance()->environmentPublished(level, path_);
            if (published) published(path_);
        }
        if (assignmentFinished) assignmentFinished(level);
    });
}

void EnvironmentDialog::change(const QString &key, const QJsonValue &value, const QJsonValue &base) {
    if (busy_ || changes_.value(key).toVariant() == value.toVariant()) {
        if (changes_.contains(key) || busy_) return;
    }
    const auto previous = changes_;
    if (value == base) changes_.remove(key);
    else changes_.insert(key, value);
    if (previous == changes_) return;
    if (mergeKey_ != key || !lastChange_.isValid() || lastChange_.elapsed() > 550) {
        undo_.append({{"fields", fields_}, {"changes", previous}, {"reset", reset_}});
        if (undo_.size() > 150) undo_.removeFirst();
    }
    mergeKey_ = key;
    lastChange_.restart();
    redo_.clear();
    status_->setText(tr("Previewing unsaved settings."));
    updateDraft();
}

void EnvironmentDialog::history(int step) {
    auto &from = step < 0 ? undo_ : redo_;
    auto &to = step < 0 ? redo_ : undo_;
    if (from.isEmpty() || busy_) return;
    to.append({{"fields", fields_}, {"changes", changes_}, {"reset", reset_}});
    const auto state = from.takeLast();
    changes_ = state.value("changes").toObject();
    reset_ = state.value("reset").toBool();
    fields_ = state.value("fields").toArray();
    mergeKey_.clear();
    showFields();
    updateDraft();
}

void EnvironmentDialog::updateDraft() {
    int minute = -1;
    if (mergeKey_.isEmpty() || mergeKey_ == "time_of_day") {
        for (const auto &row : fields_) {
            if (row.toObject().value("id") == "time_of_day") {
                minute = qRound(changes_.value("time_of_day").toDouble(row.toObject().value("value").toDouble()) * 60);
                break;
            }
        }
    }
    preview_->setEnvironmentDraft({{"source", reset_ ? QString{} : source_},
            {"revision", revision_}, {"changes", changes_}}, minute);
    updateActions();
}

void EnvironmentDialog::showFields() {
    const auto title = categories_->currentItem() ? categories_->currentItem()->text() : QString{};
    const auto key = title + "/" + search_->text();
    const int position = scroll_->property("group").toString() == key ? scroll_->verticalScrollBar()->value() : 0;
    scroll_->setProperty("group", key);
    auto *page = new QWidget;
    auto *layout = new QVBoxLayout(page);
    layout->setContentsMargins(2, 0, 5, 0);
    QJsonArray rows;
    for (const auto &field : fields_) {
        if (field.toObject().value("group") == title) rows.append(field);
    }
    if (!rows.isEmpty()) render(layout, rows, {}, search_->text().trimmed());
    else layout->addWidget(new QLabel(tr("No matching settings."), page));
    layout->addStretch();
    if (auto *old = scroll_->takeWidget()) old->deleteLater();
    scroll_->setWidget(page);
    scroll_->verticalScrollBar()->setValue(position);
}

void EnvironmentDialog::render(QVBoxLayout *layout, const QJsonArray &fields, const QString &prefix, const QString &search) {
    auto *parent = layout->parentWidget();
    QString lastGroup;
    QVBoxLayout *dest = layout;
    for (const auto &row : fields) {
        auto field = row.toObject();
        if (!matches(field, search)) continue;
        const auto id = field.value("id").toString();
        const auto key = prefix + id;
        const auto label = display(id);
        const auto base = field.value("value");
        const auto value = changes_.contains(key) ? changes_.value(key) : base;
        const auto tip = tooltip(field);
        auto group = field.value("section").toString();
        if (group.isEmpty() && !prefix.isEmpty()) group = field.value("group").toString();
        if (group != lastGroup) {
            lastGroup = group;
            dest = layout;
            if (!group.isEmpty()) {
                auto *section = new EnvironmentSection(group, parent, !search.isEmpty() || layout->count() == 0);
                layout->addWidget(section);
                dest = new QVBoxLayout(section->content);
                dest->setContentsMargins(4, 0, 0, 0);
            }
        }
        const auto kind = field.value("kind").toString();
        if (kind == "settings" || kind == "Array") {
            const bool enabled = kind == "Array" ? value.toInt() > 0 : value.toBool();
            const auto openKey = key + "/open";
            const bool opened = !search.isEmpty() || property(qPrintable(openKey)).toBool()
                    || (!property(qPrintable(openKey)).isValid() && dest->count() == 0 && enabled && prefix.isEmpty());
            auto *section = new EnvironmentSection(label, parent, opened);
            section->toggle->setToolTip(tip);
            connect(section->toggle, &QToolButton::toggled, this, [this, openKey](bool shown) {
                setProperty(qPrintable(openKey), shown);
            });
            dest->addWidget(section);
            auto *nested = new QVBoxLayout(section->content);
            nested->setContentsMargins(5, 0, 0, 3);
            if (kind == "settings") {
                auto *on = new QCheckBox(tr("Use"), section);
                on->setToolTip(tip);
                on->setObjectName("env/" + key);
                on->setChecked(enabled);
                section->header->addWidget(on);
                section->content->setEnabled(enabled);
                connect(on, &QCheckBox::toggled, section, [this, section, key, base](bool selected) {
                    section->content->setEnabled(selected);
                    section->toggle->setChecked(selected);
                    change(key, selected, base);
                });
                render(nested, field.value("fields").toArray(), key + "/",
                        label.contains(search, Qt::CaseInsensitive) ? QString{} : search);
            } else {
                const int count = value.toInt();
                section->toggle->setText(tr("%1 (%2)").arg(label).arg(count));
                auto *add = button(section, "+", tr("Append a %1.").arg(field.value("class").toString()));
                auto *remove = button(section, "−", tr("Remove the last item from this list."));
                remove->setEnabled(count > 0);
                add->setEnabled(count < 128);
                for (auto *b : {add, remove}) {
                    b->setFixedWidth(26);
                    section->header->addWidget(b);
                    connect(b, &QPushButton::clicked, this, [this, base, key, count, openKey, add, b] {
                        change(key, count + (add == b ? 1 : -1), base);
                        setProperty(qPrintable(openKey), true);
                        showFields();
                    });
                }
                const auto existing = field.value("rows").toArray();
                for (int i = 0; i < count; ++i) {
                    const auto item = i < existing.size() ? existing[i] : field.value("template");
                    const auto itemKey = key + "/" + QString::number(i);
                    if (item.isArray()) {
                        auto *child = new EnvironmentSection(tr("Item %1").arg(i + 1), section, i + 1 == count);
                        nested->addWidget(child);
                        auto *rows = new QVBoxLayout(child->content);
                        rows->setContentsMargins(0, 0, 0, 0);
                        render(rows, item.toArray(), itemKey + "/", {});
                    } else {
                        nested->addWidget(editor({{"kind", "Object"}, {"id", id}, {"class", field.value("class")},
                                {"value", item.toString()}}, itemKey, section, tip));
                    }
                }
            }
            continue;
        }
        auto *line = new QWidget(parent);
        auto *form = new QFormLayout(line);
        form->setContentsMargins(0, 1, 0, 1);
        form->setVerticalSpacing(2);
        form->setRowWrapPolicy(QFormLayout::WrapLongRows);
        form->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
        auto *name = new QLabel(label, line);
        name->setWordWrap(true);
        name->setToolTip(tip);
        auto *fieldRow = new QHBoxLayout;
        auto *control = editor(field, key, line, tip);
        control->setToolTip(tip);
        name->setBuddy(control);
        fieldRow->addWidget(control, 1);
        auto *revert = new QToolButton(line);
        revert->setText(QString::fromUtf8("↶"));
        revert->setToolTip(tr("Restore %1 to its value when this draft was loaded.").arg(label.toLower()));
        revert->setAutoRaise(true);
        connect(revert, &QToolButton::clicked, this, [this, key, base] {
            change(key, base, base);
            showFields();
        });
        fieldRow->addWidget(revert);
        form->addRow(name, fieldRow);
        dest->addWidget(line);
    }
}

QWidget *EnvironmentDialog::editor(const QJsonObject &field, const QString &key, QWidget *parent, const QString &tip) {
    const auto kind = field.value("kind").toString();
    const auto base = field.value("value");
    const auto value = changes_.contains(key) ? changes_.value(key) : base;
    const auto label = display(field.value("id").toString());
    const auto object = "env/" + key;
    const auto edit = [this, key, base](const QJsonValue &v) { change(key, v, base); };
    if (kind == "bool") {
        auto *check = new QCheckBox(parent);
        check->setObjectName(object);
        check->setAccessibleName(label);
        check->setChecked(value.toBool());
        connect(check, &QCheckBox::toggled, this, [edit](bool on) { edit(on); });
        return check;
    }
    if (field.contains("enum")) {
        auto *box = new QComboBox(parent);
        box->setObjectName(object);
        box->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
        box->setMinimumContentsLength(8);
        int index = 0;
        for (const auto &item : field.value("enum").toString().split(',')) {
            if (item.contains(':')) index = item.section(':', 1).toInt();
            if (!item.isEmpty()) box->addItem(item.section(':', 0, 0), index);
            ++index;
        }
        box->setCurrentIndex(box->findData(value.toInt()));
        connect(box, &QComboBox::currentIndexChanged, this, [box, edit](int) { edit(box->currentData().toInt()); });
        return box;
    }
    if (field.contains("flags")) {
        auto *panel = new QWidget(parent);
        auto *container = new QVBoxLayout(panel);
        container->setContentsMargins(0, 0, 0, 0);
        const auto bits = field.value("flags").toString().split(',');
        for (int i = 0; i < bits.size() && i < 32; ++i) {
            auto *check = new QCheckBox(bits[i], panel);
            check->setToolTip(tip);
            check->setChecked(value.toInt() & (1u << i));
            container->addWidget(check);
            connect(check, &QCheckBox::toggled, this, [this, key, edit, value, i](bool on) {
                const int old = changes_.value(key).toInt(value.toInt());
                edit(int(on ? (old | (1u << i)) : (old & ~(1u << i))));
            });
        }
        return panel;
    }
    if (kind == "int" || kind == "float") {
        auto *number = new AuthoringNumberBox(parent);
        number->setObjectName(object);
        number->setAccessibleName(label);
        number->setToolTip(tip);
        number->setKeyboardTracking(false);
        const auto limits = field.value("range").toString().split(',');
        const bool ranged = limits.size() > 1;
        const double minimum = ranged ? limits.at(0).toDouble() : -1e9;
        const double maximum = ranged ? limits.at(1).toDouble() : 1e9;
        const double step = kind == "int" ? 1 : (limits.size() > 2 && limits.at(2).toDouble() > 0 ? limits.at(2).toDouble() : 0.01);
        number->setDecimals(kind == "int" ? 0 : (limits.contains(QStringLiteral("suffix:°C")) ? 1 : 8));
        number->setRange(limits.contains("or_less") ? -1e9 : qMin(minimum, value.toDouble()),
                         limits.contains("or_greater") ? 1e9 : qMax(maximum, value.toDouble()));
        for (const auto &part : limits) {
            if (part.startsWith("suffix:")) number->setSuffix(" " + part.mid(7));
            if (part == "degrees") number->setSuffix("°");
        }
        number->setSingleStep(step);
        number->setValue(value.toDouble());
        connect(number, &QDoubleSpinBox::valueChanged, this, [edit](double v) { edit(v); });
        if (ranged && maximum > minimum) return authoringSlider(number, parent, {minimum, maximum, step, 99});
        return new TuningControl(number, 99);
    }
    if (value.isArray()) {
        auto *panel = new QWidget(parent);
        auto *items = new QGridLayout(panel);
        items->setContentsMargins(0, 0, 0, 0);
        const auto values = value.toArray();
        const bool color = kind == "Color";
        const QString axes = color ? "RGBA" : "XYZW";
        QList<AuthoringNumberBox *> components;
        for (int i = 0; i < values.size(); ++i) {
            auto *box = new AuthoringNumberBox(panel);
            box->setObjectName(object + axes.at(i));
            box->setToolTip(tip);
            box->setKeyboardTracking(false);
            box->setDecimals(6);
            box->setRange(-1e8, 1e8);
            box->setPrefix(QString(axes.at(i)) + " ");
            box->setSingleStep(0.01);
            box->setValue(values.at(i).toDouble());
            box->setMinimumWidth(76);
            box->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
            box->setAccessibleName(label + " " + axes.at(i));
            items->addWidget(new TuningControl(box, 99), i, 0);
            components.append(box);
        }
        QPushButton *swatch = nullptr;
        if (color) {
            swatch = button(panel, tr("Choose…"), tr("Pick a color. For HDR intensities above one use the numeric channels."));
            items->addWidget(swatch, values.size(), 0);
        }
        const auto rgb = [components] {
            const auto channel = [components](int i) { return qBound(0.0, components.at(i)->value(), 1.0); };
            return QColor::fromRgbF(channel(0), channel(1), channel(2), channel(3));
        };
        const auto paint = [swatch, rgb] {
            if (!swatch) return;
            QPixmap image(42, 14);
            image.fill(rgb());
            swatch->setIcon(QIcon(image));
            swatch->setIconSize(image.size());
        };
        paint();
        const auto commit = [components, paint, edit] {
            QJsonArray v;
            for (auto *box : components) v.append(box->value());
            paint();
            edit(v);
        };
        for (auto *box : components) connect(box, &QDoubleSpinBox::valueChanged, panel, commit);
        if (swatch) connect(swatch, &QPushButton::clicked, panel, [components, commit, panel, rgb, label] {
            auto *picker = new QColorDialog(rgb(), panel);
            picker->setWindowTitle(label);
            picker->setOptions(QColorDialog::DontUseNativeDialog | QColorDialog::ShowAlphaChannel);
            picker->setAttribute(Qt::WA_DeleteOnClose);
            QList<double> original;
            for (auto *box : components) original.append(box->value());
            const auto apply = [components, commit](const QList<double> &channels) {
                for (int i = 0; i < 4; ++i) {
                    const QSignalBlocker block(components[i]);
                    components[i]->setValue(channels[i]);
                    static_cast<TuningControl *>(components[i]->parentWidget())->sync();
                }
                commit();
            };
            connect(picker, &QColorDialog::currentColorChanged, panel, [apply](const QColor &c) {
                apply({c.redF(), c.greenF(), c.blueF(), c.alphaF()});
            });
            connect(picker, &QColorDialog::rejected, panel, [apply, original] { apply(original); });
            picker->show();
        });
        return panel;
    }
    const auto type = field.value("class").toString();
    const auto assets = choices_.value(type).toArray();
    if (!assets.isEmpty() || type == "DynamicSkyWeather" || type == "DynamicSkyClimate") {
        auto *picker = new QComboBox(parent);
        picker->setObjectName(object);
        picker->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
        picker->setMinimumContentsLength(10);
        picker->addItem(tr("None"), QString{});
        for (auto item : assets) {
            auto asset = item.toObject();
            picker->addItem(asset.value("name").toString(), asset.value("path").toString());
        }
        if (picker->findData(value.toString()) < 0)
            picker->addItem(value == "@local" ? tr("Embedded preset") : QFileInfo(value.toString()).baseName(), value.toString());
        picker->setCurrentIndex(picker->findData(value.toString()));
        connect(picker, &QComboBox::currentIndexChanged, picker, [picker, edit] { edit(picker->currentData().toString()); });
        AssetReferenceDrop::install(picker, [picker, type](const auto &asset) {
            return asset.type == type.mid(10) && picker->findData(asset.path) >= 0;
        }, [picker](const auto &asset) { picker->setCurrentIndex(picker->findData(asset.path)); });
        return picker;
    }
    auto *group = new QWidget(parent);
    auto *row = new QHBoxLayout(group);
    row->setContentsMargins(0, 0, 0, 0);
    auto *text = new QLineEdit(group);
    text->setObjectName(object);
    text->setClearButtonEnabled(true);
    text->setToolTip(tip);
    const auto initial = value.toString();
    text->setText(initial == "@local" ? QString{} : initial);
    text->setPlaceholderText(initial == "@local" ? tr("Embedded resource") : type);
    row->addWidget(text, 1);
    connect(text, &QLineEdit::textEdited, group, [edit](const QString &v) { edit(v.trimmed()); });
    if (kind == "Object") {
        auto *browse = button(group, tr("…"), tr("Select a %1 inside the game project.").arg(type));
        browse->setFixedWidth(25);
        row->addWidget(browse);
        connect(browse, &QPushButton::clicked, group, [this, text, type, edit] {
            const auto file = QFileDialog::getOpenFileName(this, tr("Choose %1").arg(type), paths_.project);
            if (file.isEmpty()) return;
            const auto path = QDir(paths_.project).relativeFilePath(file);
            if (path.startsWith("../") || QDir::isAbsolutePath(path)) {
                QMessageBox::information(this, tr("Project asset"), tr("Select an imported file inside this project."));
                return;
            }
            text->setText("res://" + path);
            edit(text->text());
        });
    }
    return group;
}

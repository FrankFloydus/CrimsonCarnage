#include "AutoMaterialDialog.h"

#include "AuthoringNumberBox.h"
#include "AuthoringSection.h"
#include "AuthoringSlider.h"
#include "MaterialPreviewPane.h"

#include <QAbstractItemModel>
#include <QCheckBox>
#include <QComboBox>
#include <QCompleter>
#include <QDialogButtonBox>
#include <QFileInfo>
#include <QFormLayout>
#include <QGroupBox>
#include <QLabel>
#include <QLineEdit>
#include <QMessageBox>
#include <QPushButton>
#include <QRegularExpression>
#include <QScreen>
#include <QScrollArea>
#include <QShortcut>
#include <QSplitter>
#include <QTimer>
#include <QToolButton>
#include <QVBoxLayout>

namespace {

QString suggestedFile(QString name) {
    name = name.normalized(QString::NormalizationForm_D).toLower();
    name.remove(QRegularExpression(QStringLiteral("\\p{M}")));
    name.replace(QRegularExpression(QStringLiteral("[^a-z0-9]+")), QStringLiteral("_"));
    return name.remove(QRegularExpression(QStringLiteral("^_|_$")));
}

// The combo keeps its last index while the author types a partial search.
int selected(const QComboBox *box) {
    if (box->currentIndex() >= 0 && box->itemText(box->currentIndex()) == box->currentText()) {
        return box->currentIndex();
    }
    return box->findText(box->currentText(), Qt::MatchFixedString);
}

QFormLayout *group(QVBoxLayout *layout, const QString &name) {
    auto *section = new QGroupBox(name);
    auto *fields = new QFormLayout(section);
    fields->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    fields->setRowWrapPolicy(QFormLayout::WrapLongRows);
    fields->setVerticalSpacing(4);
    layout->addWidget(section);
    return fields;
}

void field(QFormLayout *form, const QString &title, QWidget *widget) {
    form->addRow(title, widget);
    form->labelForField(widget)->setToolTip(widget->toolTip());
    widget->setAccessibleName(title);
}

} // namespace

AutoMaterialDialog::AutoMaterialDialog(const WorkspacePaths &paths, const QJsonObject &data, const QMap<QString, QString> &materials,
        bool creating, QWidget *parent) : QDialog(parent) {
    setObjectName("autoMaterialDialog");
    setWindowTitle(creating ? tr("New Automatic Material") : tr("Edit Automatic Material"));
    setWindowFlag(Qt::WindowMinMaxButtonsHint);
    auto *screen = parent ? parent->screen() : this->screen();
    const QSize preferred(1140, 735);
    resize(screen ? preferred.boundedTo(screen->availableGeometry().size() - QSize(36, 64)) : preferred);
    auto *root = new QHBoxLayout(this);
    auto *splitter = new QSplitter(Qt::Horizontal, this);
    splitter->setObjectName("autoMaterialSplitter");
    splitter->setChildrenCollapsible(false);
    splitter->setHandleWidth(6);
    root->addWidget(splitter);

    auto *sidebar = new QWidget;
    splitter->addWidget(sidebar);
    sidebar->setMinimumWidth(352);
    auto *layout = new QVBoxLayout(sidebar);
    layout->setContentsMargins(0, 0, 0, 0);
    auto *scroll = new QScrollArea(sidebar);
    scroll->setObjectName("autoMaterialProperties");
    scroll->setFrameShape(QFrame::NoFrame);
    scroll->setWidgetResizable(true);
    layout->addWidget(scroll, 1);
    auto *page = new QWidget(scroll);
    auto *body = new QVBoxLayout(page);
    body->setContentsMargins(0, 0, 5, 0);
    body->setSizeConstraint(QLayout::SetMinAndMaxSize);
    auto *identity = new QFormLayout;
    body->addLayout(identity);
    name_ = new QLineEdit(data.value("name").toString(), page);
    name_->setObjectName("autoMaterialName");
    name_->setToolTip(tr("Required name shown in the Object Window, worldspaces and regions."));
    field(identity, tr("&Name"), name_);
    if (creating) {
        file_ = new QLineEdit(suggestedFile(name_->text()), page);
        file_->setObjectName("autoMaterialFile");
        file_->setToolTip(tr("New resource file without the extension. The name above suggests a file name using lowercase letters, digits and underscores."));
        field(identity, tr("&File name"), file_);
        connect(name_, &QLineEdit::textChanged, this, [this](const QString &text) {
            if (!file_->isModified() && !file_->isReadOnly()) {
                file_->setText(suggestedFile(text));
            }
        });
    }

    auto *textures = group(body, tr("Texture Sets"));
    QMap<QString, int> counts;
    for (const auto &name : materials) {
        ++counts[name.toCaseFolded()];
    }
    const auto material = [&](const QString &key, const QString &title, const QString &tip) {
        auto *row = new QWidget(textures->parentWidget());
        auto *line = new QHBoxLayout(row);
        line->setContentsMargins(0, 0, 0, 0);
        auto *picker = new QComboBox(row);
        picker->setObjectName("auto_" + key);
        picker->setToolTip(tip);
        picker->setAccessibleName(title);
        picker->setEditable(true);
        picker->setInsertPolicy(QComboBox::NoInsert);
        picker->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
        picker->setMinimumContentsLength(12);
        picker->lineEdit()->setClearButtonEnabled(true);
        picker->lineEdit()->setPlaceholderText(tr("Find a texture set…"));
        picker->completer()->setCaseSensitivity(Qt::CaseInsensitive);
        picker->completer()->setFilterMode(Qt::MatchContains);
        for (auto it = materials.cbegin(); it != materials.cend(); ++it) {
            QString label = it.value();
            if (counts.value(label.toCaseFolded()) > 1) {
                label += tr(" (%1)").arg(it.key().section('/', -2, -2));
            }
            picker->addItem(label, it.key());
        }
        picker->model()->sort(0);
        picker->insertItem(0, key == "base" ? tr("Select a texture set…") : tr("None"), QString());
        line->addWidget(picker, 1);
        auto *preview = new QPushButton(tr("Preview…"), row);
        preview->setAutoDefault(false);
        preview->setToolTip(tr("Open the selected texture set in the material editor and inspect it in 3D."));
        line->addWidget(preview);
        row->setToolTip(tip);
        row->setFocusProxy(picker);
        field(textures, title, row);
        pickers_.insert(key, picker);
        connect(preview, &QPushButton::clicked, this, [this, picker] {
            const QString path = picker->itemData(selected(picker)).toString();
            if (previewRequested && !path.isEmpty()) {
                previewRequested(path);
            }
        });
        connect(picker, &QComboBox::currentTextChanged, this, [this, picker, preview] {
            preview->setEnabled(!picker->itemData(selected(picker)).toString().isEmpty());
            if (!loading_) {
                updateAvailability();
                queuePreview();
            }
        });
        preview->setEnabled(false);
    };
    material("base", tr("Base (required)"), tr("The starting surface everywhere these rules apply. This slot is required."));
    material("soil", tr("Soil"), tr("An extra ground texture on slopes and scattered patches. None keeps the base."));
    material("ground_cover", tr("Ground Cover"), tr("Patches of another texture on gentle ground. None leaves the underlying surface visible."));
    material("mud", tr("Shore"), tr("A texture along the waterline. None skips this band."));
    material("scree", tr("Scree"), tr("Loose stone around a chosen slope angle. None disables the band."));
    material("rock", tr("Rock"), tr("The main cliff texture on steep slopes and optionally on high ground. None disables the main rock texture."));
    material("rock_b", tr("Second Rock"), tr("A second cliff texture mixed into Rock. Assign both textures for strata and blending. None leaves a single cliff texture."));
    material("snow", tr("Snow"), tr("A surface above a chosen elevation on slopes gentle enough to hold it. None disables snow."));

    // Keep unedited native values intact, including precision beyond the displayed decimals.
    const auto number = [this](QFormLayout *form, const QString &key, const QString &label, const QString &tip,
                               const QString &role = {}, AuthoringSliderRange range = {0, 1, 0.01}) {
        auto *box = new AuthoringNumberBox(form->parentWidget());
        box->setObjectName("auto_" + key);
        box->setAccessibleName(label);
        const auto *picker = pickers_.value(role);
        box->setToolTip(picker ? tip + tr(" Select a %1 texture set to enable this rule.").arg(picker->accessibleName()) : tip);
        box->setDecimals(range.step < 0.1 ? 2 : 1);
        box->setSingleStep(range.step);
        box->setKeyboardTracking(false);
        if (key == "elevation_start" || key == "elevation_end") {
            box->setRange(-1000000, 1000000);
        } else if (key == "far_start" || key == "far_end" || key == "shore_height") {
            box->setRange(0, 1000000);
        } else if (key == "snow_line") {
            box->setRange(-10000, 10000);
        } else if (key == "snow_noise" || key == "shore_noise" || key == "strata_warp") {
            box->setRange(0, 1000);
        } else {
            box->setRange(range.minimum, range.maximum);
        }
        auto *control = authoringSlider(box, form->parentWidget(), range);
        field(form, label, control);
        if (!role.isEmpty()) {
            dependencies_.insert(role, control);
        }
        numbers_.insert(key, box);
        connect(box, &QDoubleSpinBox::valueChanged, this, [this, key](double value) {
            if (loading_) {
                return;
            }
            QJsonObject details = draft_.value("details").toObject();
            if (details.contains(key)) {
                details.insert(key, value);
                draft_.insert("details", details);
            } else {
                draft_.insert(key, value);
            }
            queuePreview();
        });
    };
    const AuthoringSliderRange angle{0, 90, 0.1};
    const AuthoringSliderRange scale{0.01, 1000, 0.01, 88, AuthoringSliderRange::Scale::Logarithmic};
    const AuthoringSliderRange noise{0, 20, 0.01};
    auto *basic = group(body, tr("Coverage"));
    number(basic, "ground_cover_amount", tr("Cover Amount"), tr("How far ground cover spreads. Zero disables patches and 1 gives the widest coverage."), "ground_cover");
    number(basic, "shore_height", tr("Shore Height (m)"), tr("Vertical reach of the shore from the waterline. Zero disables the shore band."), "mud", {0, 20, 0.1});
    number(basic, "slope_start", tr("Rock Start (°)"), tr("Slope where the rock begins to appear. A flat surface is 0°."), "rock", angle);
    number(basic, "slope_end", tr("Full Rock (°)"), tr("Slope where the rock reaches full strength. A vertical cliff is 90°."), "rock", angle);
    number(basic, "snow_line", tr("Snow Line (m)"), tr("Elevation where snow begins. Zero is the terrain origin. Type heights up to ±10,000 m."), "snow", {-250, 250, 0.1});

    auto *extra = new QWidget(page);
    auto *advanced = authoringSection(extra, {}, tr("Advanced"),
            tr("Show or hide the detailed rules. Hiding them keeps all values active."));
    body->addWidget(advanced, 0, Qt::AlignLeft);
    auto *options = new QVBoxLayout(extra);
    options->setContentsMargins(0, 0, 0, 0);
    body->addWidget(extra);
    body->addStretch();
    connect(advanced, &QToolButton::toggled, this, [advanced, scroll](bool expanded) {
        if (expanded) {
            QTimer::singleShot(0, scroll, [scroll, advanced] {
                scroll->ensureVisible(0, advanced->y() + scroll->viewport()->height() / 2, 0,
                        scroll->viewport()->height() / 2);
            });
        }
    });

    auto *ground = group(options, tr("Soil and Shore"));
    number(ground, "soil_angle", tr("Soil Angle (°)"), tr("Slope where the soil texture starts to replace the base. Zero starts on flat ground."), "soil", angle);
    number(ground, "soil_fade", tr("Soil Fade (°)"), tr("Angular width of the transition into soil. Zero makes a sharp edge."), "soil", angle);
    number(ground, "soil_patches", tr("Soil Patches"), tr("Extra scattered soil. Zero uses only the slope rule."), "soil");
    number(ground, "shore_fade", tr("Shore Fade (m)"), tr("Vertical width of the shore transition. Smaller values make a sharper edge."), "mud", scale);
    number(ground, "shore_noise", tr("Shore Noise (m)"), tr("Variation in the shore boundary height. Zero follows a level line."), "mud", noise);
    number(ground, "shore_max_angle", tr("Shore Limit (°)"), tr("Steepest bank where shore material appears. Use 90° for unrestricted slopes."), "mud", angle);

    auto *stone = group(options, tr("Scree and Rock"));
    number(stone, "scree_amount", tr("Scree Amount"), tr("Strength of the loose stone texture in its slope band. Zero hides it."), "scree");
    number(stone, "scree_angle", tr("Scree Angle (°)"), tr("Slope at the centre of the loose stone band. A value of 0° centres it on flat ground."), "scree", angle);
    number(stone, "scree_width", tr("Scree Width (°)"), tr("Range of slopes around the scree angle. Zero gives the narrowest band."), "scree", angle);
    elevation_ = new QCheckBox(tr("Use Rock Elevation"), stone->parentWidget());
    elevation_->setObjectName("auto_elevation_enabled");
    elevation_->setToolTip(tr("Also place the rock texture on high ground. Leave off to use only the slope rule."));
    dependencies_.insert("rock", elevation_);
    stone->addRow(elevation_);
    connect(elevation_, &QCheckBox::toggled, this, [this] {
        updateAvailability();
        queuePreview();
    });
    number(stone, "elevation_start", tr("Rock Start (m)"), tr("Height where rock begins to appear when Use Rock Elevation is enabled. Negative heights lie below the terrain origin."), "elevation", {-1000, 1000, 0.1});
    number(stone, "elevation_end", tr("Full Rock (m)"), tr("Height where rock reaches full strength when Use Rock Elevation is enabled. Zero is the terrain origin."), "elevation", {-1000, 1000, 0.1});
    number(stone, "rock_b_amount", tr("Second Rock Mix"), tr("Contribution of the second cliff texture. Zero leaves only the first."), "rock_b");
    number(stone, "strata_amount", tr("Strata Amount"), tr("Strength of banding between Rock and Second Rock. Zero hides the bands."), "rock_b");
    number(stone, "strata_scale", tr("Strata Scale (m)"), tr("Vertical size of the rock bands. Larger values spread them farther apart."), "rock_b", scale);
    number(stone, "strata_warp", tr("Strata Warp (m)"), tr("Vertical variation in rock bands. Zero keeps them horizontal."), "rock_b", noise);

    auto *snow = group(options, tr("Snow and Moisture"));
    number(snow, "snow_fade", tr("Snow Fade (m)"), tr("Vertical width of the transition into snow. A short fade produces a sharp snow line."), "snow", scale);
    number(snow, "snow_noise", tr("Snow Noise (m)"), tr("Height variation along the snow line. Zero keeps it level."), "snow", {0, 100, 0.01});
    number(snow, "snow_max_angle", tr("Snow Limit (°)"), tr("Maximum slope that holds snow. Use 90° to allow vertical surfaces."), "snow", angle);
    number(snow, "snow_cover", tr("Snow Coverage"), tr("Strength of the snow above the snow line. Zero hides this surface. One gives full coverage on gentle slopes."), "snow");
    number(snow, "wetness", tr("Wetness"), tr("Wet appearance of the surface. Zero keeps the dry look of the source textures."));

    auto *blend = group(options, tr("Variation and Distance"));
    number(blend, "pattern_scale", tr("Pattern Scale (m)"), tr("Size of the noise pattern in world metres. Larger values make broader patches."), {}, {1, 10000, 0.1, 88, AuthoringSliderRange::Scale::Logarithmic});
    number(blend, "transition_breakup", tr("Transition Breakup"), tr("Break up straight edges where slope or elevation changes the surface. Look along the edge of rock or snow. Zero keeps smooth bands."));
    number(blend, "macro_variation", tr("Macro Variation"), tr("Add broad patches of lighter and darker colour to automatic surfaces. Zoom out to see the effect. Zero preserves the original brightness."));
    number(blend, "height_blend", tr("Height Blend"), tr("Where two surfaces overlap, bring raised texture details through the blend. Uses height in the albedo alpha channel if supplied, otherwise local texture contrast. Terrain geometry stays unchanged."));
    number(blend, "far_start", tr("Far Start (m)"), tr("Camera distance where the distant pattern starts blending in. Zero starts at the camera."), {}, {0, 1000, 0.1});
    number(blend, "far_end", tr("Far End (m)"), tr("Camera distance at full distant blending. Set both distances to zero to disable it."), {}, {0, 1000, 0.1});

    scroll->setWidget(page);
    livePreview_ = new QCheckBox(tr("Preview on World"), sidebar);
    livePreview_->setObjectName("autoMaterialLivePreview");
    livePreview_->setToolTip(tr("Also preview this draft in the 3D Render Window wherever the saved material is assigned. Turn this off to restore the saved version there. The demo always shows your edits."));
    livePreview_->setEnabled(!creating);
    notice_ = new QLabel(sidebar);
    notice_->setObjectName("autoMaterialPreviewStatus");
    notice_->setWordWrap(true);
    notice_->setTextFormat(Qt::PlainText);
    notice_->setMinimumHeight(2 * notice_->fontMetrics().lineSpacing());
    auto *previewRow = new QHBoxLayout;
    previewRow->addWidget(livePreview_);
    previewRow->addWidget(notice_, 1);
    layout->addLayout(previewRow);
    previewThrottle_.setSingleShot(true);
    previewThrottle_.setTimerType(Qt::PreciseTimer);
    previewThrottle_.setInterval(25);
    connect(&previewThrottle_, &QTimer::timeout, this, [this] {
        if (previewQueued_) {
            queuePreview();
        }
    });
    connect(livePreview_, &QCheckBox::toggled, this, [this](bool enabled) {
        if (enabled) {
            queuePreview();
        } else {
            restorePreview();
            notice_->setText(tr("Draft visible on the demo terrain only."));
        }
    });
    auto *buttons = new QDialogButtonBox(QDialogButtonBox::Save | QDialogButtonBox::Reset | QDialogButtonBox::Close, sidebar);
    auto *save = buttons->button(QDialogButtonBox::Save);
    save->setObjectName("autoMaterialSave");
    save->setToolTip(tr("Save this shared material for all its users and update the 3D Render Window, even with Preview on World off."));
    auto *reset = buttons->button(QDialogButtonBox::Reset);
    reset->setText(tr("Reset Defaults"));
    reset->setAutoDefault(false);
    reset->setToolTip(tr("Clear the texture sets and restore the default rules in this draft. The name and file are kept."));
    buttons->button(QDialogButtonBox::Close)->setToolTip(tr("Close this form. Discarding changes restores the last saved material in the 3D Render Window."));
    layout->addWidget(buttons);
    connect(buttons, &QDialogButtonBox::accepted, this, &AutoMaterialDialog::accept);
    connect(buttons, &QDialogButtonBox::rejected, this, &AutoMaterialDialog::reject);
    connect(reset, &QPushButton::clicked, this, [this] {
        if (resetRequested) {
            resetRequested();
        }
    });
    new QShortcut(QKeySequence::Save, this, [this] { accept(); });
    demo_ = new MaterialPreviewPane(paths, splitter, MaterialPreviewPane::Mode::Terrain);
    splitter->addWidget(demo_);
    splitter->setStretchFactor(0, 0);
    splitter->setStretchFactor(1, 1);
    splitter->setSizes({418, 690});
    applyDefaults(data);
    saved_ = materialData();
    connect(this, &QDialog::finished, this, [this] {
        previewThrottle_.stop();
        restorePreview();
    });
    name_->setFocus();
}

void AutoMaterialDialog::applyDefaults(const QJsonObject &data) {
    loading_ = true;
    draft_ = data;
    for (auto it = pickers_.cbegin(); it != pickers_.cend(); ++it) {
        auto *box = it.value();
        const QString path = data.value(it.key()).toString();
        int index = box->findData(path);
        if (!path.isEmpty() && index < 0) {
            // Keep references that are outside the current texture-set catalogue.
            box->addItem(QFileInfo(path).completeBaseName(), path);
            index = box->count() - 1;
        }
        box->setCurrentIndex(qMax(0, index));
    }
    const QJsonObject details = data.value("details").toObject();
    for (auto it = numbers_.cbegin(); it != numbers_.cend(); ++it) {
        const auto &key = it.key();
        it.value()->setValue((details.contains(key) ? details.value(key) : data.value(key)).toDouble());
    }
    elevation_->setChecked(data.value("elevation_enabled").toBool());
    loading_ = false;
    updateAvailability();
    queuePreview();
}

void AutoMaterialDialog::setPreviewAvailable(bool available) {
    previewAvailable_ = available;
    previewActive_ = false;
    if (livePreview_->isChecked()) {
        queuePreview();
    }
}

void AutoMaterialDialog::queuePreview() {
    if (loading_ || !demo_) {
        return;
    }
    // Sample the latest controls during a drag, including the final position.
    if (previewThrottle_.isActive()) {
        previewQueued_ = true;
        return;
    }
    previewQueued_ = false;
    for (auto it = pickers_.cbegin(); it != pickers_.cend(); ++it) {
        const int index = selected(it.value());
        if (index < 0 && !it.value()->currentText().trimmed().isEmpty()) {
            previewPaused_ = true;
            notice_->setText(tr("Preview paused. Choose a texture set for %1.").arg(it.value()->accessibleName()));
            return;
        }
    }
    auto data = materialData();
    data.remove(QStringLiteral("file_name"));
    previewThrottle_.start();
    demo_->setAutoMaterial(data);
    if (data.value("base").toString().isEmpty()) {
        previewPaused_ = true;
        notice_->setText(tr("Choose a Base texture set to save."));
        return;
    }
    if (!livePreview_->isChecked()) {
        notice_->setText(file_ && !file_->isReadOnly() ? tr("Save first to preview on a world.") :
                                                       tr("Draft visible on the demo terrain only."));
        return;
    }
    if (!previewAvailable_ || !livePreviewRequested) {
        notice_->setText(tr("Open a terrain cell to preview on the world."));
        return;
    }
    // A name edit does not affect the rendered surface.
    data.insert(QStringLiteral("name"), saved_.value(QStringLiteral("name")));
    if (!previewActive_ || previewPaused_) {
        notice_->setText(tr("Checking the open terrain…"));
    }
    previewPaused_ = false;
    previewActive_ = true;
    livePreviewRequested(data);
}

void AutoMaterialDialog::restorePreview() {
    if (previewActive_ && livePreviewRequested) {
        previewActive_ = false;
        livePreviewRequested({});
    }
}

void AutoMaterialDialog::showPreviewResult(const QString &mode, const QJsonObject &response) {
    if (mode == "draft" && (previewPaused_ || !previewActive_)) {
        return;
    }
    if (!response.value("ok").toBool()) {
        notice_->setText(tr("Preview failed. %1").arg(response.value("error").toString()));
    } else if (mode == "restore") {
        notice_->setText(tr("Draft visible on the demo terrain only."));
    } else if (!response.value("applied").toBool()) {
        notice_->setText(tr("Not assigned in this world. Assign it in World → Regions."));
    } else {
        notice_->setText(mode == "saved" ? tr("Saved. The open terrain is up to date.") :
                                           tr("Live on the open terrain."));
    }
}

void AutoMaterialDialog::updateAvailability() {
    const auto assigned = [this](const QString &role) {
        auto *box = pickers_.value(role);
        return box && !box->itemData(selected(box)).toString().isEmpty();
    };
    for (auto it = dependencies_.cbegin(); it != dependencies_.cend(); ++it) {
        const bool active = it.key() == "elevation" ? elevation_->isChecked() && assigned("rock") : assigned(it.key());
        it.value()->setEnabled(active && (it.key() != "rock_b" || assigned("rock")));
    }
}

QJsonObject AutoMaterialDialog::materialData() const {
    QJsonObject data = draft_;
    data.insert("name", name_->text().trimmed());
    data.insert("elevation_enabled", elevation_->isChecked());
    for (auto it = pickers_.cbegin(); it != pickers_.cend(); ++it) {
        data.insert(it.key(), it.value()->itemData(selected(it.value())).toString());
    }
    return data;
}

QString AutoMaterialDialog::fileName() const {
    return file_ ? file_->text().trimmed() : QString();
}

void AutoMaterialDialog::recordSaved(const QString &resourcePath, const QString &name) {
    previewThrottle_.stop();
    previewQueued_ = false;
    previewActive_ = false;
    saved_ = pending_;
    saved_.insert("name", name);
    demo_->setAutoMaterial(saved_);
    if (file_) {
        file_->setText(QFileInfo(resourcePath).completeBaseName());
        file_->setReadOnly(true);
        file_->setToolTip(tr("The file name stays fixed so other records can continue using it."));
    }
    livePreview_->setEnabled(true);
    setWindowTitle(tr("Edit Automatic Material"));
    notice_->setText(tr("Saved %1. Use it in a worldspace or select it in World → Regions.").arg(name));
}

void AutoMaterialDialog::accept() {
    if (auto *editor = focusWidget()) {
        editor->clearFocus();
    }
    const auto warn = [this](QWidget *editor, const QString &message) {
        QMessageBox::warning(this, tr("Automatic Material"), message);
        editor->setFocus();
    };
    if (name_->text().trimmed().isEmpty()) {
        return warn(name_, tr("Enter a name for the automatic material."));
    }
    static const QRegularExpression validFile(QStringLiteral("^[a-z0-9]+(?:_[a-z0-9]+)*$"));
    if (file_ && !file_->isReadOnly() && !validFile.match(fileName()).hasMatch()) {
        return warn(file_, tr("Use lowercase letters, digits and single underscores between words, for example desert_coast."));
    }
    for (auto it = pickers_.cbegin(); it != pickers_.cend(); ++it) {
        auto *box = it.value();
        const int index = selected(box);
        if (it.key() == "base" && index <= 0) {
            return warn(box, tr("Choose a Base texture set."));
        }
        if (index < 0 && !box->currentText().trimmed().isEmpty()) {
            return warn(box, tr("Choose a matching texture set for %1 or select None.").arg(box->accessibleName()));
        }
    }
    pending_ = materialData();
    for (const QString &key : {QStringLiteral("slope"), QStringLiteral("elevation"), QStringLiteral("far")}) {
        const QString start = key + "_start";
        const QString end = key + "_end";
        if (pending_.value(start).toDouble() > pending_.value(end).toDouble()) {
            return warn(numbers_.value(start), tr("%1 must be less than or equal to %2.")
                    .arg(numbers_.value(start)->accessibleName(), numbers_.value(end)->accessibleName()));
        }
    }
    if (saveRequested) {
        saveRequested();
    }
}

void AutoMaterialDialog::reject() {
    if (saved_ != materialData() && QMessageBox::question(this, tr("Automatic Material"),
            tr("Discard unsaved changes to this automatic material?"), QMessageBox::Discard | QMessageBox::Cancel,
            QMessageBox::Cancel) != QMessageBox::Discard) {
        return;
    }
    QDialog::reject();
}

#include "MaterialPreviewPane.h"
#include "WarningsWindow.h"

#include "AuthoringSection.h"
#include "PreviewChannelPicker.h"
#include "PreviewEnvironmentPanel.h"
#include "PreviewViewport.h"

#include <QComboBox>
#include <QDialog>
#include <QDialogButtonBox>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QHideEvent>
#include <QHBoxLayout>
#include <QJsonDocument>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QPushButton>
#include <QSaveFile>
#include <QShowEvent>
#include <QTemporaryDir>
#include <QVBoxLayout>

#ifdef Q_OS_WIN
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#endif

namespace {

QJsonObject readJson(const QString &path) {
    QFile file(path);
    return file.open(QIODevice::ReadOnly) ? QJsonDocument::fromJson(file.readAll()).object() : QJsonObject{};
}

}

MaterialPreviewPane::MaterialPreviewPane(const WorkspacePaths &paths, QWidget *parent, Mode mode) :
        QWidget(parent), paths_(paths), mode_(mode) {
    const bool terrain = mode_ == Mode::Terrain;
    setObjectName(terrain ? QStringLiteral("autoMaterialPreviewPane") : QStringLiteral("materialPreviewPane"));
    auto *layout = new QVBoxLayout(this);
    layout->setContentsMargins(5, 5, 5, 5);
    layout->setSpacing(4);
    auto *tools = new QHBoxLayout;
    if (terrain) {
        auto *title = new QLabel(tr("Demo Terrain"), this);
        title->setToolTip(tr("A temporary landscape for checking the draft. It works without a world or a saved material."));
        tools->addWidget(title);
        tools->addStretch();
        camera_ = new QComboBox(this);
        camera_->setObjectName(QStringLiteral("autoMaterialCamera"));
        camera_->setAccessibleName(tr("Terrain camera"));
        camera_->setToolTip(tr("Overview frames the whole terrain. Choose Slopes for rock transitions, Summit for snow or Shore for the waterline."));
        camera_->addItem(tr("Overview"), QStringLiteral("overview"));
        camera_->addItem(tr("Slopes"), QStringLiteral("slopes"));
        camera_->addItem(tr("Summit"), QStringLiteral("summit"));
        camera_->addItem(tr("Shore"), QStringLiteral("shore"));
        tools->addWidget(camera_);
    } else {
        shape_ = new QComboBox(this);
        shape_->setObjectName(QStringLiteral("materialPreviewShape"));
        shape_->setToolTip(tr("Choose a preview surface for this material."));
        shape_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
        shape_->setMinimumContentsLength(12);
        shape_->addItem(tr("Sphere"), QStringLiteral("sphere"));
        shape_->addItem(tr("Plane"), QStringLiteral("plane"));
        shape_->addItem(tr("Cube"), QStringLiteral("cube"));
        shape_->addItem(tr("Rounded Cube"), QStringLiteral("rounded_cube"));
        shape_->addItem(tr("Cylinder"), QStringLiteral("cylinder"));
        tools->addWidget(shape_);
        channel_ = PreviewChannels::makePicker(this);
        channel_->setObjectName(QStringLiteral("materialPreviewChannel"));
        tools->addWidget(channel_);
        modelButton_ = new QPushButton(tr("Choose Model…"), this);
        modelButton_->setObjectName(QStringLiteral("materialPreviewModel"));
        modelButton_->setAutoDefault(false);
        modelButton_->setToolTip(tr("Search saved project models and apply this draft material to the selected model."));
        modelButton_->setEnabled(false);
        tools->addStretch();
    }
    reset_ = new QPushButton(tr("Reset View"), this);
    reset_->setObjectName(QStringLiteral("materialPreviewReset"));
    reset_->setAutoDefault(false);
    reset_->setToolTip(terrain ? tr("Return to the selected terrain view without changing the material.") :
                                 tr("Restore the default camera orbit and zoom."));
    tools->addWidget(reset_);
    reset_->setEnabled(false);
    layout->addLayout(tools);

    environment_ = new PreviewEnvironmentPanel(this);
    environment_->setChangedCallback([this] {
        environmentDirty_ = true;
        if (!debounce_.isActive()) {
            debounce_.start();
        }
    });
    auto *lightingRow = new QHBoxLayout;
    lightingRow->addWidget(authoringSection(environment_, QStringLiteral("materialLightingSection"),
            tr("Lighting and Weather"), tr("Show preview lighting, weather and time controls.")));
    lightingRow->addStretch();
    if (!terrain) {
        lightingRow->addWidget(modelButton_);
    }
    layout->addLayout(lightingRow);
    layout->addWidget(environment_);

    viewport_ = new PreviewViewport(this);
    viewport_->setObjectName(QStringLiteral("materialPreviewViewport"));
    viewport_->setMinimumSize(280, 190);
    viewport_->setToolTip(tr("Middle-drag to orbit. Shift+middle-drag pans. Ctrl+middle-drag or scroll zooms. "
            "Right-drag looks around. W, A, S and D move. Q and E lower or raise the camera. Hold Shift before right-drag to scrub local time or rotate the studio light. Press Shift after starting flight to accelerate."));
    layout->addWidget(viewport_, 1);

    auto *footer = new QHBoxLayout;
    status_ = new QLabel(tr("Starting Godot preview…"), this);
    status_->setObjectName(QStringLiteral("materialPreviewStatus"));
    status_->setTextFormat(Qt::PlainText);
    status_->setWordWrap(true);
    footer->addWidget(status_, 1);
    retry_ = new QPushButton(tr("Retry"), this);
    retry_->setAutoDefault(false);
    retry_->hide();
    footer->addWidget(retry_);
    layout->addLayout(footer);

    pollTimer_.setInterval(45);
    if (terrain) {
        pollTimer_.setTimerType(Qt::PreciseTimer);
    }
    connect(&pollTimer_, &QTimer::timeout, this, &MaterialPreviewPane::poll);
    debounce_.setSingleShot(true);
    debounce_.setInterval(terrain ? 25 : 130);
    connect(&debounce_, &QTimer::timeout, this, &MaterialPreviewPane::dispatch);
    timeout_.setSingleShot(true);
    timeout_.setInterval(30000);
    connect(&timeout_, &QTimer::timeout, this, [this] { fail(tr("Godot did not respond to the preview.")); });
    connect(retry_, &QPushButton::clicked, this, [this] { start(); });
    const auto resetCamera = [this] {
        resetPending_ = true;
        dispatch();
    };
    connect(reset_, &QPushButton::clicked, this, resetCamera);
    if (terrain) {
        connect(camera_, &QComboBox::currentIndexChanged, this, resetCamera);
    } else {
        connect(modelButton_, &QPushButton::clicked, this, [this] {
            if (picking_ || action_ == QStringLiteral("catalogue")) {
                return;
            }
            picking_ = true;
            modelButton_->setEnabled(false);
            status_->setText(tr("Reading project models…"));
            dispatch();
        });
        const auto updateScene = [this] {
            ++generation_;
            dirty_ = true;
            debounce_.start();
        };
        connect(shape_, &QComboBox::currentIndexChanged, this, updateScene);
        connect(channel_, &QComboBox::currentIndexChanged, this, updateScene);
    }
    connect(&process_, &QProcess::readyReadStandardError, this, [this] {
        diagnostics_ = (diagnostics_ + QString::fromUtf8(process_.readAllStandardError())).right(1800);
    });
    connect(&process_, &QProcess::readyReadStandardOutput, this, [this] { process_.readAllStandardOutput(); });
    connect(&process_, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart) {
            fail(process_.errorString());
        }
    });
    connect(&process_, &QProcess::finished, this, [this](int code) {
        if (!stopped_) {
            const QJsonObject startup = session_ && !ready_ ? readJson(session_->filePath(QStringLiteral("ready.json"))) : QJsonObject{};
            fail(startup.value(QStringLiteral("error")).toString(tr("Godot preview exited (code %1).").arg(code)));
        }
    });
}

MaterialPreviewPane::~MaterialPreviewPane() {
    stop();
}

void MaterialPreviewPane::showEvent(QShowEvent *event) {
    QWidget::showEvent(event);
    syncWindow();
    dispatch();
    QTimer::singleShot(0, this, [this] {
        if (!viewport_->canPresent()) {
            return;
        }
        if (thumbnailOnly_) {
            stop();
        }
        if (!session_ && retry_->isHidden()) {
            start();
        }
    });
}

void MaterialPreviewPane::hideEvent(QHideEvent *event) {
    QWidget::hideEvent(event);
    syncWindow();
    dispatch();
}

void MaterialPreviewPane::setMaterial(const QString &path, const QString &revision, const QJsonObject &data,
        const QStringList &thumbnails) {
    if (mode_ != Mode::Material) {
        return;
    }
    const QJsonObject request{{QStringLiteral("path"), path}, {QStringLiteral("revision"), revision},
            {QStringLiteral("data"), data},
            {QStringLiteral("thumbnail_slots"), QJsonArray::fromStringList(thumbnails)}};
    if (request == material_) {
        return;
    }
    material_ = request;
    ++generation_;
    dirty_ = true;
    if (!session_ && retry_->isHidden() && !thumbnails.isEmpty()) {
        start(true);
    }
    // Continuous map drags need frames before the pointer is released.
    if (!data.contains("preview_map")) debounce_.start(130);
    else if (!debounce_.isActive()) debounce_.start(65);
}

void MaterialPreviewPane::setAutoMaterial(const QJsonObject &data) {
    if (mode_ != Mode::Terrain || data == material_.value(QStringLiteral("data")).toObject()) {
        return;
    }
    // The form already throttles slider input. While a request is in flight,
    // retain only the latest material and leave the camera untouched.
    material_ = {{QStringLiteral("data"), data}};
    ++generation_;
    dirty_ = true;
    dispatch();
}

void MaterialPreviewPane::start(bool thumbnailsOnly) {
    if (session_) {
        return;
    }
    thumbnailOnly_ = thumbnailsOnly;
#ifndef Q_OS_WIN
    fail(tr("The embedded preview requires Windows."));
#else
    const QString script = QFileInfo(paths_.bridge).dir().filePath(mode_ == Mode::Terrain ?
            QStringLiteral("auto_material_preview.gd") : QStringLiteral("material_preview.gd"));
    if (!QFileInfo(script).isFile() || !QFileInfo(paths_.godot).isFile() ||
            !QFileInfo(QDir(paths_.project).filePath(QStringLiteral("project.godot"))).isFile()) {
        fail(tr("The custom Godot executable, project and material preview bridge are required."));
        return;
    }
    session_ = std::make_unique<QTemporaryDir>();
    if (!session_->isValid()) {
        fail(tr("Could not open the material preview session."));
        return;
    }
    syncWindow();
    requestedRendering_ = !thumbnailOnly_;
    if (!thumbnailOnly_ && !environment_->writeStartupEnvironment(QDir(session_->path()))) {
        fail(tr("Could not write the starting preview weather and time."));
        return;
    }
    process_.setProgram(paths_.godot);
    process_.setWorkingDirectory(paths_.project);
    PreviewViewport::keepStartupHidden(process_);
    QStringList arguments{QStringLiteral("--path"), paths_.project};
    if (thumbnailOnly_) {
        arguments.append(QStringLiteral("--headless"));
    } else {
        const QRect view = viewport_->screenBounds();
        const QPoint position = view.topLeft() - QPoint(GetSystemMetrics(SM_XVIRTUALSCREEN), GetSystemMetrics(SM_YVIRTUALSCREEN));
        const QSize size = view.size().expandedTo(QSize(64, 64));
        arguments.append({
            QStringLiteral("--rendering-method"), QStringLiteral("forward_plus"),
            QStringLiteral("--wid"), QString::number(static_cast<quintptr>(viewport_->winId())),
            QStringLiteral("--position"), QStringLiteral("%1,%2").arg(position.x()).arg(position.y()),
            QStringLiteral("--resolution"), QStringLiteral("%1x%2").arg(size.width()).arg(size.height()),
        });
    }
    arguments.append({QStringLiteral("--script"), script, QStringLiteral("--"), session_->path()});
    if (thumbnailOnly_) {
        arguments.append(QStringLiteral("thumbnails"));
    }
    process_.setArguments(arguments);
    stopped_ = false;
    diagnostics_.clear();
    status_->setText(tr("Starting Godot preview…"));
    retry_->hide();
    pollTimer_.start();
    timeout_.start();
    process_.start();
#endif
}

void MaterialPreviewPane::stop() {
    stopped_ = true;
    pollTimer_.stop();
    debounce_.stop();
    timeout_.stop();
    ready_ = false;
    if (previewWindow_) {
        viewport_->syncNativeWindow(previewWindow_, false);
        viewport_->detachNativeWindow();
    }
    previewWindow_ = 0;
    action_.clear();
    picking_ = false;
    resetPending_ = false;
    id_ = 0;
    lightingRevision_ = 0;
    if (process_.state() != QProcess::NotRunning) {
        process_.kill();
        process_.waitForFinished(1000);
    }
    session_.reset();
    thumbnailOnly_ = false;
    dirty_ = !material_.isEmpty();
}

void MaterialPreviewPane::fail(const QString &message) {
    WarningsWindow::reportError(this, tr("Material Preview"), material_.value("path").toString(), (message + "\n" + diagnostics_).trimmed());
    const bool thumbnailsFailed = thumbnailOnly_;
    stop();
    if (thumbnailsFailed) {
        material_.insert(QStringLiteral("thumbnail_slots"), QJsonArray{});
        emit thumbnailsReady({});
        return;
    }
    if (modelButton_) {
        modelButton_->setEnabled(false);
    }
    reset_->setEnabled(false);
    dirty_ = !material_.isEmpty();
    const QString detail = diagnostics_.trimmed().right(280);
    status_->setText(detail.isEmpty() ? message : message + u'\n' + detail);
    retry_->show();
}

void MaterialPreviewPane::poll() {
    if (!thumbnailOnly_) viewport_->pollProjectSave(*session_);
    if (!ready_) {
        const QJsonObject result = readJson(session_->filePath(QStringLiteral("ready.json")));
        if (result.isEmpty()) {
            return;
        }
        if (!result.value(QStringLiteral("ok")).toBool()) {
            fail(result.value(QStringLiteral("error")).toString(tr("Godot could not prepare the 3D preview.")));
            return;
        }
        const quintptr handle = static_cast<quintptr>(result.value(QStringLiteral("window")).toString().toULongLong());
#ifdef Q_OS_WIN
        DWORD owner = 0;
        GetWindowThreadProcessId(reinterpret_cast<HWND>(handle), &owner);
        if (!thumbnailOnly_ && (!handle || owner != process_.processId())) {
            fail(tr("Godot did not provide its preview window."));
            return;
        }
#endif
        previewWindow_ = handle;
        ready_ = true;
        if (!thumbnailOnly_) {
            environment_->setWeatherCatalogue(result.value(QStringLiteral("weather_presets")).toArray());
            environmentDirty_ = true;
        }
        if (modelButton_) {
            modelButton_->setEnabled(!thumbnailOnly_);
        }
        if (camera_ && camera_->currentIndex() > 0) {
            resetPending_ = true;
        }
        reset_->setEnabled(!thumbnailOnly_);
        timeout_.stop();
        syncWindow();
        dispatch();
        return;
    }
    syncWindow();
    if (!thumbnailOnly_ && rendering_) {
        const QJsonObject lighting = readJson(session_->filePath(QStringLiteral("lighting_input.json")));
        const qint64 revision = lighting.value(QStringLiteral("revision")).toInteger();
        if (revision > lightingRevision_) {
            lightingRevision_ = revision;
            environment_->applyLightingSnapshot(lighting);
        }
    }
    if (!action_.isEmpty()) {
        const QString responsePath = session_->filePath(QStringLiteral("response.json"));
        const QJsonObject result = readJson(responsePath);
        if (result.value(QStringLiteral("id")).toInteger(-1) != id_) {
            return;
        }
        QFile::remove(responsePath);
        timeout_.stop();
        const QString completed = std::move(action_);
        action_.clear();
        if (mode_ == Mode::Terrain) {
            pollTimer_.setInterval(45);
        }
        const bool ok = result.value(QStringLiteral("ok")).toBool();
        if (completed == QStringLiteral("preview") && sentGeneration_ == generation_ && sentThumbnails_) {
            material_.insert(QStringLiteral("thumbnail_slots"), QJsonArray{});
            emit thumbnailsReady(result.value(QStringLiteral("thumbnails")).toObject());
            if (thumbnailOnly_) {
                stop();
                return;
            }
        }
        if (mode_ == Mode::Terrain && completed == QStringLiteral("preview") && sentGeneration_ != generation_) {
            dispatch();
            return;
        }
        if (!ok) {
            status_->setText(result.value(QStringLiteral("error")).toString(tr("Godot could not update the preview.")));
        } else if (mode_ == Mode::Material) {
            status_->setText(tr("Middle-drag to orbit. Scroll to zoom. Right-drag to look around."));
        } else if (completed == QStringLiteral("preview")) {
            status_->setText(tr("Middle-drag to orbit. Shift+middle-drag to pan. Scroll to zoom."));
        }
        if (modelButton_ && completed == QStringLiteral("catalogue")) {
            modelButton_->setEnabled(true);
            if (ok) {
                chooseModel(result);
            }
        }
    }
    dispatch();
}

void MaterialPreviewPane::dispatch() {
    if (!ready_ || !action_.isEmpty()) {
        return;
    }
    if (!thumbnailOnly_ && requestedRendering_ != rendering_) {
        requestedRendering_ = rendering_;
        submit(QStringLiteral("visibility"), {{QStringLiteral("visible"), rendering_}});
        return;
    }
    if (showingPicker_) {
        return;
    }
    if (rendering_ && picking_) {
        picking_ = false;
        submit(QStringLiteral("catalogue"));
    } else if (rendering_ && resetPending_) {
        resetPending_ = false;
        QJsonObject view;
        if (camera_) {
            view.insert(QStringLiteral("view"), camera_->currentData().toString());
        }
        submit(QStringLiteral("reset_camera"), view);
    } else if (rendering_ && environmentDirty_ && !debounce_.isActive()) {
        environmentDirty_ = false;
        submit(QStringLiteral("environment"), {{QStringLiteral("environment"), environment_->environment()}});
    } else if (dirty_ && !material_.isEmpty() && (mode_ == Mode::Terrain || !debounce_.isActive()) &&
            (rendering_ || !material_.value(QStringLiteral("thumbnail_slots")).toArray().isEmpty())) {
        dirty_ = false;
        sentGeneration_ = generation_;
        QJsonObject request = material_;
        sentThumbnails_ = !request.value(QStringLiteral("thumbnail_slots")).toArray().isEmpty();
        if (mode_ == Mode::Material) {
            request.insert(QStringLiteral("shape"), shape_->currentData().toString());
            request.insert(QStringLiteral("channel"), PreviewChannels::currentChannel(*channel_));
            request.insert(QStringLiteral("model"), model_);
        }
        submit(QStringLiteral("preview"), request);
    }
}

void MaterialPreviewPane::submit(const QString &action, QJsonObject data) {
    data.insert(QStringLiteral("action"), action);
    data.insert(QStringLiteral("id"), ++id_);
    const QByteArray bytes = QJsonDocument(data).toJson(QJsonDocument::Compact);
    QSaveFile file(session_->filePath(QStringLiteral("request.json")));
    if (!file.open(QIODevice::WriteOnly) || file.write(bytes) != bytes.size() || !file.commit()) {
        fail(tr("Could not send preview settings to Godot."));
        return;
    }
    action_ = action;
    if (mode_ == Mode::Terrain) {
        pollTimer_.setInterval(16);
    }
    timeout_.start();
}

void MaterialPreviewPane::syncWindow() {
    rendering_ = previewWindow_ && viewport_->syncNativeWindow(previewWindow_, !thumbnailOnly_);
}

void MaterialPreviewPane::chooseModel(const QJsonObject &result) {
    const QJsonArray records = result.value(QStringLiteral("models")).toArray();
    if (records.isEmpty()) {
        status_->setText(tr("No preview models found in %1.").arg(result.value(QStringLiteral("model_root")).toString()));
        return;
    }
    QDialog picker(window());
    picker.setWindowTitle(tr("Choose Preview Model"));
    picker.resize(420, 470);
    auto *layout = new QVBoxLayout(&picker);
    auto *search = new QLineEdit(&picker);
    search->setPlaceholderText(tr("Search models"));
    search->setClearButtonEnabled(true);
    layout->addWidget(search);
    auto *list = new QListWidget(&picker);
    list->setSelectionMode(QAbstractItemView::SingleSelection);
    layout->addWidget(list, 1);
    for (const QJsonValue &value : records) {
        const QJsonObject model = value.toObject();
        auto *item = new QListWidgetItem(model.value(QStringLiteral("name")).toString(), list);
        const QString path = model.value(QStringLiteral("path")).toString();
        item->setData(Qt::UserRole, path);
        item->setToolTip(path);
        if (path == model_) {
            list->setCurrentItem(item);
        }
    }
    auto *buttons = new QDialogButtonBox(QDialogButtonBox::Ok | QDialogButtonBox::Cancel, &picker);
    layout->addWidget(buttons);
    auto *accept = buttons->button(QDialogButtonBox::Ok);
    accept->setEnabled(list->currentItem() != nullptr);
    connect(search, &QLineEdit::textChanged, list, [list](const QString &text) {
        for (int i = 0; i < list->count(); ++i) {
            auto *item = list->item(i);
            item->setHidden(!item->text().contains(text, Qt::CaseInsensitive) && !item->toolTip().contains(text, Qt::CaseInsensitive));
        }
        if (list->currentItem() && list->currentItem()->isHidden()) {
            list->setCurrentItem(nullptr);
        }
    });
    connect(list, &QListWidget::currentItemChanged, accept, [accept](QListWidgetItem *item) {
        accept->setEnabled(item && !item->isHidden());
    });
    connect(list, &QListWidget::itemActivated, &picker, [&picker] { picker.accept(); });
    connect(buttons, &QDialogButtonBox::accepted, &picker, &QDialog::accept);
    connect(buttons, &QDialogButtonBox::rejected, &picker, &QDialog::reject);
    search->setFocus();

    showingPicker_ = true;
    syncWindow();
    const bool selected = picker.exec() == QDialog::Accepted;
    showingPicker_ = false;
    syncWindow();
    if (selected && list->currentItem() && !list->currentItem()->isHidden()) {
        const auto *item = list->currentItem();
        setPreviewModel(item->data(Qt::UserRole).toString(), item->text());
    }
}

void MaterialPreviewPane::setPreviewModel(const QString &path, const QString &name) {
    if (mode_ != Mode::Material || !path.startsWith(QStringLiteral("res://"))) {
        return;
    }
    model_ = path;
    modelName_ = name;
    const QString label = tr("Model: %1").arg(modelName_);
    int index = shape_->findData(QStringLiteral("model"));
    if (index < 0) {
        shape_->addItem(label, QStringLiteral("model"));
        index = shape_->count() - 1;
    } else {
        shape_->setItemText(index, label);
    }
    shape_->setCurrentIndex(index);
    ++generation_;
    dirty_ = true;
    debounce_.start();
}

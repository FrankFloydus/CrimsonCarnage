#include "WeatherPreviewPane.h"
#include "WarningsWindow.h"

#include "AuthoringSection.h"
#include "PreviewViewport.h"
#include "PreviewWeatherState.h"

#include <QCheckBox>
#include <QComboBox>
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QEvent>
#include <QFile>
#include <QFileInfo>
#include <QGridLayout>
#include <QHBoxLayout>
#include <QJsonDocument>
#include <QLabel>
#include <QPushButton>
#include <QSaveFile>
#include <QSignalBlocker>
#include <QTemporaryDir>
#include <QTimeEdit>
#include <QToolButton>
#include <QUuid>
#include <QVBoxLayout>

#ifdef Q_OS_WIN
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#endif

namespace {

QJsonObject readJson(const QString &path) {
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        return {};
    }
    return QJsonDocument::fromJson(file.readAll()).object();
}

bool writeJson(const QString &path, const QJsonObject &data) {
    QSaveFile file(path);
    const QByteArray bytes = QJsonDocument(data).toJson(QJsonDocument::Compact);
    return file.open(QIODevice::WriteOnly) && file.write(bytes) == bytes.size() && file.commit();
}

QString fileRevision(const QString &path) {
    QFile file(path);
    QCryptographicHash hash(QCryptographicHash::Sha256);
    if (!file.open(QIODevice::ReadOnly) || !hash.addData(&file)) {
        return {};
    }
    return QString::fromLatin1(hash.result().toHex());
}

QString newRevision() {
    return QUuid::createUuid().toString(QUuid::WithoutBraces);
}

double unixSeconds() {
    return QDateTime::currentMSecsSinceEpoch() / 1000.0;
}

QString civilTime(int minute) {
    return QStringLiteral("%1:%2").arg(minute / 60, 2, 10, QChar(u'0')).arg(minute % 60, 2, 10, QChar(u'0'));
}

QString formatRanges(const QJsonArray &ranges) {
    QStringList labels;
    for (const QJsonValue &entry : ranges) {
        const QJsonArray range = entry.toArray();
        if (range.size() == 2) {
            const int begin = range[0].toInt();
            const int last = range[1].toInt() - 1;
            labels.append(last == begin ? civilTime(begin) : civilTime(begin) + u'–' + civilTime(last));
        }
    }
    return labels.join(QStringLiteral(", "));
}

QString cellCoordinate(int x, int z) {
    return QStringLiteral("%1, %2").arg(x).arg(z);
}

#ifdef Q_OS_WIN
class NoticeLock {
public:
    explicit NoticeLock(const QString &path) {
        const auto absolute = QDir::toNativeSeparators(QFileInfo(path).absoluteFilePath()).toUpper();
        const auto hash = QCryptographicHash::hash(absolute.toUtf8(), QCryptographicHash::Sha256).toHex('-').toUpper();
        const QString name = QStringLiteral("CreationKit.Content.") + QString::fromLatin1(hash);
        handle_ = CreateMutexW(nullptr, FALSE, reinterpret_cast<LPCWSTR>(name.utf16()));
        if (handle_) {
            const DWORD result = WaitForSingleObject(handle_, 20);
            locked_ = result == WAIT_OBJECT_0 || result == WAIT_ABANDONED;
        }
    }
    ~NoticeLock() {
        if (locked_) {
            ReleaseMutex(handle_);
        }
        if (handle_) {
            CloseHandle(handle_);
        }
    }
    explicit operator bool() const { return locked_; }

    NoticeLock(const NoticeLock &) = delete;
    NoticeLock &operator=(const NoticeLock &) = delete;

private:
    HANDLE handle_ = nullptr;
    bool locked_ = false;
};

#endif

}

WeatherPreviewPane::WeatherPreviewPane(const WorkspacePaths &paths, QWidget *controlsParent, QWidget *parent) :
        QWidget(parent), paths_(paths), liveSession_(newRevision()) {
    setObjectName(QStringLiteral("weatherPreviewPane"));
    auto *layout = new QVBoxLayout(this);
    layout->setContentsMargins(0, 0, 0, 0);
    layout->setSpacing(4);

    controls_ = new QWidget(controlsParent);
    controls_->setObjectName(QStringLiteral("weatherPreviewControls"));
    auto *controlsLayout = new QVBoxLayout(controls_);
    controlsLayout->setContentsMargins(0, 0, 0, 0);
    controlsLayout->setSpacing(4);

    auto *header = new QHBoxLayout;
    auto *collapse = new AuthoringSectionButton(controls_, tr("Live Preview"),
            tr("Show or collapse the live Godot weather preview."));
    collapse->setObjectName(QStringLiteral("weatherPreviewToggle"));
    collapse->setChecked(true);
    header->addWidget(collapse);
    header->addStretch();
    retry_ = new QPushButton(tr("Retry"), controls_);
    retry_->setObjectName(QStringLiteral("weatherPreviewRetry"));
    retry_->setToolTip(tr("Restart the Godot weather preview after an error."));
    retry_->setAutoDefault(false);
    header->addWidget(retry_);
    controlsLayout->addLayout(header);

    auto *previewSettings = new QWidget(this);
    auto *settingsLayout = new QVBoxLayout(previewSettings);
    settingsLayout->setContentsMargins(0, 0, 0, 0);
    settingsLayout->setSpacing(4);
    auto *fields = new QGridLayout;
    fields->setColumnStretch(1, 1);
    auto *locationLabel = new QLabel(tr("Location"), previewSettings);
    location_ = new QComboBox(previewSettings);
    location_->setObjectName(QStringLiteral("weatherPreviewLocation"));
    location_->setAccessibleName(tr("Weather preview location"));
    location_->addItem(tr("Demo Valley"), QJsonObject{});
    location_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    location_->setToolTip(tr("Choose the Demo Valley or an authored gameplay cell. The preview uses the selected level's terrain, sky and exposure."));
    locationLabel->setBuddy(location_);
    gameExposure_ = new QCheckBox(tr("Valley Night Fill"), previewSettings);
    gameExposure_->setObjectName(QStringLiteral("weatherPreviewGameExposure"));
    gameExposure_->setChecked(true);
    gameExposure_->setToolTip(tr("Use the game's histogram exposure and strengthen the Demo Valley's native night lighting so its terrain stays readable. Turn off to restore the Valley's original settings. Gameplay cells always use their authored exposure and lighting."));
    fields->addWidget(locationLabel, 0, 0);
    fields->addWidget(location_, 0, 1);
    fields->addWidget(gameExposure_, 0, 2);

    settingsLayout->addLayout(fields);
    layout->addWidget(previewSettings);

    auto *viewControls = new QHBoxLayout;
    weatherSource_ = new QComboBox(this);
    weatherSource_->setObjectName(QStringLiteral("weatherPreviewSource"));
    weatherSource_->setAccessibleName(tr("Preview weather source"));
    weatherSource_->addItem(tr("This Weather"), false);
    weatherSource_->addItem(tr("Global Weather"), true);
    weatherSource_->setToolTip(tr("Preview this record's draft or compare with global preview weather. The choice does not modify the record."));
    viewControls->addWidget(weatherSource_, 1);

    localTime_ = new QCheckBox(tr("Local Time"), this);
    localTime_->setObjectName(QStringLiteral("weatherPreviewLocalTime"));
    localTime_->setToolTip(tr("Override the global time for this preview only."));
    viewControls->addWidget(localTime_);
    clockValue_ = new QTimeEdit(this);
    clockValue_->setObjectName(QStringLiteral("weatherPreviewTimeValue"));
    clockValue_->setAccessibleName(tr("Preview time"));
    clockValue_->setDisplayFormat(QStringLiteral("HH:mm"));
    clockValue_->setTimeRange(QTime(0, 0), QTime(23, 59));
    clockValue_->setKeyboardTracking(false);
    clockValue_->setFixedWidth(74);
    clockValue_->setToolTip(localTime_->toolTip());
    viewControls->addWidget(clockValue_);
    reset_ = new QPushButton(tr("Reset View"), this);
    reset_->setObjectName(QStringLiteral("weatherPreviewResetView"));
    reset_->setToolTip(tr("Restore the starting view over the weather preview scene."));
    reset_->setAutoDefault(false);
    viewControls->addWidget(reset_);
    layout->addLayout(viewControls);

    solarInfo_ = new QLabel(this);
    solarInfo_->setObjectName(QStringLiteral("weatherPreviewSolarInfo"));
    solarInfo_->setWordWrap(true);
    solarInfo_->hide();

    viewport_ = new PreviewViewport(this);
    viewport_->setObjectName(QStringLiteral("weatherPreviewViewport"));
    viewport_->setAccessibleName(tr("Weather preview viewport"));
    viewport_->setMinimumSize(300, 180);
    viewport_->setToolTip(tr("Middle-drag to orbit, Shift+middle-drag to pan. Right-drag looks around. Click the view, then use WASD and Q/E to fly. Scroll to zoom."));
    viewport_->installEventFilter(this);
    layout->addWidget(viewport_, 1);

    status_ = new QLabel(tr("Starting Godot preview…"), this);
    status_->setObjectName(QStringLiteral("weatherPreviewStatus"));
    status_->setWordWrap(true);
    layout->addWidget(solarInfo_);
    layout->addWidget(status_);
    updateGlobalPreview();

    pollTimer_.setInterval(75);
    connect(&pollTimer_, &QTimer::timeout, this, &WeatherPreviewPane::poll);
    updateTimer_.setInterval(110);
    updateTimer_.setSingleShot(true);
    connect(&updateTimer_, &QTimer::timeout, this, &WeatherPreviewPane::dispatch);
    timeout_.setInterval(60000);
    timeout_.setSingleShot(true);
    connect(&timeout_, &QTimer::timeout, this, [this] {
        fail(tr("Godot did not respond for one minute."));
    });
    heartbeat_.setInterval(2000);
    connect(&heartbeat_, &QTimer::timeout, this, [this] { publishLiveDraft(); });

    connect(collapse, &QToolButton::toggled, this, [this, previewSettings](bool expanded) {
        expanded_ = expanded;
        previewSettings->setVisible(expanded_);
        setVisible(expanded_);
        updatePresentation();
    });
    connect(retry_, &QPushButton::clicked, this, &WeatherPreviewPane::start);
    connect(reset_, &QPushButton::clicked, this, [this] {
        resetPending_ = true;
        dispatch();
    });
    connect(clockValue_, &QTimeEdit::timeChanged, this, [this] {
        environmentDirty_ = true;
        scheduleUpdate();
    });
    connect(weatherSource_, &QComboBox::currentIndexChanged, this, [this] {
        environmentDirty_ = true;
        scheduleUpdate();
    });
    connect(localTime_, &QCheckBox::toggled, this, [this] {
        updateGlobalPreview();
        updateActions();
        environmentDirty_ = true;
        scheduleUpdate();
    });
    connect(PreviewWeatherState::instance(), &PreviewWeatherState::changed, this, [this] {
        updateGlobalPreview();
        if (!localTime_->isChecked() || weatherSource_->currentData().toBool()) {
            environmentDirty_ = true;
            scheduleUpdate();
        }
    });
    connect(location_, &QComboBox::currentIndexChanged, this, [this] {
        locationDirty_ = location_->currentIndex() != activeLocation_;
        updateActions();
        dispatch();
    });
    connect(gameExposure_, &QCheckBox::toggled, this, [this] {
        environmentDirty_ = true;
        scheduleUpdate();
    });
    connect(&process_, &QProcess::readyReadStandardError, this, [this] {
        diagnostics_ = (diagnostics_ + process_.readAllStandardError()).right(2500);
    });
    connect(&process_, &QProcess::readyReadStandardOutput, this, [this] {
        process_.readAllStandardOutput();
    });
    connect(&process_, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart) {
            fail(tr("Could not start Godot: %1").arg(process_.errorString()));
        }
    });
    connect(&process_, &QProcess::finished, this, [this](int exitCode) {
        if (!stopping_ && !failed_) {
            const QJsonObject startup = session_ && !ready_ ? readJson(session_->filePath(QStringLiteral("ready.json"))) : QJsonObject{};
            fail(startup.value(QStringLiteral("error")).toString(tr("Godot preview exited (code %1).").arg(exitCode)));
        }
    });
    window()->installEventFilter(this);
    updateActions();
}

WeatherPreviewPane::~WeatherPreviewPane() {
    stop();
}

void WeatherPreviewPane::setWeather(const QJsonObject &data) {
    if (data_ == data) {
        return;
    }
    data_ = data;
    ++weatherGeneration_;
    weatherDirty_ = true;
    scheduleUpdate();
}

void WeatherPreviewPane::setEnvironmentDraft(const QJsonObject &data, int minute) {
    if (!configurationPreview_) {
        configurationPreview_ = true;
        weatherSource_->setItemText(0, tr("Start Weather"));
        weatherSource_->setToolTip(tr("Choose this Environment's starting weather or use the shared Preview Weather control."));
        gameExposure_->hide();
        localTime_->setChecked(true);
    }
    if (minute >= 0 && localTime_->isChecked()) {
        clockValue_->setTime(QTime((minute / 60) % 24, minute % 60));
    }
    setWeather(data);
}

void WeatherPreviewPane::setPresetPath(const QString &path) {
    if (path_ == path) {
        return;
    }
    cancelLiveDraft();
    path_ = path;
    updateLiveBaseline();
    ++weatherGeneration_;
    reloadBaseline_ = true;
    weatherDirty_ = true;
    scheduleUpdate();
}

void WeatherPreviewPane::recordSaved(const QString &path, const QJsonObject &data) {
    cancelLiveDraft();
    path_ = path;
    data_ = data;
    updateLiveBaseline();
    ++weatherGeneration_;
    reloadBaseline_ = true;
    weatherDirty_ = true;
    scheduleUpdate();
}

bool WeatherPreviewPane::event(QEvent *event) {
    const bool handled = QWidget::event(event);
    if (event->type() == QEvent::Show || event->type() == QEvent::Hide) {
        QTimer::singleShot(0, this, &WeatherPreviewPane::updatePresentation);
    } else if (event->type() == QEvent::Move) {
        syncWindow();
    }
    return handled;
}

bool WeatherPreviewPane::eventFilter(QObject *watched, QEvent *event) {
    const auto type = event->type();
    if (watched == window() && (type == QEvent::WindowStateChange || type == QEvent::Show || type == QEvent::Hide)) {
        QTimer::singleShot(0, this, &WeatherPreviewPane::updatePresentation);
    }
    if ((watched == window() || watched == viewport_) &&
            (type == QEvent::Move || type == QEvent::Resize || type == QEvent::WindowActivate || type == QEvent::WindowDeactivate)) {
        syncWindow();
    }
    return QWidget::eventFilter(watched, event);
}

void WeatherPreviewPane::updatePresentation() {
    syncWindow();
    if (rendering_ && !session_ && !failed_) {
        start();
    }
    updateActions();
    dispatch();
}

void WeatherPreviewPane::start() {
    if (!rendering_ || session_) {
        return;
    }
#ifndef Q_OS_WIN
    fail(tr("The embedded preview requires Windows."));
#else
    const QString script = QFileInfo(paths_.bridge).dir().filePath(QStringLiteral("weather_preview.gd"));
    if (!QFileInfo(script).isFile() || !QFileInfo(paths_.godot).isFile() ||
            !QFileInfo(QDir(paths_.project).filePath(QStringLiteral("project.godot"))).isFile()) {
        fail(tr("The custom Godot executable, project and weather preview bridge are required."));
        return;
    }
    session_ = std::make_unique<QTemporaryDir>();
    auto initial = environment();
    initial.insert(QStringLiteral("visible"), rendering_);
    if (!session_->isValid() || !writeJson(session_->filePath(QStringLiteral("preview_environment.json")), initial)) {
        fail(tr("Could not create the weather preview session."));
        return;
    }
    const QRect bounds = viewport_->screenBounds();
    const QSize size = bounds.size().expandedTo(QSize(64, 64));
    const QPoint launchPosition = bounds.topLeft() -
            QPoint(GetSystemMetrics(SM_XVIRTUALSCREEN), GetSystemMetrics(SM_YVIRTUALSCREEN));
    PreviewViewport::keepStartupHidden(process_);
    process_.setWorkingDirectory(paths_.project);
    process_.setProgram(paths_.godot);
    process_.setArguments({
        QStringLiteral("--path"), paths_.project,
        QStringLiteral("--rendering-method"), QStringLiteral("forward_plus"),
        QStringLiteral("--wid"), QString::number(static_cast<quintptr>(viewport_->winId())),
        QStringLiteral("--position"), QStringLiteral("%1,%2").arg(launchPosition.x()).arg(launchPosition.y()),
        QStringLiteral("--resolution"), QStringLiteral("%1x%2").arg(size.width()).arg(size.height()),
        QStringLiteral("--script"), script,
        QStringLiteral("--"), session_->path()
    });
    diagnostics_.clear();
    failed_ = false;
    stopping_ = false;
    weatherDirty_ = true;
    activeLocation_ = 0;
    locationDirty_ = location_->currentIndex() > 0;
    solarInfo_->hide();
    status_->setText(tr("Starting Godot preview…"));
    updateActions();
    timeout_.start();
    pollTimer_.start();
    process_.start();
#endif
}

void WeatherPreviewPane::stop() {
    cancelLiveDraft();
    stopping_ = true;
    pollTimer_.stop();
    updateTimer_.stop();
    timeout_.stop();
    ready_ = false;
    if (previewWindow_) {
        viewport_->syncNativeWindow(previewWindow_, false);
        viewport_->detachNativeWindow();
        previewWindow_ = 0;
    }
    requestId_ = 0;
    inFlight_.clear();
    resetPending_ = false;
    if (process_.state() != QProcess::NotRunning) {
        process_.kill();
        process_.waitForFinished(1000);
    }
    session_.reset();
}

void WeatherPreviewPane::fail(const QString &message) {
    WarningsWindow::reportError(this, tr("Weather Preview"), path_, (message + "\n" + QString::fromUtf8(diagnostics_)).trimmed());
    failed_ = true;
    stop();
    updateActions();
    const QString detail = QString::fromUtf8(diagnostics_).trimmed();
    status_->setText(detail.isEmpty() ? message : message + QStringLiteral("\n") + detail.right(300));
}

void WeatherPreviewPane::poll() {
    viewport_->pollProjectSave(*session_);
    if (!ready_) {
        const QJsonObject result = readJson(session_->filePath(QStringLiteral("ready.json")));
        if (result.isEmpty()) {
            return;
        }
        if (!result.value(QStringLiteral("ok")).toBool()) {
            fail(result.value(QStringLiteral("error")).toString(tr("Godot could not prepare the weather preview.")));
            return;
        }
        bool validHandle = false;
        previewWindow_ = static_cast<quintptr>(result.value(QStringLiteral("window")).toString().toULongLong(&validHandle));
        if (!validHandle || !previewWindow_) {
            fail(tr("Godot did not provide an embeddable preview window."));
            return;
        }
#ifdef Q_OS_WIN
        DWORD previewPid = 0;
        GetWindowThreadProcessId(reinterpret_cast<HWND>(previewWindow_), &previewPid);
        if (previewPid != process_.processId()) {
            fail(tr("Godot returned a preview window from a different process."));
            return;
        }
#endif
        timeout_.stop();
        ready_ = true;
        syncWindow();
        updateSolarInfo(result);
        updateActions();
        loadCellCatalogue();
        dispatch();
        return;
    }
    syncWindow();
    if (!inFlight_.isEmpty()) {
        const QJsonObject result = readJson(session_->filePath(QStringLiteral("response.json")));
        if (result.value(QStringLiteral("id")).toInteger(-1) != requestId_) {
            return;
        }
        timeout_.stop();
        const QString completed = std::move(inFlight_);
        inFlight_.clear();
        if (result.value(QStringLiteral("ok")).toBool()) {
            if (completed == QStringLiteral("scene")) {
                activeLocation_ = requestedLocation_;
                if (configurationPreview_) weatherDirty_ = true;
            }
            updateSolarInfo(result);
            if (completed == QStringLiteral("preview") && requestedWeatherGeneration_ == weatherGeneration_) {
                acceptLiveDraft(result.value(QStringLiteral("live_weather")).toObject());
            }
            status_->setText(liveDraft_.isEmpty() ? tr("Middle-drag: orbit. Shift+middle-drag: pan. Right-drag: look. WASD and Q/E: fly.") :
                    tr("Draft preview. Close this form without saving to restore the saved weather."));
        } else {
            if (completed == QStringLiteral("scene")) {
                const QSignalBlocker blocker(location_);
                location_->setCurrentIndex(activeLocation_);
            }
            status_->setText(result.value(QStringLiteral("error")).toString(tr("Godot could not update the preview.")));
        }
        updateActions();
    }
    dispatch();
}

void WeatherPreviewPane::scheduleUpdate() {
    if (session_) {
        updateTimer_.start();
    }
}

void WeatherPreviewPane::dispatch() {
    if (!ready_ || !inFlight_.isEmpty()) {
        return;
    }
    if (visibilityDirty_) {
        visibilityDirty_ = false;
        submit(QStringLiteral("visibility"), {{QStringLiteral("visible"), rendering_}});
        return;
    }
    if (updateTimer_.isActive()) {
        return;
    }
    if (locationDirty_ && rendering_) {
        locationDirty_ = false;
        requestedLocation_ = location_->currentIndex();
        QJsonObject fields = location_->currentData().toJsonObject();
        const auto settings = environment();
        for (auto item = settings.begin(); item != settings.end(); ++item) {
            fields.insert(item.key(), item.value());
        }
        submit(QStringLiteral("scene"), fields);
    } else if (weatherDirty_ && !data_.isEmpty()) {
        weatherDirty_ = false;
        environmentDirty_ = false;
        requestedWeatherGeneration_ = weatherGeneration_;
        auto fields = environment();
        fields.insert(QStringLiteral("data"), data_);
        fields.insert(QStringLiteral("path"), path_);
        fields.insert(QStringLiteral("reload_baseline"), reloadBaseline_);
        fields.insert(QStringLiteral("visible"), rendering_);
        submit(configurationPreview_ ? QStringLiteral("configuration") : QStringLiteral("preview"), fields);
        reloadBaseline_ = false;
    } else if (environmentDirty_) {
        environmentDirty_ = false;
        submit(QStringLiteral("environment"), environment());
    } else if (resetPending_ && rendering_) {
        resetPending_ = false;
        submit(QStringLiteral("reset_camera"));
    }
}

void WeatherPreviewPane::submit(const QString &action, QJsonObject fields) {
    fields.insert(QStringLiteral("id"), ++requestId_);
    fields.insert(QStringLiteral("action"), action);
    if (!writeJson(session_->filePath(QStringLiteral("request.json")), fields)) {
        fail(tr("Could not send preview settings to Godot."));
        return;
    }
    inFlight_ = action;
    timeout_.start();
    updateActions();
}

QString WeatherPreviewPane::liveNoticePath() const {
    constexpr auto root = "res://addons/dynamic_sky/presets/";
    if (!path_.startsWith(QString::fromLatin1(root)) || path_.size() > 512 || !path_.endsWith(QStringLiteral(".tres"))) {
        return {};
    }
    const QString relative = path_.sliced(6);
    if (QDir::cleanPath(relative) != relative || relative.contains(u'\\')) {
        return {};
    }
    const QString file = QString::fromLatin1(QCryptographicHash::hash(path_.toUtf8(), QCryptographicHash::Sha256).toHex());
    return QDir(paths_.project).absoluteFilePath(QStringLiteral(".godot/creation_kit/live_weather/") + file + QStringLiteral(".json"));
}

void WeatherPreviewPane::updateLiveBaseline() {
    const QString notice = liveNoticePath();
    savedPresetRevision_ = notice.isEmpty() ? QString{} : fileRevision(QDir(paths_.project).filePath(path_.sliced(6)));
    const QJsonObject current = notice.isEmpty() ? QJsonObject{} : readJson(notice);
    savedNoticeRevision_ = current.value(QStringLiteral("action")) == QStringLiteral("commit") ?
            current.value(QStringLiteral("revision")).toString() : QString{};
}

void WeatherPreviewPane::acceptLiveDraft(const QJsonObject &draft) {
    if (draft.isEmpty() || savedPresetRevision_.isEmpty()) {
        cancelLiveDraft();
        return;
    }
    if (draft != liveDraft_) {
        liveDraft_ = draft;
        liveRevision_ = newRevision();
    }
    if (!heartbeat_.isActive()) {
        heartbeat_.start();
    }
    publishLiveDraft();
}

bool WeatherPreviewPane::publishLiveDraft() {
#ifdef Q_OS_WIN
    const QString notice = liveNoticePath();
    if (liveDraft_.isEmpty() || notice.isEmpty()) {
        return false;
    }
    const QString folder = QFileInfo(notice).absolutePath();
    if (!QDir().mkpath(folder)) {
        return false;
    }
    const QString projectRoot = QFileInfo(paths_.project).canonicalFilePath();
    const QString resolvedFolder = QFileInfo(folder).canonicalFilePath();
    if (projectRoot.isEmpty() || resolvedFolder.isEmpty() ||
            !resolvedFolder.startsWith(projectRoot + u'/', Qt::CaseInsensitive) || QFileInfo(notice).isSymLink()) {
        return false;
    }
    const NoticeLock lock(notice);
    if (!lock) {
        return false;
    }
    const QJsonObject current = readJson(notice);
    const QString action = current.value(QStringLiteral("action")).toString();
    const QString diskRevision = fileRevision(QDir(paths_.project).filePath(path_.sliced(6)));
    if (diskRevision.isEmpty() || diskRevision != savedPresetRevision_ ||
            (action == QStringLiteral("commit") && current.value(QStringLiteral("revision")).toString() != savedNoticeRevision_)) {
        heartbeat_.stop();
        liveDraft_ = {};
        liveRevision_.clear();
        return false;
    }
    const double now = unixSeconds();
    if (action == QStringLiteral("preview") && current.value(QStringLiteral("session")).toString() != liveSession_ &&
            current.value(QStringLiteral("expires_at")).toDouble() > now) {
        return false;
    }
    return writeJson(notice, {
        {QStringLiteral("action"), QStringLiteral("preview")},
        {QStringLiteral("path"), path_},
        {QStringLiteral("revision"), liveRevision_},
        {QStringLiteral("session"), liveSession_},
        {QStringLiteral("expires_at"), now + 7.0},
        {QStringLiteral("weather"), liveDraft_}
    });
#else
    return false;
#endif
}

void WeatherPreviewPane::cancelLiveDraft() {
    heartbeat_.stop();
    liveDraft_ = {};
    liveRevision_.clear();
#ifdef Q_OS_WIN
    const QString notice = liveNoticePath();
    if (notice.isEmpty() || !QFileInfo(notice).isFile() || QFileInfo(notice).isSymLink()) {
        return;
    }
    const NoticeLock lock(notice);
    if (!lock) {
        return;
    }
    const QJsonObject current = readJson(notice);
    if (current.value(QStringLiteral("action")) == QStringLiteral("preview") &&
            current.value(QStringLiteral("session")).toString() == liveSession_) {
        writeJson(notice, {
            {QStringLiteral("action"), QStringLiteral("cancel")},
            {QStringLiteral("path"), path_},
            {QStringLiteral("revision"), newRevision()},
            {QStringLiteral("session"), liveSession_}
        });
    }
#endif
}

void WeatherPreviewPane::syncWindow() {
    const bool rendering = previewWindow_ ? viewport_->syncNativeWindow(previewWindow_, expanded_)
                                          : expanded_ && viewport_->canPresent();
    if (rendering_ != rendering) {
        rendering_ = rendering;
        visibilityDirty_ = true;
    }
}

void WeatherPreviewPane::updateActions() {
    retry_->setVisible(failed_ && expanded_);
    localTime_->setEnabled(ready_);
    weatherSource_->setEnabled(ready_);
    clockValue_->setEnabled(ready_ && localTime_->isChecked());
    reset_->setEnabled(ready_ && rendering_);
    const bool switching = inFlight_ == QStringLiteral("scene");
    location_->setEnabled(ready_ && !switching && location_->count() > 1);
    gameExposure_->setEnabled(ready_ && !switching && location_->currentIndex() == 0);
}

QJsonObject WeatherPreviewPane::environment() const {
    const auto *global = PreviewWeatherState::instance();
    const QTime selected = clockValue_->time();
    const int minutes = localTime_->isChecked() ? selected.hour() * 60 + selected.minute() : global->timeMinutes();
    return {
        {QStringLiteral("time_minutes"), minutes},
        {QStringLiteral("preview_weather"), weatherSource_->currentData().toBool() ? global->weatherPath() : QString{}},
        {QStringLiteral("match_game_exposure"), gameExposure_->isChecked()}
    };
}

void WeatherPreviewPane::updateGlobalPreview() {
    if (!localTime_->isChecked()) {
        const int minutes = PreviewWeatherState::instance()->timeMinutes();
        const QSignalBlocker block(clockValue_);
        clockValue_->setTime(QTime(minutes / 60, minutes % 60));
    }
}

void WeatherPreviewPane::updateSolarInfo(const QJsonObject &result) {
    const QString phase = result.value(QStringLiteral("phase")).toString();
    if (phase.isEmpty()) {
        return;
    }
    const QJsonObject ranges = result.value(QStringLiteral("twilight_ranges")).toObject();
    const QString active = formatRanges(ranges.value(QStringLiteral("twilight")).toArray());
    const QString strongest = formatRanges(ranges.value(QStringLiteral("peak")).toArray());
    const QString exposure = result.value(QStringLiteral("exposure")).toString();
    solarInfo_->setText(tr("%1 · Twilight %2 · Strongest %3").arg(
            phase, active.isEmpty() ? tr("none today") : active, strongest.isEmpty() ? tr("none today") : strongest));
    solarInfo_->setToolTip(tr("Twilight is the period when the Twilight sky tint contributes. Strongest shows the minutes when that tint reaches full strength. The ranges use this scene's date and celestial settings, and include the displayed end minute.\nExposure: %1").arg(
            exposure.isEmpty() ? tr("Default") : exposure));
    solarInfo_->show();
}

void WeatherPreviewPane::loadCellCatalogue() {
    if (catalogueRequested_) {
        return;
    }
    catalogueRequested_ = true;
    WorkspacePaths regionPaths = paths_;
    regionPaths.bridge = QFileInfo(paths_.bridge).dir().filePath(QStringLiteral("region_store.gd"));
    cellBridge_.submit(regionPaths, {{QStringLiteral("action"), QStringLiteral("catalog")}}, [this](const QJsonObject &result) {
        if (result.value(QStringLiteral("ok")).toBool()) {
            loadNextLevel(result.value(QStringLiteral("levels")).toArray());
        } else {
            location_->setToolTip(result.value(QStringLiteral("error")).toString(tr("The authored cell catalogue could not be loaded.")));
        }
    });
}

void WeatherPreviewPane::loadNextLevel(QJsonArray levels) {
    if (levels.isEmpty()) {
        updateActions();
        return;
    }
    const QJsonObject level = levels.takeAt(0).toObject();
    const QString path = level.value(QStringLiteral("path")).toString();
    const QString name = level.value(QStringLiteral("name")).toString();
    WorkspacePaths regionPaths = paths_;
    regionPaths.bridge = QFileInfo(paths_.bridge).dir().filePath(QStringLiteral("region_store.gd"));
    cellBridge_.submit(regionPaths, {{QStringLiteral("action"), QStringLiteral("read")}, {QStringLiteral("level"), path}},
            [this, levels = std::move(levels), path, name](const QJsonObject &result) {
        QHash<QString, QString> names;
        for (const QJsonValue &value : result.value(QStringLiteral("cell_names")).toArray()) {
            const QJsonObject cell = value.toObject();
            names.insert(cellCoordinate(cell.value(QStringLiteral("x")).toInt(), cell.value(QStringLiteral("z")).toInt()),
                    cell.value(QStringLiteral("name")).toString());
        }
        const auto cells = result.value(QStringLiteral("grid")).toObject().value(QStringLiteral("authored_cells")).toArray();
        for (const QJsonValue &value : cells) {
            const QJsonArray cell = value.toArray();
            if (cell.size() != 2) {
                continue;
            }
            const int x = cell[0].toInt();
            const int z = cell[1].toInt();
            const QString coordinate = cellCoordinate(x, z);
            const QString cellName = names.value(coordinate, tr("Cell %1").arg(coordinate));
            location_->addItem(tr("%1 · %2").arg(name, cellName), QJsonObject{
                {QStringLiteral("level"), path}, {QStringLiteral("x"), x}, {QStringLiteral("z"), z}
            });
        }
        loadNextLevel(levels);
    });
}

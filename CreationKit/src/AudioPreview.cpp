#include "AudioPreview.h"
#include "WarningsWindow.h"

#include <QDir>
#include <QFileInfo>
#include <QHideEvent>
#include <QHBoxLayout>
#include <QJsonDocument>
#include <QLabel>
#include <QPointer>
#include <QProgressBar>
#include <QPushButton>
#include <QSaveFile>
#include <QTemporaryDir>
#include <QVBoxLayout>

#include <algorithm>
#include <cmath>
#include <utility>

namespace {

constexpr char statusPrefix[] = "KIT_AUDIO ";
constexpr auto startTime = "0:00.0";
QPointer<AudioPreview> activePreview;

QString displayTime(double seconds) {
    const int tenths = int(std::clamp(std::round(seconds * 10.0), 0.0, 3599999.0));
    return QStringLiteral("%1:%2.%3").arg(tenths / 600).arg((tenths / 10) % 60, 2, 10, QLatin1Char('0')).arg(tenths % 10);
}

bool isProjectResourcePath(const QString &path) {
    if (!path.startsWith(QStringLiteral("res://"))) {
        return false;
    }
    const QString relative = path.mid(6);
    return !relative.isEmpty() && !relative.startsWith(QLatin1Char('/')) && !relative.contains(QLatin1Char('\\')) &&
           QDir::cleanPath(relative) == relative && relative != QStringLiteral("..") && !relative.startsWith(QStringLiteral("../"));
}

} // namespace

AudioPreview::AudioPreview(const WorkspacePaths &paths, QWidget *parent) : QWidget(parent), paths_(paths) {
    setObjectName(QStringLiteral("audioPreview"));
    auto *layout = new QVBoxLayout(this);
    layout->setContentsMargins(0, 0, 0, 0);
    auto *transport = new QHBoxLayout;
    play_ = new QPushButton(tr("Play"), this);
    play_->setObjectName(QStringLiteral("audioPreviewPlay"));
    play_->setToolTip(tr("Listen to the selected audio clip or Sound Set using Godot audio."));
    stop_ = new QPushButton(tr("Stop"), this);
    stop_->setObjectName(QStringLiteral("audioPreviewStop"));
    stop_->setToolTip(tr("Stop the current preview. Playing again starts a new audition."));
    progress_ = new QProgressBar(this);
    progress_->setObjectName(QStringLiteral("audioPreviewProgress"));
    progress_->setRange(0, 1000);
    progress_->setValue(0);
    progress_->setTextVisible(false);
    progress_->setToolTip(tr("Playback position within the current clip when its duration is known."));
    position_ = new QLabel(QString::fromLatin1(startTime), this);
    position_->setToolTip(tr("Clip position and duration in minutes and seconds, to the nearest tenth."));
    status_ = new QLabel(this);
    status_->setObjectName(QStringLiteral("audioPreviewStatus"));
    status_->setTextFormat(Qt::PlainText);
    status_->setWordWrap(true);
    transport->addWidget(play_);
    transport->addWidget(stop_);
    transport->addWidget(progress_, 1);
    transport->addWidget(position_);
    layout->addLayout(transport);
    layout->addWidget(status_);

    connect(play_, &QPushButton::clicked, this, &AudioPreview::startPlayback);
    connect(stop_, &QPushButton::clicked, this, &AudioPreview::stop);
    connect(&process_, &QProcess::readyReadStandardOutput, this, &AudioPreview::readUpdates);
    connect(&process_, &QProcess::readyReadStandardError, this, [this] { process_.readAllStandardError(); });
    connect(&process_, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart) {
            fail(tr("Could not start Godot audio: %1").arg(process_.errorString()));
        }
    });
    connect(&process_, &QProcess::finished, this, [this](int exitCode, QProcess::ExitStatus exitStatus) {
        readUpdates();
        replyTimeout_.stop();
        session_.reset();
        if (!closingWorker_ && !workerError_ && (exitCode != 0 || exitStatus != QProcess::NormalExit || playbackRequested_)) {
            status_->setText(tr("Godot audio stopped unexpectedly."));
        }
        playbackRequested_ = false;
        closingWorker_ = false;
        updateControls();
        if (std::exchange(playAfterClose_, false) && isVisible()) {
            startPlayback();
        }
    });
    replyTimeout_.setSingleShot(true);
    replyTimeout_.setInterval(12000);
    connect(&replyTimeout_, &QTimer::timeout, this, [this] { fail(tr("Godot audio did not respond.")); });
    updateControls();
}

AudioPreview::~AudioPreview() {
    process_.disconnect(this);
    closeWorker();
    if (process_.state() != QProcess::NotRunning) {
        process_.waitForFinished(1000);
    }
}

void AudioPreview::setSource(QString resourcePath, double cutoffHz, double gainDb) {
    resourcePath = resourcePath.trimmed();
    const double cutoff = std::isfinite(cutoffHz) ? std::clamp(cutoffHz, 20.0, 20000.0) : 20000.0;
    const double gain = std::isfinite(gainDb) ? std::clamp(gainDb, -80.0, 0.0) : 0.0;
    if (source_ == resourcePath) {
        if (cutoffHz_ == cutoff && gainDb_ == gain) {
            return;
        }
        cutoffHz_ = cutoff;
        gainDb_ = gain;
        if (session_ && !closingWorker_ && process_.state() != QProcess::NotRunning &&
                !sendCommand("filter " + QByteArray::number(cutoffHz_, 'g', 12) + ' ' + QByteArray::number(gainDb_, 'g', 12))) {
            fail(tr("Could not apply the audio preview filter."));
        }
        return;
    }
    closeWorker();
    source_ = std::move(resourcePath);
    cutoffHz_ = cutoff;
    gainDb_ = gain;
    updateControls();
}

void AudioPreview::play(const QString &resourcePath, double cutoffHz, double gainDb) {
    setSource(resourcePath, cutoffHz, gainDb);
    if (!isProjectResourcePath(source_)) {
        return;
    }
    if (closingWorker_) {
        playAfterClose_ = true;
        return;
    }
    if (playbackRequested_) {
        stop();
    }
    startPlayback();
}

void AudioPreview::setReverb(const QJsonObject &parameters, bool loop) {
    if (reverbParameters_ == parameters && loop_ == loop) {
        return;
    }
    reverbParameters_ = parameters;
    loop_ = loop;
    if (session_ && !closingWorker_ && process_.state() != QProcess::NotRunning && !sendReverb()) {
        fail(tr("Could not apply the audio preview reverb."));
    }
}

void AudioPreview::hideEvent(QHideEvent *event) {
    closeWorker();
    updateControls();
    QWidget::hideEvent(event);
}

void AudioPreview::startPlayback() {
    if (!isProjectResourcePath(source_) || playbackRequested_ || closingWorker_) {
        return;
    }
    if (activePreview && activePreview != this) {
        activePreview->closeWorker();
    }
    activePreview = this;

    if (process_.state() == QProcess::NotRunning) {
        workerError_ = false;
        const QString script = QFileInfo(paths_.bridge).dir().filePath(QStringLiteral("audio_preview.gd"));
        if (!QFileInfo(paths_.godot).isFile() || !QFileInfo(script).isFile() ||
                !QFileInfo(QDir(paths_.project).filePath(QStringLiteral("project.godot"))).isFile()) {
            fail(tr("Open a project with the custom Godot executable and audio bridge."));
            return;
        }
        session_ = std::make_unique<QTemporaryDir>();
        if (!session_->isValid()) {
            fail(tr("Could not create the audio preview session."));
            return;
        }
        commandId_ = 0;
        output_.clear();
        process_.setProgram(paths_.godot);
        process_.setWorkingDirectory(paths_.project);
        process_.setArguments({QStringLiteral("--display-driver"), QStringLiteral("headless"),
                               QStringLiteral("--audio-driver"), QStringLiteral("WASAPI"),
                               QStringLiteral("--max-fps"), QStringLiteral("30"),
                               QStringLiteral("--path"), paths_.project, QStringLiteral("--script"), script,
                               QStringLiteral("--"), session_->path(), source_,
                               QString::number(cutoffHz_, 'g', 12), QString::number(gainDb_, 'g', 12)});
        if ((!reverbParameters_.isEmpty() || loop_) && !sendReverb()) {
            fail(tr("Could not apply the audio preview reverb."));
            return;
        }
    }
    if (!sendCommand("play")) {
        fail(tr("Could not send the play command."));
        return;
    }
    playbackRequested_ = true;
    progress_->setValue(0);
    position_->setText(QString::fromLatin1(startTime));
    status_->setText(tr("Loading audio…"));
    updateControls();
    if (process_.state() == QProcess::NotRunning) {
        process_.start();
    }
}

void AudioPreview::stop() {
    if (!sendCommand("stop")) {
        fail(tr("Could not send the stop command."));
        return;
    }
    playbackRequested_ = false;
    progress_->setValue(0);
    position_->setText(QString::fromLatin1(startTime));
    status_->clear();
    updateControls();
}

bool AudioPreview::sendReverb() {
    const QJsonObject arguments{{QStringLiteral("profile"), reverbParameters_}, {QStringLiteral("loop"), loop_}};
    return sendCommand("reverb " + QJsonDocument(arguments).toJson(QJsonDocument::Compact));
}

bool AudioPreview::sendCommand(const QByteArray &command) {
    if (!session_) {
        return false;
    }
    QSaveFile file(session_->filePath(QStringLiteral("command-%1").arg(commandId_ + 1)));
    if (!file.open(QIODevice::WriteOnly) || file.write(command) != command.size() || !file.commit()) {
        return false;
    }
    ++commandId_;
    replyTimeout_.start();
    return true;
}

void AudioPreview::readUpdates() {
    output_ += process_.readAllStandardOutput();
    while (true) {
        const qsizetype end = output_.indexOf('\n');
        if (end < 0) {
            break;
        }
        const QByteArray line = output_.left(end).trimmed();
        output_.remove(0, end + 1);
        if (closingWorker_ || !line.startsWith(statusPrefix)) {
            continue;
        }
        const QJsonObject update = QJsonDocument::fromJson(line.mid(qsizetype(sizeof(statusPrefix) - 1))).object();
        const QString error = update.value(QStringLiteral("error")).toString();
        if (!error.isEmpty()) {
            fail(error);
            return;
        }
        if (update.value(QStringLiteral("id")).toInt(-1) != commandId_) {
            continue;
        }
        replyTimeout_.stop();
        const double current = update.value(QStringLiteral("position")).toDouble();
        const double duration = update.value(QStringLiteral("duration")).toDouble();
        playbackRequested_ = update.value(QStringLiteral("playing")).toBool();
        position_->setText(duration > 0.0 ? QStringLiteral("%1 / %2").arg(displayTime(current), displayTime(duration)) : displayTime(current));
        progress_->setValue(duration > 0.0 ? int(std::clamp(current / duration, 0.0, 1.0) * 1000.0) : 0);
        status_->clear();
        updateControls();
    }
    if (output_.size() > 16384) {
        output_.clear();
    }
}

void AudioPreview::updateControls() {
    play_->setEnabled(isProjectResourcePath(source_) && !playbackRequested_ && !closingWorker_);
    stop_->setEnabled(playbackRequested_ && !closingWorker_);
    status_->setVisible(!status_->text().isEmpty());
}

void AudioPreview::closeWorker() {
    replyTimeout_.stop();
    playbackRequested_ = false;
    playAfterClose_ = false;
    progress_->setValue(0);
    position_->setText(QString::fromLatin1(startTime));
    status_->clear();
    closingWorker_ = process_.state() != QProcess::NotRunning;
    if (closingWorker_) {
        process_.kill();
    } else {
        session_.reset();
    }
    if (activePreview == this) {
        activePreview.clear();
    }
    updateControls();
}

void AudioPreview::fail(const QString &message) {
    WarningsWindow::reportError(this, tr("Audio Preview"), {}, message);
    closeWorker();
    workerError_ = true;
    status_->setText(message);
    updateControls();
}

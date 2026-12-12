#include "WeatherSoundPreview.h"

#include "AuthoringNumberBox.h"
#include "AuthoringSlider.h"

#include <QCheckBox>
#include <QDir>
#include <QFileInfo>
#include <QFormLayout>
#include <QHBoxLayout>
#include <QJsonDocument>
#include <QLabel>
#include <QProgressBar>
#include <QPushButton>
#include <QSaveFile>
#include <QTemporaryDir>
#include <QVBoxLayout>

#include <utility>

WeatherSoundPreview::WeatherSoundPreview(WorkspacePaths paths, QString recordPath, Draft currentDraft, QWidget *parent) :
        QGroupBox(tr("Simulation"), parent), paths_(std::move(paths)), recordPath_(std::move(recordPath)),
        currentDraft_(std::move(currentDraft)) {
    setObjectName(QStringLiteral("weatherSoundSimulation"));
    setToolTip(tr("Audition the unsaved layer with the same weather audio mixer used in the game."));
    auto *layout = new QVBoxLayout(this);
    auto *inputs = new QHBoxLayout;
    layout->addLayout(inputs);
    const auto condition = [this, inputs](const QString &label, const QString &name, const QString &help,
                                          double maximum, double step, double initial, const QString &unit) {
        auto *column = new QVBoxLayout;
        column->setSpacing(3);
        auto *caption = new QLabel(label, this);
        caption->setToolTip(help);
        column->addWidget(caption);
        auto *value = new AuthoringNumberBox(this);
        value->setObjectName(name);
        value->setAccessibleName(label);
        value->setToolTip(help);
        value->setDecimals(step == 0.1 ? 1 : 2);
        value->setRange(0, maximum);
        value->setSingleStep(step);
        value->setValue(initial);
        value->setSuffix(unit);
        value->setKeyboardTracking(false);
        column->addWidget(authoringSlider(value, this, {0, maximum, step, unit.isEmpty() ? 48 : 65}));
        inputs->addLayout(column, 1);
        connect(value, &QDoubleSpinBox::valueChanged, this, [this] { draftChanged(); });
        return value;
    };
    wind_ = condition(tr("Wind"), QStringLiteral("weatherSoundWind"),
            tr("Wind speed in metres per second for wind-driven layers."), 60, 0.1, 12, tr(" m/s"));
    rain_ = condition(tr("Rain"), QStringLiteral("weatherSoundRain"), tr("Simulated rain intensity from 0 to 1."), 1, 0.01, 0, {});
    snow_ = condition(tr("Snow"), QStringLiteral("weatherSoundSnow"), tr("Simulated snow intensity from 0 to 1."), 1, 0.01, 0, {});
    dust_ = condition(tr("Dust"), QStringLiteral("weatherSoundDust"), tr("Simulated dust intensity from 0 to 1."), 1, 0.01, 0, {});

    auto *transport = new QHBoxLayout;
    layout->addLayout(transport);
    sheltered_ = new QCheckBox(tr("Sheltered"), this);
    sheltered_->setObjectName(QStringLiteral("weatherSoundSheltered"));
    sheltered_->setToolTip(tr("Move the test listener under cover to hear the layer's covered gain and the game's shelter mix."));
    transport->addWidget(sheltered_);
    transport->addStretch();
    play_ = new QPushButton(tr("Simulate"), this);
    stop_ = new QPushButton(tr("Stop"), this);
    play_->setAutoDefault(false);
    stop_->setAutoDefault(false);
    play_->setObjectName(QStringLiteral("weatherSoundSimulate"));
    stop_->setObjectName(QStringLiteral("weatherSoundStop"));
    play_->setToolTip(tr("Start the layer's native scheduler with these conditions. A one-shot can take time to play."));
    stop_->setToolTip(tr("Stop all voices in the simulation."));
    transport->addWidget(play_);
    transport->addWidget(stop_);
    connect(play_, &QPushButton::clicked, this, &WeatherSoundPreview::start);
    connect(stop_, &QPushButton::clicked, this, &WeatherSoundPreview::stop);
    connect(sheltered_, &QCheckBox::toggled, this, [this] { draftChanged(); });

    meter_ = new QProgressBar(this);
    meter_->setRange(0, 100);
    meter_->setFormat(tr("Driver response %p%"));
    meter_->setToolTip(tr("The layer's target strength from its start and full thresholds."));
    layout->addWidget(meter_);
    status_ = new QLabel(this);
    status_->setWordWrap(true);
    layout->addWidget(status_);

    update_.setSingleShot(true);
    update_.setInterval(90);
    connect(&update_, &QTimer::timeout, this, [this] {
        if (running_ && !send(QStringLiteral("update"))) {
            showFailure(tr("Could not update the simulation."));
        }
    });
    timeout_.setSingleShot(true);
    timeout_.setInterval(12000);
    connect(&timeout_, &QTimer::timeout, this, [this] { showFailure(tr("Godot did not respond to the simulation.")); });
    connect(&worker_, &QProcess::readyReadStandardOutput, this, &WeatherSoundPreview::receive);
    connect(&worker_, &QProcess::readyReadStandardError, this, [this] {
        errors_ = (errors_ + worker_.readAllStandardError()).right(1200);
    });
    connect(&worker_, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart) {
            showFailure(worker_.errorString());
            session_.reset();
        }
    });
    connect(&worker_, &QProcess::finished, this, [this](int, QProcess::ExitStatus) {
        if (running_ && !closing_) {
            showFailure(tr("The Godot simulation ended."));
        }
        session_.reset();
        closing_ = false;
        updateTransport();
    });
    meter_->setValue(0);
    updateTransport();
}

WeatherSoundPreview::~WeatherSoundPreview() {
    disconnect(&worker_, nullptr, this, nullptr);
    if (worker_.state() != QProcess::NotRunning) {
        send(QStringLiteral("quit"));
        if (!worker_.waitForFinished(600)) {
            worker_.kill();
            worker_.waitForFinished(1000);
        }
    }
}

void WeatherSoundPreview::draftChanged() {
    if (running_ && !update_.isActive()) {
        update_.start();
    }
}

void WeatherSoundPreview::setRecordPath(const QString &path) {
    recordPath_ = path;
}

void WeatherSoundPreview::start() {
    if (running_ || closing_ || worker_.state() != QProcess::NotRunning) {
        return;
    }
    const QJsonValue sound = currentDraft_().value(QStringLiteral("sound"));
    if (!sound.isObject() && sound.toString().isEmpty()) {
        status_->setText(tr("Choose a Sound Descriptor for this layer before playing it."));
        return;
    }
    const QString script = QFileInfo(paths_.bridge).dir().filePath(QStringLiteral("weather_sound_preview.gd"));
    if (!QFileInfo(script).isFile() || !QFileInfo(paths_.godot).isFile()) {
        status_->setText(tr("The native weather audio preview is unavailable."));
        return;
    }
    session_ = std::make_unique<QTemporaryDir>();
    if (!session_->isValid()) {
        status_->setText(tr("Could not open the weather audio session."));
        session_.reset();
        return;
    }
    command_ = 0;
    output_.clear();
    errors_.clear();
    if (!send(QStringLiteral("play"))) {
        showFailure(tr("Could not prepare the simulation."));
        session_.reset();
        return;
    }
    QStringList args{QStringLiteral("--display-driver"), QStringLiteral("headless"), QStringLiteral("--audio-driver"),
            QStringLiteral("WASAPI"), QStringLiteral("--max-fps"), QStringLiteral("30"),
            QStringLiteral("--path"), paths_.project, QStringLiteral("--log-file"), session_->filePath(QStringLiteral("godot.log")),
            QStringLiteral("--script"), script, QStringLiteral("--"), session_->path()};
    if (!recordPath_.isEmpty()) {
        args.append(recordPath_);
    }
    worker_.setWorkingDirectory(paths_.project);
    running_ = true;
    updateTransport();
    status_->setText(tr("Starting the native weather mixer…"));
    timeout_.start();
    worker_.start(paths_.godot, args);
}

bool WeatherSoundPreview::send(const QString &action) {
    if (!session_) {
        return false;
    }
    QJsonObject request{{QStringLiteral("action"), action}};
    if (action == QStringLiteral("play") || action == QStringLiteral("update")) {
        request.insert(QStringLiteral("values"), currentDraft_());
        request.insert(QStringLiteral("conditions"), QJsonObject{
            {QStringLiteral("wind"), wind_->value()}, {QStringLiteral("rain"), rain_->value()},
            {QStringLiteral("snow"), snow_->value()}, {QStringLiteral("dust"), dust_->value()},
            {QStringLiteral("sheltered"), sheltered_->isChecked()}
        });
    }
    QSaveFile file(session_->filePath(QStringLiteral("command-%1").arg(command_ + 1)));
    const QByteArray payload = QJsonDocument(request).toJson(QJsonDocument::Compact);
    if (!file.open(QIODevice::WriteOnly) || file.write(payload) != payload.size() || !file.commit()) {
        return false;
    }
    ++command_;
    return true;
}

void WeatherSoundPreview::stop() {
    update_.stop();
    timeout_.stop();
    running_ = false;
    if (worker_.state() != QProcess::NotRunning) {
        closing_ = true;
        if (!send(QStringLiteral("quit"))) {
            worker_.kill();
        }
    }
    meter_->setValue(0);
    status_->setText(tr("Stopped"));
    updateTransport();
}

void WeatherSoundPreview::receive() {
    output_ += worker_.readAllStandardOutput();
    constexpr auto prefix = "KIT_WEATHER_LAYER ";
    for (qsizetype newline = output_.indexOf('\n'); newline >= 0; newline = output_.indexOf('\n')) {
        const QByteArray line = output_.left(newline).trimmed();
        output_.remove(0, newline + 1);
        if (!running_ || !line.startsWith(prefix)) {
            continue;
        }
        const QJsonObject response = QJsonDocument::fromJson(line.mid(sizeof("KIT_WEATHER_LAYER ") - 1)).object();
        const QString error = response.value(QStringLiteral("error")).toString();
        if (!error.isEmpty()) {
            showFailure(error);
            return;
        }
        if (response.value(QStringLiteral("id")).toInt() == 0) {
            continue;
        }
        timeout_.stop();
        const double strength = response.value(QStringLiteral("target_strength")).toDouble();
        const int voices = response.value(QStringLiteral("voices")).toInt();
        meter_->setValue(qBound(0, qRound(strength * 100), 100));
        if (voices > 0) {
            status_->setText(tr("%n voice(s) playing", nullptr, voices));
        } else if (!response.value(QStringLiteral("source_available")).toBool()) {
            status_->setText(tr("Choose a Sound Descriptor for this layer."));
        } else if (strength <= 0.0) {
            status_->setText(tr("Below the layer's activation threshold"));
        } else {
            status_->setText(response.value(QStringLiteral("loop")).toBool() ? tr("Starting the loop…") : tr("Waiting for the next scheduled one-shot"));
        }
    }
}

void WeatherSoundPreview::showFailure(const QString &message) {
    stop();
    const QString detail = QString::fromUtf8(errors_).trimmed().right(500);
    status_->setText(detail.isEmpty() ? message : message + u'\n' + detail);
}

void WeatherSoundPreview::updateTransport() {
    play_->setEnabled(!running_ && !closing_);
    stop_->setEnabled(running_);
}

#include "AudioKnob.h"

#include "AuthoringNumberBox.h"

#include <QBoxLayout>
#include <QDial>
#include <QEvent>
#include <QLabel>
#include <QPainter>
#include <QSignalBlocker>
#include <QSizePolicy>
#include <QStyleOptionSlider>
#include <QStylePainter>

#include <algorithm>
#include <cmath>

namespace {

class MilestoneDial final : public QDial {
public:
    using QDial::QDial;

    void setMilestoneRange(double minimum, double maximum) {
        minimum_ = minimum;
        maximum_ = maximum;
        update();
    }

protected:
    void paintEvent(QPaintEvent *) override {
        QStyleOptionSlider option;
        initStyleOption(&option);
        const int inset = width() < 40 ? 4 : 5;
        option.rect.adjust(inset, inset, -inset, -inset);
        QStylePainter painter(this);
        painter.drawComplexControl(QStyle::CC_Dial, option);
        painter.setRenderHint(QPainter::Antialiasing);
        const QColor mark = palette().color(isEnabled() ? QPalette::Active : QPalette::Disabled, QPalette::Mid);
        painter.setPen(QPen(mark, 1.0, Qt::SolidLine, Qt::RoundCap));
        constexpr double pi = 3.14159265358979323846;
        const QPointF center = rect().center() + QPointF(0.5, 0.5);
        const double radius = std::min(width(), height()) * 0.5 - 1.7;
        const auto line = [&](double proportion, double length) {
            const double angle = (240.0 - 300.0 * proportion) * pi / 180.0;
            const QPointF ray(std::cos(angle), -std::sin(angle));
            painter.drawLine(center + ray * (radius - length), center + ray * radius);
        };
        line(0.0, 3.0);
        line(1.0, 3.0);
        const double span = maximum_ - minimum_;
        if (span <= 0.0 || !std::isfinite(span)) {
            return;
        }
        const double target = span / (width() < 40 ? 4.0 : 7.0);
        const double power = std::pow(10.0, std::floor(std::log10(target)));
        const double unit = target / power;
        const double spacing = power * (unit <= 1.0 ? 1.0 : unit <= 2.0 ? 2.0 : unit <= 5.0 ? 5.0 : 10.0);
        const double first = std::ceil(minimum_ / spacing) * spacing;
        for (int index = 0; index < 8; ++index) {
            const double ratio = (first + index * spacing - minimum_) / span;
            if (ratio > 0.04 && ratio < 0.96) {
                line(ratio, 2.0);
            }
        }
    }

private:
    double minimum_ = 0.0;
    double maximum_ = 1.0;
};

} // namespace

AudioKnob::AudioKnob(QString label, double minimum, double maximum, double step, int decimals, QString suffix,
        QWidget *parent) :
        QWidget(parent), preferredMinimum_(minimum), preferredMaximum_(maximum), dialMinimum_(minimum),
        dialMaximum_(maximum), step_(step > 0.0 ? step : 1.0) {
    auto *layout = new QBoxLayout(label.isEmpty() ? QBoxLayout::LeftToRight : QBoxLayout::TopToBottom, this);
    layout->setContentsMargins(2, 1, 2, 1);
    layout->setSpacing(3);

    const QString accessibleLabel = label.isEmpty() ? tr("Value") : label;
    dial_ = new MilestoneDial(this);
    dial_->setObjectName(QStringLiteral("audioDial"));
    dial_->setAccessibleName(accessibleLabel);
    dial_->setNotchesVisible(false);
    dial_->setFocusPolicy(Qt::StrongFocus);
    dial_->setWrapping(false);
    setFocusProxy(dial_);

    if (!label.isEmpty()) {
        label_ = new QLabel(label, this);
        label_->setAlignment(Qt::AlignCenter);
        label_->setBuddy(dial_);
        layout->addWidget(label_);
    }
    layout->addWidget(dial_, 0, Qt::AlignCenter);

    number_ = new AuthoringNumberBox(this);
    number_->setObjectName(QStringLiteral("audioDialValue"));
    number_->setAccessibleName(accessibleLabel);
    number_->setDecimals(decimals);
    number_->setRange(minimum, maximum);
    number_->setSingleStep(step_);
    number_->setSuffix(suffix);
    number_->setKeyboardTracking(false);
    number_->setButtonSymbols(QAbstractSpinBox::NoButtons);
    number_->setAlignment(Qt::AlignCenter);
    number_->setMinimumWidth(label.isEmpty() ? 48 : 68);
    number_->setMaximumWidth(112);
    number_->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Fixed);
    layout->addWidget(number_, 1);

    connect(number_, &QDoubleSpinBox::valueChanged, this, [this](double value) {
        syncDial();
        setEditedValue(value);
    });
    connect(dial_, &QDial::valueChanged, this, [this](int position) {
        const double ratio = double(position) / dial_->maximum();
        {
            const QSignalBlocker blockNumber(number_);
            number_->setValue(dialMinimum_ + ratio * (dialMaximum_ - dialMinimum_));
        }
        setEditedValue(number_->value());
    });

    setCompact(label.isEmpty());
    setValue(number_->value());
}

void AudioKnob::setValue(double value) {
    if (!std::isfinite(value)) {
        return;
    }
    {
        const QSignalBlocker blockNumber(number_);
        number_->setValue(value);
    }
    syncDial();
    // Display precision and the useful dial range can be smaller than a saved value.
    setEditedValue(value);
}

double AudioKnob::value() const {
    return value_;
}

void AudioKnob::setDialRange(double minimum, double maximum) {
    if (!std::isfinite(minimum) || !std::isfinite(maximum) || minimum >= maximum) {
        return;
    }
    preferredMinimum_ = std::clamp(minimum, number_->minimum(), number_->maximum());
    preferredMaximum_ = std::clamp(maximum, number_->minimum(), number_->maximum());
    syncDial();
}

void AudioKnob::setCompact(bool compact) {
    const int size = compact ? 30 : 46;
    dial_->setFixedSize(size, size);
}

bool AudioKnob::event(QEvent *event) {
    const bool handled = QWidget::event(event);
    if (event->type() == QEvent::ToolTipChange && dial_ && number_) {
        dial_->setToolTip(toolTip());
        number_->setToolTip(toolTip());
        if (label_) {
            label_->setToolTip(toolTip());
        }
    }
    return handled;
}

void AudioKnob::syncDial() {
    const double current = number_->value();
    dialMinimum_ = std::min(preferredMinimum_, current);
    dialMaximum_ = std::max(preferredMaximum_, current);
    const double span = dialMaximum_ - dialMinimum_;
    const int ticks = int(std::clamp(std::ceil(span / step_), 1.0, 10000.0));
    const QSignalBlocker blockDial(dial_);
    dial_->setRange(0, ticks);
    static_cast<MilestoneDial *>(dial_)->setMilestoneRange(dialMinimum_, dialMaximum_);
    dial_->setPageStep(std::max(1, ticks / 20));
    dial_->setValue(span > 0.0 ? int(std::lround((current - dialMinimum_) / span * ticks)) : 0);
}

void AudioKnob::setEditedValue(double value) {
    if (value_ != value) {
        value_ = value;
        emit valueChanged(value_);
    }
}

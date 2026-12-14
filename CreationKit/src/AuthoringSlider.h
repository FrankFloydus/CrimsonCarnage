#pragma once

#include <QDoubleSpinBox>
#include <QHBoxLayout>
#include <QSignalBlocker>
#include <QSlider>
#include <QWidget>

#include <cmath>

struct AuthoringSliderRange {
    enum class Scale { Linear, Logarithmic };

    double minimum;
    double maximum;
    double step;
    int inputWidth = 88;
    Scale scale = Scale::Linear;
};

template<typename NumberBox>
QWidget *authoringSlider(NumberBox *number, QWidget *parent, const AuthoringSliderRange &range) {
    auto *control = new QWidget(parent);
    auto *layout = new QHBoxLayout(control);
    layout->setContentsMargins(0, 0, 0, 0);
    layout->setSpacing(5);
    number->setButtonSymbols(QAbstractSpinBox::NoButtons);
    number->setFixedWidth(range.inputWidth);

    const double interval = range.maximum - range.minimum;
    const int steps = static_cast<int>(qBound(1.0, std::ceil(interval / range.step - 1.0e-9), 1000000.0));
    const double step = qMax(range.step, interval / steps);
    const double logSpan = range.scale == AuthoringSliderRange::Scale::Logarithmic && range.minimum > 0.0
                               ? std::log(range.maximum / range.minimum) : 0.0;
    auto *slider = new QSlider(Qt::Horizontal, control);
    slider->setRange(0, steps);
    slider->setPageStep(logSpan > 0.0 ? qMax(1, steps / 40) : qBound(1, steps / 10, 100));
    slider->setMinimumWidth(32);
    slider->setAccessibleName(number->accessibleName());
    if (!number->objectName().isEmpty()) {
        slider->setObjectName(number->objectName() + QStringLiteral("_slider"));
    }
    const QString tip = number->toolTip();
    control->setToolTip(tip);
    slider->setToolTip(tip + u' ' + QObject::tr("Use the number box to enter a precise value."));
    layout->addWidget(slider, 1);
    layout->addWidget(number);
    control->setFocusProxy(number);

    const auto setPosition = [slider, range, step, steps, logSpan](double value) {
        const QSignalBlocker blocker(slider);
        const double clamped = qBound(range.minimum, value, range.maximum);
        if (logSpan > 0.0) {
            // A rounded number spans several slider positions near the minimum.
            // Cross that interval with one key step, and keep the thumb under the mouse during drags.
            const double lower = qMax(range.minimum, clamped - range.step * 0.5);
            slider->setSingleStep(static_cast<int>(std::ceil(steps * std::log1p(range.step / lower) / logSpan)));
            if (!slider->isSliderDown()) {
                slider->setValue(qRound(steps * std::log(clamped / range.minimum) / logSpan));
            }
            return;
        }
        slider->setValue(clamped >= range.maximum ? steps : qRound((clamped - range.minimum) / step));
    };
    setPosition(number->value());
    QObject::connect(slider, &QSlider::valueChanged, number, [number, range, step, steps, logSpan](int position) {
        using Value = decltype(number->value());
        const double value = logSpan > 0.0 ? range.minimum * std::exp(logSpan * position / steps)
                                           : range.minimum + step * position;
        number->setValue(static_cast<Value>(position == steps ? range.maximum : value));
    });
    QObject::connect(number, &NumberBox::valueChanged, slider, setPosition);
    return control;
}

// Ranges may change with units or come from shaders with no range hint.
// A symmetric logarithmic scale keeps zero and small values reachable.
class TuningControl final : public QWidget {
public:
    explicit TuningControl(QDoubleSpinBox *field, int width = 78, double logUnit = 0.0)
        : QWidget(field->parentWidget()), number(field), slider(new QSlider(Qt::Horizontal, this)), logUnit_(logUnit) {
        auto *row = new QHBoxLayout(this);
        row->setContentsMargins(0, 0, 0, 0);
        row->setSpacing(5);
        number->setButtonSymbols(QAbstractSpinBox::NoButtons);
        number->setFixedWidth(width);
        slider->setMinimumWidth(55);
        slider->setAccessibleName(number->accessibleName());
        if (!number->objectName().isEmpty()) slider->setObjectName(number->objectName() + "_slider");
        row->addWidget(slider, 1);
        row->addWidget(number);
        setFocusProxy(slider);
        sync();
        connect(number, &QDoubleSpinBox::valueChanged, this, [this] { sync(); });
        connect(slider, &QSlider::sliderReleased, this, [this] { sync(); });
        connect(slider, &QSlider::valueChanged, this, [this](int tick) {
            const double a = number->minimum(), b = number->maximum();
            if (tick == 0 || tick == slider->maximum()) {
                number->setValue(tick == 0 ? a : b);
                return;
            }
            const double t = double(tick) / slider->maximum();
            const double value = wide() ? unit() * std::sinh(position(a) * (1 - t) + position(b) * t) : a + (b - a) * t;
            const double step = number->singleStep();
            number->setValue(wide() ? std::round(value / step) * step : a + std::round((value - a) / step) * step);
        });
    }

    void sync() {
        const QSignalBlocker block(slider);
        setToolTip(number->toolTip());
        slider->setToolTip(toolTip());
        const double a = number->minimum(), b = number->maximum(), v = number->value();
        const int steps = logUnit_ > 0 ? 1000 : wide() ? 20000 : int(qBound(1., std::ceil((b - a) / number->singleStep() - 1e-9), 1000000.));
        slider->setRange(0, steps);
        slider->setPageStep(qMax(1, steps / 20));
        if (!slider->isSliderDown()) {
            const double t = b <= a ? 0 : wide() ? (position(v) - position(a)) / (position(b) - position(a)) : (v - a) / (b - a);
            slider->setValue(qRound(steps * t));
        }
    }

    QDoubleSpinBox *const number;
    QSlider *const slider;

private:
    const double logUnit_;
    double unit() const { return logUnit_ > 0 ? logUnit_ : 1.; }
    double position(double value) const { return std::asinh(value / unit()); }
    bool wide() const { return logUnit_ > 0 || number->maximum() - number->minimum() > 10000.; }
};

#pragma once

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

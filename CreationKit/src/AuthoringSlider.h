#pragma once

#include <QHBoxLayout>
#include <QSignalBlocker>
#include <QSlider>
#include <QWidget>

#include <cmath>

struct AuthoringSliderRange {
    double minimum;
    double maximum;
    double step;
    int inputWidth = 88;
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
    auto *slider = new QSlider(Qt::Horizontal, control);
    slider->setRange(0, steps);
    slider->setPageStep(qBound(1, steps / 10, 100));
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

    const auto setPosition = [slider, range, step, steps](double value) {
        const QSignalBlocker blocker(slider);
        const double clamped = qBound(range.minimum, value, range.maximum);
        slider->setValue(clamped >= range.maximum ? steps : qRound((clamped - range.minimum) / step));
    };
    setPosition(number->value());
    QObject::connect(slider, &QSlider::valueChanged, number, [number, range, step, steps](int position) {
        using Value = decltype(number->value());
        number->setValue(static_cast<Value>(position == steps ? range.maximum : range.minimum + step * position));
    });
    QObject::connect(number, &NumberBox::valueChanged, slider, setPosition);
    return control;
}

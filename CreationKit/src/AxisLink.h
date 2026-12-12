#pragma once

#include <QCoreApplication>
#include <QDoubleSpinBox>
#include <QIcon>
#include <QList>
#include <QPointer>
#include <QScopedValueRollback>
#include <QSpinBox>
#include <QToolButton>

#include <algorithm>
#include <cmath>
#include <functional>
#include <limits>
#include <memory>
#include <type_traits>
#include <utility>

namespace AxisLink {

namespace Detail {

template <typename Value>
struct Range {
    Value minimum = std::numeric_limits<Value>::lowest();
    Value maximum = std::numeric_limits<Value>::max();
    int decimals = -1;

    bool isValid() const {
        return minimum <= maximum;
    }
};

inline double rounded(double value, int decimals) {
    return QString::number(value, 'f', decimals).toDouble();
}

template <typename SpinBox>
auto sharedRange(const QList<QPointer<SpinBox>> &axes) {
    using Value = decltype(std::declval<SpinBox>().value());
    Range<Value> range;
    int leastDecimals = std::numeric_limits<int>::max(), mostDecimals = 0;
    for (const auto &axis : axes) {
        if (!axis) {
            continue;
        }
        range.minimum = std::max(range.minimum, axis->minimum());
        range.maximum = std::min(range.maximum, axis->maximum());
        if constexpr (std::is_floating_point_v<Value>) {
            leastDecimals = std::min(leastDecimals, axis->decimals());
            mostDecimals = std::max(mostDecimals, axis->decimals());
        }
    }
    if constexpr (std::is_floating_point_v<Value>) {
        if (range.isValid() && leastDecimals < mostDecimals) {
            const double step = std::pow(10.0, -leastDecimals);
            const double lower = rounded(range.minimum, leastDecimals);
            const double upper = rounded(range.maximum, leastDecimals);
            range.minimum = lower < range.minimum ? rounded(lower + step, leastDecimals) : lower;
            range.maximum = upper > range.maximum ? rounded(upper - step, leastDecimals) : upper;
            range.decimals = leastDecimals;
        }
    }
    return range;
}

template <typename SpinBox>
QToolButton *create(const QList<SpinBox *> &fields, QWidget *parent, std::function<void(bool)> changed) {
    using Value = decltype(std::declval<SpinBox>().value());
    auto *button = new QToolButton(parent);
    const auto translate = [](const char *text) { return QCoreApplication::translate("AxisLink", text); };
    const QString label = translate("Link Axes");
    button->setObjectName(QStringLiteral("linkAxes"));
    button->setText(label);
    button->setAccessibleName(label);
    button->setCheckable(true);
    const QIcon icon = QIcon::fromTheme(QStringLiteral("insert-link"));
    if (!icon.isNull()) {
        button->setIcon(icon);
    }

    QList<QPointer<SpinBox>> axes;
    for (auto *field : fields) {
        if (field && !axes.contains(QPointer<SpinBox>(field))) {
            axes.append(field);
        }
    }
    const bool available = axes.size() > 1 && sharedRange(axes).isValid();
    button->setEnabled(available);
    button->setToolTip(available
            ? translate("When linked, editing any axis sets all axes to the same value. Turning on the link keeps existing values until you edit an axis.")
            : translate("These axes do not share an editable value."));
    const auto updating = std::make_shared<bool>(false);
    for (const auto &axis : axes) {
        QObject::connect(axis.data(), &SpinBox::valueChanged, button, [=](Value value) {
            if (*updating) {
                return;
            }
            bool linkedEdit = false;
            if (button->isChecked()) {
                const auto range = sharedRange(axes);
                if (range.isValid()) {
                    if constexpr (std::is_floating_point_v<Value>) {
                        if (range.decimals >= 0) {
                            value = rounded(value, range.decimals);
                        }
                    }
                    const Value commonValue = std::clamp(value, range.minimum, range.maximum);
                    const QScopedValueRollback guard(*updating, true);
                    for (const auto &peer : axes) {
                        if (peer) {
                            peer->setValue(commonValue);
                        }
                    }
                    linkedEdit = true;
                } else {
                    button->setChecked(false);
                }
            }
            // Observer reads the complete group; attached sliders can still mirror each spin box.
            if (changed) {
                changed(linkedEdit);
            }
        });
    }
    return button;
}

} // namespace Detail

inline QToolButton *create(const QList<QDoubleSpinBox *> &fields, QWidget *parent = nullptr,
        std::function<void(bool)> changed = {}) {
    return Detail::create(fields, parent, std::move(changed));
}

inline QToolButton *createInteger(const QList<QSpinBox *> &fields, QWidget *parent = nullptr,
        std::function<void(bool)> changed = {}) {
    return Detail::create(fields, parent, std::move(changed));
}

inline QToolButton *create(const QList<QDoubleSpinBox *> &fields, QWidget *parent,
        std::function<void()> changed) {
    return create(fields, parent, [changed = std::move(changed)](bool) {
        if (changed) {
            changed();
        }
    });
}

} // namespace AxisLink

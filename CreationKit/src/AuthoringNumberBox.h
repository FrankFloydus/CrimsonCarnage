#pragma once

#include <QDoubleSpinBox>
#include <QLocale>

class AuthoringNumberBox final : public QDoubleSpinBox {
public:
    explicit AuthoringNumberBox(QWidget *parent) : QDoubleSpinBox(parent) {
        setButtonSymbols(QAbstractSpinBox::NoButtons);
        auto english = QLocale::c();
        english.setNumberOptions(QLocale::OmitGroupSeparator | QLocale::RejectGroupSeparator);
        setLocale(english);
    }

protected:
    QValidator::State validate(QString &input, int &position) const override {
        normalizeDecimalPoint(input);
        return QDoubleSpinBox::validate(input, position);
    }

    double valueFromText(const QString &input) const override {
        QString normalized = input;
        normalizeDecimalPoint(normalized);
        return QDoubleSpinBox::valueFromText(normalized);
    }

    QString textFromValue(double value) const override {
        QString text = QDoubleSpinBox::textFromValue(value);
        const QString decimal = locale().decimalPoint();
        if (text.contains(decimal)) {
            const QString zero = locale().zeroDigit();
            while (text.endsWith(zero)) {
                text.chop(zero.size());
            }
            if (text.endsWith(decimal)) {
                text.chop(decimal.size());
            }
        }
        return text;
    }

private:
    static void normalizeDecimalPoint(QString &input) {
        if (input.count(QLatin1Char(',')) == 1 && !input.contains(QLatin1Char('.'))) {
            input.replace(QLatin1Char(','), QLatin1Char('.'));
        }
    }
};

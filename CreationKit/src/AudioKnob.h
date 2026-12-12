#pragma once

#include <QString>
#include <QWidget>

class AuthoringNumberBox;
class QDial;
class QLabel;

class AudioKnob final : public QWidget {
    Q_OBJECT

public:
    AudioKnob(QString label, double minimum, double maximum, double step, int decimals, QString suffix,
            QWidget *parent = nullptr);

    void setValue(double value);
    double value() const;
    void setDialRange(double minimum, double maximum);
    void setCompact(bool compact);

signals:
    void valueChanged(double value);

protected:
    bool event(QEvent *event) override;

private:
    void syncDial();
    void setEditedValue(double value);

    AuthoringNumberBox *number_ = nullptr;
    QDial *dial_ = nullptr;
    QLabel *label_ = nullptr;
    double preferredMinimum_;
    double preferredMaximum_;
    double dialMinimum_;
    double dialMaximum_;
    double step_;
    double value_ = 0.0;
};

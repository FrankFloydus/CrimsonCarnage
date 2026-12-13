#pragma once

#include <QJsonArray>
#include <QJsonObject>
#include <QWidget>

#include <functional>

class AuthoringNumberBox;
class QCheckBox;
class QComboBox;
class QGroupBox;
class QLabel;
class QPushButton;
class QSlider;

class WorldObjectPanel final : public QWidget {
public:
    using Submit = std::function<void(const QJsonObject &)>;

    WorldObjectPanel(QWidget *parent, Submit submit);
    void apply(const QJsonObject &state);
    void activateGizmo(int index);
    QJsonObject placementOptions() const;
    bool hasPendingFields() const { return !changes_.isEmpty(); }
    bool dirty() const { return dirty_ || !changes_.isEmpty(); }

private:
    void submit(const QString &command, QJsonObject request = {});
    void resetFields();
    void refresh();

    Submit send_;
    QComboBox *base_;
    QPushButton *place_;
    QCheckBox *repeat_;
    QCheckBox *align_;
    QPushButton *duplicate_;
    QPushButton *snap_;
    QGroupBox *transform_;
    QPushButton *gizmoButtons_[3]{};
    AuthoringNumberBox *fields_[7]{};
    QSlider *offsets_[3]{};
    QPushButton *apply_;
    QPushButton *reset_;
    QPushButton *save_;
    QPushButton *discard_;
    QLabel *status_;
    QJsonArray catalog_;
    QString selected_;
    QJsonArray selection_;
    QString notice_;
    QJsonObject reference_;
    QJsonObject changes_;
    bool dirty_ = false;
    bool placing_ = false;
    bool gizmoAvailable_ = false;
    bool gizmoDragging_ = false;
    bool updating_ = false;
};

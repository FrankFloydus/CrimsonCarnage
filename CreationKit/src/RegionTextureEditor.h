#pragma once

#include <QHash>
#include <QJsonArray>
#include <QJsonObject>
#include <QWidget>

#include <functional>

class QCheckBox;
class QComboBox;
class QDoubleSpinBox;
class QGroupBox;
class QLineEdit;
class QPushButton;
class QSpinBox;
class QTreeWidgetItem;

class RegionTextureEditor final : public QWidget {
public:
    explicit RegionTextureEditor(QWidget *parent);
    void setProjectPath(const QString &project);
    void setTextureSets(const QJsonArray &materials);
    void setRegion(const QJsonObject &region);
    void selectRule(int index);
    std::function<void(const QString &)> openTextureSet;
    std::function<void(const QString &, const QJsonValue &)> changed;

private:
    void openRule();
    void showRuleMenu(const QPoint &point);
    void showTexturePicker();
    void updateReference();
    void addRule(bool child);
    void removeRule();
    void moveRule(int offset);
    void editRule(const QString &key, const QJsonValue &value);
    void updateLabel(QTreeWidgetItem *item, int column = -1);
    void updateControls();
    void publishRules();

    QCheckBox *enabled_;
    QSpinBox *seed_;
    QWidget *rules_;
    class RuleTree;
    RuleTree *tree_;
    QPushButton *addParent_;
    QPushButton *addChild_;
    QPushButton *remove_;
    QPushButton *up_;
    QPushButton *down_;
    QGroupBox *details_;
    QPushButton *open_;
    QLineEdit *reference_;
    QWidget *limits_;
    QComboBox *material_;
    QList<QDoubleSpinBox *> values_;
    QJsonArray materials_;
    QHash<QString, int> materialRows_;
    QString regionId_;
    QJsonArray rows_;
    bool populating_ = false;
};

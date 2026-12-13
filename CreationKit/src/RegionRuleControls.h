#pragma once

#include <QJsonArray>
#include <QJsonObject>
#include <QPointer>
#include <QWidget>

#include <functional>

class QComboBox;
class QLabel;
class QDoubleSpinBox;
class QHideEvent;
class QToolButton;
class QTreeWidget;
class QTreeWidgetItem;
class ConditionItemDialog;

QComboBox *makeRegionFalloffMode(QWidget *parent, const QString &name, const QString &value = {});
QToolButton *makeRegionRulePreviewButton(QWidget *parent, const QString &name, const QString &tip);

class RegionRuleControls final : public QWidget {
public:
    explicit RegionRuleControls(QWidget *parent, bool objects);
    void setCatalog(const QJsonArray &catalog);
    void setTextureSets(const QJsonArray &textures);
    void setRegions(const QJsonArray &regions);
    void setProbeValue(double raw);
    void setRule(const QJsonObject &rule, const QJsonArray &rules, int index, const QString &region);
    bool acceptEdit();
    void cancelEdit();

    std::function<void(const QString &, const QJsonValue &)> changed;
    std::function<void(const QString &, const QJsonValue &, int)> previewChanged;
    std::function<void(QComboBox *, QLabel *)> previewOpened;
    std::function<void()> saveAllRequested;

protected:
    void hideEvent(QHideEvent *event) override;

private:
    void refreshTrees();
    void showMenu(QTreeWidget *tree, const QPoint &point, bool influence);
    void editItem(bool influence, const QList<int> &path, bool insert);
    void changeGroup(QTreeWidget *tree, const QList<int> &path, const QString &group, bool insert);
    void commit(const QString &field, const QJsonValue &value);
    int diagnosticIndex(bool influence, const QList<int> &path, const QJsonArray &entries) const;
    void editDistribution();
    void refreshDistribution();

    QJsonArray catalog_, textures_, regions_, rows_;
    QJsonObject rule_;
    int ruleIndex_ = -1;
    QString regionId_;
    bool objects_;
    bool loading_ = false;
    QPointer<ConditionItemDialog> dialog_;
    QTreeWidget *conditions_, *influences_;
    QToolButton *conditionSection_, *influenceSection_, *addCondition_, *addInfluence_;
    QComboBox *distribution_;
    QWidget *patches_;
    QDoubleSpinBox *scale_, *strength_, *irregularity_;
};

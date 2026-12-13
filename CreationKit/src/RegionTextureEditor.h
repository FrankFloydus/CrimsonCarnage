#pragma once

#include <QHash>
#include <QJsonArray>
#include <QJsonObject>
#include <QWidget>

#include <functional>

class QCheckBox;
class QComboBox;
class QLabel;
class QDoubleSpinBox;
class QGroupBox;
class QLineEdit;
class QPushButton;
class QSpinBox;
class QTreeWidgetItem;
class QFormLayout;
class RegionRuleControls;

class RegionTextureEditor final : public QWidget {
public:
    explicit RegionTextureEditor(QWidget *parent);
    void setProjectPath(const QString &project);
    void setTextureSets(const QJsonArray &materials);
    void setRegion(const QJsonObject &region);
    void setConditionCatalog(const QJsonArray &catalog);
    void setConditionRegions(const QJsonArray &regions);
    void setProbeValue(double raw);
    bool acceptConditionEdit();
    void selectRule(int index);
    int selectedRuleIndex() const;
    void selectRuleIndex(int index) { selectRule(index); }
    std::function<void(const QString &)> openTextureSet;
    std::function<void(const QString &, const QJsonValue &)> changed;
    std::function<void(int)> ruleSelected;
    std::function<void(int)> previewRuleRequested;
    std::function<void(int, const QString &, const QJsonValue &, int)> conditionPreviewChanged;
    std::function<void(QComboBox *, QLabel *)> previewOpened;
    std::function<void()> saveAllRequested;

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
    QWidget *legacyClustering_;
    QFormLayout *detailFields_;
    RegionRuleControls *ruleControls_;
    QComboBox *material_;
    QList<QDoubleSpinBox *> values_;
    QList<QComboBox *> falloffModes_;
    QJsonArray materials_;
    QHash<QString, int> materialRows_;
    QString regionId_;
    QJsonArray rows_;
    bool populating_ = false;
};

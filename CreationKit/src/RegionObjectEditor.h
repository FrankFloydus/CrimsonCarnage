#pragma once

#include <QHash>
#include <QJsonArray>
#include <QJsonObject>
#include <QWidget>

#include <functional>

class QCheckBox;
class QComboBox;
class QDoubleSpinBox;
class QFormLayout;
class QGroupBox;
class QLabel;
class QLineEdit;
class QPushButton;
class QSpinBox;
class QTreeWidgetItem;
class RegionRuleControls;

class RegionObjectEditor final : public QWidget {
public:
    explicit RegionObjectEditor(QWidget *parent);
    void setAssets(const QJsonArray &assets);
    void setTextureSets(const QJsonArray &materials);
    void setRegion(const QJsonObject &region);
    void setConditionCatalog(const QJsonArray &catalog);
    void setConditionRegions(const QJsonArray &regions);
    void setProbeValue(double raw);
    bool acceptConditionEdit();
    void selectRule(int index);
    int selectedRuleIndex() const;
    void selectRuleIndex(int index) { selectRule(index); }
    std::function<void(const QString &, const QJsonValue &)> changed;
    std::function<void(int)> ruleSelected;
    std::function<void(int)> previewRuleRequested;
    std::function<void(int, double, double, double, double)> placementGuideChanged;
    std::function<void(int, const QString &, const QJsonValue &, int)> conditionPreviewChanged;
    std::function<void(QComboBox *, QLabel *)> previewOpened;
    std::function<void()> saveAllRequested;

private:
    class ObjectTree;
    enum class Pick { Root, Child, Replace };
    void pickObject(Pick action);
    void showMenu(const QPoint &position);
    void addObject(const QString &path, QTreeWidgetItem *parent);
    void moveObject(int offset);
    void reparent(int parentIndex);
    void removeObject();
    void publishTree(bool adding = false);
    void edit(const QString &key, const QJsonValue &value);
    void editDirectionalMaterial(const QString &key, const QJsonValue &value);
    void updateLabel(QTreeWidgetItem *item);
    void updateDetails();
    void updateMaterials(bool catalogueChanged);
    void updateFootprint(const QJsonObject &row);
    void updateDirectionalControls(const QJsonObject &coating);
    void updatePlacementGuide(const QJsonObject &row);

    QCheckBox *enabled_;
    QSpinBox *seed_;
    ObjectTree *tree_;
    QPushButton *addParent_;
    QPushButton *addChild_;
    QPushButton *up_;
    QPushButton *down_;
    QPushButton *remove_;
    QPushButton *replace_;
    QGroupBox *details_;
    QLineEdit *asset_;
    QComboBox *parent_;
    QComboBox *surface_;
    QComboBox *ground_;
    QComboBox *directionalTexture_;
    QComboBox *directionalProfile_;
    QCheckBox *align_;
    QFormLayout *mainFields_;
    QWidget *nearParent_;
    QLabel *placementEstimate_;
    QWidget *legacyClustering_;
    QFormLayout *limits_;
    RegionRuleControls *ruleControls_;
    QFormLayout *footprint_;
    QFormLayout *directional_;
    QLabel *diameter_;
    QList<QWidget *> footprintFields_;
    QWidget *noiseScale_;
    QList<QDoubleSpinBox *> numbers_;
    QList<QDoubleSpinBox *> directionalNumbers_;
    QString regionId_;
    QJsonArray rows_, assets_, materials_;
    QStringList surfacePaths_;
    QHash<QString, int> assetRows_, materialRows_;
    bool loading_ = false;
};

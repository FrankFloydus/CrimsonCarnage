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
class QLineEdit;
class QPushButton;
class QSpinBox;
class QTreeWidgetItem;

class RegionObjectEditor final : public QWidget {
public:
    explicit RegionObjectEditor(QWidget *parent);
    void setAssets(const QJsonArray &assets);
    void setTextureSets(const QJsonArray &materials);
    void setRegion(const QJsonObject &region);
    void selectRule(int index);
    std::function<void(const QString &, const QJsonValue &)> changed;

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
    void updateLabel(QTreeWidgetItem *item);
    void updateDetails();
    void updateMaterials(bool catalogueChanged);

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
    QCheckBox *align_;
    QFormLayout *mainFields_;
    QWidget *nearParent_;
    QWidget *groundRadius_;
    QList<QDoubleSpinBox *> numbers_;
    QString regionId_;
    QJsonArray rows_, assets_, materials_;
    QStringList surfacePaths_;
    QHash<QString, int> assetRows_, materialRows_;
    bool loading_ = false;
};

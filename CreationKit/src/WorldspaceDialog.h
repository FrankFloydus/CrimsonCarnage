#pragma once

#include "ContentBridge.h"

#include <QDialog>
#include <QPointer>
#include "EnvironmentDialog.h"
#include <QJsonArray>

class QAction;
class QCheckBox;
class QComboBox;
class QLabel;
class QLineEdit;
class QListWidget;
class QProgressBar;
class QPushButton;
class QSpinBox;

class WorldspaceDialog final : public QDialog {
public:
    explicit WorldspaceDialog(const WorkspacePaths &paths, const QJsonArray &levels,
                              const QJsonArray &materials, QWidget *parent = nullptr);
    std::function<void(const QString &)> openWorld;
    std::function<void(const QString &)> environmentSaved;
    std::function<bool(const QString &)> canAssign;
    std::function<void(const QString &)> assignmentFinished;
    void setEnvironments(const QJsonArray &records);
    void setTextureSets(const QJsonArray &materials);
    bool publishing() const { return publishing_ || (environmentEditor_ && environmentEditor_->publishing()); }
    void reject() override;

private:
    void updateSummary();
    void createWorld();
    void finish(const QJsonObject &response);
    QString baseMaterial() const;
    QJsonArray paintMaterials() const;
    void syncMaterialChoices();
    void previewTexture(int index);

    WorkspacePaths paths_;
    ContentBridge bridge_;
    QWidget *form_;
    QLineEdit *name_;
    QLineEdit *id_;
    QSpinBox *cellsX_;
    QSpinBox *cellsZ_;
    QSpinBox *cellSize_;
    QSpinBox *regionSize_;
    QCheckBox *center_;
    QSpinBox *originX_;
    QSpinBox *originZ_;
    QComboBox *sculpt_;
    QComboBox *paint_;
    QPointer<EnvironmentDialog> environmentEditor_;
    QComboBox *environment_;
    QComboBox *base_;
    QAction *previewBase_;
    int baseRow_ = -1;
    QString pendingPreview_;
    QLineEdit *paintFilter_;
    QListWidget *materials_;
    QLabel *dimensions_;
    QLabel *density_;
    QLabel *paintCount_;
    QLabel *status_;
    QProgressBar *progress_;
    QPushButton *create_;
    QPushButton *cancel_;
    bool publishing_ = false;
};

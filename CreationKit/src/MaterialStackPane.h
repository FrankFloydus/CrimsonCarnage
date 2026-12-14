#pragma once

#include <QHash>
#include <QJsonArray>
#include <QJsonObject>
#include <QWidget>

#include <functional>

class QCheckBox;
class QButtonGroup;
class QToolButton;
class QComboBox;
class QDoubleSpinBox;
class QFormLayout;
class QLabel;
class QLineEdit;
class QListWidget;
class QPushButton;
class QVBoxLayout;

class MaterialStackPane final : public QWidget {
    Q_OBJECT

public:
    explicit MaterialStackPane(const QString &project, QWidget *parent = nullptr);
    void setSlots(const QString &model, const QJsonArray &rows, const QString &selected = {});
    void selectSlot(const QString &id);
    void setAvailable(bool available);
    void setFeedback(const QString &message);
    void setPreviewFeedback(const QString &message);
    bool dirty() const { return draft_ != original_; }
    void discard();
    void useAssetSave();
    QWidget *detachStack();
    void showBaseSelection(bool base);
    std::function<void()> layerSelected;
    std::function<bool()> mapsAvailable;
    std::function<QJsonObject()> recipeMaps;
    std::function<void(const QJsonObject &)> applyRecipeMaps;
    bool needsPublication() const;
    bool hasGroups() const { return !draft_.value("layers").toArray().isEmpty(); }
    void setPublicationReady(bool ready);
    void markSaved();
    bool hasPaint() const;
    void clearPaint();
    void applyPaint(const QJsonObject &message);
    void applyBrush(const QJsonObject &message);
    bool canApplyRecipe() const { return available_ && editable_; }
    void applyRecipe(const QJsonObject &stack, const QJsonValue &maps = QJsonValue::Undefined);
    QWidget *paintToolbar() const { return paintToolbar_; }
    std::function<void()> brushChanged;
    std::function<void()> painted;
    QString slot() const;
    QJsonObject stack() const { return draft_; }
    QJsonObject preview() const;

    std::function<void()> changed;
    std::function<void()> save;
    std::function<void()> exportMaps;
    std::function<void(QString)> editBase;
    std::function<void(QString)> inspectMask;
    std::function<void(QString)> surfaceChanged;

private:
    struct Edit {
        QJsonObject stack;
        int layer;
        int operation;
        QString mapSlot;
        QJsonValue restoreMaps;
        QJsonValue expectedMaps;
    };

    void buildLayers(QVBoxLayout &layout);
    void buildRules(QVBoxLayout &layout);
    void buildOperations(QVBoxLayout &layout);
    void refreshOperations(const QJsonObject &group);
    void addOperation();
    void moveOperation(int direction);
    void removeOperation();
    void buildPreview(QVBoxLayout &layout);
    void buildPublication(QVBoxLayout &layout, QVBoxLayout &footer);
    void refresh();
    void loadSurface(bool keepStack = false);
    void refreshTargets(const QJsonObject &group);
    bool targetsCurrentSurface() const;
    void setLayerValue(const QString &key, const QJsonValue &value);
    void setOperationValue(const QString &key, const QJsonValue &value);
    void edit(const QJsonObject &stack, int layer, int operation = -1);
    void editLayers(const QJsonArray &layers, int layer, int operation = -1);
    void editOperations(const QJsonArray &operations, int operation);
    void editPaint(const QString &tool);
    void stepHistory(bool undo);
    void addLayer();
    void moveLayer(int direction);
    void chooseResource(QLineEdit &field, const QString &caption, const QString &directory,
            const QString &filter, const QString &key);
    void updateControls();
    bool weatherActive(int index) const;
    void notify();
    QJsonObject activeLayer() const;
    QJsonObject activeOperation() const;

    QString project_;
    QString model_;
    QJsonObject original_;
    QJsonObject draft_;
    QJsonArray surfaces_;
    QList<Edit> undo_;
    QList<Edit> redo_;
    int layer_ = -1;
    int operation_ = 0;
    qint64 paintSequence_ = 0;
    bool updating_ = false;
    bool dragActive_ = false;
    bool dragRecorded_ = false;
    bool available_ = false;
    bool publicationReady_ = true;
    bool editable_ = false;
    bool previewFeedback_ = false;
    QFormLayout *surfaceForm_ = nullptr;
    QFormLayout *targetForm_ = nullptr;
    QWidget *header_ = nullptr;
    QPushButton *base_ = nullptr;
    QPushButton *savedMask_ = nullptr;
    QLabel *output_ = nullptr;
    QComboBox *surface_ = nullptr;
    QComboBox *preset_ = nullptr;
    QListWidget *layers_ = nullptr;
    QPushButton *add_ = nullptr;
    QPushButton *remove_ = nullptr;
    QPushButton *up_ = nullptr;
    QPushButton *down_ = nullptr;
    QPushButton *undoButton_ = nullptr;
    QPushButton *redoButton_ = nullptr;
    QPushButton *saveButton_ = nullptr;
    QPushButton *discardButton_ = nullptr;
    QPushButton *exportMapsButton_ = nullptr;
    QWidget *rules_ = nullptr;
    QWidget *operationPanel_ = nullptr;
    QWidget *operationFields_ = nullptr;
    QVBoxLayout *recipeHost_ = nullptr;
    QComboBox *operations_ = nullptr;
    QComboBox *blend_ = nullptr;
    QCheckBox *operationEnabled_ = nullptr;
    QToolButton *addOperation_ = nullptr;
    QToolButton *removeOperation_ = nullptr;
    QToolButton *earlierOperation_ = nullptr;
    QToolButton *laterOperation_ = nullptr;
    QLineEdit *operationName_ = nullptr;
    QDoubleSpinBox *operationOpacity_ = nullptr;
    QLineEdit *name_ = nullptr;
    QLineEdit *material_ = nullptr;
    QLineEdit *mask_ = nullptr;
    QComboBox *activation_ = nullptr;
    QComboBox *targetMode_ = nullptr;
    QListWidget *targets_ = nullptr;
    QComboBox *projection_ = nullptr;
    QComboBox *heightUnits_ = nullptr;
    QComboBox *vertex_ = nullptr;
    QComboBox *mode_ = nullptr;
    QComboBox *resolution_ = nullptr;
    QComboBox *view_ = nullptr;
    QWidget *paintToolbar_ = nullptr;
    QToolButton *alpha_ = nullptr;
    QButtonGroup *tools_ = nullptr;
    QString brushTool() const;
    qint64 brushSequence_ = 0;
    bool liveEdit_ = false;
    QCheckBox *solo_ = nullptr;
    QCheckBox *simulate_ = nullptr;
    QWidget *paintEdits_ = nullptr;
    QLabel *feedback_ = nullptr;
    QHash<QString, QDoubleSpinBox *> parameters_;
    QList<QDoubleSpinBox *> direction_;
    QList<QDoubleSpinBox *> weather_;
    QList<QDoubleSpinBox *> brush_;
};

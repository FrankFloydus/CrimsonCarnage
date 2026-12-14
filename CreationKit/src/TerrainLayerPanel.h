#pragma once

#include <QJsonArray>
#include <QJsonObject>
#include <QWidget>

class AuthoringNumberBox;
class TerrainTextureThumbnail;
class QCheckBox;
class QComboBox;
class QLabel;
class QLineEdit;
class QPushButton;
class QTabWidget;
class QTreeWidget;
class QToolButton;

class TerrainLayerPanel final : public QWidget {
    Q_OBJECT

public:
    explicit TerrainLayerPanel(QWidget *parent = nullptr);
    void setState(const QJsonObject &state);
    void setProjectPath(const QString &project);

signals:
    void commandRequested(const QJsonObject &request);
    void regionsRequested();
    void paintTargetRequested(const QString &key);

private:
    void hideEvent(QHideEvent *event) override;
    QWidget *buildPalette();
    QWidget *buildLayers();
    void sendPalette(const QString &action, QJsonObject fields = {});
    void sendLayer(const QString &op, QJsonObject fields = {});
    void updatePalette();
    void updateTarget();
    void updateMaterialActions();
    void updateLayers();
    void updateLayerFields();
    void updateLayerTarget();

    QJsonArray catalog_;
    QJsonArray previews_;
    QJsonValue partition_;
    QJsonObject palette_;
    QJsonObject layers_;
    QJsonObject layer_;
    QString nextMaterial_;
    bool refreshTargets_ = false;
    bool refreshLayers_ = false;
    bool updating_ = false;
    bool paletteBlocked_ = false;
    QToolButton *showLayer_;
    QToolButton *useForPaint_;
    QTabWidget *tabs_;
    QLabel *status_;
    QWidget *materials_;

    QTreeWidget *targets_;
    TerrainTextureThumbnail *thumbnail_;
    TerrainTextureThumbnail *candidate_;
    QComboBox *picker_;
    QToolButton *add_;
    QToolButton *replace_;
    QToolButton *remove_;
    QToolButton *earlier_;
    QToolButton *later_;
    QWidget *targetSettings_;
    QComboBox *blend_;
    QComboBox *group_;
    AuthoringNumberBox *hardness_;

    QPushButton *enableLayers_;
    QWidget *stack_;
    QTreeWidget *rows_;
    QCheckBox *combined_;
    QToolButton *up_;
    QToolButton *down_;
    QToolButton *delete_;
    QToolButton *collapse_;
    QLineEdit *name_;
    QCheckBox *visible_;
    QCheckBox *locked_;
    AuthoringNumberBox *alpha_;
    AuthoringNumberBox *paintAlpha_;
    QComboBox *layerTarget_;
    QCheckBox *subtractive_;
};

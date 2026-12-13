#pragma once

#include <QDialog>
#include <QJsonObject>
#include <QMap>
#include <QTimer>

#include <functional>

class AuthoringNumberBox;
class MaterialPreviewPane;
class QCheckBox;
class QComboBox;
class QLabel;
class QLineEdit;
struct WorkspacePaths;

class AutoMaterialDialog final : public QDialog {
public:
    AutoMaterialDialog(const WorkspacePaths &paths, const QJsonObject &data, const QMap<QString, QString> &materials,
            bool creating, QWidget *parent = nullptr);

    QJsonObject materialData() const;
    QString fileName() const;
    void recordSaved(const QString &resourcePath, const QString &name);
    void applyDefaults(const QJsonObject &data);
    void setPreviewAvailable(bool available);
    void showPreviewResult(const QString &mode, const QJsonObject &response);
    void accept() override;
    void reject() override;

    std::function<void()> saveRequested;
    std::function<void()> resetRequested;
    std::function<void(const QString &)> previewRequested;
    std::function<void(const QJsonObject &)> livePreviewRequested;

private:
    void updateAvailability();
    void queuePreview();
    void restorePreview();

    QLineEdit *name_;
    QLineEdit *file_ = nullptr;
    MaterialPreviewPane *demo_ = nullptr;
    QCheckBox *elevation_;
    QCheckBox *livePreview_ = nullptr;
    QLabel *notice_;
    QTimer previewThrottle_;
    bool previewAvailable_ = false;
    bool previewQueued_ = false;
    bool previewActive_ = false;
    bool previewPaused_ = false;
    QMap<QString, QComboBox *> pickers_;
    QMap<QString, AuthoringNumberBox *> numbers_;
    QMultiMap<QString, QWidget *> dependencies_;
    QJsonObject draft_;
    QJsonObject saved_;
    QJsonObject pending_;
    bool loading_ = false;
};

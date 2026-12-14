#pragma once

#include <QDialog>
#include <QJsonObject>
#include <QMap>

#include <functional>

class AudioPreview;
class QComboBox;
class AudioKnob;
class QDragEnterEvent;
class QDragMoveEvent;
class QDropEvent;
class QLineEdit;
class QMimeData;
class QToolButton;
class QTableWidget;
class QTableWidgetItem;
class QVBoxLayout;
class SoundAssetPicker;
struct WorkspacePaths;

class SoundDialog final : public QDialog {
public:
    SoundDialog(QJsonObject data, const QMap<QString, QString> &clips, bool creating, QWidget *parent = nullptr);

    QJsonObject soundData() const;
    QString fileName() const;
    void setProjectPath(const QString &projectPath);
    void setPreviewWorkspace(const WorkspacePaths &paths);
    std::function<void()> saveRequested;
    std::function<void()> resetRequested;
    void recordSaved(const QString &resourcePath, const QString &name);
    void applyDefaults(const QJsonObject &data);
    void accept() override;

protected:
    void dragEnterEvent(QDragEnterEvent *event) override;
    void dragMoveEvent(QDragMoveEvent *event) override;
    void dropEvent(QDropEvent *event) override;

private:
    void addRow(const QJsonObject &entry, int row = -1);
    void addClips(const QStringList &paths);
    QString chooseClip(const QString &initialPath = {});
    void replaceClip(int row);
    void setClipPath(QTableWidgetItem &item, const QString &path);
    QJsonObject rowData(int row) const;
    void moveRow(int direction);
    void updateRows();
    QStringList clipPaths(const QMimeData &mime) const;

    const QMap<QString, QString> clips_;
    QString projectPath_;
    QLineEdit *name_;
    QLineEdit *fileName_ = nullptr;
    QComboBox *mode_;
    AudioKnob *pitch_;
    AudioKnob *volume_;
    QTableWidget *table_;
    QToolButton *replace_;
    QToolButton *remove_;
    QToolButton *up_;
    QToolButton *down_;
    QVBoxLayout *previewLayout_;
    AudioPreview *preview_ = nullptr;
    SoundAssetPicker *picker_ = nullptr;
};

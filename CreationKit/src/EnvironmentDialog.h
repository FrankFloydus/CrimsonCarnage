#pragma once

#include "ContentBridge.h"
#include "KitSaveParticipant.h"

#include <QDialog>
#include <QJsonArray>
#include <QElapsedTimer>

class QComboBox;
class QLabel;
class QLineEdit;
class QListWidget;
class QPushButton;
class QScrollArea;
class QVBoxLayout;
class WeatherPreviewPane;

class EnvironmentDialog final : public QDialog, public KitSaveParticipant {
public:
    EnvironmentDialog(const WorkspacePaths &paths, const QString &path, QWidget *parent = nullptr);
    std::function<void(const QString &)> published;
    std::function<bool(const QString &)> canAssign;
    std::function<void(const QString &)> assignmentFinished;
    bool publishing() const { return writing_; }
    bool hasUnsavedChanges() const override { return modified(); }
    bool isSaving() const override { return writing_; }
    void saveChanges(SaveResult done) override;
    void discardChanges() override;
    QString recordName() const;
    void reject() override;

private:
    void load(const QString &source, bool reset = false);
    void populate(const QJsonObject &response, bool reset = false);
    void populateWorlds(const QJsonArray &worlds);
    void updateActions();
    bool confirmDiscard();
    void save();
    void assign();
    void showFields();
    void render(QVBoxLayout *layout, const QJsonArray &fields, const QString &prefix, const QString &search);
    QWidget *editor(const QJsonObject &field, const QString &key, QWidget *parent, const QString &tip);
    void change(const QString &key, const QJsonValue &value, const QJsonValue &base);
    void history(int step);
    void updateDraft();
    void submit(QJsonObject request, ContentBridge::Completion callback);

    WorkspacePaths paths_;
    ContentBridge bridge_;
    QList<SaveResult> saveResults_;
    QJsonArray fields_;
    QJsonObject choices_;
    QJsonObject changes_;
    QString path_, source_, revision_, originalName_;
    QString mergeKey_;
    QElapsedTimer lastChange_;
    QList<QJsonObject> undo_, redo_;
    bool writing_ = false, busy_ = false, reset_ = false;
    bool modified() const;
    QWidget *form_;
    QLineEdit *name_, *id_, *search_;
    QComboBox *world_;
    QListWidget *categories_;
    QScrollArea *scroll_;
    QLabel *status_, *usage_;
    QPushButton *save_, *assign_, *capture_, *unique_, *undoButton_, *redoButton_, *reload_, *resetButton_;
    WeatherPreviewPane *preview_;
};

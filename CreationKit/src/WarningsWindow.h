#pragma once

#include "ContentBridge.h"

#include <QDialog>

class QLabel;
class QLineEdit;
class QProgressBar;
class QPushButton;
class QTableWidget;

class WarningsWindow final : public QDialog {
public:
    explicit WarningsWindow(QWidget *parent);

    void run(const WorkspacePaths &paths, const QString &check);
    void resetForProject();
    static void reportError(QWidget *source, const QString &check, const QString &path, const QString &message);
    void recordIssue(const QString &check, const QString &path, const QString &message);

private:
    void fillResults(const QJsonObject &report);
    void appendIssue(const QJsonObject &issue);
    void filterResults();
    void copyReport();

    std::unique_ptr<ContentBridge> bridge_;
    QLabel *summary_;
    QLineEdit *filter_;
    QProgressBar *progress_;
    QTableWidget *table_;
    QPushButton *copy_;
    bool running_ = false;
};

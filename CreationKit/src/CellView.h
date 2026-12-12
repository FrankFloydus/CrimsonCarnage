#pragma once

#include "ContentBridge.h"

#include <QDialog>

class QComboBox;
class QLabel;
class QLineEdit;
class QPushButton;
class QTableWidget;

class CellView final : public QDialog {
public:
    explicit CellView(const WorkspacePaths &paths, QWidget *parent = nullptr);
    std::function<void(const QString &, int, int, double, const QString &)> locateCell;
    std::function<void(const QString &, const QString &)> locateRegion;

private:
    void readLevel();
    void populate(const QJsonObject &response);
    void focusCell(int row);
    void goToCell();
    void renameCell(int row);

    WorkspacePaths paths_;
    ContentBridge bridge_;
    QComboBox *level_;
    QPushButton *refresh_;
    QLineEdit *cellX_;
    QLineEdit *cellZ_;
    QPushButton *go_;
    QTableWidget *cells_;
    QTableWidget *regions_;
    QLabel *status_;
    QString revision_;
};

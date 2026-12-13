#pragma once

#include "CellMap.h"
#include "ContentBridge.h"

#include <QDialog>
#include <optional>

struct CellStreaming {
    enum class Command { Load, Unload, Isolate, Automatic };
    QSet<QPoint> pinned;
    QSet<QPoint> excluded;
    // A present but empty group deliberately requests no cells.
    std::optional<QSet<QPoint>> isolated;

    bool apply(Command command, const QSet<QPoint> &cells);
    QSet<QPoint> requested(QSet<QPoint> automatic) const;
};

class QComboBox;
class QLabel;
class QLineEdit;
class QPushButton;
class QTableWidget;
class QTableWidgetItem;
class QTabWidget;

class CellView final : public QDialog {
public:
    explicit CellView(const WorkspacePaths &paths, QWidget *parent = nullptr, const QString &level = {});
    std::function<void()> createWorld;
    void reloadWorlds(const QString &preferred = {});
    void refreshTerrain();
    std::function<void(const QString &, int, int, double, const QString &, const QRectF &)> locateCell;
    // Set only when the preview can honor residency changes.
    std::function<bool(const QString &, const CellStreaming &)> applyStreaming;
    std::function<void(const QJsonObject &)> openMaterial;
    std::function<void(const QString &, const QString &)> locateRegion;

private:
    bool eventFilter(QObject *watched, QEvent *event) override;
    void hideEvent(QHideEvent *event) override;
    void readLevel();
    void setLoading(bool loading);
    void showCellMenu(int row, const QPoint &global);
    void populate(const QJsonObject &response);
    enum class SelectionSource { Map, Table, Navigate, Refresh };
    void applySelection(CellSelection selection, SelectionSource source = SelectionSource::Map);
    void selectRow(int row, bool preserve = false);
    void promoteSelectedRow(int row);
    void syncFromTable();
    void selectCell();
    void readLayers();
    QJsonObject selectedLayer() const;
    void openLayer();
    void focusCell(int row, const QRectF &frame = {});
    void focusSelection();
    void selectWorld(bool invert);
    CellSelection expandedSelection() const;
    void stream(CellStreaming::Command command);
    QHash<QString, CellStreaming> streaming_;
    void goToCell();
    void renameCell(int row);

    WorkspacePaths paths_;
    ContentBridge bridge_;
    ContentBridge layerBridge_;
    QTimer layerDelay_;
    int selectionRevision_ = 0;
    bool readingLayers_ = false;
    QTabWidget *tabs_;
    QComboBox *level_;
    QPushButton *refresh_;
    QLineEdit *cellX_;
    QLineEdit *cellZ_;
    QPushButton *go_;
    QLabel *selectionCount_;
    CellMap *map_;
    QTableWidget *cells_;
    QList<QTableWidgetItem *> mapItems_;
    QHash<QString, CellSelection> worldSelections_;
    int tableAnchor_ = -1;
    Qt::KeyboardModifiers tableModifiers_;
    QTableWidget *layers_;
    QLabel *layerStatus_;
    QPushButton *openMaterial_;
    QTableWidget *regions_;
    QLabel *status_;
    QString revision_;
    QString loadedLevel_;
    QString nextLevel_;
    bool loading_ = false;
    bool refreshPending_ = false;
};

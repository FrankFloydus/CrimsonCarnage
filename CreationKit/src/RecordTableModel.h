#pragma once

#include <QAbstractTableModel>
#include <QJsonObject>
#include <QVector>

class QDrag;

// The catalogue is implicitly shared with MainWindow. Filtering and sorting
// only move row indices. Formatting and icons are requested by visible cells.
class RecordTableModel final : public QAbstractTableModel {
public:
    struct Record {
        QString type;
        QString name;
        QString path;
        QJsonObject metadata;
    };

    struct Column {
        QString label;
        QString tooltip;
        int width;
        bool numeric = false;
    };

    enum Role { SourceRole = Qt::UserRole, PathRole, TypeRole };
    static constexpr int PreviewColumn = 1;

    explicit RecordTableModel(QObject *parent = nullptr);
    void setColumns(const QVector<Column> &columns, bool previews);
    void setRecords(const QVector<Record> &records, QVector<int> rows, int column, Qt::SortOrder order);
    static bool matches(const Record &record, const QString &filter);
    static QString vegetationIconKey(const QString &categoryId);
    bool previews() const { return previews_; }
    const Record *record(int row) const;
    QModelIndex findPath(const QString &path) const;

    int rowCount(const QModelIndex &parent = {}) const override;
    int columnCount(const QModelIndex &parent = {}) const override;
    QVariant data(const QModelIndex &index, int role = Qt::DisplayRole) const override;
    QVariant headerData(int section, Qt::Orientation orientation, int role = Qt::DisplayRole) const override;
    Qt::ItemFlags flags(const QModelIndex &index) const override;
    QStringList mimeTypes() const override;
    QMimeData *mimeData(const QModelIndexList &indexes) const override;
    QDrag *createDrag(QObject *source, const QModelIndex &index) const;
    void sort(int column, Qt::SortOrder order) override;

private:
    void orderRows(int column, Qt::SortOrder order);

    QVector<Column> columns_;
    QVector<Record> records_;
    QVector<int> rows_;
    bool previews_ = false;
    int sortedColumn_ = -1;
    Qt::SortOrder sortedOrder_ = Qt::AscendingOrder;
};

#pragma once

#include <QAbstractListModel>
#include <QJsonArray>
#include <QJsonObject>
#include <QSet>

// The combo and the searchable popup share identities. No per-row QWidget
// or QStandardItem allocation is needed when a large project is opened.
class TextureSetListModel final : public QAbstractListModel {
public:
    static constexpr int searchRole = Qt::UserRole + 1;

    TextureSetListModel(const QJsonArray &rows, QObject *parent, bool placeholder = false,
                        const QSet<QString> &excluded = {})
        : QAbstractListModel(parent), rows_(rows), placeholder_(placeholder), filtered_(!excluded.isEmpty()) {
        if (filtered_) {
            available_.reserve(rows.size());
            for (int i = 0; i < rows.size(); ++i) {
                if (!excluded.contains(rows.at(i).toObject().value("path").toString())) {
                    available_.append(i);
                }
            }
        }
    }

    int rowCount(const QModelIndex &parent = {}) const override {
        return parent.isValid() ? 0 : (filtered_ ? available_.size() : rows_.size()) + int(placeholder_);
    }

    QVariant data(const QModelIndex &index, int role) const override {
        if (!index.isValid()) {
            return {};
        }
        if (placeholder_ && index.row() == 0) {
            if (role == Qt::DisplayRole || role == Qt::EditRole) {
                return rows_.isEmpty() ? tr("No Texture Sets available") : tr("Choose a Texture Set…");
            }
            return role == Qt::UserRole ? QVariant(QString{}) : QVariant{};
        }
        const int position = index.row() - int(placeholder_);
        const auto row = rows_.at(filtered_ ? available_.at(position) : position).toObject();
        switch (role) {
        case Qt::DisplayRole:
        case Qt::EditRole: return row.value("name").toString();
        case Qt::ToolTipRole:
        case Qt::UserRole: return row.value("path").toString();
        case searchRole: return row.value("name").toString() + "   " + row.value("path").toString();
        default: return {};
        }
    }

private:
    QJsonArray rows_;
    bool placeholder_;
    bool filtered_;
    QList<int> available_;
};

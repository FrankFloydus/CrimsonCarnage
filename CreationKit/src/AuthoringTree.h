#pragma once

#include "AuthoringSection.h"
#include <QSignalBlocker>
#include <QTreeWidget>

namespace AuthoringTree {

// Keep author-controlled order separate from the current presentation.
constexpr int orderRole = Qt::UserRole + 31;
constexpr int numericRole = Qt::UserRole + 32;

class Item final : public QTreeWidgetItem {
public:
    using QTreeWidgetItem::QTreeWidgetItem;

    bool operator<(const QTreeWidgetItem &other) const override {
        const auto *tree = treeWidget();
        if (tree->header()->property("restoringOrder").toBool()) {
            return data(0, orderRole).toInt() < other.data(0, orderRole).toInt();
        }
        const auto column = tree->sortColumn();
        const auto number = data(column, numericRole);
        const auto otherNumber = other.data(column, numericRole);
        if (number.isValid() && otherNumber.isValid()) {
            return number.toDouble() < otherNumber.toDouble();
        }
        return QTreeWidgetItem::operator<(other);
    }
};

inline void applySort(QTreeWidget *tree) {
    auto *header = tree->header();
    const int column = header->sortIndicatorSection();
    if (column >= 0) {
        tree->sortItems(column, header->sortIndicatorOrder());
    }
}

inline void clearSort(QTreeWidget *tree) {
    auto *header = tree->header();
    const QSignalBlocker block(header);
    header->setProperty("restoringOrder", true);
    tree->sortItems(0, Qt::AscendingOrder);
    header->setProperty("restoringOrder", false);
    header->setSortIndicator(-1, Qt::AscendingOrder);
}

inline void configure(QTreeWidget *tree, const QList<int> &widths) {
    auto *header = tree->header();
    authoringColumns(header, widths);
    // Sort only on a user action or after a complete refresh, never during insertion.
    header->setSectionsClickable(true);
    header->setSortIndicatorClearable(true);
    header->setSortIndicator(-1, Qt::AscendingOrder);
    header->setSortIndicatorShown(true);
    header->setToolTip(QObject::tr("Click to sort, click again to reverse, then click to restore the original order. Drag a divider to resize."));
    QObject::connect(header, &QHeaderView::sortIndicatorChanged, tree, [tree](int section) {
        if (section < 0) {
            clearSort(tree);
        } else {
            applySort(tree);
        }
    });
}

} // namespace AuthoringTree

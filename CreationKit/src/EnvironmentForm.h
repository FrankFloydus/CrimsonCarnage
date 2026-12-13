#pragma once

#include "AuthoringSection.h"

#include <QCollator>
#include <QHeaderView>
#include <QScrollArea>
#include <QTableWidget>
#include <QToolButton>
#include <QVBoxLayout>

#include <algorithm>
#include <functional>
#include <numeric>
#include <utility>

// A disclosure changes presentation only. In particular it must never toggle
// a weather module, reset a value or stop a live preview.
class EnvironmentSection final : public QWidget {
public:
    EnvironmentSection(const QString &title, QWidget *parent, bool open = true) : QWidget(parent) {
        auto *layout = new QVBoxLayout(this);
        layout->setContentsMargins(0, 0, 0, 0);
        layout->setSpacing(3);
        header = new QHBoxLayout;
        content = new QWidget(this);
        toggle = authoringSection(content, {}, title, tr("Show or hide %1 without changing its settings.").arg(title), open);
        auto font = toggle->font();
        font.setBold(true);
        toggle->setFont(font);
        header->addWidget(toggle);
        header->addStretch();
        layout->addLayout(header);
        layout->addWidget(content);
    }

    QToolButton *toggle;
    QHBoxLayout *header;
    QWidget *content;
};

inline QScrollArea *environmentScroll(QWidget *page) {
    auto *scroll = new QScrollArea;
    scroll->setFrameShape(QFrame::NoFrame);
    scroll->setWidgetResizable(true);
    scroll->setWidget(page);
    return scroll;
}

// Keep the table model in authored order. Only move visual sections, so an
// audition, an edited knob and the saved record always refer to the same row.
class EnvironmentTable final : public QTableWidget {
public:
    using Key = std::function<QVariant(const QTableWidget &, int, int)>;

    EnvironmentTable(QWidget *parent, int weightWidth, Key key) : QTableWidget(0, 2, parent) {
        auto *header = horizontalHeader();
        header->setSectionResizeMode(QHeaderView::Interactive);
        header->setStretchLastSection(false);
        header->setMinimumSectionSize(104);
        setColumnWidth(1, weightWidth);
        header->setSectionsClickable(true);
        header->setSortIndicatorClearable(true);
        header->setSortIndicator(-1, Qt::AscendingOrder);
        header->setSortIndicatorShown(true);
        connect(header, &QHeaderView::sectionResized, this, [this](int column) {
            if (!fitting_ && column == 0) {
                automaticWidth_ = false;
            }
        });
        connect(header, &QHeaderView::sortIndicatorChanged, this, [this, key](int column, Qt::SortOrder order) {
            QList<int> rows(rowCount());
            std::iota(rows.begin(), rows.end(), 0);
            if (column >= 0) {
                QList<QVariant> keys;
                keys.reserve(rows.size());
                for (int row : std::as_const(rows)) {
                    keys.append(key(*this, row, column));
                }
                QCollator collator;
                collator.setCaseSensitivity(Qt::CaseInsensitive);
                collator.setNumericMode(true);
                std::stable_sort(rows.begin(), rows.end(), [&](int a, int b) {
                    if (order == Qt::DescendingOrder) {
                        std::swap(a, b);
                    }
                    return column == 1 ? keys[a].toDouble() < keys[b].toDouble() :
                            collator.compare(keys[a].toString(), keys[b].toString()) < 0;
                });
            }
            auto *sections = verticalHeader();
            for (int visual = 0; visual < rows.size(); ++visual) {
                sections->moveSection(sections->visualIndex(rows[visual]), visual);
            }
            scrollToTop();
        });
        connect(model(), &QAbstractItemModel::rowsAboutToBeInserted, this, &EnvironmentTable::restoreOrder);
        connect(model(), &QAbstractItemModel::rowsAboutToBeRemoved, this, &EnvironmentTable::restoreOrder);
    }

    void restoreOrder() {
        if (horizontalHeader()->sortIndicatorSection() != -1) {
            horizontalHeader()->setSortIndicator(-1, Qt::AscendingOrder);
        }
    }

    void fitColumns() {
        if (automaticWidth_) {
            fitting_ = true;
            setColumnWidth(0, qMax(125, viewport()->width() - columnWidth(1)));
            fitting_ = false;
        }
    }

protected:
    void resizeEvent(QResizeEvent *event) override {
        QTableWidget::resizeEvent(event);
        fitColumns();
    }

private:
    bool automaticWidth_ = true;
    bool fitting_ = false;
};

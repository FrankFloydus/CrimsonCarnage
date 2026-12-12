#pragma once

#include "AudioPreview.h"

#include <QDialog>
#include <QDialogButtonBox>
#include <QHash>
#include <QHeaderView>
#include <QKeyEvent>
#include <QLineEdit>
#include <QMap>
#include <QPushButton>
#include <QSortFilterProxyModel>
#include <QStandardItemModel>
#include <QTreeView>
#include <QVBoxLayout>

class SoundAssetPicker final : public QDialog {
public:
    SoundAssetPicker(const QMap<QString, QString> &sounds, const QString &namePrefix, const QString &title,
            QWidget *parent, bool (*acceptsPath)(const QString &) = nullptr) : QDialog(parent) {
        setObjectName(namePrefix + QStringLiteral("Picker"));
        setWindowTitle(title);
        resize(620, 400);
        layout_ = new QVBoxLayout(this);
        search_ = new QLineEdit(this);
        search_->setObjectName(namePrefix + QStringLiteral("Search"));
        search_->setPlaceholderText(tr("Search by sound name or path"));
        search_->setToolTip(tr("Filter the available audio by name or Godot project path."));
        search_->setClearButtonEnabled(true);
        search_->installEventFilter(this);
        layout_->addWidget(search_);

        auto *catalogue = new QStandardItemModel(this);
        catalogue->setHorizontalHeaderLabels({tr("Sound"), tr("Project Path")});
        for (auto item = sounds.cbegin(); item != sounds.cend(); ++item) {
            if (acceptsPath && !acceptsPath(item.key())) {
                continue;
            }
            auto *name = new QStandardItem(item.value().isEmpty() ? item.key().section(u'/', -1) : item.value());
            auto *path = new QStandardItem(item.key());
            name->setToolTip(item.key());
            path->setToolTip(item.key());
            sourceRows_.insert(item.key(), catalogue->rowCount());
            catalogue->appendRow({name, path});
        }
        filter_ = new QSortFilterProxyModel(this);
        filter_->setSourceModel(catalogue);
        filter_->setFilterKeyColumn(-1);
        filter_->setFilterCaseSensitivity(Qt::CaseInsensitive);
        filter_->setSortCaseSensitivity(Qt::CaseInsensitive);

        list_ = new QTreeView(this);
        list_->setObjectName(namePrefix + QStringLiteral("Results"));
        list_->setModel(filter_);
        list_->setRootIsDecorated(false);
        list_->setUniformRowHeights(true);
        list_->setEditTriggers(QAbstractItemView::NoEditTriggers);
        list_->setSelectionMode(QAbstractItemView::SingleSelection);
        list_->setSelectionBehavior(QAbstractItemView::SelectRows);
        list_->setToolTip(tr("Double-click an audio resource to listen. Use assigns the highlighted resource."));
        list_->installEventFilter(this);
        list_->setAlternatingRowColors(true);
        list_->setSortingEnabled(true);
        list_->sortByColumn(0, Qt::AscendingOrder);
        list_->header()->setSectionResizeMode(0, QHeaderView::Interactive);
        list_->header()->setSectionResizeMode(1, QHeaderView::Stretch);
        list_->setColumnWidth(0, 210);
        layout_->addWidget(list_, 1);

        buttons_ = new QDialogButtonBox(QDialogButtonBox::Cancel, this);
        auto *choose = buttons_->addButton(tr("Use"), QDialogButtonBox::AcceptRole);
        choose->setToolTip(tr("Assign the highlighted audio resource."));
        choose->setDefault(true);
        clear_ = buttons_->addButton(tr("Clear"), QDialogButtonBox::ResetRole);
        clear_->setAutoDefault(false);
        clear_->setToolTip(tr("Remove the current assignment and use the owning record's default."));
        clear_->hide();
        buttons_->button(QDialogButtonBox::Cancel)->setToolTip(tr("Return to the previous window with the current assignment."));
        layout_->addWidget(buttons_);
        connect(buttons_, &QDialogButtonBox::accepted, this, &SoundAssetPicker::accept);
        connect(buttons_, &QDialogButtonBox::rejected, this, &SoundAssetPicker::reject);
        connect(clear_, &QPushButton::clicked, this, [this] {
            cleared_ = true;
            QDialog::accept();
        });
        connect(list_, &QTreeView::doubleClicked, this, [this](const QModelIndex &item) { audition(item); });
        connect(list_->selectionModel(), &QItemSelectionModel::currentChanged, this, [this, choose](const QModelIndex &current) {
            choose->setEnabled(current.isValid());
            if (preview_) {
                preview_->setSource(pathFor(current));
            }
        });
        connect(search_, &QLineEdit::textChanged, this, [this](const QString &text) {
            filter_->setFilterFixedString(text.trimmed());
            list_->setCurrentIndex(filter_->index(0, 0));
        });
        choose->setEnabled(false);
    }

    void setPreviewWorkspace(const WorkspacePaths &paths) {
        if (preview_) {
            return;
        }
        preview_ = new AudioPreview(paths, this);
        preview_->setToolTip(tr("Play or stop the highlighted audio without assigning it."));
        layout_->insertWidget(layout_->indexOf(buttons_), preview_);
        preview_->setSource(pathFor(list_->currentIndex()));
    }

    QString choosePath(const QString &initialPath, bool allowClear = false) {
        cleared_ = false;
        clear_->setVisible(allowClear);
        search_->clear();
        const QModelIndex match = filter_->mapFromSource(filter_->sourceModel()->index(sourceRows_.value(initialPath, -1), 0));
        list_->setCurrentIndex(match.isValid() ? match : filter_->index(0, 0));
        list_->scrollTo(list_->currentIndex());
        search_->setFocus();
        if (exec() != QDialog::Accepted) {
            return {};
        }
        return cleared_ ? QStringLiteral("") : pathFor(list_->currentIndex());
    }

    void accept() override {
        if (list_->currentIndex().isValid()) {
            QDialog::accept();
        }
    }

protected:
    bool eventFilter(QObject *watched, QEvent *event) override {
        if (event->type() == QEvent::KeyPress && list_->currentIndex().isValid()) {
            const auto code = static_cast<QKeyEvent *>(event)->key();
            if (watched == search_ && code == Qt::Key_Down) {
                list_->setFocus();
                return true;
            }
            if (watched == list_ && preview_ && (code == Qt::Key_Return || code == Qt::Key_Enter || code == Qt::Key_Space)) {
                audition(list_->currentIndex());
                return true;
            }
        }
        return QDialog::eventFilter(watched, event);
    }

private:
    static QString pathFor(const QModelIndex &item) {
        return item.siblingAtColumn(1).data().toString();
    }

    void audition(const QModelIndex &item) {
        const QString path = pathFor(item);
        if (preview_ && !path.isEmpty()) {
            preview_->play(path);
        }
    }

    QVBoxLayout *layout_;
    QDialogButtonBox *buttons_;
    QPushButton *clear_;
    QLineEdit *search_;
    QTreeView *list_;
    QSortFilterProxyModel *filter_;
    QHash<QString, int> sourceRows_;
    AudioPreview *preview_ = nullptr;
    bool cleared_ = false;
};

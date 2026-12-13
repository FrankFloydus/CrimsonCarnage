#include "WarningsWindow.h"

#include <QApplication>
#include <QClipboard>
#include <QHeaderView>
#include <QJsonArray>
#include <QLabel>
#include <QLineEdit>
#include <QProgressBar>
#include <QPushButton>
#include <QTableWidget>
#include <QVBoxLayout>

WarningsWindow::WarningsWindow(QWidget *parent) : QDialog(parent, Qt::Window) {
    setObjectName(QStringLiteral("projectWarnings"));
    setWindowTitle(tr("Warnings"));
    resize(920, 420);
    setMinimumSize(535, 260);

    auto *layout = new QVBoxLayout(this);
    auto *controls = new QHBoxLayout;
    summary_ = new QLabel(tr("Run File > Validate Loaded Data to check the project."), this);
    summary_->setObjectName(QStringLiteral("projectWarningsSummary"));
    summary_->setTextFormat(Qt::PlainText);
    summary_->setWordWrap(true);
    filter_ = new QLineEdit(this);
    filter_->setObjectName(QStringLiteral("projectWarningsFilter"));
    filter_->setPlaceholderText(tr("Filter warnings"));
    filter_->setAccessibleName(tr("Filter warnings"));
    filter_->setToolTip(tr("Filter by severity, check, project path or message."));
    filter_->setClearButtonEnabled(true);
    filter_->setMaximumWidth(250);
    controls->addWidget(summary_, 1);
    controls->addWidget(filter_);
    layout->addLayout(controls);

    progress_ = new QProgressBar(this);
    progress_->setRange(0, 0);
    progress_->setTextVisible(false);
    progress_->setAccessibleName(tr("Project validation in progress"));
    progress_->hide();
    layout->addWidget(progress_);

    table_ = new QTableWidget(0, 4, this);
    table_->setObjectName(QStringLiteral("projectWarningsTable"));
    table_->setHorizontalHeaderLabels({tr("Severity"), tr("Check"), tr("Project path"), tr("Message")});
    table_->setEditTriggers(QAbstractItemView::NoEditTriggers);
    table_->setSelectionBehavior(QAbstractItemView::SelectRows);
    table_->setAlternatingRowColors(true);
    table_->setWordWrap(true);
    table_->setColumnWidth(0, 76);
    table_->setColumnWidth(1, 142);
    table_->setColumnWidth(2, 255);
    table_->setColumnWidth(3, 384);
    auto *header = table_->horizontalHeader();
    header->setSectionResizeMode(QHeaderView::Interactive);
    header->setSectionsClickable(true);
    header->setSortIndicator(0, Qt::AscendingOrder);
    table_->setSortingEnabled(true);
    connect(header, &QHeaderView::sortIndicatorChanged, this, &WarningsWindow::filterResults, Qt::QueuedConnection);
    table_->verticalHeader()->hide();
    table_->verticalHeader()->setSectionResizeMode(QHeaderView::ResizeToContents);
    layout->addWidget(table_, 1);

    auto *bottom = new QHBoxLayout;
    bottom->addStretch();
    copy_ = new QPushButton(tr("Copy Report"), this);
    copy_->setToolTip(tr("Copy session errors and the latest project check to the clipboard."));
    copy_->setEnabled(false);
    auto *close = new QPushButton(tr("Close"), this);
    copy_->setAutoDefault(false);
    close->setAutoDefault(false);
    bottom->addWidget(copy_);
    bottom->addWidget(close);
    layout->addLayout(bottom);
    connect(filter_, &QLineEdit::textChanged, this, &WarningsWindow::filterResults);
    connect(copy_, &QPushButton::clicked, this, &WarningsWindow::copyReport);
    connect(close, &QPushButton::clicked, this, &QWidget::close);
}

void WarningsWindow::resetForProject() {
    bridge_.reset();
    running_ = false;
    progress_->hide();
    copy_->setEnabled(false);
    table_->setRowCount(0);
    filter_->clear();
    summary_->setText(tr("Run File > Validate Loaded Data to check the project."));
}

void WarningsWindow::run(const WorkspacePaths &paths, const QString &check) {
    if (running_) {
        return;
    }
    running_ = true;
    summary_->setText(tr("Checking project files with Godot…"));
    progress_->show();
    copy_->setEnabled(false);
    // A project validation replaces the previous report, never session errors.
    for (int row = table_->rowCount() - 1; row >= 0; --row) {
        if (!table_->item(row, 0)->data(Qt::UserRole).toBool()) {
            table_->removeRow(row);
        }
    }
    if (!bridge_) {
        bridge_ = std::make_unique<ContentBridge>();
    }
    bridge_->submit(paths, {{QStringLiteral("action"), QStringLiteral("validate_project")},
                           {QStringLiteral("check"), check}}, [this](const QJsonObject &report) { fillResults(report); });
}

void WarningsWindow::fillResults(const QJsonObject &report) {
    running_ = false;
    progress_->hide();
    if (!report.value(QStringLiteral("ok")).toBool()) {
        summary_->setText(tr("Project validation could not finish."));
        recordIssue(tr("Project Validation"), {}, report.value(QStringLiteral("error")).toString(
                tr("Godot did not return a validation report.")));
        return;
    }
    table_->setUpdatesEnabled(false);
    table_->setSortingEnabled(false);
    for (const auto &result : report.value(QStringLiteral("issues")).toArray()) {
        appendIssue(result.toObject());
    }
    summary_->setText(report.value(QStringLiteral("summary")).toString());
    table_->setSortingEnabled(true);
    table_->setUpdatesEnabled(true);
    copy_->setEnabled(true);
    filterResults();
}

void WarningsWindow::reportError(QWidget *source, const QString &check, const QString &path, const QString &message) {
    for (auto *owner = source; owner; owner = owner->parentWidget()) {
        auto *dialog = owner->findChild<QDialog *>("projectWarnings", Qt::FindDirectChildrenOnly);
        if (auto *log = dynamic_cast<WarningsWindow *>(dialog)) {
            log->recordIssue(check, path, message);
            return;
        }
    }
}

void WarningsWindow::recordIssue(const QString &check, const QString &path, const QString &message) {
    if (message.isEmpty()) {
        return;
    }
    table_->setSortingEnabled(false);
    appendIssue({{QStringLiteral("severity"), QStringLiteral("error")},
                 {QStringLiteral("check"), check}, {QStringLiteral("path"), path},
                 {QStringLiteral("message"), message}});
    table_->item(table_->rowCount() - 1, 0)->setData(Qt::UserRole, true);
    table_->setSortingEnabled(true);
    if (!running_ && check != tr("Project Validation")) {
        summary_->setText(tr("Session error in %1. Use Copy Report for full details.").arg(check));
    }
    copy_->setEnabled(!running_);
    filterResults();
}

void WarningsWindow::appendIssue(const QJsonObject &issue) {
    const QStringList values {
        issue.value(QStringLiteral("severity")).toString() == QStringLiteral("error") ? tr("Error") : tr("Warning"),
        issue.value(QStringLiteral("check")).toString(),
        issue.value(QStringLiteral("path")).toString(),
        issue.value(QStringLiteral("message")).toString()
    };
    const int row = table_->rowCount();
    table_->insertRow(row);
    for (int column = 0; column < values.size(); ++column) {
        auto *item = new QTableWidgetItem(values.at(column));
        item->setToolTip(values.at(column));
        table_->setItem(row, column, item);
    }
}

void WarningsWindow::filterResults() {
    const QString query = filter_->text().trimmed();
    for (int row = 0; row < table_->rowCount(); ++row) {
        bool match = query.isEmpty();
        for (int column = 0; !match && column < table_->columnCount(); ++column) {
            match = table_->item(row, column)->text().contains(query, Qt::CaseInsensitive);
        }
        table_->setRowHidden(row, !match);
    }
}

void WarningsWindow::copyReport() {
    QStringList report{summary_->text()};
    for (int row = 0; row < table_->rowCount(); ++row) {
        QStringList columns;
        for (int column = 0; column < table_->columnCount(); ++column) {
            columns.append(table_->item(row, column)->text());
        }
        report.append(columns.join(QStringLiteral(" | ")));
    }
    QApplication::clipboard()->setText(report.join(u'\n'));
}

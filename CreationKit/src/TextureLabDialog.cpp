#include "TextureLabDialog.h"

#include "TextureAuthoring.h"
#include "TextureLabPane.h"
#include "TextureLabStorage.h"

#include <QAction>
#include <QDir>
#include <QHBoxLayout>
#include <QLocale>
#include <QMenu>
#include <QMenuBar>
#include <QMessageBox>
#include <QShortcut>
#include <QStyle>
#include <QTabWidget>
#include <QToolButton>
#include <QVBoxLayout>

TextureLabDialog::TextureLabDialog(const QString &projectRoot, QWidget *parent) :
        QDialog(parent), projectRoot_(projectRoot) {
    setObjectName(QStringLiteral("textureLab"));
    setWindowTitle(tr("Texture Lab"));
    setWindowFlag(Qt::WindowMinMaxButtonsHint);
    setMinimumSize(630, 405);
    resize(1120, 720);

    auto *layout = new QVBoxLayout(this);
    layout->setContentsMargins(6, 4, 6, 6);
    layout->setMenuBar(buildMenu());

    tabs_ = new QTabWidget(this);
    tabs_->setObjectName(QStringLiteral("textureConversations"));
    tabs_->setAccessibleName(tr("Texture conversations"));
    tabs_->setMovable(true);
    tabs_->setTabsClosable(true);
    tabs_->setUsesScrollButtons(true);
    tabs_->setElideMode(Qt::ElideRight);
    layout->addWidget(tabs_);
    connect(tabs_, &QTabWidget::tabCloseRequested, this, &TextureLabDialog::closeConversation);

    auto *add = new QToolButton(tabs_);
    add->setObjectName(QStringLiteral("textureAddTab"));
    add->setDefaultAction(newConversation_);
    add->setText(QStringLiteral("+"));
    add->setAccessibleName(tr("New conversation tab"));
    add->setMinimumWidth(28);
    tabs_->setCornerWidget(add, Qt::TopRightCorner);

    // Keep shortcuts scoped to the current page, even when the tab bar has focus.
    auto *save = new QShortcut(QKeySequence(QStringLiteral("Ctrl+Shift+S")), this);
    connect(save, &QShortcut::activated, this, [this] {
        if (auto *pane = currentPane()) {
            pane->saveTexture();
        }
    });
    auto *closeTab = new QShortcut(QKeySequence(QStringLiteral("Ctrl+W")), this);
    connect(closeTab, &QShortcut::activated, this, [this] { closeConversation(tabs_->currentIndex()); });

    setupStorage();
    newConversation();
}

QMenuBar *TextureLabDialog::buildMenu() {
    auto *bar = new QMenuBar(this);
    auto *file = bar->addMenu(tr("&File"));
    auto *tools = bar->addMenu(tr("&Tools"));
    file->setToolTipsVisible(true);
    tools->setToolTipsVisible(true);

    newConversation_ = file->addAction(tr("&New Conversation Tab"), QKeySequence(QStringLiteral("Ctrl+T")),
            this, &TextureLabDialog::newConversation);
    newConversation_->setObjectName(QStringLiteral("textureNewConversation"));
    newConversation_->setToolTip(tr("Start an independent conversation. Other tabs keep running (Ctrl+T)."));
    auto *close = file->addAction(tr("&Close Texture Lab"), this, &QDialog::close);
    close->setObjectName(QStringLiteral("textureClose"));
    close->setToolTip(tr("Close all tabs and cancel any running requests."));

    auto *edit = tools->addAction(tr("Edit &Art Direction"), this, [this] {
        QString error;
        if (!TextureAuthoring::openStyleInCode(&error)) {
            QMessageBox::warning(this, tr("Art Direction"), error);
        }
    });
    edit->setObjectName(QStringLiteral("textureEditArtDirection"));
    edit->setToolTip(tr("Open the art direction skill in Visual Studio Code. Changes apply to future requests in all tabs."));
    cleanup_ = tools->addAction(tr("Clean Up &Temporary Images…"));
    cleanup_->setObjectName(QStringLiteral("textureCleanup"));

    // QMenuBar positions a corner widget by its size hint. Reserve enough space
    // before the asynchronous limit arrives so its changing text stays inside the window.
    auto *corner = new QWidget(bar);
    auto *cornerLayout = new QHBoxLayout(corner);
    cornerLayout->setContentsMargins(0, 0, 0, 0);
    weekly_ = new QToolButton(corner);
    weekly_->setObjectName(QStringLiteral("textureWeeklyLimit"));
    weekly_->setText(tr("Weekly limit…"));
    weekly_->setFixedWidth(qMax(weekly_->fontMetrics().horizontalAdvance(tr("Weekly unavailable")),
            weekly_->fontMetrics().horizontalAdvance(tr("Weekly %1% left").arg(QStringLiteral("99.99")))) + 18);
    weekly_->setAccessibleName(tr("Codex weekly limit"));
    weekly_->setToolTip(tr("Refresh the remaining Codex weekly limit."));
    weekly_->setAutoRaise(true);
    cornerLayout->addWidget(weekly_);
    bar->setCornerWidget(corner);
    return bar;
}

TextureLabPane *TextureLabDialog::currentPane() const {
    return qobject_cast<TextureLabPane *>(tabs_->currentWidget());
}

void TextureLabDialog::newConversation() {
    auto *pane = new TextureLabPane(projectRoot_, tabs_);
    pane->setWindowTitle(tr("Texture %1").arg(++tabCounter_));
    connect(pane, &TextureLabPane::textureSaved, this, &TextureLabDialog::textureSaved);
    connect(pane, &TextureLabPane::tabChanged, this, [this, pane] { updateTab(pane); });
    connect(pane, &TextureLabPane::generationFinished, storage_, &TextureLabStorage::refreshWeeklyLimit);
    const int index = tabs_->addTab(pane, pane->windowTitle());
    updateTab(pane);
    tabs_->setCurrentIndex(index);
    pane->setFocus(Qt::ShortcutFocusReason);
}

void TextureLabDialog::closeConversation(int index) {
    auto *pane = qobject_cast<TextureLabPane *>(tabs_->widget(index));
    if (!pane) {
        return;
    }
    if (pane->busy() && QMessageBox::question(this, tr("Close Conversation"),
            tr("Cancel the request in “%1” and close its tab?").arg(tabs_->tabText(index)),
            QMessageBox::Yes | QMessageBox::Cancel, QMessageBox::Cancel) != QMessageBox::Yes) {
        return;
    }
    tabs_->removeTab(index);
    delete pane;
    if (tabs_->count() == 0) {
        newConversation();
    }
    updateCleanupAction();
}

void TextureLabDialog::reject() {
    // QDialog routes both Escape and window-close events through reject().
    if (hasRunningRequests() && QMessageBox::question(this, tr("Close Texture Lab"),
            tr("Cancel all running requests and close every conversation?"),
            QMessageBox::Yes | QMessageBox::Cancel, QMessageBox::Cancel) != QMessageBox::Yes) {
        return;
    }
    QDialog::reject();
}

void TextureLabDialog::updateTab(TextureLabPane *pane) {
    const int index = tabs_->indexOf(pane);
    if (index < 0) {
        return;
    }
    const QString title = pane->subject().isEmpty() ? pane->windowTitle() : pane->subject();
    const QString caption = tabs_->fontMetrics().elidedText(title, Qt::ElideRight, 175);
    tabs_->setTabText(index, QString(caption).replace(u'&', QStringLiteral("&&")));
    tabs_->setTabToolTip(index, pane->busy() ? tr("%1\nGenerating…").arg(title) : title);
    tabs_->setTabIcon(index, pane->busy() ? style()->standardIcon(QStyle::SP_BrowserReload) : pane->resultIcon());
    updateCleanupAction();
}

void TextureLabDialog::attachReference(const QString &path) {
    // Sending a reference from the Object Window must not interrupt a running job.
    if (!currentPane() || currentPane()->busy()) {
        newConversation();
    }
    currentPane()->attachReference(path);
}

QStringList TextureLabDialog::protectedPaths() const {
    QStringList paths;
    for (int i = 0; i < tabs_->count(); ++i) {
        const auto *pane = qobject_cast<TextureLabPane *>(tabs_->widget(i));
        paths.append(pane->protectedPaths());
    }
    paths.removeDuplicates();
    return paths;
}

bool TextureLabDialog::hasRunningRequests() const {
    for (int i = 0; i < tabs_->count(); ++i) {
        if (qobject_cast<TextureLabPane *>(tabs_->widget(i))->busy()) {
            return true;
        }
    }
    return false;
}

void TextureLabDialog::updateCleanupAction() {
    const bool generating = hasRunningRequests();
    cleanup_->setEnabled(!generating && !cleaning_);
    cleanup_->setText(cleaning_ ? tr("Checking Temporary Images…") : tr("Clean Up &Temporary Images…"));
    cleanup_->setToolTip(generating ? tr("Wait for all running requests to finish before cleaning up.") :
            tr("Review temporary PNGs from all previous Texture Lab sessions. Open tabs and project files are kept."));
}

void TextureLabDialog::setupStorage() {
    storage_ = new TextureLabStorage(projectRoot_, this);
    connect(storage_, &TextureLabStorage::weeklyLimitChanged, this,
            [this](const QString &label, const QString &tooltip) {
        weekly_->setText(label);
        weekly_->setToolTip(tooltip + tr("\nClick to refresh."));
    });
    connect(weekly_, &QToolButton::clicked, storage_, &TextureLabStorage::refreshWeeklyLimit);
    storage_->refreshWeeklyLimit();

    connect(cleanup_, &QAction::triggered, this, [this] {
        cleaning_ = true;
        updateCleanupAction();
        storage_->scanTemporaryImages(protectedPaths());
    });
    connect(storage_, &TextureLabStorage::scanFinished, this, [this](int count, qint64 bytes, const QString &directory) {
        const QString title = tr("Clean Up Temporary Images");
        if (count > 0) {
            QMessageBox confirm(QMessageBox::Warning, title,
                    tr("Permanently remove %1 temporary Texture Lab PNGs (%2)?")
                            .arg(count).arg(QLocale().formattedDataSize(bytes)),
                    QMessageBox::Discard | QMessageBox::Cancel, this);
            confirm.setInformativeText(tr("This includes previous sessions. Open tabs, project files and other Codex conversations are kept.\n\n%1")
                    .arg(QDir::toNativeSeparators(directory)));
            confirm.button(QMessageBox::Discard)->setText(tr("Delete Images"));
            confirm.setDefaultButton(QMessageBox::Cancel);
            if (confirm.exec() == QMessageBox::Discard) {
                storage_->removeTemporaryImages(protectedPaths());
                return;
            }
        } else {
            QMessageBox::information(this, title, tr("No past Texture Lab images to remove. Open tabs are protected."));
        }
        cleaning_ = false;
        updateCleanupAction();
    });
    connect(storage_, &TextureLabStorage::cleanupFinished, this, [this](int removed, qint64 bytes, int skipped) {
        cleaning_ = false;
        updateCleanupAction();
        QString summary = tr("Deleted %1 temporary images (%2).").arg(removed).arg(QLocale().formattedDataSize(bytes));
        if (skipped) {
            summary += tr("\nSkipped %1 files.").arg(skipped);
        }
        QMessageBox::information(this, tr("Clean Up Temporary Images"), summary);
    });
    connect(storage_, &TextureLabStorage::cleanupFailed, this, [this](const QString &message) {
        cleaning_ = false;
        updateCleanupAction();
        QMessageBox::warning(this, tr("Clean Up Temporary Images"), message);
    });
}

#pragma once

#include <QDialog>
#include <QStringList>

class QAction;
class QMenuBar;
class QTabWidget;
class QToolButton;
class TextureLabPane;
class TextureLabStorage;

class TextureLabDialog final : public QDialog {
    Q_OBJECT

public:
    explicit TextureLabDialog(const QString &projectRoot, QWidget *parent = nullptr);

    void attachReference(const QString &path);
    void reject() override;

signals:
    void textureSaved(const QString &projectFile);

private:
    QMenuBar *buildMenu();
    TextureLabPane *currentPane() const;
    void newConversation();
    void closeConversation(int index);
    void updateTab(TextureLabPane *pane);
    QStringList protectedPaths() const;
    void setupStorage();
    bool hasRunningRequests() const;
    void updateCleanupAction();

    const QString projectRoot_;
    QTabWidget *tabs_ = nullptr;
    QAction *newConversation_ = nullptr;
    QAction *cleanup_ = nullptr;
    QToolButton *weekly_ = nullptr;
    TextureLabStorage *storage_ = nullptr;
    int tabCounter_ = 0;
    bool cleaning_ = false;
};

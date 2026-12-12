#pragma once

#include <QDialog>
#include <QImage>

#include <memory>

class CodexImageSession;
class QAction;
class QComboBox;
class QLabel;
class QListWidget;
class QListWidgetItem;
class QMenuBar;
class QPlainTextEdit;
class QProgressBar;
class QPushButton;
class QTemporaryDir;
class QTextBrowser;
class TextureCanvas;

class TextureLabDialog final : public QDialog {
    Q_OBJECT

public:
    explicit TextureLabDialog(const QString &projectRoot, QWidget *parent = nullptr);
    ~TextureLabDialog() override;

    void attachReference(const QString &path);

signals:
    void textureSaved(const QString &projectFile);

private:
    QMenuBar *buildMenu();
    QWidget *buildConversation();
    QWidget *buildPreview();
    void browseReferences();
    bool queueReference(const QString &path, const QString &label);
    void useMarkedReference();
    void sendPrompt();
    void newConversation();
    void receiveImage(const QString &path);
    void showImage(int index);
    void showReference(QListWidgetItem *item);
    void restoreGeneratedImage();
    void saveTexture();
    void appendMessage(const QString &speaker, const QString &message);
    void setStatus(const QString &message);
    void updateActions();

    QString projectRoot_;
    std::unique_ptr<QTemporaryDir> markedReferences_;
    std::unique_ptr<CodexImageSession> session_;
    QImage currentImage_;
    QString referencePath_;
    QString referenceName_;
    int lastGeneratedIndex_ = -1;
    int markedReferenceCount_ = 0;
    bool busy_ = false;

    QTextBrowser *conversation_ = nullptr;
    QListWidget *references_ = nullptr;
    QPlainTextEdit *prompt_ = nullptr;
    QLabel *status_ = nullptr;
    QProgressBar *progress_ = nullptr;
    QPushButton *send_ = nullptr;
    QPushButton *cancel_ = nullptr;

    TextureCanvas *canvas_ = nullptr;
    QComboBox *images_ = nullptr;
    QLabel *imageInfo_ = nullptr;

    QAction *newConversation_ = nullptr;
    QAction *attach_ = nullptr;
    QAction *removeReference_ = nullptr;
    QAction *save_ = nullptr;
    QAction *editArtDirection_ = nullptr;
    QAction *seamless_ = nullptr;
    QAction *draw_ = nullptr;
    QAction *undoMark_ = nullptr;
    QAction *clearMarks_ = nullptr;
    QAction *useClean_ = nullptr;
    QAction *useMarked_ = nullptr;
    QAction *fit_ = nullptr;
};

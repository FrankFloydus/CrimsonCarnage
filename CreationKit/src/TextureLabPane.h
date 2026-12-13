#pragma once

#include <QImage>
#include <QStringList>
#include <QWidget>

#include <memory>

class CodexImageSession;
class QAction;
class QComboBox;
class QLabel;
class QListWidget;
class QListWidgetItem;
class QPlainTextEdit;
class QProgressBar;
class QPushButton;
class QTemporaryDir;
class QTextBrowser;
class QToolBar;
class QToolButton;
class TextureCanvas;

// Everything here belongs to exactly one tab, including the native Codex job.
class TextureLabPane final : public QWidget {
    Q_OBJECT

public:
    explicit TextureLabPane(const QString &projectRoot, QWidget *parent = nullptr);
    ~TextureLabPane() override;

    void attachReference(const QString &path);
    QStringList protectedPaths() const;
    bool busy() const { return busy_; }
    QString subject() const { return subject_; }
    QIcon resultIcon() const;
    void saveTexture();

signals:
    void textureSaved(const QString &projectFile);
    void tabChanged();
    void generationFinished();

private:
    QToolBar *buildToolbar();
    QWidget *buildConversation();
    QWidget *buildPreview();
    void browseReferences();
    bool queueReference(const QString &path, const QString &label, const QImage &loaded = {});
    void useMarkedReference();
    void sendPrompt();
    void receiveImage(const QString &path);
    void showImage(int index);
    void displayGeneratedImage(int index, const QImage &image);
    void showReference(QListWidgetItem *item);
    void displayReference(QListWidgetItem *item, const QImage &image);
    void restoreGeneratedImage();
    void appendMessage(const QString &speaker, const QString &message);
    void setStatus(const QString &message);
    void updateActions();

    const QString projectRoot_;
    std::unique_ptr<QTemporaryDir> markedReferences_;
    std::unique_ptr<CodexImageSession> session_;
    QString subject_;
    QStringList sentReferences_;
    QImage currentImage_;
    QString referencePath_;
    QString referenceName_;
    int lastGeneratedIndex_ = -1;
    int markedReferenceCount_ = 0;
    bool busy_ = false;

    QTextBrowser *conversation_ = nullptr;
    QListWidget *references_ = nullptr;
    QToolButton *referenceSection_ = nullptr;
    QPlainTextEdit *prompt_ = nullptr;
    QLabel *status_ = nullptr;
    QProgressBar *progress_ = nullptr;
    QPushButton *send_ = nullptr;
    QPushButton *cancel_ = nullptr;

    TextureCanvas *canvas_ = nullptr;
    QComboBox *images_ = nullptr;
    QLabel *imageInfo_ = nullptr;
    QPushButton *fit_ = nullptr;
    QPushButton *repeat_ = nullptr;

    QAction *attach_ = nullptr;
    QAction *removeReference_ = nullptr;
    QAction *save_ = nullptr;
    QAction *seamless_ = nullptr;
    QAction *draw_ = nullptr;
    QAction *undoMark_ = nullptr;
    QAction *clearMarks_ = nullptr;
    QAction *useClean_ = nullptr;
    QAction *useMarked_ = nullptr;
};

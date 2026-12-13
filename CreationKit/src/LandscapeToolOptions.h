#pragma once

#include <QHash>
#include <QJsonObject>
#include <QVariant>
#include <QWidget>

#include <functional>

class QComboBox;
class QFormLayout;
class QToolButton;

// The selected tool and its settings travel together in each brush request.
// Keep the two sides independent so switching hands never loses either setup.
class LandscapeToolOptions final : public QWidget {
    Q_OBJECT

public:
    explicit LandscapeToolOptions(bool paint, QWidget *parent);
    QString tool() const;
    bool setTool(const QString &tool);
    void setBaseTarget(bool base);
    QString toolLabel() const;
    QJsonObject settings() const;

signals:
    void changed();

private:
    using Condition = std::function<bool()>;
    struct Option {
        QStringList tools;
        QString key;
        QWidget *field;
        QWidget *control;
        const char *property;
        QVariant initial;
        Condition applicable;
        bool advanced;
        bool active = false;
    };
    void switchTool();
    void updateRows();

    QFormLayout *form_ = nullptr;
    QFormLayout *advancedForm_ = nullptr;
    QToolButton *advancedButton_ = nullptr;
    QComboBox *tool_ = nullptr;
    QList<Option> options_;
    QString currentTool_;
    QHash<QString, QVariantMap> values_;
    bool baseTarget_ = false;
};

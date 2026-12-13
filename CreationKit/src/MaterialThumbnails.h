#pragma once

#include <QIcon>
#include <QJsonArray>
#include <QJsonObject>
#include <QObject>
#include <QStringList>

#include <memory>

struct WorkspacePaths;

class MaterialThumbnails final : public QObject {
    Q_OBJECT

public:
    static MaterialThumbnails &instance();
    ~MaterialThumbnails() override;
    void configure(const WorkspacePaths &paths);
    void invalidate(const QString &path = {});
    bool configured() const;
    void setVisiblePaths(QObject *owner, const QStringList &paths);
    void request(const QString &path);
    QJsonObject lookup(const QString &path) const;
    QIcon icon(const QJsonObject &metadata);
    static QColor baseColor(const QJsonArray &rgba);

signals:
    void ready(const QString &path);
    void iconReady(const QString &albedo);
    void invalidated(const QString &path);

private:
    explicit MaterialThumbnails(QObject *parent);
    struct State;
    std::unique_ptr<State> state_;
};

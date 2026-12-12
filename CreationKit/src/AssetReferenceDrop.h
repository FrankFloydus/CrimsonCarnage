#pragma once

#include <QDir>
#include <QDropEvent>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMimeData>
#include <QWidget>

#include <functional>
#include <optional>
#include <utility>

namespace AssetReferenceDrop {

inline constexpr char mimeType[] = "application/x-dread-origin-asset";

struct Asset {
    QString type;
    QString path;
    QString name;
};

inline std::optional<Asset> read(const QMimeData &mime) {
    if (!mime.hasFormat(QString::fromLatin1(mimeType))) {
        return std::nullopt;
    }
    const QByteArray bytes = mime.data(QString::fromLatin1(mimeType));
    if (bytes.size() > 16384) {
        return std::nullopt;
    }
    const QJsonObject data = QJsonDocument::fromJson(bytes).object();
    const QJsonValue name = data.value(QStringLiteral("name"));
    Asset asset{data.value(QStringLiteral("type")).toString(), data.value(QStringLiteral("path")).toString(), name.toString()};
    if (asset.type.isEmpty() || !name.isString() || !asset.path.startsWith(QStringLiteral("res://"))) {
        return std::nullopt;
    }
    const QString relative = asset.path.mid(6);
    if (relative.isEmpty() || relative.startsWith(u'/') || relative.contains(u'\\') || relative.contains(u':') ||
            QDir::cleanPath(relative) != relative || relative == QStringLiteral(".") ||
            relative == QStringLiteral("..") || relative.startsWith(QStringLiteral("../"))) {
        return std::nullopt;
    }
    return asset;
}

class Target final : public QObject {
public:
    Target(QWidget *widget, std::function<bool(const Asset &)> canAccept,
           std::function<void(const Asset &)> apply)
        : QObject(widget), widget_(widget), canAccept_(std::move(canAccept)), apply_(std::move(apply)) {
        widget_->setAcceptDrops(true);
        widget_->installEventFilter(this);
    }

protected:
    bool eventFilter(QObject *watched, QEvent *event) override {
        if (event->type() != QEvent::DragEnter && event->type() != QEvent::DragMove && event->type() != QEvent::Drop) {
            return QObject::eventFilter(watched, event);
        }
        auto *drop = static_cast<QDropEvent *>(event);
        const auto asset = read(*drop->mimeData());
        if (widget_->isEnabled() && drop->possibleActions().testFlag(Qt::CopyAction) && asset && canAccept_(*asset)) {
            drop->setDropAction(Qt::CopyAction);
            drop->accept();
            if (event->type() == QEvent::Drop) {
                apply_(*asset);
            }
        } else {
            drop->ignore();
        }
        return true;
    }

private:
    QWidget *widget_;
    const std::function<bool(const Asset &)> canAccept_;
    const std::function<void(const Asset &)> apply_;
};

inline void install(QWidget *target, std::function<bool(const Asset &)> canAccept,
                    std::function<void(const Asset &)> apply) {
    new Target(target, std::move(canAccept), std::move(apply));
}

} // namespace AssetReferenceDrop

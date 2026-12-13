#pragma once

#include "ImagePreview.h"
#include "MaterialThumbnails.h"

#include <QDir>
#include <QToolButton>

// Both Paint and the material palette show a small swatch. Opening the full
// viewer is an explicit action and must never be triggered by brush changes.
class TerrainTextureThumbnail final : public QToolButton {
public:
    explicit TerrainTextureThumbnail(QWidget *parent) : QToolButton(parent) {
        setFixedSize(104, 104);
        setIconSize(QSize(96, 96));
        setAccessibleName(tr("Preview selected texture"));
        setEnabled(false);
        auto &service = MaterialThumbnails::instance();
        connect(&service, &MaterialThumbnails::ready, this, [this](const QString &path) {
            if (path == material_) {
                refresh();
            }
        });
        connect(&service, &MaterialThumbnails::iconReady, this, [this](const QString &path) {
            if (path == albedo_) {
                refresh();
            }
        });
        connect(&service, &MaterialThumbnails::invalidated, this, [this] { refresh(); });
        connect(this, &QToolButton::clicked, this, [this] {
            ImagePreview::openWindow(this, tr("%1 - Albedo").arg(title_), project_, albedo_, color_);
        });
    }

    void setProjectPath(const QString &project) {
        if (project_ != project) {
            project_ = project;
            source_.clear();
            material_.clear();
            metadata_ = {};
            refresh();
        }
    }

    void setMaterial(const QString &title, const QString &material) {
        title_ = title;
        if (!material.isEmpty() && material_ == material) {
            return;
        }
        material_ = material;
        source_.clear();
        metadata_ = {};
        emptyLabel_.clear();
        refresh();
    }

    void setTexture(const QString &title, const QString &source, const QJsonArray &rgba = {}, const QString &emptyLabel = {}) {
        title_ = title;
        if (material_.isEmpty() && source_ == source && emptyLabel_ == emptyLabel &&
                metadata_.value("albedo_color").toArray() == rgba) {
            return;
        }
        material_.clear();
        emptyLabel_ = emptyLabel;
        source_ = source;
        auto resource = source;
        if (!source.isEmpty() && !source.startsWith("res://")) {
            resource = !project_.isEmpty() && QDir::isAbsolutePath(source)
                    ? QStringLiteral("res://") + QDir(project_).relativeFilePath(source) : QString{};
        }
        metadata_ = {{"albedo", resource}, {"albedo_color", rgba}};
        refresh();
    }

protected:
    void showEvent(QShowEvent *event) override {
        QToolButton::showEvent(event);
        refresh();
    }

    void hideEvent(QHideEvent *event) override {
        MaterialThumbnails::instance().setVisiblePaths(this, {});
        QToolButton::hideEvent(event);
    }

private:
    void refresh() {
        if (!isVisible()) {
            return;
        }
        auto &service = MaterialThumbnails::instance();
        const auto metadata = material_.isEmpty() ? metadata_ : service.lookup(material_);
        const bool loading = !material_.isEmpty() && metadata.isEmpty() && service.configured();
        service.setVisiblePaths(this, loading ? QStringList{material_} : QStringList{});
        albedo_ = metadata.value("albedo").toString();
        color_ = albedo_.isEmpty() ? service.baseColor(metadata.value("albedo_color").toArray()) : QColor{};
        const bool available = color_.isValid() || (!albedo_.isEmpty() && !project_.isEmpty());
        setEnabled(available);
        setCursor(available ? Qt::PointingHandCursor : Qt::ArrowCursor);
        setToolTip(available ? tr("Click to inspect the albedo or base color. Scroll to zoom and drag to pan.")
                             : tr("No texture or base color available."));
        const auto pixels = service.icon(metadata);
        setIcon(pixels);
        setToolButtonStyle(pixels.isNull() ? Qt::ToolButtonTextOnly : Qt::ToolButtonIconOnly);
        setText(loading ? tr("Loading…") : available ? tr("Preview") :
                emptyLabel_.isEmpty() ? tr("No preview") : emptyLabel_);
    }

    QString project_;
    QString title_;
    QString material_;
    QString source_;
    QString albedo_;
    QString emptyLabel_;
    QJsonObject metadata_;
    QColor color_;
};

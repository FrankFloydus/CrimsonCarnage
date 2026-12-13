#include "RegionRuleControls.h"

#include "AssetReferenceDrop.h"
#include "AuthoringNumberBox.h"
#include "AuthoringSection.h"
#include "AuthoringSlider.h"
#include "MaterialThumbnails.h"

#include <QCheckBox>
#include <QComboBox>
#include <QCompleter>
#include <QDialog>
#include <QDialogButtonBox>
#include <QFileInfo>
#include <QFormLayout>
#include <QHBoxLayout>
#include <QLabel>
#include <QLineEdit>
#include <QListView>
#include <QMenu>
#include <QPainterPath>
#include <QPushButton>
#include <QRegularExpression>
#include <QScopedValueRollback>
#include <QShortcut>
#include <QSortFilterProxyModel>
#include <QStandardItemModel>
#include <QStylePainter>
#include <QTreeWidget>
#include <QUuid>

#include <algorithm>
#include <cmath>
#include <limits>
#include <utility>

namespace {
constexpr int pathRole = Qt::UserRole;
constexpr int searchRole = Qt::UserRole + 1;
constexpr int descriptorRole = Qt::UserRole + 2;
constexpr int maxItems = 64;
constexpr int maxDepth = 8;
const QString conditionsKey = QStringLiteral("conditions");
const QString influencesKey = QStringLiteral("influences");

QJsonObject atPath(const QJsonArray &entries, const QList<int> &path, qsizetype depth = 0) {
    if (depth >= path.size()) return {};
    const auto item = entries.at(path.at(depth)).toObject();
    return depth + 1 == path.size() ? item : atPath(item.value("items").toArray(), path, depth + 1);
}

QJsonArray withItem(QJsonArray entries, const QList<int> &path, const QJsonObject &item,
        bool insert = false, qsizetype depth = 0) {
    const int position = path.at(depth);
    if (depth + 1 < path.size()) {
        auto group = entries.at(position).toObject();
        group.insert("items", withItem(group.value("items").toArray(), path, item, insert, depth + 1));
        entries.replace(position, group);
    } else if (item.isEmpty()) {
        entries.removeAt(position);
    } else if (insert) {
        entries.insert(position, item);
    } else {
        entries.replace(position, item);
    }
    return entries;
}

int itemCount(const QJsonArray &entries) {
    int count = 0;
    for (const auto &entry : entries) {
        count += 1 + itemCount(entry.toObject().value("items").toArray());
    }
    return count;
}

QList<int> pathOf(const QTreeWidgetItem *item) {
    QList<int> path;
    if (item) {
        for (const auto &value : item->data(0, pathRole).toList()) path.append(value.toInt());
    }
    return path;
}

QString nameFor(const QJsonObject &reference, const QString &fallback) {
    const QString name = reference.value("name").toString();
    return name.isEmpty() ? QFileInfo(fallback).completeBaseName() : name;
}

QString unitFor(const QJsonObject &descriptor) {
    return descriptor.value("unit").toString();
}

QString suffixFor(const QString &unit) {
    return unit.isEmpty() || unit == QStringLiteral("°") ? unit : u' ' + unit;
}

QString valueText(const QJsonValue &value, const QString &unit) {
    if (value.isBool()) return value.toBool() ? QObject::tr("True") : QObject::tr("False");
    return QString::number(value.toDouble() * (unit == "%" ? 100.0 : 1.0), 'g', 8) + suffixFor(unit);
}

QJsonObject descriptorFor(const QJsonArray &catalog, const QString &id) {
    for (const auto &value : catalog) {
        const auto row = value.toObject();
        if (row.value("id").toString() == id) return row;
    }
    return {};
}

QString summaryFor(const QJsonObject &item, const QJsonArray &catalog, bool influence) {
    const auto group = item.value("group").toString();
    const auto id = item.value("function").toString();
    QString title = id;
    if (title.startsWith("Get")) title.remove(0, 3);
    if (title.startsWith("Is")) title.remove(0, 2);
    title.replace(QRegularExpression(QStringLiteral("([a-z])([A-Z])")), QStringLiteral("\\1 \\2"));
    const auto spec = descriptorFor(catalog, id);
    const auto unit = unitFor(spec);
    QString summary;
    if (!group.isEmpty()) {
        summary = group == "any" ? QObject::tr("Any condition") : QObject::tr("All conditions");
    } else if (influence) {
        summary = QObject::tr("%1 · %2–%3 · %4 · %5%")
                .arg(title, valueText(item.value("low"), unit), valueText(item.value("high"), unit),
                     item.value("descending").toBool() ? QObject::tr("decreasing") : QObject::tr("increasing"),
                     QString::number(item.value("strength").toDouble(1.0) * 100.0, 'g', 5));
    } else if (item.value("op") == QStringLiteral("between")) {
        summary = QObject::tr("%1 between %2 and %3").arg(title, valueText(item.value("value"), unit), valueText(item.value("high"), unit));
    } else {
        summary = title + u' ' + item.value("op").toString("==") + u' ' + valueText(item.value("value"), unit);
    }
    const auto args = item.value("args").toObject();
    if (item.value("function") == "GetDistanceToRegionCorner") {
        const auto point = args.value("corner").toArray();
        summary += point.size() == 2 ? QObject::tr(" · X %1 Z %2").arg(point[0].toDouble()).arg(point[1].toDouble()) :
                (args.contains("corner") ? QObject::tr(" · First corner") : QObject::tr(" · Nearest"));
    }
    auto subject = args.value("texture").toString();
    if (subject.isEmpty()) subject = args.value("source").toString();
    if (subject.isEmpty()) subject = args.value("region").toString();
    if (!subject.isEmpty()) summary += QObject::tr(" · %1").arg(QFileInfo(subject).completeBaseName());
    if (item.value("falloff").toDouble() > 0.0) {
        const auto mode = item.value("falloff_mode").toString();
        const auto label = mode == "inside" ? QObject::tr("Inside") : mode == "outside" ? QObject::tr("Outside") : QObject::tr("Centered");
        summary += QObject::tr(" · %1 falloff %2").arg(label, valueText(item.value("falloff"), unit));
    }
    if (item.value("not").toBool()) summary = QObject::tr("Not · %1").arg(summary);
    if (!item.value("enabled").toBool(true)) summary = QObject::tr("Disabled · %1").arg(summary);
    return summary;
}

bool supportsConditionFalloff(const QString &comparison) {
    return comparison == "<" || comparison == "<=" || comparison == ">" ||
            comparison == ">=" || comparison == "between";
}

struct ValueRange {
    double low;
    double high;
    double step;
};

ValueRange rangeFor(const QJsonObject &descriptor) {
    const auto unit = unitFor(descriptor);
    if (unit == QStringLiteral("°")) return {0.0, 90.0, 0.1};
    if (unit == "%") return {0.0, 100.0, 0.1};
    if (descriptor.value("id") == QStringLiteral("GetTerrainHeight")) return {-1000000.0, 1000000.0, 0.1};
    return {0.0, 1000000.0, 0.1};
}

QDoubleSpinBox *numberBox(QWidget *owner, const QString &id, const QString &name,
        const QString &unit, const QString &tip, const ValueRange &range, double value) {
    auto *box = new AuthoringNumberBox(owner);
    box->setObjectName(id);
    box->setAccessibleName(name);
    box->setSuffix(suffixFor(unit));
    box->setToolTip(tip);
    box->setDecimals(4);
    box->setRange(range.low, range.high);
    box->setSingleStep(range.step);
    box->setValue(value);
    box->setKeyboardTracking(true);
    return box;
}

QWidget *numberSlider(QDoubleSpinBox *number, QWidget *owner, const ValueRange &range) {
    const bool wide = range.high - range.low > 10000.0;
    const auto low = wide && range.low < 0 ? -500.0 : range.low;
    const auto high = wide ? 3000.0 : range.high;
    return authoringSlider(number, owner, {low, high, wide ? 1.0 : range.step, 100});
}

class FunctionFilter final : public QSortFilterProxyModel {
public:
    using QSortFilterProxyModel::QSortFilterProxyModel;
    void setQuery(const QString &context, const QString &search) {
#if QT_VERSION >= QT_VERSION_CHECK(6, 10, 0)
        beginFilterChange();
#endif
        context_ = context;
        words_ = search.toCaseFolded().split(QRegularExpression("\\s+"), Qt::SkipEmptyParts);
#if QT_VERSION >= QT_VERSION_CHECK(6, 10, 0)
        endFilterChange(QSortFilterProxyModel::Direction::Rows);
#else
        invalidateFilter();
#endif
    }

protected:
    bool filterAcceptsRow(int row, const QModelIndex &parent) const override {
        const auto index = sourceModel()->index(row, 0, parent);
        const auto descriptor = index.data(descriptorRole).toJsonObject();
        if (context_ != "All Functions" && !descriptor.value("contexts").toArray().contains(context_)) return false;
        const auto haystack = index.data(searchRole).toString();
        return std::all_of(words_.cbegin(), words_.cend(), [&](const QString &word) { return haystack.contains(word); });
    }

private:
    QString context_ = QStringLiteral("Terrain Generation");
    QStringList words_;
};

class PreviewRuleButton final : public QToolButton {
public:
    using QToolButton::QToolButton;
    QSize sizeHint() const override {
        const int size = qMax(24, fontMetrics().height() + 8);
        return {size, size};
    }

protected:
    void paintEvent(QPaintEvent *) override {
        QStyleOptionToolButton option;
        initStyleOption(&option);
        QStylePainter painter(this);
        painter.drawComplexControl(QStyle::CC_ToolButton, option);
        painter.setRenderHint(QPainter::Antialiasing);
        painter.translate(rect().center());
        painter.setPen(QPen(option.palette.buttonText().color(), 1.4, Qt::SolidLine, Qt::RoundCap));
        QPainterPath eye(QPointF(-8, 0));
        eye.quadTo(0, -9, 8, 0);
        eye.quadTo(0, 9, -8, 0);
        painter.drawPath(eye);
        painter.drawEllipse(QPointF(0, 0), 2.2, 2.2);
    }
};

// The curve is a drawing aid. It displays the authored transfer shape and
// a sample from the native evaluator. Its pixels do not drive generation.
class InfluenceCurve final : public QWidget {
public:
    explicit InfluenceCurve(QWidget *parent) : QWidget(parent) {
        setObjectName("conditionInfluenceCurve");
        setAccessibleName(tr("Influence response curve"));
        setMinimumHeight(104);
        setSizePolicy(QSizePolicy::Expanding, QSizePolicy::Fixed);
    }

    void setResponse(const QJsonObject &item, const QString &unit, double sample) {
        if (response_ == item && unit_ == unit && (sample_ == sample || (qIsNaN(sample_) && qIsNaN(sample)))) return;
        response_ = item;
        unit_ = unit;
        sample_ = sample;
        QString description = tr("Horizontal axis is the sampled value. Vertical axis is the influence factor from 0% to 100%.");
        if (!response_.isEmpty() && qIsFinite(sample_)) {
            description += u' ' + tr("Inspected value %1.").arg(valueText(QJsonValue(sample_), unit_));
        }
        setToolTip(description);
        setAccessibleDescription(description);
        update();
    }

protected:
    void paintEvent(QPaintEvent *) override {
        QPainter painter(this);
        painter.setRenderHint(QPainter::Antialiasing);
        painter.fillRect(rect(), palette().base());
        const auto font = painter.fontMetrics();
        const int axis = font.horizontalAdvance(QStringLiteral("100%")) + 10;
        const QRectF plot = rect().adjusted(axis, font.height() / 2 + 3, -8, -font.height() - 3);
        if (plot.width() < 24 || plot.height() < 12) return;
        painter.setPen(palette().mid().color());
        painter.drawRect(plot);
        painter.setPen(palette().text().color());
        painter.drawText(QRectF(2, plot.top() - font.height() / 2., axis - 7, font.height()),
                Qt::AlignRight | Qt::AlignVCenter, QStringLiteral("100%"));
        painter.drawText(QRectF(2, plot.bottom() - font.height() / 2., axis - 7, font.height()),
                Qt::AlignRight | Qt::AlignVCenter, QStringLiteral("0%"));
        if (response_.isEmpty()) return;

        const double low = response_.value("low").toDouble();
        const double high = response_.value("high").toDouble();
        const double strength = response_.value("strength").toDouble();
        const bool descending = response_.value("descending").toBool();
        const double startY = plot.top() + (descending ? 0.0 : strength * plot.height());
        const double endY = plot.top() + (descending ? strength * plot.height() : 0.0);
        const QPointF start(plot.left(), startY);
        const QPointF end(plot.right(), endY);
        QPainterPath shape(start);
        const bool step = low == high;
        if (step) {
            shape.lineTo(plot.center().x(), startY);
            shape.lineTo(plot.center().x(), endY);
            shape.lineTo(end);
        } else if (response_.value("curve") == QStringLiteral("smooth")) {
            const double third = plot.width() / 3.0;
            shape.cubicTo(QPointF(start.x() + third, startY), QPointF(end.x() - third, endY), end);
        } else {
            shape.lineTo(end);
        }
        painter.setPen(QPen(palette().highlight().color(), 2.0));
        painter.drawPath(shape);
        if (qIsFinite(sample_)) {
            const double t = step ? double(sample_ >= high) : qBound(0.0, (sample_ - low) / (high - low), 1.0);
            const QPointF point = step ? QPointF(plot.left() + (0.25 + 0.5 * t) * plot.width(), t > 0.0 ? endY : startY) :
                    shape.pointAtPercent(t);
            painter.setPen(QPen(palette().mid().color(), 1.0, Qt::DashLine));
            painter.drawLine(point, QPointF(point.x(), plot.bottom()));
            painter.setPen(QPen(palette().base().color(), 1.3));
            painter.setBrush(palette().text());
            painter.drawEllipse(point, 4.0, 4.0);
        }
        painter.setPen(palette().text().color());
        const QRectF limits(plot.left(), plot.bottom() + 2.0, plot.width(), font.height());
        if (step) {
            painter.drawText(limits, Qt::AlignHCenter, valueText(low, unit_));
        } else {
            const int half = int(plot.width()) / 2 - 3;
            painter.drawText(limits, Qt::AlignLeft, font.elidedText(valueText(low, unit_), Qt::ElideRight, half));
            painter.drawText(limits, Qt::AlignRight, font.elidedText(valueText(high, unit_), Qt::ElideLeft, half));
        }
    }

private:
    QJsonObject response_;
    QString unit_;
    double sample_ = std::numeric_limits<double>::quiet_NaN();
};

class TextureReferenceThumbnail final : public QLabel {
public:
    explicit TextureReferenceThumbnail(QWidget *parent) : QLabel(parent) {
        setObjectName("conditionTextureThumbnail");
        setAccessibleName(tr("Selected Texture Set preview"));
        setFixedSize(28, 28);
        setAlignment(Qt::AlignCenter);
        setFrameShape(QFrame::StyledPanel);
        auto &service = MaterialThumbnails::instance();
        connect(&service, &MaterialThumbnails::ready, this, [this](const QString &path) {
            if (path == asset_.value("path").toString()) refresh();
        });
        connect(&service, &MaterialThumbnails::iconReady, this, [this](const QString &path) {
            if (path == albedo_) refresh();
        });
        connect(&service, &MaterialThumbnails::invalidated, this, [this](const QString &path) {
            if (path.isEmpty() || path == asset_.value("path").toString()) refresh();
        });
    }

    void setAsset(const QJsonObject &asset) {
        asset_ = asset;
        refresh();
    }

protected:
    void showEvent(QShowEvent *event) override {
        QLabel::showEvent(event);
        refresh();
    }

    void hideEvent(QHideEvent *event) override {
        MaterialThumbnails::instance().setVisiblePaths(this, {});
        QLabel::hideEvent(event);
    }

private:
    void refresh() {
        if (!isVisible()) return;
        auto &service = MaterialThumbnails::instance();
        const auto path = asset_.value("path").toString();
        auto metadata = asset_;
        if (!asset_.contains("albedo") && !asset_.contains("albedo_color")) metadata = service.lookup(path);
        service.setVisiblePaths(this, path.isEmpty() ? QStringList{} : QStringList{path});
        albedo_ = metadata.value("albedo").toString();
        const auto icon = service.icon(metadata);
        const auto label = path.isEmpty() ? tr("No Texture Set selected.") :
                tr("Selected Texture Set %1").arg(nameFor(asset_, path));
        setToolTip(label);
        setAccessibleDescription(label);
        if (icon.isNull()) setText(QStringLiteral("–"));
        else setPixmap(icon.pixmap(QSize(26, 26), devicePixelRatioF()));
    }

    QJsonObject asset_;
    QString albedo_;
};
} // namespace

QComboBox *makeRegionFalloffMode(QWidget *parent, const QString &name, const QString &value) {
    auto *mode = new QComboBox(parent);
    mode->setAccessibleName(name);
    mode->setToolTip(QObject::tr("Inside fades up to the limit. Centered fades around the limit. Outside fades past the limit."));
    mode->addItem(QObject::tr("Inside"), QStringLiteral("inside"));
    mode->addItem(QObject::tr("Centered"), QStringLiteral("centered"));
    mode->addItem(QObject::tr("Outside"), QStringLiteral("outside"));
    const int index = mode->findData(value);
    mode->setCurrentIndex(index < 0 ? 1 : index);
    return mode;
}

QToolButton *makeRegionRulePreviewButton(QWidget *parent, const QString &name, const QString &tip) {
    auto *button = new PreviewRuleButton(parent);
    button->setObjectName(name);
    button->setAccessibleName(QObject::tr("Preview Rule"));
    button->setToolTip(QObject::tr("Preview Rule") + u'\n' + tip);
    button->setAutoRaise(true);
    button->setFocusPolicy(Qt::StrongFocus);
    return button;
}

class ConditionItemDialog final : public QDialog {
public:
    ConditionItemDialog(QWidget *parent, QJsonObject item, const QJsonArray &catalog,
            const QJsonArray &textures, const QJsonArray &regions, const QJsonArray &sources,
            bool influence, bool objects, bool child);
    bool apply();
    QComboBox *previewMode;
    QLabel *previewStatus;
    bool applying() const { return applying_; }
    void setProbeValue(double raw);

    std::function<void(const QJsonObject &)> edited;
    std::function<void(const QJsonObject &)> acceptedItem;
    std::function<void()> saveAllRequested;

private:
    void filter();
    void chooseFunction(const QModelIndex &index);
    void rebuildFields();
    void rebuildComparison();
    void changed();
    QJsonObject value() const;
    double readNumber(QDoubleSpinBox *number) const;
    QString error() const;
    QString unavailable(const QJsonObject &descriptor) const;
    QComboBox *addPicker(const QJsonObject &parameter, const QString &selected);
    QDoubleSpinBox *addNumber(const QString &label, const QString &id, const QString &unit, const QString &tip,
            const ValueRange &range, double value);

    bool influence_, objects_, child_;
    bool loading_ = false;
    QJsonObject initial_, descriptor_, fieldsValue_;
    QHash<QString, QJsonObject> drafts_;
    QJsonArray textures_, regions_, sources_;
    QString id_, priorId_;
    QComboBox *context_, *comparison_ = nullptr, *expected_ = nullptr, *curve_ = nullptr, *direction_ = nullptr;
    QComboBox *corner_ = nullptr, *falloffMode_ = nullptr;
    QLineEdit *search_;
    QComboBox *functions_;
    QStandardItemModel *catalog_;
    FunctionFilter *filter_;
    QFormLayout *fields_;
    QWidget *secondValue_ = nullptr, *falloffWidth_ = nullptr;
    QDoubleSpinBox *low_ = nullptr, *high_ = nullptr, *strength_ = nullptr, *falloff_ = nullptr;
    InfluenceCurve *influenceCurve_ = nullptr;
    QHash<QString, QComboBox *> pickers_;
    QHash<QString, QDoubleSpinBox *> parameters_;
    QHash<QDoubleSpinBox *, QPair<double, double>> initialNumbers_;
    QLabel *summary_;
    QPushButton *ok_;
    bool hasPreview_ = false;
    bool applying_ = false;
    double probe_ = std::numeric_limits<double>::quiet_NaN();
    QJsonObject baseline_, lastPreview_;
};

ConditionItemDialog::ConditionItemDialog(QWidget *parent, QJsonObject item, const QJsonArray &catalog,
        const QJsonArray &textures, const QJsonArray &regions, const QJsonArray &sources,
        bool influence, bool objects, bool child)
    : QDialog(parent, Qt::Tool), influence_(influence), objects_(objects), child_(child),
      initial_(std::move(item)), textures_(textures), regions_(regions), sources_(sources) {
    setObjectName("regionConditionItem");
    setWindowTitle(influence ? tr("Influence Item") : tr("Condition Item"));
    setWindowModality(Qt::NonModal);
    setAttribute(Qt::WA_DeleteOnClose);
    resize(432, influence ? 540 : 360);

    auto *layout = new QVBoxLayout(this);
    auto *selectors = new QFormLayout;
    selectors->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    layout->addLayout(selectors);
    context_ = new QComboBox(this);
    context_->setObjectName("conditionContext");
    context_->setAccessibleName(tr("Context"));
    context_->setToolTip(tr("Filter functions by catalog context. The terrain sample remains the subject."));
    for (const auto &entry : catalog) {
        const auto contexts = entry.toObject().value("contexts").toArray();
        for (const auto &value : contexts) {
            const QString name = value.toString();
            if (!name.isEmpty() && context_->findText(name) < 0) context_->addItem(name);
        }
    }
    context_->addItem(QStringLiteral("All Functions"));
    context_->setCurrentText(QStringLiteral("Terrain Generation"));
    selectors->addRow(tr("Context"), context_);
    functions_ = new QComboBox(this);
    functions_->setObjectName("conditionFunctions");
    functions_->setAccessibleName(tr("Function"));
    functions_->setEditable(true);
    functions_->setInsertPolicy(QComboBox::NoInsert);
    functions_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    functions_->setMinimumContentsLength(12);
    functions_->setMaxVisibleItems(12);
    functions_->setToolTip(tr("Open the dropdown or type a name, alias or keywords. Use arrows and Enter to choose."));
    functions_->setCompleter(nullptr);
    search_ = functions_->lineEdit();
    search_->setObjectName("conditionFunctionSearch");
    search_->setPlaceholderText(tr("Choose or search functions…"));
    search_->setClearButtonEnabled(true);
    selectors->addRow(tr("Function"), functions_);
    catalog_ = new QStandardItemModel(this);
    for (const auto &value : catalog) {
        const auto descriptor = value.toObject();
        const auto id = descriptor.value("id").toString();
        if (id.isEmpty()) continue;
        const auto reason = unavailable(descriptor);
        auto *row = new QStandardItem(id);
        row->setData(descriptor, descriptorRole);
        row->setData((id + u' ' + descriptor.value("aliases").toString() + u' ' + descriptor.value("description").toString()).toCaseFolded(), searchRole);
        row->setToolTip(tr("%1\n%2 %3").arg(descriptor.value("description").toString(),
                descriptor.value("type").toString(), unitFor(descriptor)) + (reason.isEmpty() ? QString{} : u'\n' + reason));
        row->setEditable(false);
        catalog_->appendRow(row);
    }
    catalog_->sort(0);
    filter_ = new FunctionFilter(this);
    filter_->setSourceModel(catalog_);
    functions_->setModel(filter_);

    previewMode = new QComboBox(this);
    previewMode->setObjectName("conditionPreviewMode");
    previewMode->setAccessibleName(tr("Live preview"));
    auto *preview = new QCheckBox(tr("Preview"), this);
    preview->setObjectName("conditionPreview");
    preview->setChecked(true);
    preview->setToolTip(tr("Show this draft on the Regions map and in the linked 3D view until this dialog closes."));
    selectors->addRow(preview, previewMode);
    previewStatus = new QLabel(this);
    previewStatus->setObjectName("conditionPreviewStatus");
    previewStatus->setTextFormat(Qt::PlainText);
    previewStatus->setWordWrap(true);
    previewStatus->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
    layout->addWidget(previewStatus);

    auto *panel = new QWidget(this);
    fields_ = new QFormLayout(panel);
    fields_->setContentsMargins(0, 0, 7, 0);
    fields_->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    auto *scroll = authoringScrollArea(panel);
    scroll->setMinimumHeight(100);
    layout->addWidget(scroll, 1);
    summary_ = new QLabel(this);
    summary_->setObjectName("conditionSummary");
    summary_->setTextFormat(Qt::PlainText);
    summary_->setWordWrap(true);
    summary_->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
    layout->addWidget(summary_);
    auto *actions = new QDialogButtonBox(QDialogButtonBox::Ok | QDialogButtonBox::Cancel, Qt::Horizontal, this);
    ok_ = actions->button(QDialogButtonBox::Ok);
    ok_->setDefault(false);
    ok_->setAutoDefault(false);
    actions->button(QDialogButtonBox::Cancel)->setAutoDefault(false);
    layout->addWidget(actions);
    connect(actions, &QDialogButtonBox::accepted, this, [this] { apply(); });
    connect(actions, &QDialogButtonBox::rejected, this, &QDialog::reject);
    auto *save = new QShortcut(QKeySequence::Save, this);
    connect(save, &QShortcut::activated, this, [this] {
        auto next = saveAllRequested;
        if (apply() && next) next();
    });
    // Keep the dropdown selection stable while the user narrows the popup.
    // The second proxy only filters rows already admitted by Context.
    auto *matches = new FunctionFilter(this);
    matches->setSourceModel(filter_);
    auto *completion = new QCompleter(matches, functions_);
    completion->setWidget(functions_);
    completion->setCompletionMode(QCompleter::UnfilteredPopupCompletion);
    completion->setMaxVisibleItems(functions_->maxVisibleItems());
    if (auto *list = qobject_cast<QListView *>(completion->popup())) list->setUniformItemSizes(true);
    connect(context_, &QComboBox::currentIndexChanged, this, [this, completion] {
        completion->popup()->hide();
        filter();
    });
    connect(functions_, &QComboBox::activated, this, [this](int row) {
        chooseFunction(filter_->index(row, 0));
    });
    connect(search_, &QLineEdit::textEdited, this, [this, matches, completion](const QString &text) {
        matches->setQuery(QStringLiteral("All Functions"), text);
        completion->complete();
        changed();
    });
    connect(completion, qOverload<const QModelIndex &>(&QCompleter::activated), this,
            [this, matches](const QModelIndex &index) {
        // UnfilteredPopupCompletion keeps the proxy row order.
        chooseFunction(matches->mapToSource(matches->index(index.row(), 0)));
    });
    connect(search_, &QLineEdit::returnPressed, this, [this, matches] {
        if (search_->text() == id_) return;
        matches->setQuery(QStringLiteral("All Functions"), search_->text());
        if (matches->rowCount()) chooseFunction(matches->mapToSource(matches->index(0, 0)));
    });

    priorId_ = initial_.value("function").toString();
    if (!priorId_.isEmpty()) drafts_.insert(priorId_, initial_);
    const auto initialDescriptor = descriptorFor(catalog, priorId_);
    if (!priorId_.isEmpty() && !initialDescriptor.value("contexts").toArray().contains(context_->currentText())) {
        const QSignalBlocker block(context_);
        context_->setCurrentText(QStringLiteral("All Functions"));
    }
    filter();
    baseline_ = value();
    search_->setFocus(Qt::OtherFocusReason);
}

QString ConditionItemDialog::unavailable(const QJsonObject &descriptor) const {
    if (descriptor.value("object_only").toBool() && !objects_) return tr("Requires an object rule.");
    if (descriptor.value("child_only").toBool() && !child_) return tr("Requires a child object rule with a parent.");
    if (influence_ && descriptor.value("type") == QStringLiteral("bool")) return tr("Requires a function that returns a number.");
    return {};
}

void ConditionItemDialog::filter() {
    const bool wasLoading = loading_;
    loading_ = true;
    filter_->setQuery(context_->currentText(), {});
    // Changing the search can hide the existing selection, but only changing
    // context can make the chosen function inapplicable.
    const bool compatible = descriptor_.isEmpty() || context_->currentText() == "All Functions" ||
            descriptor_.value("contexts").toArray().contains(context_->currentText());
    if (!compatible) {
        priorId_ = id_;
        drafts_.insert(id_, value());
        id_.clear();
        descriptor_ = {};
        rebuildFields();
    }
    const QString desired = id_.isEmpty() ? priorId_ : id_;
    QModelIndex current;
    for (int i = 0; i < filter_->rowCount() && !desired.isEmpty(); ++i) {
        const auto index = filter_->index(i, 0);
        if (index.data(Qt::DisplayRole).toString() == desired) {
            current = index;
            break;
        }
    }
    functions_->setCurrentIndex(current.row());
    functions_->setEditText(current.data().toString());
    if (id_.isEmpty() && current.isValid()) chooseFunction(current);
    loading_ = wasLoading;
    changed();
}

void ConditionItemDialog::chooseFunction(const QModelIndex &index) {
    if (!index.isValid()) return;
    const auto next = index.data(descriptorRole).toJsonObject();
    const auto id = next.value("id").toString();
    functions_->setCurrentIndex(index.row());
    functions_->setEditText(id);
    if (id_ == id) {
        changed();
        return;
    }
    if (!id_.isEmpty()) drafts_.insert(id_, value());
    id_ = id;
    priorId_ = id;
    descriptor_ = next;
    rebuildFields();
    changed();
}

QComboBox *ConditionItemDialog::addPicker(const QJsonObject &parameter, const QString &selected) {
    const auto id = parameter.value("id").toString();
    const bool region = id == "region";
    const bool texture = id == "texture";
    auto *picker = new QComboBox(this);
    picker->setObjectName("conditionArg_" + id);
    picker->setEditable(true);
    picker->setInsertPolicy(QComboBox::NoInsert);
    picker->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    picker->setMinimumContentsLength(8);
    picker->completer()->setCaseSensitivity(Qt::CaseInsensitive);
    picker->completer()->setFilterMode(Qt::MatchContains);
    picker->lineEdit()->setAcceptDrops(false);
    picker->setToolTip(region ? tr("Choose a region by name. Current Region uses the region being edited.") :
            texture ? tr("Choose or drop the Texture Set whose generated coverage is sampled.") :
                    tr("Choose a previously generated rule in this region."));
    picker->addItem(region ? tr("Current Region") : tr("Choose a reference…"), QString{});
    const auto &records = region ? regions_ : texture ? textures_ : sources_;
    for (const auto &entry : records) {
        const auto row = entry.toObject();
        const auto reference = row.value(texture ? "path" : "id").toString();
        if (!reference.isEmpty()) {
            picker->addItem(nameFor(row, reference), reference);
            if (texture) picker->setItemData(picker->count() - 1, row, Qt::UserRole + 2);
        }
    }
    int index = picker->findData(selected);
    if (index < 0) {
        picker->addItem(tr("Missing · %1").arg(selected), selected);
        index = picker->count() - 1;
        picker->setItemData(index, true, Qt::UserRole + 1);
    }
    picker->setCurrentIndex(index);
    connect(picker, &QComboBox::currentIndexChanged, this, [this] { changed(); });
    connect(picker->lineEdit(), &QLineEdit::textEdited, this, [this] { changed(); });
    connect(picker->lineEdit(), &QLineEdit::editingFinished, picker, [picker] {
        const int match = picker->findText(picker->currentText(), Qt::MatchFixedString);
        if (match >= 0) picker->setCurrentIndex(match);
    });
    if (texture) {
        AssetReferenceDrop::install(picker, [picker](const auto &reference) {
            const int index = picker->findData(reference.path);
            return reference.type == "Texture Set" && index > 0 && !picker->itemData(index, Qt::UserRole + 1).toBool();
        }, [picker](const auto &reference) { picker->setCurrentIndex(picker->findData(reference.path)); });
    }
    return picker;
}

QDoubleSpinBox *ConditionItemDialog::addNumber(const QString &label, const QString &id, const QString &unit,
        const QString &tip, const ValueRange &range, double value) {
    auto *number = numberBox(this, id, label, unit, tip, range, value);
    initialNumbers_.insert(number, {number->value(), qBound(range.low, value, range.high)});
    fields_->addRow(label, numberSlider(number, this, range));
    connect(number, &QDoubleSpinBox::valueChanged, this, [this] { changed(); });
    connect(number->findChild<QLineEdit *>(), &QLineEdit::textEdited, this, [this] { changed(); });
    return number;
}

void ConditionItemDialog::rebuildFields() {
    const QScopedValueRollback guard(loading_, true);
    while (fields_->rowCount() > 0) fields_->removeRow(0);
    corner_ = nullptr;
    comparison_ = nullptr;
    expected_ = nullptr;
    curve_ = nullptr;
    direction_ = falloffMode_ = nullptr;
    low_ = high_ = strength_ = falloff_ = nullptr;
    secondValue_ = falloffWidth_ = nullptr;
    influenceCurve_ = nullptr;
    parameters_.clear();
    pickers_.clear();
    initialNumbers_.clear();
    if (descriptor_.isEmpty()) return;
    fieldsValue_ = drafts_.value(id_);
    const auto args = fieldsValue_.value("args").toObject();
    for (const auto &value : descriptor_.value("parameters").toArray()) {
        const auto spec = value.toObject();
        const auto id = spec.value("id").toString();
        const auto label = spec.value("label").toString(id);
        const auto prior = args.contains(id) ? args.value(id) : spec.value("default");
        if (spec.value("type") == QStringLiteral("number")) {
            parameters_.insert(id, addNumber(label, "conditionArg_" + id, unitFor(spec),
                    tr("Set the sampling parameter for this function."), {spec.value("min").toDouble(),
                            spec.value("max").toDouble(), 0.1}, prior.toDouble()));
        } else {
            auto *picker = addPicker(spec, prior.toString());
            picker->setAccessibleName(label);
            pickers_.insert(id, picker);
            if (id == "texture") {
                auto *row = new QWidget(this);
                auto *line = new QHBoxLayout(row);
                line->setContentsMargins(0, 0, 0, 0);
                auto *thumbnail = new TextureReferenceThumbnail(row);
                line->addWidget(thumbnail);
                line->addWidget(picker, 1);
                row->setFocusProxy(picker);
                const auto refresh = [picker, thumbnail] {
                    thumbnail->setAsset(picker->currentData(Qt::UserRole + 2).toJsonObject());
                };
                connect(picker, &QComboBox::currentIndexChanged, thumbnail, refresh);
                refresh();
                fields_->addRow(label, row);
            } else {
                fields_->addRow(label, picker);
            }
        }
    }
    if (id_ == "GetDistanceToRegionCorner") {
        corner_ = new QComboBox(this);
        corner_->setObjectName("conditionCorner");
        corner_->setAccessibleName(tr("Region outline corner"));
        corner_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
        corner_->setMinimumContentsLength(12);
        corner_->setToolTip(tr("Orange shows the drawn region boundary. Choose a fixed X/Z origin here or Shift-click a marked corner in 2D or 3D. Nearest changes origin at each sample."));
        corner_->addItem(tr("Nearest · varies by point"));
        corner_->addItem(tr("Fixed · lowest X, then Z"), QStringLiteral("first"));
        auto point = args.value("corner").toArray();
        if (point.size() == 2) {
            corner_->addItem(tr("Fixed · X %1 Z %2").arg(point[0].toDouble()).arg(point[1].toDouble()), point);
            corner_->setCurrentIndex(2);
        } else {
            corner_->setCurrentIndex(fieldsValue_.isEmpty() || args.contains("corner") ? 1 : 0);
        }
        if (auto *regions = pickers_.value("region")) {
            connect(regions, &QComboBox::currentIndexChanged, corner_, [this] {
                const QSignalBlocker block(corner_);
                if (corner_->currentIndex() > 0) corner_->setCurrentIndex(1);
                while (corner_->count() > 2) corner_->removeItem(corner_->count() - 1);
                changed();
            });
        }
        connect(corner_, &QComboBox::currentIndexChanged, this, [this] { changed(); });
        fields_->addRow(tr("Region outline\ncorner"), corner_);
    }
    const auto unit = unitFor(descriptor_);
    const double factor = unit == "%" ? 100.0 : 1.0;
    const auto range = rangeFor(descriptor_);
    if (influence_) {
        low_ = addNumber(tr("Start"), "conditionLow", unit, tr("Start of the response interval."), range,
                fieldsValue_.value("low").toDouble(qMax(0.0, range.low) / factor) * factor);
        high_ = addNumber(tr("End"), "conditionHigh", unit, tr("End of the response interval."), range,
                fieldsValue_.value("high").toDouble(qMin(10.0, range.high) / factor) * factor);
        curve_ = new QComboBox(this);
        curve_->setObjectName("conditionCurveMode");
        curve_->setAccessibleName(tr("Response curve"));
        curve_->setToolTip(tr("Linear changes the factor at a constant rate. Smooth tapers the change near the ends."));
        curve_->addItem(tr("Linear"), QStringLiteral("linear"));
        curve_->addItem(tr("Smooth"), QStringLiteral("smooth"));
        curve_->setCurrentIndex(curve_->findData(fieldsValue_.value("curve").toString("linear")));
        fields_->addRow(tr("Response"), curve_);
        connect(curve_, &QComboBox::currentIndexChanged, this, [this] { changed(); });
        direction_ = new QComboBox(this);
        direction_->setObjectName("conditionCurveDirection");
        direction_->setAccessibleName(tr("Response direction"));
        direction_->addItem(tr("Decreasing"), true);
        direction_->addItem(tr("Increasing"), false);
        direction_->setCurrentIndex(fieldsValue_.value("descending").toBool(true) ? 0 : 1);
        direction_->setToolTip(tr("Choose which end of the range the rule favours."));
        fields_->addRow(tr("Direction"), direction_);
        connect(direction_, &QComboBox::currentIndexChanged, this, [this] { changed(); });
        strength_ = addNumber(tr("Intensity"), "conditionStrength", "%", tr("0% has no effect. 100% uses the full response."),
                {0.0, 100.0, 1.0}, fieldsValue_.value("strength").toDouble(1.0) * 100.0);
        influenceCurve_ = new InfluenceCurve(this);
        fields_->addRow(influenceCurve_);
    } else if (descriptor_.value("type") == QStringLiteral("bool")) {
        expected_ = new QComboBox(this);
        expected_->setObjectName("conditionExpected");
        expected_->setAccessibleName(tr("Expected value"));
        expected_->setToolTip(tr("Choose which boolean result passes this condition."));
        expected_->addItem(tr("True"), true);
        expected_->addItem(tr("False"), false);
        expected_->setCurrentIndex(fieldsValue_.value("value").toBool(true) ? 0 : 1);
        fields_->addRow(tr("Expected value"), expected_);
        connect(expected_, &QComboBox::currentIndexChanged, this, [this] { changed(); });
    } else {
        comparison_ = new QComboBox(this);
        comparison_->setObjectName("conditionComparison");
        comparison_->setAccessibleName(tr("Comparison operator"));
        comparison_->setToolTip(tr("Choose how to compare the sampled value. Between includes both endpoints."));
        for (const auto &entry : QList<QPair<QString, QString>>{{"<", "<"}, {"≤", "<="}, {"=", "=="}, {"≠", "!="},
                     {"≥", ">="}, {">", ">"}, {tr("Between"), "between"}}) {
            comparison_->addItem(entry.first, entry.second);
        }
        comparison_->setCurrentIndex(comparison_->findData(fieldsValue_.value("op").toString("<=")));
        fields_->addRow(tr("Comparison"), comparison_);
        connect(comparison_, &QComboBox::currentIndexChanged, this, [this] { rebuildComparison(); changed(); });
        const double defaultLimit = descriptor_.value("id") == QStringLiteral("GetSlope") ? 25.0 : 0.0;
        low_ = addNumber(tr("Value"), "conditionValue", unit, tr("Compare the sample against this value."), range,
                fieldsValue_.value("value").toDouble(defaultLimit / factor) * factor);
        high_ = addNumber(tr("Upper value"), "conditionHigh", unit, tr("Upper bound of an inclusive comparison."), range,
                fieldsValue_.value("high").toDouble(low_->value() / factor) * factor);
        secondValue_ = high_->parentWidget();
        falloff_ = addNumber(tr("Falloff"), "conditionFalloff", unit,
                tr("Width of the transition in the sampled unit. Zero gives a hard threshold."),
                {0.0, range.high - range.low, range.step}, fieldsValue_.value("falloff").toDouble() * factor);
        falloffWidth_ = falloff_->parentWidget();
        falloffMode_ = makeRegionFalloffMode(this, tr("Falloff Mode"), fieldsValue_.value("falloff_mode").toString());
        falloffMode_->setObjectName("conditionFalloffMode");
        fields_->addRow(tr("Falloff Mode"), falloffMode_);
        connect(falloffMode_, &QComboBox::currentIndexChanged, this, [this] { changed(); });
        rebuildComparison();
    }
}

void ConditionItemDialog::rebuildComparison() {
    const auto comparison = comparison_->currentData().toString();
    if (secondValue_) fields_->setRowVisible(secondValue_, comparison == "between");
    if (falloffWidth_) {
        const bool hasBoundary = supportsConditionFalloff(comparison);
        fields_->setRowVisible(falloffWidth_, hasBoundary);
        fields_->setRowVisible(falloffMode_, hasBoundary);
    }
}

QJsonObject ConditionItemDialog::value() const {
    if (id_.isEmpty()) return {};
    QJsonObject args;
    for (auto it = pickers_.cbegin(); it != pickers_.cend(); ++it) args.insert(it.key(), it.value()->currentData().toString());
    for (auto it = parameters_.cbegin(); it != parameters_.cend(); ++it) args.insert(it.key(), readNumber(it.value()));
    if (corner_ && corner_->currentIndex() > 0) args.insert("corner", QJsonValue::fromVariant(corner_->currentData()));
    const double inputScale = unitFor(descriptor_) == "%" ? 0.01 : 1.0;
    QJsonObject result{{"function", id_}, {"args", args}, {"enabled", initial_.value("enabled").toBool(true)}};
    if (influence_ && low_) {
        result.insert("low", readNumber(low_) * inputScale);
        result.insert("high", readNumber(high_) * inputScale);
        result.insert("curve", curve_->currentData().toString());
        result.insert("descending", direction_->currentData().toBool());
        result.insert("strength", readNumber(strength_) * 0.01);
    } else if (!influence_ && expected_) {
        result.insert("value", expected_->currentData().toBool());
        result.insert("op", "==");
        result.insert("not", initial_.value("not").toBool());
    } else if (!influence_ && low_) {
        result.insert("value", readNumber(low_) * inputScale);
        result.insert("op", comparison_->currentData().toString());
        if (comparison_->currentData() == QStringLiteral("between")) result.insert("high", readNumber(high_) * inputScale);
        if (supportsConditionFalloff(comparison_->currentData().toString())) {
            const double width = readNumber(falloff_) * inputScale;
            const auto mode = falloffMode_->currentData().toString();
            if (width > 0.0 || fieldsValue_.contains("falloff")) result.insert("falloff", width);
            if (mode != "centered" || fieldsValue_.contains("falloff_mode")) result.insert("falloff_mode", mode);
        }
        result.insert("not", initial_.value("not").toBool());
    }
    return result;
}

double ConditionItemDialog::readNumber(QDoubleSpinBox *number) const {
    const auto initial = initialNumbers_.value(number);
    return number->value() == initial.first ? initial.second : number->value();
}

QString ConditionItemDialog::error() const {
    if (id_.isEmpty() || search_->text() != id_) return tr("Choose a function.");
    const auto reason = unavailable(descriptor_);
    if (!reason.isEmpty()) return reason;
    for (auto *number : initialNumbers_.keys()) {
        if (!number->isHidden() && !number->parentWidget()->isHidden() && !number->hasAcceptableInput()) {
            return tr("Enter a valid value for %1.").arg(number->accessibleName());
        }
    }
    for (auto it = pickers_.cbegin(); it != pickers_.cend(); ++it) {
        const auto *picker = it.value();
        const int index = picker->currentIndex();
        if (index < 0 || (index == 0 && it.key() != "region") || picker->currentText() != picker->itemText(index) ||
                picker->itemData(index, Qt::UserRole + 1).toBool()) {
            return tr("Choose a valid %1 reference.").arg(it.key());
        }
    }
    if ((influence_ || (comparison_ && comparison_->currentData() == QStringLiteral("between"))) &&
            low_ && high_ && readNumber(low_) > readNumber(high_)) return tr("The upper value must be at least the lower value.");
    return {};
}

void ConditionItemDialog::changed() {
    const auto problem = error();
    const auto next = value();
    if (!lastPreview_.isEmpty() && (next.value("function") != lastPreview_.value("function") ||
            next.value("args") != lastPreview_.value("args"))) {
        probe_ = std::numeric_limits<double>::quiet_NaN();
    }
    if (influenceCurve_) influenceCurve_->setResponse(problem.isEmpty() ? next : QJsonObject{}, unitFor(descriptor_), probe_);
    ok_->setEnabled(problem.isEmpty());
    summary_->setText(problem.isEmpty() ? summaryFor(next, {descriptor_}, influence_) :
            problem + (hasPreview_ ? tr(" The previous valid preview is still visible.") : QString{}));
    if (problem.isEmpty() && !loading_ && edited && next != lastPreview_) {
        hasPreview_ = true;
        lastPreview_ = next;
        edited(next);
    }
}

void ConditionItemDialog::setProbeValue(double raw) {
    probe_ = raw;
    if (influenceCurve_) {
        influenceCurve_->setResponse(error().isEmpty() ? value() : QJsonObject{}, unitFor(descriptor_), probe_);
    }
}

bool ConditionItemDialog::apply() {
    if (!error().isEmpty()) {
        raise();
        search_->setFocus(Qt::OtherFocusReason);
        return false;
    }
    const auto next = value();
    const QScopedValueRollback guard(applying_, true);
    if (acceptedItem && (initial_.isEmpty() || baseline_ != next)) acceptedItem(next);
    accept();
    return true;
}

RegionRuleControls::RegionRuleControls(QWidget *parent, bool objects) : QWidget(parent), objects_(objects) {
    auto *layout = new QVBoxLayout(this);
    layout->setContentsMargins(0, 0, 0, 0);
    layout->setSpacing(4);

    auto *distribution = new QFormLayout;
    distribution->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    layout->addLayout(distribution);
    distribution_ = new QComboBox(this);
    distribution_->setObjectName("regionRuleDistribution");
    distribution_->setToolTip(tr("Legacy uses the original Clustering control. Uniform adds no modulation. Patches use a field measured in world metres."));
    distribution_->addItem(tr("Legacy"), QStringLiteral(""));
    distribution_->addItem(tr("Uniform"), QStringLiteral("uniform"));
    distribution_->addItem(tr("Patches"), QStringLiteral("patches"));
    distribution->addRow(tr("Distribution"), distribution_);
    patches_ = new QWidget(this);
    auto *patchFields = new QFormLayout(patches_);
    patchFields->setContentsMargins(0, 0, 0, 0);
    patchFields->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    layout->addWidget(patches_);
    auto *sizeLabel = new QLabel(tr("Patch Size"), patches_);
    scale_ = numberBox(patches_, "regionRulePatchSize", sizeLabel->text(), "m",
            tr("Characteristic scale of the patches in world metres."), {0.1, 4096.0, 0.1}, 18.0);
    patchFields->addRow(sizeLabel, authoringSlider(scale_, patches_, {0.1, 4096.0, 0.1, 100, AuthoringSliderRange::Scale::Logarithmic}));
    strength_ = numberBox(patches_, "regionRulePatchStrength", tr("Aggregation"), "%",
            tr("How strongly patches modulate coverage or placement. Zero leaves the distribution uniform."), {0, 100, 1}, 100);
    patchFields->addRow(tr("Aggregation"), numberSlider(strength_, patches_, {0, 100, 1}));
    irregularity_ = numberBox(patches_, "regionRulePatchIrregularity", tr("Irregularity"), "%",
            tr("How far the patch outline is distorted. Zero uses the unwarped field."), {0, 100, 1}, 50);
    patchFields->addRow(tr("Irregularity"), numberSlider(irregularity_, patches_, {0, 100, 1}));
    connect(distribution_, &QComboBox::currentIndexChanged, this, &RegionRuleControls::editDistribution);
    for (auto *input : {scale_, strength_, irregularity_}) {
        input->setKeyboardTracking(false);
        connect(input, &QDoubleSpinBox::valueChanged, this, &RegionRuleControls::editDistribution);
    }

    const auto section = [this, layout](bool influence, QTreeWidget *&tree, QToolButton *&heading, QToolButton *&add) {
        const auto title = influence ? tr("Influences") : tr("Additional Conditions");
        const auto tip = influence ? tr("Shape the relative weight using a gradual response to a sampled function.") :
                                      tr("Add conditions to the existing slope, height and surface controls.");
        tree = new QTreeWidget(this);
        tree->setObjectName(influence ? "regionInfluences" : "regionConditions");
        tree->setAccessibleName(title);
        tree->setHeaderHidden(true);
        tree->setUniformRowHeights(true);
        tree->setIndentation(14);
        tree->setMaximumHeight(132);
        tree->setMinimumHeight(40);
        tree->setContextMenuPolicy(Qt::CustomContextMenu);
        tree->setExpandsOnDoubleClick(false);
        auto *bar = new QHBoxLayout;
        heading = authoringSection(tree, influence ? "regionInfluenceSection" : "regionConditionSection", title, tip);
        heading->setMinimumWidth(100);
        bar->addWidget(heading);
        bar->addStretch();
        add = new QToolButton(this);
        add->setObjectName(influence ? "regionAddInfluence" : "regionAddCondition");
        add->setText("+");
        add->setAccessibleName(influence ? tr("Add Influence") : tr("Add Condition"));
        add->setToolTip(add->accessibleName());
        bar->addWidget(add);
        layout->addLayout(bar);
        layout->addWidget(tree);
        auto *treeWidget = tree;
        auto *sectionToggle = heading;
        connect(add, &QToolButton::clicked, this, [this, treeWidget, sectionToggle, influence] {
            sectionToggle->setChecked(true);
            const auto entries = rule_.value(influence ? influencesKey : conditionsKey).toArray();
            auto path = pathOf(treeWidget->currentItem());
            const auto item = atPath(entries, path);
            if (!influence && item.contains("group") && path.size() < maxDepth) {
                path.append(item.value("items").toArray().size());
            } else {
                path = {int(entries.size())};
            }
            editItem(influence, path, true);
        });
        connect(tree, &QTreeWidget::customContextMenuRequested, this, [this, treeWidget, influence](const QPoint &point) {
            showMenu(treeWidget, point, influence);
        });
        connect(tree, &QTreeWidget::itemActivated, this, [this, influence](QTreeWidgetItem *item, int) {
            editItem(influence, pathOf(item), false);
        });
        connect(tree, &QTreeWidget::currentItemChanged, this, [this, influence](QTreeWidgetItem *item) {
            if (item && previewChanged) {
                const auto entries = rule_.value(influence ? influencesKey : conditionsKey).toArray();
                const int term = diagnosticIndex(influence, pathOf(item), entries);
                if (term >= 0) previewChanged({}, {}, term);
            }
        });
    };
    section(false, conditions_, conditionSection_, addCondition_);
    section(true, influences_, influenceSection_, addInfluence_);
    refreshTrees();
    refreshDistribution();
}

void RegionRuleControls::setCatalog(const QJsonArray &catalog) {
    if (catalog_ == catalog) return;
    cancelEdit();
    catalog_ = catalog;
    refreshTrees();
}

void RegionRuleControls::setTextureSets(const QJsonArray &textures) {
    textures_ = textures;
}

void RegionRuleControls::setRegions(const QJsonArray &regions) {
    regions_ = regions;
}

void RegionRuleControls::setProbeValue(double raw) {
    if (dialog_) dialog_->setProbeValue(raw);
}

void RegionRuleControls::setRule(const QJsonObject &rule, const QJsonArray &rules, int index, const QString &region) {
    const bool sameSelection = region == regionId_ && index == ruleIndex_;
    if (rule == rule_ && rules == rows_ && sameSelection) return;
    if (dialog_ && !dialog_->applying()) cancelEdit();
    const bool refreshItems = !sameSelection || rule.value(conditionsKey) != rule_.value(conditionsKey) ||
            rule.value(influencesKey) != rule_.value(influencesKey);
    const bool refreshPattern = !sameSelection || rule.value("distribution") != rule_.value("distribution");
    rows_ = rules;
    rule_ = rule;
    regionId_ = region;
    ruleIndex_ = index;
    if (!sameSelection) {
        const QSignalBlocker first(conditions_);
        const QSignalBlocker second(influences_);
        conditions_->setCurrentItem(nullptr);
        influences_->setCurrentItem(nullptr);
    }
    if (refreshItems) refreshTrees();
    if (refreshPattern) refreshDistribution();
}

bool RegionRuleControls::acceptEdit() {
    return !dialog_ || dialog_->apply();
}

void RegionRuleControls::cancelEdit() {
    if (dialog_) dialog_->reject();
}

void RegionRuleControls::hideEvent(QHideEvent *event) {
    // The preview draft belongs to this rule and tab. A hidden tab cannot
    // continue supplying edits to the newly selected rule.
    cancelEdit();
    QWidget::hideEvent(event);
}

void RegionRuleControls::refreshTrees() {
    const auto populate = [this](QTreeWidget *tree, const QJsonArray &entries, bool influence) {
        const QSignalBlocker block(tree);
        const auto previous = pathOf(tree->currentItem());
        tree->clear();
        const auto add = [&](const auto &add, QTreeWidgetItem *parent, const QJsonArray &items, QVariantList path) -> void {
            if (path.size() >= maxDepth) return;
            for (int i = 0; i < items.size(); ++i) {
                const auto entry = items.at(i).toObject();
                auto *child = new QTreeWidgetItem(parent);
                auto at = path;
                at.append(i);
                child->setData(0, pathRole, at);
                const auto summary = summaryFor(entry, catalog_, influence);
                child->setText(0, summary);
                child->setToolTip(0, summary);
                if (pathOf(child) == previous) tree->setCurrentItem(child);
                add(add, child, entry.value("items").toArray(), at);
            }
        };
        add(add, tree->invisibleRootItem(), entries, {});
        tree->expandAll();
    };

    const auto conditions = rule_.value(conditionsKey).toArray();
    const auto influences = rule_.value(influencesKey).toArray();
    populate(conditions_, conditions, false);
    populate(influences_, influences, true);
    conditionSection_->setText(tr("Additional Conditions (%1)").arg(itemCount(conditions)));
    conditionSection_->setAccessibleName(conditionSection_->text());
    influenceSection_->setText(tr("Influences (%1)").arg(influences.size()));
    influenceSection_->setAccessibleName(influenceSection_->text());
    const bool canEdit = ruleIndex_ >= 0 && !catalog_.isEmpty();
    addCondition_->setEnabled(canEdit && itemCount(conditions) < maxItems);
    addInfluence_->setEnabled(canEdit && influences.size() < maxItems);
    if (!canEdit) {
        addCondition_->setToolTip(tr("The engine catalog is unavailable. Existing conditions are preserved."));
        addInfluence_->setToolTip(tr("The engine catalog is unavailable. Existing influences are preserved."));
    } else {
        addCondition_->setToolTip(addCondition_->accessibleName());
        addInfluence_->setToolTip(addInfluence_->accessibleName());
    }
}

void RegionRuleControls::showMenu(QTreeWidget *tree, const QPoint &point, bool influence) {
    auto *item = tree->itemAt(point);
    if (!item) return;
    tree->setCurrentItem(item);
    const auto path = pathOf(item);
    const auto field = influence ? influencesKey : conditionsKey;
    const auto entries = rule_.value(field).toArray();
    const auto entry = atPath(entries, path);
    if (entry.isEmpty()) return;
    const bool group = entry.contains("group");
    const int count = itemCount(entries);
    QMenu menu(this);
    QAction *editChoice = nullptr;
    if (!group) {
        editChoice = menu.addAction(tr("Edit…"));
        editChoice->setEnabled(!catalog_.isEmpty());
    }
    QAction *duplicate = menu.addAction(tr("Duplicate"));
    duplicate->setEnabled(count + 1 + itemCount(entry.value("items").toArray()) <= maxItems);
    auto *toggle = menu.addAction(entry.value("enabled").toBool(true) ? tr("Disable") : tr("Enable"));
    QAction *negate = nullptr;
    QAction *all = nullptr;
    QAction *any = nullptr;
    QAction *add = nullptr;
    if (!influence) {
        negate = menu.addAction(entry.value("not").toBool() ? tr("Remove Negation") : tr("Negate"));
        menu.addSeparator();
        all = menu.addAction(group ? tr("Match All") : tr("Group as All"));
        any = menu.addAction(group ? tr("Match Any") : tr("Group as Any"));
        all->setEnabled(group ? entry.value("group") != QStringLiteral("all") : path.size() < maxDepth && count < maxItems);
        any->setEnabled(group ? entry.value("group") != QStringLiteral("any") : path.size() < maxDepth && count < maxItems);
        if (group) {
            add = menu.addAction(tr("Add Condition to Group…"));
            add->setEnabled(path.size() < maxDepth && count < maxItems && !catalog_.isEmpty());
        }
    }
    menu.addSeparator();
    auto *remove = menu.addAction(tr("Remove"));
    const auto before = rule_;
    auto *choice = menu.exec(tree->viewport()->mapToGlobal(point));
    if (!choice || before != rule_) return;
    if (choice == editChoice) {
        editItem(influence, path, false);
        return;
    }
    if (choice == all || choice == any) {
        changeGroup(tree, path, choice == all ? "all" : "any", !group);
        return;
    }
    if (choice == add) {
        auto child = path;
        child.append(entry.value("items").toArray().size());
        editItem(false, child, true);
        return;
    }
    auto next = entries;
    if (choice == duplicate) {
        auto adjacent = path;
        ++adjacent.last();
        next = withItem(next, adjacent, entry, true);
    } else if (choice == toggle || choice == negate) {
        auto updated = entry;
        const QString key = choice == toggle ? "enabled" : "not";
        updated.insert(key, !entry.value(key).toBool(choice == toggle));
        next = withItem(next, path, updated);
    } else if (choice == remove) {
        // Removing the final entry removes any empty enclosing group.
        auto target = path;
        while (target.size() > 1) {
            auto parent = target;
            parent.removeLast();
            if (atPath(next, parent).value("items").toArray().size() > 1) break;
            target = parent;
        }
        next = withItem(next, target, {});
    }
    commit(field, next);
}

void RegionRuleControls::changeGroup(QTreeWidget *tree, const QList<int> &path, const QString &group, bool insert) {
    const auto entries = rule_.value(conditionsKey).toArray();
    const auto previous = atPath(entries, path);
    if (previous.isEmpty()) return;
    auto item = insert ? QJsonObject{{"items", QJsonArray{previous}}, {"enabled", true}, {"not", false}} : previous;
    item.insert("group", group);
    commit(conditionsKey, withItem(entries, path, item));
    tree->expandAll();
}

int RegionRuleControls::diagnosticIndex(bool influence, const QList<int> &path, const QJsonArray &entries) const {
    int index = 0;
    int match = -1;
    const auto visit = [&](const auto &visit, const QJsonArray &items, QList<int> parent, bool matchPath) -> void {
        for (int i = 0; i < items.size() && match < 0; ++i) {
            const auto item = items.at(i).toObject();
            if (!item.value("enabled").toBool(true)) continue;
            auto at = parent;
            at.append(i);
            if (item.contains("group")) {
                visit(visit, item.value("items").toArray(), at, matchPath);
            } else {
                if (matchPath && at == path) match = index;
                ++index;
            }
        }
    };
    visit(visit, influence ? rule_.value(conditionsKey).toArray() : entries, {}, !influence);
    if (influence) visit(visit, entries, {}, true);
    return match;
}

void RegionRuleControls::editItem(bool influence, const QList<int> &path, bool insert) {
    if (dialog_) {
        dialog_->raise();
        dialog_->activateWindow();
        return;
    }
    if (path.isEmpty() || catalog_.isEmpty() || ruleIndex_ < 0) return;
    const auto key = influence ? influencesKey : conditionsKey;
    const auto entries = rule_.value(key).toArray();
    const auto original = insert ? QJsonObject{} : atPath(entries, path);
    if (original.contains("group") || (!insert && original.isEmpty()) ||
            (insert && itemCount(entries) >= maxItems)) return;

    QJsonArray sources;
    QHash<QString, int> legacySources;
    if (objects_) {
        // Generation walks each parent and its descendants before the next
        // root. Only earlier sources can be sampled. Display follows authoring order.
        QList<QList<int>> children(rows_.size() + 1);
        for (int i = 0; i < rows_.size(); ++i) {
            const auto parent = rows_.at(i).toObject().value("parent").toInt(-1);
            if (parent >= -1 && parent < i) children[parent + 1].append(i);
        }
        const auto collect = [&](const auto &collect, int parent) -> bool {
            for (const int i : children.at(parent + 1)) {
                if (i == ruleIndex_) return true;
                const auto row = rows_.at(i).toObject();
                auto id = row.value("rule_id").toString();
                if (id.isEmpty()) {
                    // This ID becomes persistent only when the author accepts
                    // an item referencing the source. It is also used during preview.
                    id = QUuid::createUuid().toString(QUuid::WithoutBraces);
                    legacySources.insert(id, i);
                }
                sources.append(QJsonObject{{"id", id},
                        {"name", tr("%1 · %2").arg(i + 1).arg(QFileInfo(row.value("asset").toString()).completeBaseName())}});
                if (collect(collect, i)) return true;
            }
            return false;
        };
        collect(collect, -1);
    }
    const bool child = objects_ && rule_.value("parent").toInt(-1) >= 0;
    auto *editor = new ConditionItemDialog(this, original, catalog_, textures_, regions_, sources, influence, objects_, child);
    dialog_ = editor;
    if (previewOpened) previewOpened(editor->previewMode, editor->previewStatus);
    const auto resolvedRows = [this, key, legacySources](const QJsonObject &item, const QJsonArray &next) {
        const auto sourceId = item.value("args").toObject().value("source").toString();
        const int from = legacySources.value(sourceId, -1);
        if (from < 0) return QJsonArray{};
        auto rows = rows_;
        auto source = rows.at(from).toObject();
        source.insert("rule_id", sourceId);
        rows.replace(from, source);
        auto target = rows.at(ruleIndex_).toObject();
        target.insert(key, next);
        rows.replace(ruleIndex_, target);
        return rows;
    };
    editor->acceptedItem = [this, entries, path, insert, key, resolvedRows](const QJsonObject &item) {
        const auto next = withItem(entries, path, item, insert);
        const auto resolved = resolvedRows(item, next);
        if (resolved.isEmpty()) {
            commit(key, next);
        } else {
            rule_ = resolved.at(ruleIndex_).toObject();
            refreshTrees();
            if (changed) changed("objects", resolved);
        }
    };
    editor->edited = [this, entries, path, insert, key, influence, resolvedRows](const QJsonObject &item) {
        const auto next = withItem(entries, path, item, insert);
        if (!previewChanged) return;
        const auto resolved = resolvedRows(item, next);
        const int term = diagnosticIndex(influence, path, next);
        if (resolved.isEmpty()) previewChanged(key, next, term);
        else previewChanged("objects", resolved, term);
    };
    editor->saveAllRequested = [this] { if (saveAllRequested) saveAllRequested(); };
    connect(editor, &QDialog::finished, this, [this, key, editor](int) {
        if (dialog_ == editor) dialog_.clear();
        if (previewChanged) previewChanged(key, QJsonValue(QJsonValue::Undefined), -1);
    });
    editor->show();
    if (!insert && previewOpened && !original.isEmpty()) editor->edited(original);
}

void RegionRuleControls::commit(const QString &field, const QJsonValue &value) {
    if (value.isUndefined()) {
        if (!rule_.contains(field)) return;
        rule_.remove(field);
    } else {
        if (rule_.value(field) == value) return;
        rule_.insert(field, value);
    }
    if (field == conditionsKey || field == influencesKey) refreshTrees();
    if (changed) changed(field, value);
}

void RegionRuleControls::editDistribution() {
    if (loading_ || ruleIndex_ < 0) return;
    const auto mode = distribution_->currentData().toString();
    patches_->setVisible(mode == "patches");
    const auto field = QStringLiteral("distribution");
    if (mode.isEmpty()) {
        commit(field, QJsonValue(QJsonValue::Undefined));
    } else {
        auto distribution = rule_.value(field).toObject();
        distribution.insert("mode", mode);
        if (mode == "patches") {
            distribution.insert("scale", scale_->value());
            distribution.insert("strength", strength_->value() * 0.01);
            distribution.insert("irregularity", irregularity_->value() * 0.01);
        }
        commit(field, distribution);
    }
    if (previewChanged) previewChanged({}, {}, -2);
}

void RegionRuleControls::refreshDistribution() {
    const QScopedValueRollback guard(loading_, true);
    const auto distribution = rule_.value("distribution").toObject();
    const auto mode = distribution.value("mode").toString();
    distribution_->setCurrentIndex(qMax(0, distribution_->findData(mode)));
    scale_->setValue(distribution.value("scale").toDouble(18.0));
    strength_->setValue(distribution.value("strength").toDouble(1.0) * 100.0);
    irregularity_->setValue(distribution.value("irregularity").toDouble(0.5) * 100.0);
    patches_->setVisible(mode == "patches");
}

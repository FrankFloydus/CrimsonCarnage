#include "RecordTableModel.h"

#include "Appearance.h"

#include <QCoreApplication>
#include <QDrag>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QLocale>
#include <QMimeData>

#include <algorithm>
#include <utility>

namespace {

struct MetadataValue {
    QString text;
    QJsonValue sortNumber;
    QString tooltip = {};
};

QVector<MetadataValue> metadataValues(const QString &type, const QJsonObject &metadata, const QString &path) {
    const QString empty = QStringLiteral("—");
    const auto text = [](const char *name) { return QCoreApplication::translate("ObjectWindow", name); };
    const auto choice = [&](const char *key, const QStringList &labels) {
        return labels.value(metadata.value(QString::fromLatin1(key)).toInt(-1), empty);
    };
    const auto number = [&](const char *key, const QString &unit, int decimals) {
        const QJsonValue value = metadata.value(QString::fromLatin1(key));
        return MetadataValue {value.isDouble() ? QLocale::c().toString(value.toDouble(), 'f', decimals) + unit : empty, value};
    };
    const auto reference = [&](const char *key) {
        const QString value = metadata.value(QString::fromLatin1(key)).toString();
        return MetadataValue {value.isEmpty() ? empty : value, {}};
    };

    if (type == QStringLiteral("Environment")) {
        return {reference("climate"), reference("start_weather"), number("uses", {}, 0)};
    }
    if (type == QStringLiteral("Climate")) {
        QString schedule = choice("schedule", {text("Real Seconds"), text("Simulated Hour"), text("Simulated Day")});
        if (metadata.value(QStringLiteral("automatic_weather_enabled")) == QJsonValue(false)) {
            schedule = text("Manual");
        }
        const QJsonValue forecast = metadata.value(QStringLiteral("monthly_forecast_enabled"));
        return {{schedule, {}}, {forecast.isBool() ? (forecast.toBool() ? text("Monthly") : text("Seasonal")) : empty, {}},
                number("weather_count", {}, 0)};
    }
    if (type == QStringLiteral("Weather")) {
        const QJsonValue modules = metadata.value(QStringLiteral("modules"));
        QStringList names;
        for (const QJsonValue &module : modules.toArray()) {
            names.append(module.toString());
        }
        const QJsonValue thunder = metadata.value(QStringLiteral("thunder"));
        return {{modules.isArray() ? (names.isEmpty() ? text("None") : names.join(QStringLiteral(", "))) : empty, {}},
                number("temperature_offset", QStringLiteral(" °C"), 1),
                {thunder.isBool() ? (thunder.toBool() ? text("Assigned") : text("Rig default")) : empty, {}}};
    }
    if (type == QStringLiteral("Sound Descriptor")) {
        return {{choice("playback_mode", {text("Random, avoid repeats"), text("Random"), text("Sequential")}), {}}, number("clip_count", {}, 0)};
    }
    if (type == QStringLiteral("Sound Clip")) {
        const QString format = metadata.value(QStringLiteral("format")).toString(QFileInfo(path).suffix().toUpper());
        const QString source = metadata.value(QStringLiteral("source")).toString(empty);
        const QString sourcePath = metadata.value(QStringLiteral("source_path")).toString();
        return {{format, {}}, number("duration_seconds", QStringLiteral(" s"), 1), {source, {}, sourcePath}};
    }
    if (type == QStringLiteral("World Sound Descriptor")) {
        return {reference("bus"), {metadata.value(QStringLiteral("loop")).toBool() ? text("Loop") : text("One shot"), {}},
                number("gain_db", QStringLiteral(" dB"), 1)};
    }
    if (type == QStringLiteral("Music Type")) {
        return {number("track_count", {}, 0), number("priority", {}, 0), number("fade_seconds", QStringLiteral(" s"), 1)};
    }
    if (type == QStringLiteral("Reverb Profile")) {
        return {number("room_size", {}, 2), number("predelay_msec", QStringLiteral(" ms"), 0), number("wet", {}, 2)};
    }
    if (type == QStringLiteral("Acoustic Space")) {
        return {reference("reverb"), reference("ambience")};
    }
    if (type == QStringLiteral("Vegetation") || type == QStringLiteral("Static")) {
        return {reference("family"), reference("asset_kind")};
    }
    if (type == QStringLiteral("Image") || type == QStringLiteral("Texture") ||
            type == QStringLiteral("Texture Set") || type == QStringLiteral("Material")) {
        return {reference("resource_type"), reference("format")};
    }
    if (type == QStringLiteral("Weather Sound Layer")) {
        return {{choice("driver", {text("Always"), text("Wind"), text("Rain"), text("Snow"), text("Dust")}), {}},
                reference("sound"), number("covered_gain_db", QStringLiteral(" dB"), 1)};
    }
    return {};
}

} // namespace

QString RecordTableModel::vegetationIconKey(const QString &categoryId) {
    if (categoryId == QStringLiteral("flora")) {
        return QStringLiteral("Flora");
    }
    if (categoryId == QStringLiteral("grass")) {
        return QStringLiteral("Grass");
    }
    if (categoryId == QStringLiteral("tree")) {
        return QStringLiteral("Tree");
    }
    return QStringLiteral("Plant");
}

RecordTableModel::RecordTableModel(QObject *parent) : QAbstractTableModel(parent) {}

void RecordTableModel::setColumns(const QVector<Column> &columns, bool previews) {
    beginResetModel();
    columns_ = columns;
    previews_ = previews;
    rows_.clear();
    endResetModel();
}

void RecordTableModel::setRecords(const QVector<Record> &records, QVector<int> rows, int column, Qt::SortOrder order) {
    beginResetModel();
    records_ = records;
    rows_ = std::move(rows);
    sortedColumn_ = -1;
    orderRows(column, order);
    endResetModel();
}

bool RecordTableModel::matches(const Record &record, const QString &filter) {
    if (filter.isEmpty() || record.name.contains(filter, Qt::CaseInsensitive) || record.path.contains(filter, Qt::CaseInsensitive)) {
        return true;
    }
    if (record.type == QStringLiteral("Texture") || record.type == QStringLiteral("Image") ||
            record.type == QStringLiteral("Texture Set") || record.type == QStringLiteral("Material")) {
        return record.metadata.value(QStringLiteral("resource_type")).toString().contains(filter, Qt::CaseInsensitive)
                || record.metadata.value(QStringLiteral("format")).toString().contains(filter, Qt::CaseInsensitive);
    }
    const auto values = metadataValues(record.type, record.metadata, record.path);
    return std::any_of(values.cbegin(), values.cend(), [&filter](const MetadataValue &value) {
        return value.text.contains(filter, Qt::CaseInsensitive);
    });
}

const RecordTableModel::Record *RecordTableModel::record(int row) const {
    return row >= 0 && row < rows_.size() ? &records_.at(rows_.at(row)) : nullptr;
}

QModelIndex RecordTableModel::findPath(const QString &path) const {
    for (int row = 0; row < rows_.size(); ++row) {
        if (record(row)->path == path) {
            return index(row, 0);
        }
    }
    return {};
}

int RecordTableModel::rowCount(const QModelIndex &parent) const {
    return parent.isValid() ? 0 : static_cast<int>(rows_.size());
}

int RecordTableModel::columnCount(const QModelIndex &parent) const {
    return parent.isValid() ? 0 : static_cast<int>(columns_.size());
}

QVariant RecordTableModel::headerData(int section, Qt::Orientation orientation, int role) const {
    if (orientation == Qt::Horizontal && section >= 0 && section < columns_.size()) {
        const auto &column = columns_.at(section);
        switch (role) {
        case Qt::DisplayRole: return column.label;
        case Qt::ToolTipRole: return column.tooltip;
        case Qt::InitialSortOrderRole: return column.numeric ? Qt::DescendingOrder : Qt::AscendingOrder;
        }
    }
    return QAbstractTableModel::headerData(section, orientation, role);
}

QVariant RecordTableModel::data(const QModelIndex &index, int role) const {
    const auto *item = record(index.row());
    if (!item || index.column() < 0 || index.column() >= columns_.size()) {
        return {};
    }
    if (role == SourceRole) return rows_.at(index.row());
    if (role == PathRole) return item->path;
    if (role == TypeRole) return item->type;
    if (index.column() == 0) {
        switch (role) {
        case Qt::DisplayRole: return item->name;
        case Qt::ToolTipRole:
            return item->type == QStringLiteral("Vegetation") || item->type == QStringLiteral("Static")
                ? tr("%1\nDrag onto the terrain to place a reference.").arg(item->path) : item->path;
        case Qt::DecorationRole:
            return Appearance::recordIcon(item->type == QStringLiteral("Vegetation")
                ? vegetationIconKey(item->metadata.value(QStringLiteral("object_category")).toString()) : item->type);
        }
        return {};
    }
    if (previews_ && index.column() == PreviewColumn) {
        if (role == Qt::ToolTipRole || role == Qt::AccessibleTextRole) {
            return tr("Open a larger preview of %1.").arg(item->name);
        }
        return {};
    }
    if (role == Qt::TextAlignmentRole && columns_.at(index.column()).numeric) {
        return int(Qt::AlignRight | Qt::AlignVCenter);
    }
    if (role != Qt::DisplayRole && role != Qt::ToolTipRole) {
        return {};
    }
    const auto value = metadataValues(item->type, item->metadata, item->path).value(index.column() - (previews_ ? 2 : 1));
    return role == Qt::ToolTipRole && !value.tooltip.isEmpty() ? value.tooltip : value.text;
}

Qt::ItemFlags RecordTableModel::flags(const QModelIndex &index) const {
    return index.isValid() ? Qt::ItemIsSelectable | Qt::ItemIsEnabled | Qt::ItemIsDragEnabled : Qt::NoItemFlags;
}

QStringList RecordTableModel::mimeTypes() const {
    return {QStringLiteral("text/plain"), QStringLiteral("application/x-dread-resource-paths"),
            QStringLiteral("application/x-dread-origin-asset")};
}

QMimeData *RecordTableModel::mimeData(const QModelIndexList &indexes) const {
    const auto *item = indexes.isEmpty() ? nullptr : record(indexes.first().row());
    if (!item) {
        return nullptr;
    }
    auto *data = new QMimeData;
    data->setText(item->path);
    data->setData(QStringLiteral("application/x-dread-resource-paths"), item->path.toUtf8());
    const QJsonObject asset{{"type", item->type}, {"path", item->path}, {"name", item->name}};
    data->setData(QStringLiteral("application/x-dread-origin-asset"), QJsonDocument(asset).toJson(QJsonDocument::Compact));
    return data;
}

QDrag *RecordTableModel::createDrag(QObject *source, const QModelIndex &index) const {
    auto *data = mimeData({index});
    if (!data) {
        return nullptr;
    }
    auto *drag = new QDrag(source);
    drag->setMimeData(data);
    // The render window shows the actual placement. Suppress Qt's default
    // selected-row bitmap and the text the shell would infer from the MIME.
    QPixmap empty(1, 1);
    empty.fill(Qt::transparent);
    drag->setPixmap(empty);
    drag->setHotSpot(QPoint(0, 0));
    return drag;
}

void RecordTableModel::orderRows(int column, Qt::SortOrder order) {
    if (column < 0 || column >= columns_.size() || rows_.size() < 2) {
        return;
    }
    if (column == sortedColumn_) {
        if (order != sortedOrder_) {
            std::reverse(rows_.begin(), rows_.end());
            sortedOrder_ = order;
        }
        return;
    }
    sortedColumn_ = column;
    sortedOrder_ = order;
    const int field = column - (previews_ ? 2 : 1);
    // Fold names and format metadata once per row. Keep the comparison
    // loop independent of presentation and of JSON object lookups.
    const bool numeric = columns_.at(column).numeric;
    QVector<double> numbers;
    QVector<QString> text;
    if (numeric) {
        numbers.resize(records_.size());
    } else {
        text.resize(records_.size());
    }
    for (int index : std::as_const(rows_)) {
        const auto &item = records_.at(index);
        if (field < 0) {
            text[index] = item.name.toCaseFolded();
        } else {
            const auto key = metadataValues(item.type, item.metadata, item.path).value(field);
            if (numeric) {
                numbers[index] = key.sortNumber.toDouble(-1.0e12);
            } else {
                text[index] = key.text.toCaseFolded();
            }
        }
    }
    std::sort(rows_.begin(), rows_.end(), [&](int a, int b) {
        if (order == Qt::DescendingOrder) {
            std::swap(a, b);
        }
        if (numeric) {
            return numbers.at(a) == numbers.at(b) ? a < b : numbers.at(a) < numbers.at(b);
        }
        const int cmp = text.at(a).compare(text.at(b));
        return cmp == 0 ? a < b : cmp < 0;
    });
}

void RecordTableModel::sort(int column, Qt::SortOrder order) {
    if (rows_.size() < 2 || column < 0 || column >= columns_.size()) {
        return;
    }
    emit layoutAboutToBeChanged({}, VerticalSortHint);
    const auto previous = persistentIndexList();
    QVector<int> identities;
    for (const auto &index : previous) {
        identities.append(rows_.at(index.row()));
    }
    orderRows(column, order);
    if (!previous.isEmpty()) {
        QVector<int> inverse(records_.size());
        for (int row = 0; row < rows_.size(); ++row) {
            inverse[rows_.at(row)] = row;
        }
        QModelIndexList updated;
        for (int i = 0; i < previous.size(); ++i) {
            updated.append(index(inverse.at(identities.at(i)), previous.at(i).column()));
        }
        changePersistentIndexList(previous, updated);
    }
    emit layoutChanged({}, VerticalSortHint);
}

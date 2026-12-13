#pragma once

#include <QHeaderView>
#include <QKeyEvent>
#include <QPainter>
#include <QScrollArea>
#include <QSettings>
#include <QStyleOptionToolButton>
#include <QToolButton>

// Keep native button input and accessibility, but draw a disclosure instead
// of a style-specific filled arrow and a persistent pressed-button background.
class AuthoringSectionButton final : public QToolButton {
public:
    AuthoringSectionButton(QWidget *parent, const QString &title, const QString &tip) : QToolButton(parent) {
        setText(title);
        setAccessibleName(title);
        setToolTip(tip);
        setAutoRaise(true);
        setCheckable(true);
        setFocusPolicy(Qt::StrongFocus);
    }

    QSize sizeHint() const override {
        return {fontMetrics().horizontalAdvance(text()) + 28, qMax(22, fontMetrics().height() + 6)};
    }

protected:
    void keyPressEvent(QKeyEvent *event) override {
        if (event->modifiers() == Qt::NoModifier && (event->key() == Qt::Key_Left || event->key() == Qt::Key_Right)) {
            setChecked((event->key() == Qt::Key_Right) != isRightToLeft());
            event->accept();
            return;
        }
        QToolButton::keyPressEvent(event);
    }

    void paintEvent(QPaintEvent *) override {
        QStyleOptionToolButton option;
        initStyleOption(&option);
        QPainter painter(this);
        painter.setRenderHint(QPainter::Antialiasing);
        const QColor ink = option.palette.buttonText().color();
        const bool focus = hasFocus() && option.state.testFlag(QStyle::State_KeyboardFocusChange);
        painter.setPen(focus ? QPen(option.palette.highlight(), 1) : QPen(Qt::NoPen));
        if (isEnabled() && (underMouse() || isDown())) {
            QColor tint = ink;
            tint.setAlphaF(isDown() ? 0.13f : 0.07f);
            painter.setBrush(tint);
        }
        painter.drawRoundedRect(QRectF(rect()).adjusted(0.5, 0.5, -0.5, -0.5), 4, 4);

        const QRect label = QStyle::visualRect(layoutDirection(), rect(), rect().adjusted(21, 0, -7, 0));
        painter.setPen(ink);
        painter.drawText(label, Qt::AlignLeading | Qt::AlignVCenter,
                         fontMetrics().elidedText(text(), Qt::ElideRight, label.width()));

        painter.translate(isRightToLeft() ? width() - 10 : 10, height() * 0.5);
        if (!isChecked()) {
            painter.rotate(isRightToLeft() ? 90 : -90);
        }
        painter.setPen(QPen(ink, 1.5, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
        const QPointF chevron[] = {{-4, -2}, {0, 2}, {4, -2}};
        painter.drawPolyline(chevron, 3);
    }
};

// Put the returned button immediately before content in a vertical layout.
// Hiding a section must never reset controls or change their applicability.
inline QToolButton *authoringSection(QWidget *content, const QString &name, const QString &title,
                                     const QString &tip, bool expanded = false) {
    auto *toggle = new AuthoringSectionButton(content->parentWidget(), title, tip);
    toggle->setObjectName(name);
    toggle->setChecked(expanded);
    content->setVisible(expanded);
    QObject::connect(toggle, &QToolButton::toggled, content, &QWidget::setVisible);
    return toggle;
}

inline QScrollArea *authoringScrollArea(QWidget *content) {
    auto *scroll = new QScrollArea(content->parentWidget());
    scroll->setFrameShape(QFrame::NoFrame);
    scroll->setWidgetResizable(true);
    scroll->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    scroll->setWidget(content);
    content->setAutoFillBackground(false);
    return scroll;
}

// Fit a table initially, then preserve the user's column proportions on resize.
// Interactive mode also keeps the last column directly resizable.
inline void authoringColumns(QHeaderView *header, const QList<int> &widths) {
    header->setStretchLastSection(false);
    header->setSectionResizeMode(QHeaderView::Interactive);
    header->setMinimumSectionSize(32);
    header->setSortIndicator(-1, Qt::AscendingOrder);
    for (int i = 0; i < widths.size(); ++i) {
        header->resizeSection(i, widths.at(i));
    }
    QObject::connect(header, &QHeaderView::geometriesChanged, header, [header] {
        const int space = header->viewport()->width();
        if (space == header->property("fittedWidth").toInt() || !header->isVisible() || space < 120 || header->length() <= 0) {
            return;
        }
        header->setProperty("fittedWidth", space);
        int remaining = space;
        int total = header->length();
        for (int i = 0; i < header->count() && total > 0; ++i) {
            const int old = header->sectionSize(i);
            if (old > 0) {
                header->resizeSection(i, qRound(double(remaining) * old / total));
                remaining -= header->sectionSize(i);
                total -= old;
            }
        }
    });
}

inline void saveAuthoringColumns(const QString &name, QHeaderView *header) {
    QSettings settings;
    settings.beginGroup("terrainColumns/v1/" + name);
    settings.setValue("header", header->saveState());
    settings.setValue("count", header->count());
    settings.setValue("width", header->property("fittedWidth"));
}

inline void restoreAuthoringColumns(const QString &name, QHeaderView *header) {
    QSettings settings;
    settings.beginGroup("terrainColumns/v1/" + name);
    if (settings.value("count").toInt() == header->count() && header->restoreState(settings.value("header").toByteArray())) {
        header->setProperty("fittedWidth", settings.value("width"));
    }
}

// Standalone Qt Widgets + Qt Test. Link ImagePreview, ProjectImageReader, Appearance,
// TextureCanvas and ImageInspectorDialog with their Qt meta-objects.
#include "ContentBridge.h"
#include "ImageInspectorDialog.h"
#include "ImagePreview.h"
#include "TextureCanvas.h"

#include <QApplication>
#include <QCheckBox>
#include <QLabel>
#include <QFontDatabase>
#include <QPointer>
#include <QPushButton>
#include <QTemporaryDir>
#include <QWheelEvent>
#include <QToolButton>
#include "Appearance.h"
#include <QtTest/QTest>

#define REQUIRE(c) do { if (!(c)) { qCritical() << "FAIL" << __LINE__ << #c; return 1; } } while (false)

int main(int argc, char **argv) {
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QApplication app(argc, argv);
    Appearance::apply(app);
    if (qEnvironmentVariableIsSet("DREAD_CAPTURE_CHANNELS")) {
        QFontDatabase::addApplicationFont("C:/Windows/Fonts/segoeui.ttf");
        app.setFont(QFont("Segoe UI", 9));
    }
    QTemporaryDir project;
    REQUIRE(project.isValid());
    QImage source(1024, 512, QImage::Format_RGB32);
    for (int x = 0; x < source.width(); ++x) {
        for (int y = 0; y < source.height(); ++y) {
            source.setPixel(x, y, qRgb(x % 256, y % 256, (x + y) % 256));
        }
    }
    REQUIRE(source.save(project.filePath("sand.png")));
    REQUIRE(source.scaled(120, 60).save(project.filePath("rock.png")));
    REQUIRE(!ImagePreview::projectImagePath(project.path(), "res://sand.png").isEmpty());
    REQUIRE(ImagePreview::projectImagePath(project.path(), "res://folder/../sand.png").isEmpty());
    REQUIRE(ImagePreview::projectImagePath(project.path(), project.filePath("sand.png")).isEmpty());

    QWidget panel;
    QPointer<QDialog> window = ImagePreview::openWindow(&panel, "Sand", project.path(), "res://sand.png");
    REQUIRE(window && !window->isModal() && window->isVisible());
    auto *canvas = window->findChild<TextureCanvas *>("imageInspectorCanvas");
    auto *fit = window->findChild<QPushButton *>("imageInspectorFit");
    auto *actual = window->findChild<QPushButton *>("imageInspectorActualSize");
    auto *repeat = window->findChild<QPushButton *>("imageInspectorTiled");
    auto *details = window->findChild<QLabel *>("imageInspectorDimensions");
    auto *status = window->findChild<QLabel *>("imageInspectorStatus");
    REQUIRE(canvas && fit && actual && repeat && details && status);
    REQUIRE(window->findChild<QCheckBox *>("imageChannelG"));
    REQUIRE(QTest::qWaitFor([&] { return fit->isEnabled(); }));
    REQUIRE(canvas->annotatedImage().size() == source.size() && details->text().contains("1024"));
    window->resize(window->minimumSize());
    app.processEvents();
    REQUIRE(window->rect().contains(details->mapTo(window, details->rect().bottomRight())));
    const auto fitted = canvas->zoomPercent();
    actual->click();
    REQUIRE(qFuzzyCompare(canvas->zoomPercent(), 100.0));
    const auto center = canvas->rect().center();
    const auto before = canvas->grab().toImage();
    QTest::mousePress(canvas, Qt::LeftButton, Qt::NoModifier, center);
    QTest::mouseMove(canvas, center + QPoint(40, 15));
    QTest::mouseRelease(canvas, Qt::LeftButton, Qt::NoModifier, center + QPoint(40, 15));
    REQUIRE(!canvas->hasMarks() && before != canvas->grab().toImage());
    QWheelEvent wheel(center, canvas->mapToGlobal(center), {}, {0, 120}, Qt::NoButton,
                      Qt::NoModifier, Qt::NoScrollPhase, false);
    app.sendEvent(canvas, &wheel);
    REQUIRE(canvas->zoomPercent() > 100.0);
    QTest::mouseDClick(canvas, Qt::LeftButton, Qt::NoModifier, center);
    REQUIRE(qFuzzyCompare(fitted, canvas->zoomPercent()));
    repeat->click();
    REQUIRE(canvas->zoomPercent() < fitted);
    repeat->click();
    REQUIRE(qFuzzyCompare(fitted, canvas->zoomPercent()));

    // Change the requested file before the old worker has delivered a result.
    for (int i = 0; i < 4; ++i) {
        REQUIRE(ImagePreview::openWindow(&panel, "Sand", project.path(), "res://sand.png") == window);
    }
    REQUIRE(ImagePreview::openWindow(&panel, "Rock", project.path(), "res://rock.png") == window);
    REQUIRE(QTest::qWaitFor([&] { return canvas->annotatedImage().size() == QSize(120, 60); }));
    REQUIRE(window->windowTitle() == "Rock" && panel.findChildren<QDialog *>("imagePreviewDialog").size() == 1);
    ImagePreview::openWindow(&panel, "Missing", project.path(), "res://missing.png", Qt::red);
    REQUIRE(QTest::qWaitFor([&] { return status->text().contains("missing"); }));
    REQUIRE(!fit->isEnabled() && !repeat->isEnabled() && !actual->isEnabled());
    ImagePreview::openWindow(&panel, "Base", project.path(), {}, Qt::red);
    REQUIRE(fit->isEnabled() && details->text().contains("Base color"));
    ImagePreview::openWindow(&panel, "Pending", project.path(), "res://sand.png");
    window->close();
    QCoreApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
    REQUIRE(window.isNull());

    WorkspacePaths paths{project.path(), {}, {}};
    ImageInspectorDialog inspector(paths, "res://rock.png", "Rock");
    inspector.show();
    auto *use = inspector.findChild<QPushButton *>("imageInspectorUseReference");
    REQUIRE(use && QTest::qWaitFor([&] { return use->isEnabled(); }));
    QString attached;
    QObject::connect(&inspector, &ImageInspectorDialog::useAsReferenceRequested, &inspector,
                     [&attached](const QString &path) { attached = path; });
    use->click();
    REQUIRE(attached == "res://rock.png");

    // The material's UV transform changes projection only. Compare the
    // displayed pattern with its own source, independent of style or theme.
    ImagePreview material(nullptr, ImagePreview::Mode::MaterialMap);
    auto *map = material.findChild<TextureCanvas *>();
    auto *seamless = material.findChild<QCheckBox *>("materialTextureSeamless");
    REQUIRE(map && seamless);
    const auto pattern = source.copy(0, 0, 256, 256);
    map->setFixedSize(256, 256);
    material.setImage(pattern, "PNG");
    material.show();
    app.processEvents();
    map->actualSize();
    const auto frame = [map] {
        const auto rendered = map->grab().toImage();
        return rendered.copy((rendered.width() - 256) / 2, (rendered.height() - 256) / 2, 256, 256);
    };
    const auto original = frame();
    auto *red = material.findChild<QCheckBox *>("imageChannelR");
    auto *green = material.findChild<QCheckBox *>("imageChannelG");
    auto *blue = material.findChild<QCheckBox *>("imageChannelB");
    auto *alpha = material.findChild<QCheckBox *>("imageChannelA");
    auto *reset = material.findChild<QToolButton *>("imageChannelsReset");
    REQUIRE(red && green && blue && alpha && reset && !reset->isEnabled());
    red->click();
    REQUIRE(frame().pixel(17, 92) == qRgb(0, 92, 109));
    blue->click();
    REQUIRE(frame().pixel(17, 92) == qRgb(92, 92, 92));
    REQUIRE(map->annotatedImage() == pattern && qFuzzyCompare(map->zoomPercent(),100.0));
    if (qEnvironmentVariableIsSet("DREAD_CAPTURE_CHANNELS")) {
        const auto prefix = qEnvironmentVariable("DREAD_CAPTURE_CHANNELS") + qEnvironmentVariable("QT_SCALE_FACTOR");
        for (int w : {340, 620}) {
            material.resize(w, 340);
            app.processEvents();
            REQUIRE(material.grab().save(prefix + "-" + QString::number(w) + ".png"));
        }
    }
    reset->click();
    REQUIRE(frame() == original);
    QImage rgba(256,256,QImage::Format_ARGB32);
    rgba.fill(qRgba(17,92,109,64));
    material.setImage(rgba,"PNG");
    map->actualSize();
    QTest::mouseClick(alpha, Qt::LeftButton, Qt::ControlModifier);
    REQUIRE(!red->isChecked() && alpha->isChecked() && frame().pixel(17,92) == qRgb(64,64,64));
    QTest::mouseClick(green, Qt::LeftButton, Qt::ControlModifier);
    REQUIRE(!alpha->isChecked() && frame().pixel(17,92) == qRgb(92,92,92));
    REQUIRE(map->annotatedImage() == rgba);
    QTest::mouseClick(green, Qt::LeftButton, Qt::ControlModifier);
    REQUIRE(!reset->isEnabled());
    material.setImage(pattern, "PNG");
    map->actualSize();
    REQUIRE(original.pixel(17, 92) == pattern.pixel(17, 92));
    material.setUvTransform({2, 1}, {});
    const auto repeated = frame();
    REQUIRE(repeated.pixel(18, 110) == repeated.pixel(146, 110));
    REQUIRE(original.pixel(18, 110) != original.pixel(146, 110));
    material.setUvTransform({-1, 1}, {});
    REQUIRE(frame().pixel(21, 33) == original.pixel(234, 33));
    material.setUvTransform({1, 1}, {0.5, 0});
    REQUIRE(frame().pixel(21, 33) == original.pixel(149, 33));
    material.setUvTransform({0, 1}, {0.5, 0});
    const auto stripe = frame();
    REQUIRE(stripe.pixel(20, 33) == stripe.pixel(120, 33));
    REQUIRE(stripe.pixel(20, 33) != stripe.pixel(20, 44));
    material.setUvTransform({1, 1}, {}, 1.5707963267948966);
    REQUIRE(frame().pixel(21, 33) == original.pixel(33, 234));
    material.setUvTransform({1, 1}, {});
    REQUIRE(frame() == original && map->annotatedImage() == pattern);
    map->fitImage();
    const qreal beforeRepeat = map->zoomPercent();
    seamless->click();
    REQUIRE(map->zoomPercent() < beforeRepeat && map->annotatedImage() == pattern);
    material.setUvTransform({1, 2}, {});
    material.loadImage(project.path(), "res://rock.png");
    REQUIRE(QTest::qWaitFor([&] { return map->annotatedImage().size() == QSize(120, 60); }));
    REQUIRE(seamless->isChecked() && seamless->isEnabled());
    qInfo() << "Image previews passed at scale" << inspector.devicePixelRatioF();
    return 0;
}

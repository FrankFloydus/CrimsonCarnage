#include "TextureAuthoring.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QProcess>
#include <QRegularExpression>
#include <QStandardPaths>

namespace {

QString skillDirectory() {
    const QString relative = QStringLiteral("skills/dark-fantasy-game-art");
    const QString customHome = qEnvironmentVariable("CODEX_HOME");
    if (!customHome.isEmpty()) {
        const QString candidate = QDir(customHome).filePath(relative);
        if (QFileInfo::exists(QDir(candidate).filePath(QStringLiteral("SKILL.md")))) {
            return candidate;
        }
    }
    return QDir(QDir::homePath() + QStringLiteral("/.codex")).filePath(relative);
}

QString skillFilePath() {
    return QDir(skillDirectory()).filePath(QStringLiteral("SKILL.md"));
}

QString artDirection() {
    QFile instructions(skillFilePath());
    if (instructions.open(QIODevice::ReadOnly)) {
        const QString markdown = QString::fromUtf8(instructions.read(65536)).trimmed();
        if (!markdown.isEmpty()) {
            return markdown;
        }
    }
    return QStringLiteral("Use a grounded early-2010s Western dark fantasy RPG art direction. "
                          "Use slightly soft photographic and hand-painted material detail, natural muted color, "
                          "credible weathering, restrained highlights and readable variation at game scale.");
}

QString codeExecutable() {
#ifdef Q_OS_WIN
    const QString native = QStandardPaths::findExecutable(QStringLiteral("Code.exe"));
    if (!native.isEmpty()) {
        return native;
    }
    const QString shim = QStandardPaths::findExecutable(QStringLiteral("code.cmd"));
    if (!shim.isEmpty()) {
        QDir directory(QFileInfo(shim).absolutePath());
        if (directory.cdUp()) {
            const QString executable = directory.filePath(QStringLiteral("Code.exe"));
            if (QFileInfo(executable).isFile()) {
                return executable;
            }
        }
    }
    const QStringList roots{qEnvironmentVariable("LOCALAPPDATA") + QStringLiteral("/Programs"), qEnvironmentVariable("ProgramFiles")};
    for (const QString &root : roots) {
        const QString executable = QDir(root).filePath(QStringLiteral("Microsoft VS Code/Code.exe"));
        if (!root.isEmpty() && QFileInfo(executable).isFile()) {
            return executable;
        }
    }
    return {};
#else
    return QStandardPaths::findExecutable(QStringLiteral("code"));
#endif
}

} // namespace

QString TextureAuthoring::preparePrompt(const QString &brief, bool seamless) {
    const QString tiling = seamless
        ? QStringLiteral("Make a single seamlessly repeatable tile. Left and right edges must meet, as must top and bottom; "
                         "avoid edge bands, repeating focal objects, and baked light direction. Do not depict multiple tiles in one image.")
        : QStringLiteral("Allow a natural non-repeating composition if the brief calls for one.");
    return QStringLiteral("Generate or edit exactly one image for Dread Origin with the built-in image generation tool.\n\n"
                          "User brief\n%1\n\nDread Origin art direction (apply its texture and material guidance)\n%2\n\nTexture presentation\n"
                          "Produce a square, full-bleed, orthographic material albedo at a consistent scale. "
                          "Show just the surface under even diffuse light, without labels, frames, shadows, shiny highlights or perspective. %3\n\n"
                          "Use visual references for material character and design intent. If a reference is marked up, "
                          "treat the colored strokes as instructions and leave those strokes out of the texture. "
                          "Preserve the rest of the approved texture when the brief requests a local revision.")
        .arg(brief.trimmed(), artDirection(), tiling);
}

QStringList TextureAuthoring::styleReferences(const QString &brief) {
    struct MaterialReference {
        const char *terms;
        const char *file;
    };
    constexpr MaterialReference materials[] = {
        { R"(\b(stones?|rocks?|masonry|brick|slate|pietr[ae]|rocc[iae]+|muratura|matton[ei]|ardesia)\b)", "stone.png" },
        { R"(\b(wood|timber|planks?|legno|assi|tavol[ae]|travi)\b)", "wood.png" },
        { R"(\b(ceramic|earthenware|clay|terracotta|ceramica|argilla)\b)", "ceramic.png" },
        { R"(\b(leather|hide|cuoio|pelle)\b)", "leather.png" },
        { R"(\b(fabric|cloth|wool|linen|tessuto|stoffa|lana|lino)\b)", "fabric.png" },
    };
    for (const MaterialReference &material : materials) {
        const QRegularExpression expression(QString::fromLatin1(material.terms),
            QRegularExpression::CaseInsensitiveOption | QRegularExpression::UseUnicodePropertiesOption);
        if (expression.match(brief).hasMatch()) {
            const QString path = QDir(skillDirectory()).filePath(QStringLiteral("assets/materials/") + QString::fromLatin1(material.file));
            const QFileInfo file(path);
            if (file.isFile() && file.isReadable()) {
                return {file.absoluteFilePath()};
            }
        }
    }
    return {};
}

bool TextureAuthoring::openStyleInCode(QString *error) {
    const QFileInfo skill(skillFilePath());
    if (!skill.isFile() || !skill.isReadable()) {
        if (error) {
            *error = QStringLiteral("Could not find the installed Dark Fantasy Game Art skill.");
        }
        return false;
    }
    const QString executable = codeExecutable();
    if (executable.isEmpty() || !QProcess::startDetached(executable, {skill.absoluteFilePath()})) {
        if (error) {
            *error = QStringLiteral("Could not open the skill in Visual Studio Code.");
        }
        return false;
    }
    return true;
}

QString TextureAuthoring::textureOutputDirectory(const QString &projectRoot) {
    if (projectRoot.isEmpty()) {
        return {};
    }
    return QDir(projectRoot).absoluteFilePath(QStringLiteral("textures/generated"));
}

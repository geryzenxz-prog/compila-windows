#include <QFileInfo>

#include "imagerepository.h"

#include "databasemanager.h"

#include <QBuffer>
#include <QByteArray>
#include <QClipboard>
#include <QDebug>
#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QImageReader>
#include <QIODevice>
#include <QRegularExpression>
#include <QSqlDatabase>
#include <QSqlError>
#include <QSqlQuery>
#include <QStandardPaths>
#include <QUuid>
#include <QVariant>
#include <QString>
#include <QUrl>

#include "../../win.h"
static QString resolverCarpetaAgendaHome()
{
#ifdef Q_OS_WIN
    return winData();
#endif
    const QString base = QDir::home().filePath(QStringLiteral(".agenda_digital"));
    QDir().mkpath(base);
    QDir().mkpath(base + QStringLiteral("/imagenes"));
    QDir().mkpath(base + QStringLiteral("/temas"));
    return base;
}

namespace {

    // Carpeta del ejecutable (el compilado). Las imágenes viven aquí,
    // dentro de "imagenes", para que la aplicación sea portable.
    QString portableDirectory()
    {
        // AppImage: la carpeta interna es de solo lectura; las imágenes van junto al .AppImage
        const QByteArray appImage = qgetenv("APPIMAGE");
        if (!appImage.isEmpty())
            return QFileInfo(QString::fromLocal8Bit(appImage)).absolutePath();
        return resolverCarpetaAgendaHome();
    }

    QString portableImagesDirectory()
    {
        return QDir(portableDirectory()).filePath(IMG_DIR);
    }

    // Copia las imágenes de la ubicación anterior (~/MiAgendaDigital/imagenes)
    // a la carpeta junto al ejecutable. Los originales no se borran.
    void copyImagesFromHomeFolder()
    {
        const QString oldDirectory =
            QDir::homePath() + "/MiAgendaDigital/imagenes";

        const QString newDirectory = portableImagesDirectory();

        if (QDir::cleanPath(oldDirectory) == QDir::cleanPath(newDirectory))
            return;

        QDir source(oldDirectory);

        if (!source.exists())
            return;

        QDir().mkpath(newDirectory);

        const QFileInfoList files =
            source.entryInfoList(QDir::Files | QDir::NoDotAndDotDot);

        for (const QFileInfo &info : files) {
            const QString target =
                QDir(newDirectory).filePath(info.fileName());

            if (!QFileInfo::exists(target))
                QFile::copy(info.absoluteFilePath(), target);
        }
    }

    QString legacyImagesDirectory()
    {
        return QDir(
            QStandardPaths::writableLocation(
                QStandardPaths::GenericDataLocation
            )
        ).filePath("MiAgendaDigital/imagenes");
    }

    // Traslada las imágenes antiguas y actualiza sus rutas en SQLite.
    bool migrateExistingImages(
        DatabaseManager *manager,
        QString *error
    )
    {
        if (!manager || !manager->isOpen()) {
            if (error)
                *error = "La base de datos no está abierta.";

            return false;
        }

        const QString oldDirectory =
        QDir::cleanPath(legacyImagesDirectory());

        const QString newDirectory =
        QDir::cleanPath(portableImagesDirectory());

        if (oldDirectory == newDirectory)
            return true;

        QDir destination;

        if (!destination.mkpath(newDirectory)) {
            if (error)
                *error = "No se pudo crear la carpeta de imágenes del proyecto.";

            return false;
        }

        struct Migration {
            int id;
            QString oldPath;
            QString newPath;
            QString relativePath;
        };

        QList<Migration> migrations;

        QSqlDatabase db = manager->database();
        QSqlQuery select(db);

        if (!select.exec(
            "SELECT id, ruta FROM imagenes_eventos"
        )) {
            if (error) {
                *error =
                "No se pudieron consultar las imágenes: "
                + select.lastError().text();
            }

            return false;
        }

        const QString oldPrefix =
        oldDirectory + QDir::separator();

        while (select.next()) {
            const int id = select.value("id").toInt();

            const QString storedPath =
            select.value("ruta").toString();

            if (storedPath.isEmpty())
                continue;

            QFileInfo sourceInfo(storedPath);

            const QString absolutePath =
            QDir::cleanPath(sourceInfo.absoluteFilePath());

            // Solo trasladamos archivos de la carpeta antigua.
            if (!absolutePath.startsWith(oldPrefix))
                continue;

            if (!sourceInfo.exists() || !sourceInfo.isFile())
                continue;

            QString fileName = sourceInfo.fileName();

            QString newPath =
            QDir(newDirectory).filePath(fileName);

            // Evitamos sobrescribir archivos existentes.
            if (QFileInfo::exists(newPath)) {
                fileName =
                QUuid::createUuid().toString(
                    QUuid::WithoutBraces
                )
                + "."
                + sourceInfo.suffix();

                newPath =
                QDir(newDirectory).filePath(fileName);
            }

            Migration migration;

            migration.id = id;
            migration.oldPath = absolutePath;
            migration.newPath = newPath;
            migration.relativePath =
            IMG_DIR "/" + fileName;

            migrations.append(migration);
        }

        if (migrations.isEmpty())
            return true;

        QList<QString> copiedFiles;

        // Primero copiamos los archivos.
        for (const Migration &migration : migrations) {
            if (!QFile::copy(
                migration.oldPath,
                migration.newPath
            )) {
                for (const QString &path : copiedFiles)
                    QFile::remove(path);

                if (error) {
                    *error =
                    "No se pudo copiar una imagen antigua: "
                    + migration.oldPath;
                }

                return false;
            }

            copiedFiles.append(migration.newPath);
        }

        // Después actualizamos todas las rutas en una transacción.
        if (!db.transaction()) {
            for (const QString &path : copiedFiles)
                QFile::remove(path);

            if (error) {
                *error =
                "No se pudo iniciar la migración en SQLite: "
                + db.lastError().text();
            }

            return false;
        }

        QSqlQuery update(db);

        update.prepare(
            "UPDATE imagenes_eventos "
            "SET ruta = :ruta "
            "WHERE id = :id"
        );

        bool success = true;
        QString migrationError;

        for (const Migration &migration : migrations) {
            update.bindValue(
                ":ruta",
                migration.relativePath
            );

            update.bindValue(":id", migration.id);

            if (!update.exec()) {
                success = false;
                migrationError = update.lastError().text();
                break;
            }

            if (update.numRowsAffected() != 1) {
                success = false;
                migrationError =
                "No se pudo actualizar la ruta de una imagen.";

            break;
            }
        }

        if (!success || !db.commit()) {
            if (success)
                migrationError = db.lastError().text();

            db.rollback();

            for (const QString &path : copiedFiles)
                QFile::remove(path);

            if (error) {
                *error =
                "No se pudo completar la migración: "
                + migrationError;
            }

            return false;
        }

        // Solo después de confirmar SQLite eliminamos los originales.
        for (const Migration &migration : migrations)
            QFile::remove(migration.oldPath);

        return true;
    }

} // namespace

// Miniatura ligera (data URL) para mostrar las imágenes de una nota nueva
// sin volver a codificar la imagen original cada vez que QML la pide.
static QString thumbnailDataUrl(const QImage &image)
{
    const QImage thumb = image.scaled(192, 192, Qt::KeepAspectRatio, Qt::SmoothTransformation);
    QByteArray data;
    QBuffer buffer(&data);
    if (!buffer.open(QIODevice::WriteOnly) || !thumb.save(&buffer, "PNG"))
        return QString();
    return QStringLiteral("data:image/png;base64,") + QString::fromLatin1(data.toBase64());
}

ImageRepository::ImageRepository(DatabaseManager *manager)
: m_manager(manager)
{
}

void ImageRepository::setError(const QString &error)
{
    m_lastError = error;
}

QString ImageRepository::lastError() const
{
    return m_lastError;
}

QString ImageRepository::imagesDirectory() const
{
    QDir directory(portableDirectory());

    if (!directory.mkpath(IMG_DIR))
        return QString();

    return directory.filePath(IMG_DIR);
}

bool ImageRepository::saveImage(
    int eventId,
    const QImage &image,
    QString *savedPath
)
{
    if (!m_manager || !m_manager->isOpen()) {
        setError("La base de datos no está abierta.");
        return false;
    }

    if (image.isNull()) {
        setError("La imagen no es válida.");
        return false;
    }

    QSqlDatabase db = m_manager->database();

    QSqlQuery checkEvent(db);

    checkEvent.prepare(
        "SELECT id FROM eventos WHERE id = :id"
    );

    checkEvent.bindValue(":id", eventId);

    if (!checkEvent.exec() || !checkEvent.next()) {
        setError(
            "No se encontró la nota a la que pertenece la imagen."
        );

        return false;
    }

    const QString directoryPath = imagesDirectory();

    if (directoryPath.isEmpty()) {
        setError("No se pudo crear la carpeta de imágenes.");
        return false;
    }

    QDir directory(directoryPath);

    // Las fotos grandes sin transparencia se guardan como JPEG para
    // ahorrar espacio. Las capturas y las imágenes con transparencia
    // se mantienen en PNG para no perder nitidez.
    const bool usarJpeg =
        !image.hasAlphaChannel()
        && (qint64(image.width()) * image.height()) > 4000000;

    QString fileName =
    QUuid::createUuid().toString(
        QUuid::WithoutBraces
    ) + (usarJpeg ? ".jpg" : ".png");

    QString path = directory.filePath(fileName);

    const bool guardada = usarJpeg
        ? image.save(path, "JPG", 90)
        : image.save(path, "PNG");

    if (!guardada) {
        setError("No se pudo guardar el archivo de imagen.");
        return false;
    }

    // La base de datos guarda una ruta relativa a la carpeta del ejecutable.
    const QString relativePath =
    IMG_DIR "/" + fileName;

    QSqlQuery query(db);

    query.prepare(
        "INSERT INTO imagenes_eventos "
        "(evento_id, ruta, fecha_creacion) "
        "VALUES (:evento_id, :ruta, :fecha_creacion)"
    );

    query.bindValue(":evento_id", eventId);
    query.bindValue(":ruta", relativePath);

    query.bindValue(
        ":fecha_creacion",
        QDateTime::currentDateTime().toString(Qt::ISODate)
    );

    if (!query.exec()) {
        QFile::remove(path);

        setError(
            "No se pudo registrar la imagen: "
            + query.lastError().text()
        );

        return false;
    }

    if (savedPath)
        *savedPath = path;

    m_lastError.clear();

    return true;
}

bool ImageRepository::saveFileCopy(
    int eventId,
    const QString &sourcePath,
    QString *savedPath
)
{
    if (!m_manager || !m_manager->isOpen()) {
        setError("La base de datos no está abierta.");
        return false;
    }

    QSqlDatabase db = m_manager->database();

    QSqlQuery checkEvent(db);
    checkEvent.prepare("SELECT id FROM eventos WHERE id = :id");
    checkEvent.bindValue(":id", eventId);

    if (!checkEvent.exec() || !checkEvent.next()) {
        setError("No se encontró la nota a la que pertenece la imagen.");
        return false;
    }

    const QString directoryPath = imagesDirectory();

    if (directoryPath.isEmpty()) {
        setError("No se pudo crear la carpeta de imágenes.");
        return false;
    }

    // Se conserva la extensión original (solo letras y números)
    QString suffix = QFileInfo(sourcePath).suffix().toLower();
    static const QRegularExpression valid("^[a-z0-9]{1,5}$");
    if (!valid.match(suffix).hasMatch())
        suffix = "img";

    const QString fileName =
        QUuid::createUuid().toString(QUuid::WithoutBraces) + "." + suffix;
    const QString path = QDir(directoryPath).filePath(fileName);

    if (!QFile::copy(sourcePath, path)) {
        setError("No se pudo copiar el archivo de imagen.");
        return false;
    }

    // El archivo copiado puede quedar de solo lectura si el origen lo era
    QFile::setPermissions(path, QFile::permissions(path) | QFileDevice::WriteOwner);

    QSqlQuery query(db);
    query.prepare(
        "INSERT INTO imagenes_eventos (evento_id, ruta, fecha_creacion) "
        "VALUES (:evento_id, :ruta, :fecha_creacion)"
    );
    query.bindValue(":evento_id", eventId);
    query.bindValue(":ruta", IMG_DIR "/" + fileName);
    query.bindValue(":fecha_creacion", QDateTime::currentDateTime().toString(Qt::ISODate));

    if (!query.exec()) {
        QFile::remove(path);
        setError("No se pudo registrar la imagen: " + query.lastError().text());
        return false;
    }

    if (savedPath)
        *savedPath = path;

    m_lastError.clear();
    return true;
}

// --------------------------------------------------
// IMÁGENES DE NOTAS EXISTENTES
// --------------------------------------------------

bool ImageRepository::addFromFile(
    int eventId,
    const QUrl &sourceUrl
)
{
    QString path = sourceUrl.toLocalFile();

    if (path.isEmpty()) {
        setError("La ruta del archivo no es válida.");
        return false;
    }

    // Solo se comprueba que sea una imagen legible; no se decodifica entera
    QImageReader reader(path);

    if (!reader.canRead()) {
        setError(
            "No se pudo cargar la imagen: "
            + reader.errorString()
        );

        return false;
    }

    return saveFileCopy(eventId, path);
}

bool ImageRepository::addFromDataUrl(int eventId, const QString &dataUrl)
{
    const int comma=dataUrl.indexOf(QLatin1Char(','));
    if(comma<0 || !dataUrl.left(comma).contains(QStringLiteral("base64"),Qt::CaseInsensitive)) {
        setError(QStringLiteral("Formato de imagen recibida no válido.")); return false;
    }
    const QByteArray bytes=QByteArray::fromBase64(dataUrl.mid(comma+1).toLatin1());
    if(bytes.isEmpty() || bytes.size()>8*1024*1024) { setError(QStringLiteral("La imagen recibida está vacía o supera el límite.")); return false; }
    QImage image=QImage::fromData(bytes);
    if(image.isNull() || image.width()>6000 || image.height()>6000) { setError(QStringLiteral("No se pudo validar la imagen recibida.")); return false; }
    return saveImage(eventId,image);
}

bool ImageRepository::addFromClipboard(int eventId)
{
    if (!clipboardHasImage()) {
        setError("El portapapeles no contiene una imagen.");
        return false;
    }

    QImage image =
    QGuiApplication::clipboard()->image();

    return saveImage(eventId, image);
}

QVariantList ImageRepository::fetchForEvent(int eventId)
{
    QVariantList result;

    if (!m_manager || !m_manager->isOpen()) {
        setError("La base de datos no está abierta.");
        return result;
    }

    // Las imágenes antiguas se migran una sola vez por sesión, no en
    // cada consulta (se consulta una vez por cada nota en pantalla).
    static bool migrationDone = false;

    QString migrationError;

    if (!migrationDone) {
        copyImagesFromHomeFolder();

        if (migrateExistingImages(m_manager, &migrationError))
            migrationDone = true;
        else
            setError(migrationError);
    }

    QSqlQuery query(m_manager->database());

    query.prepare(
        "SELECT id, ruta, fecha_creacion "
        "FROM imagenes_eventos "
        "WHERE evento_id = :evento_id "
        "ORDER BY id ASC"
    );

    query.bindValue(":evento_id", eventId);

    if (!query.exec()) {
        setError(
            "No se pudieron consultar las imágenes: "
            + query.lastError().text()
        );

        return result;
    }

    while (query.next()) {
        QString storedPath =
        query.value("ruta").toString();

        QString absolutePath;

        if (QDir::isRelativePath(storedPath)) {
            absolutePath =
            QDir(portableDirectory()).filePath(storedPath);
        } else {
            absolutePath = storedPath;
        }

        absolutePath =
        QDir::cleanPath(absolutePath);

        QVariantMap image;

        image.insert("id", query.value("id"));
        image.insert("ruta", absolutePath);

        image.insert(
            "url",
            QUrl::fromLocalFile(absolutePath).toString()
        );

        image.insert(
            "fechaCreacion",
            query.value("fecha_creacion")
        );

        result.append(image);
    }

    if (migrationError.isEmpty())
        m_lastError.clear();

    return result;
}

// --------------------------------------------------
// IMÁGENES PROVISIONALES
// --------------------------------------------------

bool ImageRepository::addDraftFromFile(
    const QUrl &sourceUrl
)
{
    QString path = sourceUrl.toLocalFile();

    if (path.isEmpty()) {
        setError("La ruta del archivo no es válida.");
        return false;
    }

    // La miniatura se decodifica ya reducida: la foto original no se carga en memoria
    QImageReader reader(path);
    reader.setAutoTransform(true);

    if (!reader.canRead()) {
        setError(
            "No se pudo cargar la imagen: "
            + reader.errorString()
        );

        return false;
    }

    const QSize original = reader.size();
    if (original.isValid() && (original.width() > 192 || original.height() > 192))
        reader.setScaledSize(original.scaled(192, 192, Qt::KeepAspectRatio));

    const QImage thumb = reader.read();

    if (thumb.isNull()) {
        setError(
            "No se pudo cargar la imagen: "
            + reader.errorString()
        );

        return false;
    }

    m_pendingImages.append(PendingImage{ path, QImage() });
    m_pendingThumbs.append(thumbnailDataUrl(thumb));

    m_lastError.clear();

    return true;
}

bool ImageRepository::addDraftFromClipboard()
{
    if (!clipboardHasImage()) {
        setError("El portapapeles no contiene una imagen.");
        return false;
    }

    QImage image =
    QGuiApplication::clipboard()->image();

    if (image.isNull()) {
        setError(
            "No se pudo obtener la imagen del portapapeles."
        );

        return false;
    }

    m_pendingImages.append(PendingImage{ QString(), image });
    m_pendingThumbs.append(thumbnailDataUrl(image));

    m_lastError.clear();

    return true;
}

QVariantList ImageRepository::pendingImages() const
{
    QVariantList result;

    for (int i = 0; i < m_pendingThumbs.size(); ++i) {
        QVariantMap image;

        image.insert("index", i);
        image.insert("url", m_pendingThumbs.at(i));

        result.append(image);
    }

    return result;
}

bool ImageRepository::removePendingImage(int index)
{
    if (index < 0 || index >= m_pendingImages.size()) {
        setError("El índice de la imagen no es válido.");
        return false;
    }

    m_pendingImages.removeAt(index);
    m_pendingThumbs.removeAt(index);

    m_lastError.clear();

    return true;
}

void ImageRepository::clearPendingImages()
{
    m_pendingImages.clear();
    m_pendingThumbs.clear();
    m_lastError.clear();
}

bool ImageRepository::clipboardHasImage() const
{
    if (!QGuiApplication::clipboard())
        return false;

    return !QGuiApplication::clipboard()->image().isNull();
}

// --------------------------------------------------
// GUARDAR LAS IMÁGENES CUANDO SE CREA UNA NOTA
// --------------------------------------------------

bool ImageRepository::saveDraftForEvent(int eventId)
{
    m_draftSavedPaths.clear();

    for (const PendingImage &pending : m_pendingImages) {
        QString savedPath;

        const bool ok = pending.path.isEmpty()
            ? saveImage(eventId, pending.image, &savedPath)
            : saveFileCopy(eventId, pending.path, &savedPath);

        if (!ok)
            return false;

        m_draftSavedPaths.append(savedPath);
    }

    return true;
}

void ImageRepository::rollbackDraftFiles()
{
    for (const QString &path : m_draftSavedPaths)
        QFile::remove(path);

    m_draftSavedPaths.clear();
}

void ImageRepository::confirmDraftSaved()
{
    m_pendingImages.clear();
    m_pendingThumbs.clear();
    m_draftSavedPaths.clear();
    m_lastError.clear();
}

// --------------------------------------------------
// ELIMINAR IMÁGENES (BASE DE DATOS Y DISCO)
// --------------------------------------------------

// Solo se borran archivos que viven en las carpetas de imágenes de la
// propia aplicación, nunca fotos del usuario guardadas en otro lugar.
static bool isOwnImageFile(const QString &absolutePath)
{
    const QStringList roots = {
        QDir::cleanPath(portableImagesDirectory()),
        QDir::cleanPath(legacyImagesDirectory())
    };

    for (const QString &root : roots) {
        if (!root.isEmpty()
            && absolutePath.startsWith(root + QLatin1Char('/'))) {
            return true;
        }
    }

    return false;
}

bool ImageRepository::removeImage(int imageId)
{
    if (!m_manager || !m_manager->isOpen()) {
        setError("La base de datos no está abierta.");
        return false;
    }

    if (imageId <= 0) {
        setError("El identificador de la imagen no es válido.");
        return false;
    }

    QSqlDatabase db = m_manager->database();

    QString storedPath;

    {
        QSqlQuery select(db);

        select.prepare("SELECT ruta FROM imagenes_eventos WHERE id = :id");
        select.bindValue(":id", imageId);

        if (!select.exec()) {
            setError(
                "No se pudo consultar la imagen: "
                + select.lastError().text()
            );
            return false;
        }

        if (!select.next()) {
            setError("No se encontró la imagen.");
            return false;
        }

        storedPath = select.value(0).toString();
    }

    {
        QSqlQuery remove(db);

        remove.prepare("DELETE FROM imagenes_eventos WHERE id = :id");
        remove.bindValue(":id", imageId);

        if (!remove.exec()) {
            setError(
                "No se pudo quitar la imagen de la nota: "
                + remove.lastError().text()
            );
            return false;
        }
    }

    // Por seguridad, si la consulta falla se asume que otra nota
    // todavía usa el archivo y no se borra.
    bool stillUsed = true;

    {
        QSqlQuery others(db);

        others.prepare(
            "SELECT COUNT(*) FROM imagenes_eventos WHERE ruta = :ruta"
        );

        others.bindValue(":ruta", storedPath);

        if (others.exec() && others.next())
            stillUsed = others.value(0).toInt() > 0;
    }

    if (!stillUsed) {
        const QString absolutePath = QDir::cleanPath(
            QDir::isRelativePath(storedPath)
            ? QDir(portableDirectory()).filePath(storedPath)
            : storedPath
        );

        if (isOwnImageFile(absolutePath) && QFile::exists(absolutePath)) {
            if (!QFile::remove(absolutePath)) {
                qWarning() << "[Imágenes] No se pudo borrar el archivo:"
                           << absolutePath;
            }
        }
    }

    m_lastError.clear();

    return true;
}

bool ImageRepository::removeAllForEvent(int eventId)
{
    if (!m_manager || !m_manager->isOpen()) {
        setError("La base de datos no está abierta.");
        return false;
    }

    QList<int> ids;

    {
        QSqlQuery query(m_manager->database());

        query.prepare(
            "SELECT id FROM imagenes_eventos WHERE evento_id = :evento_id"
        );

        query.bindValue(":evento_id", eventId);

        if (!query.exec()) {
            setError(
                "No se pudieron consultar las imágenes: "
                + query.lastError().text()
            );
            return false;
        }

        while (query.next())
            ids.append(query.value(0).toInt());
    }

    bool allRemoved = true;

    for (int id : ids) {
        if (!removeImage(id))
            allRemoved = false;
    }

    return allRemoved;
}

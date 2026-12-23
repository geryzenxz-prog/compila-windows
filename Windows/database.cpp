#include <QFileInfo>
#include <QFont>
#include <QStringList>
#include <QWindow>
#include "database.h"
#include <QSet>
#include "src/models/event.h"
#include <QClipboard>
#include <QCoreApplication>
#include <QCryptographicHash>
#include <QColor>
#include <QPointF>
#include <QSize>
#include <QRandomGenerator>
#include <QDateTime>
#include <QDebug>
#include <QDesktopServices>
#include <QDir>
#include <QFile>
#include <QGuiApplication>
#include <QImage>
#include <QImageReader>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QPainter>
#include <QPainterPath>
#include <QPdfWriter>
#include <QProcess>
#include <QSqlDatabase>
#include <QSqlError>
#include <QSqlQuery>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QtGlobal>
#include <QString>
#include <QUrl>
#include <QUuid>

#if __has_include(<QtGui/private/qzipreader_p.h>) && __has_include(<QtGui/private/qzipwriter_p.h>)
#include <QtGui/private/qzipreader_p.h>
#include <QtGui/private/qzipwriter_p.h>
#define MIAGENDA_HAS_QZIP 1
#endif

#include <QRegularExpression>
#include <QSettings>
#include <QSysInfo>
#include "win.h"
static QString resolverCarpetaAgendaHome()
{
#ifdef Q_OS_WIN
    return winData();
#endif
    const QString base = QDir::home().filePath(QStringLiteral(".agenda_digital"));
    QDir().mkpath(base);
    QDir().mkpath(base + QStringLiteral("/imagenes"));
    QDir().mkpath(base + QStringLiteral("/temas"));
    QDir().mkpath(base + QStringLiteral("/stickers"));
    return base;
}

static bool ensureSyncTables(const QSqlDatabase &db, QString *error)
{
    QSqlQuery query(db);
    if (!query.exec(QStringLiteral(
            "CREATE TABLE IF NOT EXISTS sync_ids ("
            "uid TEXT PRIMARY KEY, event_id INTEGER NOT NULL UNIQUE)"))
        || !query.exec(QStringLiteral(
            "CREATE TABLE IF NOT EXISTS sync_image_hashes ("
            "uid TEXT NOT NULL, image_hash TEXT NOT NULL, "
            "PRIMARY KEY(uid, image_hash))"))) {
        if (error) *error = query.lastError().text();
        return false;
    }
    return true;
}

static QJsonValue syncField(const QJsonObject &object, const QStringList &names)
{
    for (const QString &name : names) {
        const QJsonValue value = object.value(name);
        if (!value.isUndefined() && !value.isNull()) return value;
    }
    return QJsonValue(QJsonValue::Undefined);
}

static QString syncImageDataUrl(const QJsonValue &value)
{
    QString dataUrl;
    if (value.isString()) {
        dataUrl = value.toString().trimmed();
    } else if (value.isObject()) {
        const QJsonObject image = value.toObject();
        dataUrl = syncField(image, {QStringLiteral("dataUrl"), QStringLiteral("dataURL"),
                                    QStringLiteral("data"), QStringLiteral("base64"),
                                    QStringLiteral("src"), QStringLiteral("url"),
                                    QStringLiteral("image"), QStringLiteral("imagen")})
                      .toString().trimmed();
    }
    if (dataUrl.isEmpty()) return {};
    if (!dataUrl.startsWith(QStringLiteral("data:"), Qt::CaseInsensitive))
        dataUrl.prepend(QStringLiteral("data:image/png;base64,"));
    const int comma = dataUrl.indexOf(QLatin1Char(','));
    if (comma < 0 || !dataUrl.left(comma).contains(QStringLiteral("base64"), Qt::CaseInsensitive))
        return {};
    return dataUrl;
}

namespace {
quint32 calcCrc32(const QByteArray &data)
{
    quint32 crc = 0xFFFFFFFFu;
    for (uchar b : data) {
        crc ^= b;
        for (int i = 0; i < 8; ++i) {
            crc = (crc & 1u) ? ((crc >> 1) ^ 0xEDB88320u) : (crc >> 1);
        }
    }
    return crc ^ 0xFFFFFFFFu;
}

void writeLe16(QByteArray &buf, quint16 v)
{
    buf.append(char(v & 0xFF));
    buf.append(char((v >> 8) & 0xFF));
}

void writeLe32(QByteArray &buf, quint32 v)
{
    buf.append(char(v & 0xFF));
    buf.append(char((v >> 8) & 0xFF));
    buf.append(char((v >> 16) & 0xFF));
    buf.append(char((v >> 24) & 0xFF));
}

#ifdef MIAGENDA_HAS_QZIP
// ZIP con compresión usando las clases internas de Qt: no depende de que el
// sistema tenga "zip"/"unzip" instalados (en una AppImage no se pueden asumir).
bool crearZipQt(const QString &baseDir, const QString &zipPath)
{
    QZipWriter zip(zipPath);
    if (!zip.isWritable()) return false;
    zip.setCompressionPolicy(QZipWriter::AutoCompress);

    const QDir root(baseDir);
    QFile json(root.filePath(QStringLiteral("agenda.json")));
    if (json.open(QIODevice::ReadOnly)) {
        zip.addFile(QStringLiteral("agenda.json"), json.readAll());
        json.close();
    }
    const QFileInfoList imgs = QDir(root.filePath(QStringLiteral("imagenes")))
                                   .entryInfoList(QDir::Files | QDir::NoDotAndDotDot);
    for (const QFileInfo &fi : imgs) {
        QFile f(fi.absoluteFilePath());
        if (!f.open(QIODevice::ReadOnly)) continue;
        zip.addFile(QStringLiteral("imagenes/") + fi.fileName(), &f);   // se lee por bloques
        f.close();
    }
    zip.close();
    return zip.status() == QZipWriter::NoError;
}

// Extrae solo agenda.json e imagenes/* (rechaza rutas con ".." o absolutas).
bool extraerZipQt(const QString &zipPath, const QString &destino)
{
    QZipReader zip(zipPath);
    if (!zip.isReadable()) return false;
    bool alguno = false;
    const auto entradas = zip.fileInfoList();
    for (const QZipReader::FileInfo &fi : entradas) {
        if (!fi.isFile) continue;
        const QString ruta = fi.filePath;
        const bool permitido = ruta == QLatin1String("agenda.json")
                               || ruta.startsWith(QLatin1String("imagenes/"));
        if (!permitido || ruta.contains(QLatin1String("..")) || ruta.startsWith(QLatin1Char('/')))
            continue;
        const QString salida = QDir(destino).filePath(ruta);
        QDir().mkpath(QFileInfo(salida).absolutePath());
        QFile f(salida);
        if (!f.open(QIODevice::WriteOnly | QIODevice::Truncate)) continue;
        f.write(zip.fileData(ruta));
        f.close();
        alguno = true;
    }
    zip.close();
    return alguno;
}
#endif

// Lector ZIP propio para respaldos creados por esta app (entradas sin comprimir, "stored").
// No depende de unzip/PowerShell/tar ni de módulos privados de Qt. Devuelve false si el
// ZIP usa otra compresión (entonces se prueban los demás métodos).
bool extraerZipNativo(const QString &zipPath, const QString &destino)
{
    QFile f(zipPath);
    if (!f.open(QIODevice::ReadOnly)) return false;
    const QByteArray d = f.readAll();
    f.close();
    const int n = d.size();
    auto u16 = [&](int o) -> quint32 { return (o + 2 <= n) ? (quint8(d[o]) | (quint8(d[o + 1]) << 8)) : 0; };
    auto u32 = [&](int o) -> quint32 { return (o + 4 <= n) ? (u16(o) | (u16(o + 2) << 16)) : 0; };

    int eocd = -1;
    for (int i = n - 22; i >= 0 && i >= n - 22 - 65535; --i)
        if (u32(i) == 0x06054b50u) { eocd = i; break; }
    if (eocd < 0) return false;
    const int total = int(u16(eocd + 10));
    int pos = int(u32(eocd + 16));
    bool alguno = false;
    for (int k = 0; k < total; ++k) {
        if (pos < 0 || pos + 46 > n || u32(pos) != 0x02014b50u) return false;
        const int metodo = int(u16(pos + 10));
        const quint32 csize = u32(pos + 20), usize = u32(pos + 24);
        const int nl = int(u16(pos + 28)), el = int(u16(pos + 30)), cl = int(u16(pos + 32));
        const int local = int(u32(pos + 42));
        const QString ruta = QString::fromUtf8(d.mid(pos + 46, nl)).replace(QLatin1Char('\\'), QLatin1Char('/'));
        pos += 46 + nl + el + cl;
        if (ruta.endsWith(QLatin1Char('/'))) continue;               // carpeta
        const bool permitido = ruta == QLatin1String("agenda.json") || ruta.startsWith(QLatin1String("imagenes/"));
        if (!permitido || ruta.contains(QLatin1String("..")) || ruta.startsWith(QLatin1Char('/'))) continue;
        if (metodo != 0 || csize != usize) return false;             // comprimido: otro método
        if (local < 0 || local + 30 > n || u32(local) != 0x04034b50u) return false;
        const int ini = local + 30 + int(u16(local + 26)) + int(u16(local + 28));
        if (ini < 0 || qint64(ini) + csize > n) return false;
        const QString salida = QDir(destino).filePath(ruta);
        QDir().mkpath(QFileInfo(salida).absolutePath());
        QFile o(salida);
        if (!o.open(QIODevice::WriteOnly | QIODevice::Truncate)) return false;
        o.write(d.constData() + ini, qint64(csize));
        o.close();
        alguno = true;
    }
    return alguno;
}

bool crearZipNativo(const QString &baseDir, const QString &zipPath)
{
    QDir root(baseDir);
    if (!root.exists()) return false;

    struct ZipEntry {
        QString relName;
        QByteArray data;
        quint32 crc = 0;
        quint32 localHeaderOffset = 0;
    };

    QList<ZipEntry> entries;
    QStringList filesToPack;

    QFileInfo jsonInfo(root.filePath(QStringLiteral("agenda.json")));
    if (jsonInfo.exists() && jsonInfo.isFile()) {
        filesToPack.append(QStringLiteral("agenda.json"));
    }

    QDir imgDir(root.filePath(QStringLiteral("imagenes")));
    if (imgDir.exists()) {
        const QFileInfoList imgs = imgDir.entryInfoList(QDir::Files | QDir::NoDotAndDotDot);
        for (const QFileInfo &fi : imgs) {
            filesToPack.append(QStringLiteral("imagenes/") + fi.fileName());
        }
    }

    QByteArray archive;
    for (const QString &rel : filesToPack) {
        QFile f(root.filePath(rel));
        if (!f.open(QIODevice::ReadOnly)) continue;
        QByteArray content = f.readAll();
        f.close();

        ZipEntry e;
        e.relName = rel;
        e.data = content;
        e.crc = calcCrc32(content);
        e.localHeaderOffset = quint32(archive.size());

        QByteArray nameBytes = rel.toUtf8();
        QByteArray localHeader;
        writeLe32(localHeader, 0x04034b50u);
        writeLe16(localHeader, 20);
        writeLe16(localHeader, 0x0800);
        writeLe16(localHeader, 0);
        writeLe16(localHeader, 0);
        writeLe16(localHeader, 0);
        writeLe32(localHeader, e.crc);
        writeLe32(localHeader, quint32(content.size()));
        writeLe32(localHeader, quint32(content.size()));
        writeLe16(localHeader, quint16(nameBytes.size()));
        writeLe16(localHeader, 0);
        localHeader.append(nameBytes);

        archive.append(localHeader);
        archive.append(content);
        entries.append(e);
    }

    const quint32 cdOffset = quint32(archive.size());
    QByteArray centralDir;
    for (const ZipEntry &e : entries) {
        QByteArray nameBytes = e.relName.toUtf8();
        QByteArray cdEntry;
        writeLe32(cdEntry, 0x02014b50u);
        writeLe16(cdEntry, 20);
        writeLe16(cdEntry, 20);
        writeLe16(cdEntry, 0x0800);
        writeLe16(cdEntry, 0);
        writeLe16(cdEntry, 0);
        writeLe16(cdEntry, 0);
        writeLe32(cdEntry, e.crc);
        writeLe32(cdEntry, quint32(e.data.size()));
        writeLe32(cdEntry, quint32(e.data.size()));
        writeLe16(cdEntry, quint16(nameBytes.size()));
        writeLe16(cdEntry, 0);
        writeLe16(cdEntry, 0);
        writeLe16(cdEntry, 0);
        writeLe16(cdEntry, 0);
        writeLe32(cdEntry, 0);
        writeLe32(cdEntry, e.localHeaderOffset);
        cdEntry.append(nameBytes);
        centralDir.append(cdEntry);
    }

    const quint32 cdSize = quint32(centralDir.size());
    archive.append(centralDir);

    QByteArray eocd;
    writeLe32(eocd, 0x06054b50u);
    writeLe16(eocd, 0);
    writeLe16(eocd, 0);
    writeLe16(eocd, quint16(entries.size()));
    writeLe16(eocd, quint16(entries.size()));
    writeLe32(eocd, cdSize);
    writeLe32(eocd, cdOffset);
    writeLe16(eocd, 0);
    archive.append(eocd);

    QFile out(zipPath);
    if (!out.open(QIODevice::WriteOnly | QIODevice::Truncate)) return false;
    out.write(archive);
    out.close();
    return true;
}
}

Database::Database(QObject *parent)
    : QObject(parent),
      m_databaseManager(),
      m_eventRepository(&m_databaseManager),
      m_imageRepository(&m_databaseManager),
      m_reminderManager(&m_databaseManager),
      m_syncServer(this)
{
    connect(&m_syncServer, &SyncServer::activeChanged, this, &Database::syncActivoChanged);
    connect(&m_syncServer, &SyncServer::pairingFinished, this, &Database::syncMensaje);
    connect(&m_reminderManager, &ReminderManager::changed, this, [this]() {
        ++m_recordatoriosVersion;
        emit recordatoriosChanged();
    });
    connect(&m_reminderManager, &ReminderManager::fired, this, &Database::recordatorioDisparado);
}

Database::~Database() = default;

void Database::setError(const QString &err)
{
    if (m_lastError != err) {
        m_lastError = err;
        emit lastErrorChanged();
    }
    if (!err.isEmpty()) qWarning() << "[MiAgendaDigital DB]" << err;
}

QUrl Database::carpetaStickersCorcho() const
{
    const QString carpeta = QDir(resolverCarpetaAgendaHome()).filePath(QStringLiteral("stickers"));
    QDir().mkpath(carpeta);
    return QUrl::fromLocalFile(carpeta);
}

QUrl Database::importarStickerCorcho(const QUrl &archivo, const QString &filtro)
{
    const QString origen = archivo.isLocalFile() ? archivo.toLocalFile() : archivo.toString();
    QFileInfo info(origen);
    const QString ext = info.suffix().toLower();
    if (!info.exists() || !info.isFile() || (ext != QStringLiteral("png") && ext != QStringLiteral("jpg") && ext != QStringLiteral("jpeg"))) {
        setError(QStringLiteral("Selecciona una imagen PNG o JPEG válida."));
        return {};
    }
    const QString carpeta = QDir(resolverCarpetaAgendaHome()).filePath(QStringLiteral("stickers"));
    if (!QDir().mkpath(carpeta)) {
        setError(QStringLiteral("No se pudo crear la carpeta de stickers."));
        return {};
    }

    const bool esJpeg = (ext == QStringLiteral("jpg") || ext == QStringLiteral("jpeg"));
    const QString carpetaCanonica = QDir(carpeta).canonicalPath();
    const QString origenCanonico = info.canonicalFilePath();
    if (!esJpeg && !carpetaCanonica.isEmpty() && origenCanonico.startsWith(carpetaCanonica + QDir::separator())) {
        setError(QString());
        return QUrl::fromLocalFile(origenCanonico); // No vuelve a copiar archivos que ya están en la biblioteca.
    }
    const QString forma = filtro.trimmed().toLower();
    const QByteArray bytes = [&]() { QFile f(origen); return f.open(QIODevice::ReadOnly) ? f.readAll() : QByteArray(); }();
    if (bytes.isEmpty()) {
        setError(QStringLiteral("No se pudo leer la imagen seleccionada."));
        return {};
    }
    const QByteArray clave = QCryptographicHash::hash(bytes + forma.toUtf8(), QCryptographicHash::Sha256).toHex();
    const QString destino = QDir(carpeta).filePath(QStringLiteral("sticker_") + QString::fromLatin1(clave) + QStringLiteral(".png"));
    if (QFileInfo::exists(destino)) {
        setError(QString());
        return QUrl::fromLocalFile(destino); // Reutiliza el mismo archivo: permite colocar muchas instancias.
    }

    {
        QImageReader lector(origen);
        QImage imagen = lector.read();
        if (imagen.isNull()) {
            setError(QStringLiteral("No se pudo decodificar la imagen PNG/JPEG."));
            return {};
        }
        if (forma == QStringLiteral("circulo") || forma == QStringLiteral("cuadrado") || forma == QStringLiteral("corazon")) {
            const int lado = qMin(imagen.width(), imagen.height());
            const QRect recorte((imagen.width()-lado)/2, (imagen.height()-lado)/2, lado, lado);
            imagen = imagen.copy(recorte);
        }
        QImage salida;
        // La Polaroid se compone como una tarjeta completa: marco blanco, foto y pin.
        if (forma == QStringLiteral("polaroid")) {
            const int ladoPolaroid = qMin(imagen.width(), imagen.height());
            const QSize tam(ladoPolaroid, qRound(ladoPolaroid * 1.25));
            salida = QImage(tam, QImage::Format_ARGB32_Premultiplied);
            salida.fill(Qt::transparent);
            QPainter pintor(&salida);
            pintor.setRenderHint(QPainter::Antialiasing, true);
            const QRectF tarjeta(tam.width()*0.035, tam.height()*0.045, tam.width()*0.93, tam.height()*0.91);
            pintor.setPen(Qt::NoPen);
            pintor.setBrush(QColor(25, 20, 16, 58));
            pintor.drawRoundedRect(tarjeta.translated(tam.width()*0.018, tam.height()*0.022), tam.width()*0.022, tam.width()*0.022);
            pintor.setPen(QPen(QColor("#d8d0c3"), qMax(1.0, tam.width()*0.004)));
            pintor.setBrush(QColor("#fffdf7"));
            pintor.drawRoundedRect(tarjeta, tam.width()*0.022, tam.width()*0.022);
            pintor.setPen(QPen(QColor(255,255,255,210), qMax(1.0, tam.width()*0.006)));
            pintor.setBrush(Qt::NoBrush);
            pintor.drawRoundedRect(tarjeta.adjusted(tam.width()*0.012, tam.height()*0.008, -tam.width()*0.012, -tam.height()*0.008), tam.width()*0.014, tam.width()*0.014);
            const QRectF foto(tam.width()*0.105, tam.height()*0.16, tam.width()*0.79, tam.height()*0.59);
            QPainterPath recorteFoto; recorteFoto.addRoundedRect(foto, tam.width()*0.006, tam.width()*0.006);
            pintor.save(); pintor.setClipPath(recorteFoto);
            const QSize escalada = imagen.size().scaled(foto.size().toSize(), Qt::KeepAspectRatioByExpanding);
            const QImage ajustada = imagen.scaled(escalada, Qt::KeepAspectRatioByExpanding, Qt::SmoothTransformation);
            const QRectF origenFoto((ajustada.width()-foto.width())/2.0, (ajustada.height()-foto.height())/2.0, foto.width(), foto.height());
            pintor.drawImage(foto, ajustada, origenFoto);
            pintor.restore();
            // Frase manuscrita azul elegida al azar para cada nueva Polaroid.
            static const QStringList frases = {
                QStringLiteral("Recuerdos"), QStringLiteral("Día genial"), QStringLiteral("Luz"), QStringLiteral("Qué bonito"), QStringLiteral("Un gran día"),
                QStringLiteral("Momentos felices"), QStringLiteral("Para siempre"), QStringLiteral("Pequeñas cosas"), QStringLiteral("Mi lugar feliz"), QStringLiteral("Sonríe"),
                QStringLiteral("Aventura"), QStringLiteral("Días de sol"), QStringLiteral("Instantes"), QStringLiteral("Dulce recuerdo"), QStringLiteral("Aquí y ahora"),
                QStringLiteral("Qué día"), QStringLiteral("Buena vida"), QStringLiteral("Un abrazo"), QStringLiteral("Magia"), QStringLiteral("Brilla"),
                QStringLiteral("Tarde bonita"), QStringLiteral("Sin prisa"), QStringLiteral("Risas"), QStringLiteral("Siempre cerca"), QStringLiteral("Mi momento"),
                QStringLiteral("Días dorados"), QStringLiteral("Un recuerdo"), QStringLiteral("A cielo abierto"), QStringLiteral("Qué suerte"), QStringLiteral("Día especial"),
                QStringLiteral("Pura alegría"), QStringLiteral("La buena vida"), QStringLiteral("Instante perfecto"), QStringLiteral("A guardar"), QStringLiteral("Mi favorito"),
                QStringLiteral("Con cariño"), QStringLiteral("Un día más"), QStringLiteral("Todo brilla"), QStringLiteral("Bonitos tiempos"), QStringLiteral("Qué maravilla"),
                QStringLiteral("Un poquito de magia"), QStringLiteral("Días únicos"), QStringLiteral("Tesoro"), QStringLiteral("Aquí estuvimos"), QStringLiteral("Memorias"),
                QStringLiteral("La vida es bella"), QStringLiteral("Paz y luz"), QStringLiteral("Aventura bonita"), QStringLiteral("Para recordar"), QStringLiteral("Fue genial")
            };
            const quint32 indiceFrase = QRandomGenerator::global()->bounded(quint32(frases.size()));
            QFont manuscrita(QStringLiteral("Comic Sans MS"));
            manuscrita.setStyleHint(QFont::Cursive);
            manuscrita.setItalic(true);
            manuscrita.setPointSizeF(qMax(7.0, tam.width()*0.052));
            pintor.setFont(manuscrita);
            pintor.setPen(QColor("#245a9a"));
            const QRectF zonaTexto(tam.width()*0.12, tam.height()*0.775, tam.width()*0.76, tam.height()*0.12);
            pintor.drawText(zonaTexto, Qt::AlignHCenter | Qt::AlignVCenter | Qt::TextWordWrap, frases.at(int(indiceFrase)));
            // Pin pequeño centrado en el borde superior, con sombra y cabeza esmaltada.
            const QPointF centro(tam.width()*0.50, tam.height()*0.085);
            pintor.setPen(Qt::NoPen); pintor.setBrush(QColor(0,0,0,65));
            pintor.drawEllipse(centro + QPointF(1.2, 1.8), tam.width()*0.034, tam.width()*0.034);
            pintor.setBrush(QColor("#a51f2d"));
            pintor.drawEllipse(centro, tam.width()*0.031, tam.width()*0.031);
            pintor.setBrush(QColor("#f6a0a5"));
            pintor.drawEllipse(centro + QPointF(-tam.width()*0.009, -tam.width()*0.010), tam.width()*0.010, tam.width()*0.010);
            pintor.end();
        } else {
            salida = QImage(imagen.size(), QImage::Format_ARGB32_Premultiplied);
            salida.fill(Qt::transparent);
            QPainter pintor(&salida);
            pintor.setRenderHint(QPainter::Antialiasing, true);
            QPainterPath mascara;
            const QRectF r(0, 0, salida.width(), salida.height());
            if (forma == QStringLiteral("corazon")) {
                // Corazón simétrico, con lóbulos redondeados y punta inferior limpia.
                QPainterPath p;
                p.moveTo(r.width()*0.50, r.height()*0.97);
                p.cubicTo(r.width()*0.43, r.height()*0.88, r.width()*0.015, r.height()*0.60, r.width()*0.015, r.height()*0.34);
                p.cubicTo(r.width()*0.015, r.height()*0.095, r.width()*0.245, r.height()*0.005, r.width()*0.405, r.height()*0.145);
                p.cubicTo(r.width()*0.455, r.height()*0.188, r.width()*0.485, r.height()*0.245, r.width()*0.50, r.height()*0.295);
                p.cubicTo(r.width()*0.515, r.height()*0.245, r.width()*0.545, r.height()*0.188, r.width()*0.595, r.height()*0.145);
                p.cubicTo(r.width()*0.755, r.height()*0.005, r.width()*0.985, r.height()*0.095, r.width()*0.985, r.height()*0.34);
                p.cubicTo(r.width()*0.985, r.height()*0.60, r.width()*0.57, r.height()*0.88, r.width()*0.50, r.height()*0.97);
                p.closeSubpath(); mascara = p;
            } else if (forma == QStringLiteral("circulo")) {
                mascara.addEllipse(r);
            } else if (forma == QStringLiteral("cuadrado")) {
                mascara.addRect(r);
            } else if (forma == QStringLiteral("redondeado")) {
                mascara.addRoundedRect(r, qMin(r.width(), r.height()) * 0.16, qMin(r.width(), r.height()) * 0.16);
            } else {
                mascara.addRect(r); // rectangulo
            }
            pintor.setClipPath(mascara);
            pintor.drawImage(QPoint(0, 0), imagen);
            pintor.end();
        }
        if (!salida.save(destino, "PNG")) {
            setError(QStringLiteral("No se pudo guardar la imagen procesada."));
            return {};
        }
    }
    setError(QString());
    return QUrl::fromLocalFile(destino);
}

bool Database::eliminarStickerCorcho(const QUrl &archivo)
{
    const QString ruta = archivo.isLocalFile() ? archivo.toLocalFile() : archivo.toString();
    const QString carpeta = QDir(resolverCarpetaAgendaHome()).filePath(QStringLiteral("stickers"));
    const QString base = QDir(carpeta).canonicalPath();
    const QString objetivo = QFileInfo(ruta).canonicalFilePath();
    if (base.isEmpty() || objetivo.isEmpty() || !objetivo.startsWith(base + QDir::separator())) {
        setError(QStringLiteral("Solo se pueden eliminar imágenes dentro de la carpeta de stickers."));
        return false;
    }
    if (!QFile::remove(objetivo)) {
        setError(QStringLiteral("No se pudo eliminar permanentemente el archivo de stickers."));
        return false;
    }
    setError(QString());
    return true;
}

QString Database::rutaSonidoAlerta() const
{
    const QDir exeDir(QCoreApplication::applicationDirPath());
    const QString junto = exeDir.filePath(QStringLiteral("alerta.wav"));
#ifdef Q_OS_WIN
    // Windows: el sonido vive en data/sounds (portable). Si aún no está, se copia
    // desde el alerta.wav que acompaña al .exe; si tampoco existe, se usa el del .exe.
    const QString enData = exeDir.filePath(QStringLiteral("data/sounds/alerta.wav"));
    if (!QFile::exists(enData) && QFile::exists(junto)) {
        QDir().mkpath(QFileInfo(enData).absolutePath());
        QFile::copy(junto, enData);
    }
    const QString path = QFile::exists(enData) ? enData : junto;
#else
    const QString path = junto;
#endif
    return QUrl::fromLocalFile(path).toString();
}

QString Database::rutaIconoApp() const
{
    return QDir(QCoreApplication::applicationDirPath()).filePath(QStringLiteral("icono.png"));
}

bool Database::abrir() { return initDatabase(); }

bool Database::initDatabase()
{
    asegurarTemasPorDefecto();
    recargarTemas();
    if (!m_databaseManager.open()) {
        setError(m_databaseManager.lastError());
        return false;
    }
    setError(QString());
    reloadEventos();
    cargarCategorias();
    m_reminderManager.start();
    return true;
}

void Database::aplicarFiltro(const QString &categoria, const QString &fecha,
                             const QString &consulta, bool descendente)
{
    m_filtro.category = categoria;
    m_filtro.day = fecha;
    m_filtro.query = consulta;
    m_filtro.descending = descendente;
    m_eventos.clear();   // se reinicia la lista: la siguiente carga empieza en la primera página
    reloadEventos();
}

void Database::cargarMas()
{
    if (!m_databaseManager.isOpen() || !hayMas()) return;
    if (m_eventos.isEmpty()) return;

    const int antes = m_eventos.size();
    // Paginación por desplazamiento estable: evita saltos al llegar al último
    // registro cuando varias notas comparten la misma fecha de creación.
    const QList<Event> pagina = m_eventRepository.fetchPage(m_filtro, kTamanoPagina, antes);
    if (pagina.isEmpty()) {
        if (!m_eventRepository.lastError().isEmpty()) {
            setError(m_eventRepository.lastError());
        } else {
            m_total = antes;
            setError(QString());
            emit totalChanged();
        }
        return;
    }
    // Nunca se añade una nota que ya esté en la lista (evita repetidos)
    QSet<int> yaCargadas;
    for (const QVariant &v : std::as_const(m_eventos)) yaCargadas.insert(v.toMap().value(QStringLiteral("id")).toInt());
    int agregadas = 0;
    for (const Event &event : pagina) {
        if (yaCargadas.contains(event.id())) continue;
        m_eventos.append(event.toVariantMap());
        ++agregadas;
    }
    if (agregadas == 0) {          // nada nuevo: fin de la lista, no se vuelve a pedir
        m_total = antes;
        emit totalChanged();
        return;
    }
    if (agregadas < kTamanoPagina) m_total = m_eventos.size();   // última página
    emit paginaAgregada((antes + kTamanoPagina - 1) / kTamanoPagina);
    emit totalChanged();
    setError(QString());
}

QVariantList Database::paginaEventos(int indice) const
{
    const int desde = indice * kTamanoPagina;
    if (indice < 0 || desde >= m_eventos.size()) return {};
    return m_eventos.mid(desde, kTamanoPagina);
}

void Database::refrescarDias()
{
    const QStringList dias = m_eventRepository.creationDays();
    if (dias != m_dias) {
        m_dias = dias;
        emit diasChanged();
    }
}

void Database::reloadEventos()
{
    if (!m_databaseManager.isOpen()) {
        m_eventos.clear();
        m_total = 0;
        emit eventosChanged();
        emit totalChanged();
        return;
    }
    // Se vuelven a leer solo las notas que ya estaban cargadas (mínimo una página)
    const int cuantas = qMax(kTamanoPagina, int(m_eventos.size()));
    const QList<Event> eventos = m_eventRepository.fetchPage(m_filtro, cuantas, 0);
    m_eventos.clear();
    for (const Event &event : eventos) m_eventos.append(event.toVariantMap());
    m_total = m_eventRepository.count(m_filtro);
    if (int(eventos.size()) < cuantas) m_total = eventos.size();   // fin real de la lista
    if (!m_eventRepository.lastError().isEmpty()) setError(m_eventRepository.lastError());
    else setError(QString());
    refrescarDias();
    emit eventosChanged();
    emit totalChanged();
}

QVariantList Database::imagenesPendientes() const { return m_imageRepository.pendingImages(); }

bool Database::agregarEvento(const QString &titulo, const QString &fecha, const QString &hora,
                             const QString &notas, const QString &categoria, bool fijada)
{
    const QString cleanTitle = titulo.trimmed();
    if (cleanTitle.isEmpty()) { setError(QStringLiteral("El título no puede estar vacío.")); return false; }
    if (!m_databaseManager.isOpen() && !initDatabase()) return false;

    QSqlDatabase db = m_databaseManager.database();
    if (!db.transaction()) return false;

    const Event event(0, cleanTitle, fecha.trimmed(), hora.trimmed(), notas.trimmed(), QString(), categoria.trimmed(), fijada);
    if (!m_eventRepository.add(event)) {
        const QString error = m_eventRepository.lastError();
        db.rollback(); setError(error); return false;
    }

    const int eventId = m_eventRepository.lastInsertedId();
    if (eventId <= 0 || !m_imageRepository.saveDraftForEvent(eventId)) {
        const QString error = m_imageRepository.lastError();
        db.rollback(); m_imageRepository.rollbackDraftFiles(); setError(error); return false;
    }

    if (!db.commit()) {
        db.rollback(); m_imageRepository.rollbackDraftFiles(); return false;
    }

    m_imageRepository.confirmDraftSaved();
    emit imagenesPendientesChanged();
    setError(QString());
    reloadEventos();
    return true;
}

bool Database::actualizarEvento(int id, const QString &titulo, const QString &fecha,
                                const QString &hora, const QString &notas, const QString &categoria)
{
    const QString cleanTitle = titulo.trimmed();
    if (id <= 0 || cleanTitle.isEmpty()) { setError(QStringLiteral("El título no puede estar vacío.")); return false; }
    if (!m_databaseManager.isOpen() && !initDatabase()) return false;

    const Event event(id, cleanTitle, fecha.trimmed(), hora.trimmed(), notas.trimmed(), QString(), categoria.trimmed());
    if (!m_eventRepository.update(event)) { setError(m_eventRepository.lastError()); return false; }
    setError(QString());
    reloadEventos();
    return true;
}

bool Database::alternarFijada(int id, bool fijada)
{
    if (!m_databaseManager.isOpen() && !initDatabase()) return false;
    if (!m_eventRepository.setPinned(id, fijada)) return false;
    reloadEventos();
    return true;
}

bool Database::eliminarEvento(int id)
{
    if (!m_databaseManager.isOpen() && !initDatabase()) return false;
    m_imageRepository.removeAllForEvent(id);
    if (!m_eventRepository.remove(id)) { setError(m_eventRepository.lastError()); return false; }
    setError(QString());
    reloadEventos();
    return true;
}

bool Database::agregarImagenDesdeArchivo(int eventId, const QUrl &url)
{
    if (!m_databaseManager.isOpen() && !initDatabase()) return false;
    if (!m_imageRepository.addFromFile(eventId, url)) { setError(m_imageRepository.lastError()); return false; }
    setError(QString()); ++m_imagenesVersion; emit imagenesChanged(); return true;
}

bool Database::pegarImagenDesdePortapapeles(int eventId)
{
    if (!m_databaseManager.isOpen() && !initDatabase()) return false;
    if (!m_imageRepository.addFromClipboard(eventId)) { setError(m_imageRepository.lastError()); return false; }
    setError(QString()); ++m_imagenesVersion; emit imagenesChanged(); return true;
}

QVariantList Database::imagenesEvento(int eventId)
{
    if (!m_databaseManager.isOpen() && !initDatabase()) return {};
    return m_imageRepository.fetchForEvent(eventId);
}

bool Database::agregarImagenPendienteDesdeArchivo(const QUrl &url)
{
    if (!m_imageRepository.addDraftFromFile(url)) { setError(m_imageRepository.lastError()); return false; }
    setError(QString()); emit imagenesPendientesChanged(); return true;
}

bool Database::pegarImagenPendienteDesdePortapapeles()
{
    if (!m_imageRepository.addDraftFromClipboard()) { setError(m_imageRepository.lastError()); return false; }
    setError(QString()); emit imagenesPendientesChanged(); return true;
}

bool Database::eliminarImagenPendiente(int index)
{
    if (!m_imageRepository.removePendingImage(index)) { setError(m_imageRepository.lastError()); return false; }
    setError(QString()); emit imagenesPendientesChanged(); return true;
}

void Database::limpiarImagenesPendientes()
{
    m_imageRepository.clearPendingImages(); setError(QString()); emit imagenesPendientesChanged();
}

bool Database::portapapelesContieneImagen() const { return m_imageRepository.clipboardHasImage(); }

bool Database::eliminarImagen(int imageId)
{
    if (!m_databaseManager.isOpen() && !initDatabase()) return false;
    if (!m_imageRepository.removeImage(imageId)) { setError(m_imageRepository.lastError()); return false; }
    setError(QString()); ++m_imagenesVersion; emit imagenesChanged(); return true;
}

QVariantList Database::recordatoriosEvento(int eventId)
{
    if (!m_databaseManager.isOpen()) return {};
    return m_reminderManager.fetchForEvent(eventId);
}

bool Database::agregarRecordatorio(int eventId, const QString &fechaHora, const QString &repeticion)
{
    if (!m_databaseManager.isOpen() && !initDatabase()) return false;
    if (!m_reminderManager.add(eventId, fechaHora, repeticion)) { setError(m_reminderManager.lastError()); return false; }
    setError(QString()); return true;
}

bool Database::posponerRecordatorio(int eventId, const QString &titulo, int minutos)
{
    if (!m_databaseManager.isOpen() && !initDatabase()) return false;
    return m_reminderManager.snooze(eventId, titulo, minutos);
}

bool Database::eliminarRecordatorio(int id)
{
    if (!m_databaseManager.isOpen() && !initDatabase()) return false;
    if (!m_reminderManager.remove(id)) { setError(m_reminderManager.lastError()); return false; }
    setError(QString()); return true;
}

void Database::cargarCategorias()
{
    m_categorias.clear();
    if (m_databaseManager.isOpen()) {
        QSqlQuery query(m_databaseManager.database());
        if (query.exec(QStringLiteral("SELECT nombre FROM categorias ORDER BY orden, nombre COLLATE NOCASE"))) {
            while (query.next()) m_categorias.append(query.value(0).toString());
        }
    }
    emit categoriasChanged();
}

bool Database::agregarCategoria(const QString &nombre)
{
    const QString limpio = nombre.trimmed();
    if (limpio.isEmpty() || limpio.size() > 30) { setError(QStringLiteral("Nombre inválido.")); return false; }
    if (!m_databaseManager.isOpen() && !initDatabase()) return false;

    QSqlQuery query(m_databaseManager.database());
    query.prepare(QStringLiteral("INSERT INTO categorias (nombre, orden) VALUES (:nombre, COALESCE((SELECT MAX(orden) + 1 FROM categorias), 0))"));
    query.bindValue(QStringLiteral(":nombre"), limpio);
    if (!query.exec()) { setError(QStringLiteral("Ya existe esa categoría.")); return false; }
    setError(QString()); cargarCategorias(); return true;
}

bool Database::reordenarCategorias(const QStringList &nombres)
{
    if (!m_databaseManager.isOpen() && !initDatabase()) return false;
    QSqlDatabase db = m_databaseManager.database();
    if (!db.transaction()) return false;
    QSqlQuery update(db);
    update.prepare(QStringLiteral("UPDATE categorias SET orden = :orden WHERE nombre = :nombre COLLATE NOCASE"));
    QSet<QString> vistos;
    int orden = 0;
    for (const QString &nombre : nombres) {
        const QString clave = nombre.toCaseFolded();
        if (nombre.isEmpty() || vistos.contains(clave)) continue;
        vistos.insert(clave);
        update.bindValue(QStringLiteral(":orden"), orden++);
        update.bindValue(QStringLiteral(":nombre"), nombre);
        if (!update.exec() || update.numRowsAffected() == 0) {
            db.rollback();
            setError(QStringLiteral("No se pudo actualizar el orden de las categorías."));
            return false;
        }
        update.finish();
    }
    if (!db.commit()) { db.rollback(); setError(QStringLiteral("No se pudo guardar el orden de las categorías.")); return false; }
    setError(QString()); cargarCategorias(); return true;
}

bool Database::eliminarCategoria(const QString &nombre)
{
    if (!m_databaseManager.isOpen() && !initDatabase()) return false;
    QSqlDatabase db = m_databaseManager.database();
    if (!db.transaction()) return false;

    QSqlQuery seleccionar(db);
    seleccionar.prepare(QStringLiteral("SELECT id FROM eventos WHERE categoria = :nombre COLLATE NOCASE"));
    seleccionar.bindValue(QStringLiteral(":nombre"), nombre);
    if (!seleccionar.exec()) {
        db.rollback();
        setError(seleccionar.lastError().text());
        return false;
    }

    QList<int> idsNotas;
    QStringList rutasImagenes;
    while (seleccionar.next()) {
        const int id = seleccionar.value(0).toInt();
        idsNotas.append(id);

        QSqlQuery seleccionarImagenes(db);
        seleccionarImagenes.prepare(QStringLiteral("SELECT ruta FROM imagenes_eventos WHERE evento_id = :id"));
        seleccionarImagenes.bindValue(QStringLiteral(":id"), id);
        if (!seleccionarImagenes.exec()) {
            db.rollback();
            setError(seleccionarImagenes.lastError().text());
            return false;
        }
        while (seleccionarImagenes.next())
            rutasImagenes.append(seleccionarImagenes.value(0).toString());
    }

    for (const int id : idsNotas) {
        QSqlQuery borrarDependencias(db);
        borrarDependencias.prepare(QStringLiteral(
            "DELETE FROM recordatorios WHERE evento_id = :id"));
        borrarDependencias.bindValue(QStringLiteral(":id"), id);
        if (!borrarDependencias.exec()) {
            db.rollback();
            setError(borrarDependencias.lastError().text());
            return false;
        }

        borrarDependencias.prepare(QStringLiteral(
            "DELETE FROM imagenes_eventos WHERE evento_id = :id"));
        borrarDependencias.bindValue(QStringLiteral(":id"), id);
        if (!borrarDependencias.exec()) {
            db.rollback();
            setError(borrarDependencias.lastError().text());
            return false;
        }

        borrarDependencias.prepare(QStringLiteral(
            "DELETE FROM sync_ids WHERE event_id = :id"));
        borrarDependencias.bindValue(QStringLiteral(":id"), id);
        borrarDependencias.exec();
    }

    QSqlQuery borrar(db);
    borrar.prepare(QStringLiteral(
        "DELETE FROM eventos WHERE categoria = :nombre COLLATE NOCASE"));
    borrar.bindValue(QStringLiteral(":nombre"), nombre);

    QSqlQuery borrarCategoria(db);
    borrarCategoria.prepare(QStringLiteral("DELETE FROM categorias WHERE nombre = :nombre COLLATE NOCASE"));
    borrarCategoria.bindValue(QStringLiteral(":nombre"), nombre);

    if (!borrar.exec() || !borrarCategoria.exec() || !db.commit()) {
        db.rollback();
        setError(db.lastError().text());
        return false;
    }

    for (const QString &ruta : rutasImagenes) {
        QSqlQuery usada(db);
        usada.prepare(QStringLiteral("SELECT COUNT(*) FROM imagenes_eventos WHERE ruta = :ruta"));
        usada.bindValue(QStringLiteral(":ruta"), ruta);
        if (usada.exec() && usada.next() && usada.value(0).toInt() == 0)
            QFile::remove(ruta);
    }

    setError(QString());
    ++m_imagenesVersion;
    emit imagenesChanged();
    cargarCategorias();
    reloadEventos();
    return true;
}

bool Database::renombrarCategoria(const QString &actual, const QString &nuevo)
{
    const QString limpio = nuevo.trimmed();
    if (actual.isEmpty() || limpio.isEmpty() || limpio.size() > 30) { setError(QStringLiteral("Nombre inválido.")); return false; }
    if (!m_databaseManager.isOpen() && !initDatabase()) return false;
    if (limpio == actual) { setError(QString()); return true; }

    QSqlDatabase db = m_databaseManager.database();

    // Otra categoría con el mismo nombre (sin distinguir mayúsculas). Cambiar solo
    // las mayúsculas del propio nombre sí está permitido.
    if (limpio.compare(actual, Qt::CaseInsensitive) != 0 && m_categorias.contains(limpio, Qt::CaseInsensitive)) {
        setError(QStringLiteral("Ya existe esa categoría."));
        return false;
    }
    if (!db.transaction()) return false;

    QSqlQuery cat(db);
    cat.prepare(QStringLiteral("UPDATE categorias SET nombre = :nuevo WHERE nombre = :actual COLLATE NOCASE"));
    cat.bindValue(QStringLiteral(":nuevo"), limpio);
    cat.bindValue(QStringLiteral(":actual"), actual);

    QSqlQuery notas(db);
    notas.prepare(QStringLiteral("UPDATE eventos SET categoria = :nuevo WHERE categoria = :actual COLLATE NOCASE"));
    notas.bindValue(QStringLiteral(":nuevo"), limpio);
    notas.bindValue(QStringLiteral(":actual"), actual);

    if (!cat.exec() || !notas.exec() || !db.commit()) {
        db.rollback();
        setError(QStringLiteral("No se pudo renombrar la categoría."));
        return false;
    }
    setError(QString());
    cargarCategorias();
    reloadEventos();
    return true;
}

void Database::copiarTextoAlPortapapeles(const QString &texto)
{
    if (QGuiApplication::clipboard()) {
        QGuiApplication::clipboard()->setText(texto);
        emit operacionCompletada(QStringLiteral("Texto copiado al portapapeles."));
    }
}

bool Database::copiarImagenAlPortapapeles(const QUrl &imageUrl)
{
    const QString localPath = imageUrl.toLocalFile();
    if (localPath.isEmpty()) return false;
    QImage img(localPath);
    if (img.isNull()) return false;
    if (QGuiApplication::clipboard()) {
        QGuiApplication::clipboard()->setImage(img);
        emit operacionCompletada(QStringLiteral("Imagen copiada al portapapeles."));
        return true;
    }
    return false;
}

void Database::enfocarVentana(QWindow *win, bool siempreEncima)
{
    // [reparar_agenda] Solo se cambia la marca «siempre encima»; el resto
    // de las marcas de la ventana (borde, tipo) se respeta como está.
    if (!win)
        return;

    Qt::WindowFlags flags = win->flags();

    if (siempreEncima)
        flags |= Qt::WindowStaysOnTopHint;
    else
        flags &= ~Qt::WindowStaysOnTopHint;

    if (win->flags() != flags) {
        const bool eraVisible = win->isVisible();

        win->setFlags(flags);

        if (eraVisible)
            win->show();
    }

    if (siempreEncima) {
        if (!win->isVisible())
            win->show();

        win->raise();
        win->requestActivate();
    }
}

QString Database::carpetaTemas() const
{
    const QString dir = QDir(resolverCarpetaAgendaHome()).filePath(QSysInfo::productType().startsWith("windows") ? "themes" : "temas");
    QDir().mkpath(dir);
    return dir;
}

void Database::asegurarTemasPorDefecto()
{
    const QString dirPath = carpetaTemas();
    QDir().mkpath(dirPath);

    auto escribirSiNoExiste = [&](const QString &archivo, const QByteArray &contenido) {
        const QString fullPath = QDir(dirPath).filePath(archivo);
        if (!QFile::exists(fullPath)) {
            QFile f(fullPath);
            if (f.open(QIODevice::WriteOnly)) { f.write(contenido); f.close(); }
        }
    };

    escribirSiNoExiste(QStringLiteral("noche.json"), R"({
  "nombre": "Noche",
  "corcho": false,
  "grosorMarco": 1,
  "radioNota": 12,
  "fondoVentana": "#0f172a",
  "marco": "#334155",
  "panel": "#1e293b",
  "panelBorde": "#334155",
  "tarjeta": "#0f172a",
  "tarjetaBorde": "#334155",
  "notasAdhesivas": [],
  "texto": "#f8fafc",
  "textoSuave": "#cbd5e1",
  "textoTenue": "#94a3b8",
  "textoPanel": "#f8fafc",
  "textoPanelTenue": "#94a3b8",
  "acento": "#38bdf8",
  "acentoPresionado": "#0ea5e9",
  "acentoTexto": "#0f172a",
  "seleccion": "#1e3a5f",
  "aviso": "#fbbf24",
  "peligro": "#f87171",
  "lineaGrupo": "#334155",
  "dialogoFondo": "#1e293b",
  "campo": "#0b1324",
  "boton": "#334155",
  "textoBoton": "#e2e8f0",
  "relojFondo": "#1affffff",
  "relojBorde": "#33ffffff"
})");

    escribirSiNoExiste(QStringLiteral("rosa.json"), R"({
  "nombre": "Rosa pastel",
  "corcho": false,
  "grosorMarco": 1,
  "radioNota": 16,
  "fondoVentana": "#f6d5e2",
  "marco": "#f2bdd2",
  "panel": "#fff1f6",
  "panelBorde": "#f2bdd2",
  "tarjeta": "#ffffff",
  "tarjetaBorde": "#f4c6d9",
  "notasAdhesivas": [],
  "texto": "#5a2641",
  "textoSuave": "#7d4562",
  "textoTenue": "#b0809a",
  "textoPanel": "#6b2a4b",
  "textoPanelTenue": "#b0809a",
  "acento": "#f48fb1",
  "acentoPresionado": "#ec6c9c",
  "acentoTexto": "#4a1630",
  "seleccion": "#fde0ec",
  "aviso": "#c77700",
  "peligro": "#d6336c",
  "lineaGrupo": "#f2bdd2",
  "dialogoFondo": "#fff7fa",
  "campo": "#ffffff",
  "boton": "#fbd5e3",
  "textoBoton": "#6b2a4b",
  "relojFondo": "#cc5b86",
  "relojBorde": "#33ffffff"
})");

    escribirSiNoExiste(QStringLiteral("corcho.json"), R"({
  "nombre": "Corcho y notas adhesivas",
  "corcho": true,
  "grosorMarco": 7,
  "radioNota": 3,
  "fondoVentana": "#4a2f17",
  "marco": "#6d4425",
  "panel": "#c8a06a",
  "panelBorde": "#6d4425",
  "tarjeta": "#fff8e1",
  "tarjetaBorde": "#33000000",
  "notasAdhesivas": ["#fff176", "#f8bbd0", "#b3e5fc", "#c5e1a5", "#ffcc80", "#d1c4e9"],
  "texto": "#3b2a14",
  "textoSuave": "#4f3a1d",
  "textoTenue": "#7a6238",
  "textoPanel": "#2e1c0a",
  "textoPanelTenue": "#5a3d1a",
  "acento": "#b23a2e",
  "acentoPresionado": "#8f2d24",
  "acentoTexto": "#fff8e1",
  "seleccion": "#ffe9a8",
  "aviso": "#a35c00",
  "peligro": "#b3261e",
  "lineaGrupo": "#7a5530",
  "dialogoFondo": "#f6e7c8",
  "campo": "#fffdf5",
  "boton": "#e8d3a6",
  "textoBoton": "#3b2a14",
  "relojFondo": "#d92a1a0a",
  "relojBorde": "#33ffffff"
})");

    escribirSiNoExiste(QStringLiteral("aero.json"), R"JSON({
  "nombre": "Aero (Windows 7)",
  "corcho": false,
  "cristal": true,
  "grosorMarco": 1,
  "radioNota": 6,
  "fondoNormal": "aero/aero-normal.jpg",
  "fondoCompacto": "aero/aero-compacto.jpg",
  "fondoImagenOpacidad": 1.0,
  "fondoDesenfoque": 0.12,
  "cristalBrillo": "#d9f1ff",
  "fondoVentana": "#163d63",
  "marco": "#2878b8",
  "panel": "#b3143a5e",
  "panelBorde": "#78b9e8",
  "tarjeta": "#99163d63",
  "tarjetaBorde": "#78b9e8",
  "notasAdhesivas": [],
  "texto": "#eaf7ff",
  "textoSuave": "#cfe6f7",
  "textoTenue": "#9ec6e4",
  "textoPanel": "#f2fbff",
  "textoPanelTenue": "#b6d6ee",
  "acento": "#78b9e8",
  "acentoPresionado": "#2878b8",
  "acentoTexto": "#0b2540",
  "seleccion": "#4d78b9e8",
  "aviso": "#ffd479",
  "peligro": "#ff9b9b",
  "lineaGrupo": "#5c93bf",
  "dialogoFondo": "#163d63",
  "campo": "#0b2540",
  "boton": "#2878b8",
  "textoBoton": "#eaf7ff",
  "relojFondo": "#33d9f1ff",
  "relojBorde": "#78b9e8"
})JSON");

    asegurarFondosAero();
}

namespace {
const QString kAeroNormal = QStringLiteral("aero/aero-normal.jpg");
const QString kAeroCompacto = QStringLiteral("aero/aero-compacto.jpg");
}

// Las imágenes de Aero viven en <carpeta de temas>/aero/. Los originales van
// incluidos en el ejecutable y se copian ahí la primera vez (o si faltan).
// Cuando el usuario elige una imagen, se sobrescribe el archivo correspondiente.
void Database::asegurarFondosAero()
{
    const QString dirAero = QDir(carpetaTemas()).filePath(QStringLiteral("aero"));
    QDir().mkpath(dirAero);

    const QStringList nombres = { QStringLiteral("aero-normal.jpg"), QStringLiteral("aero-compacto.jpg") };
    for (const QString &nombre : nombres) {
        const QString destino = QDir(dirAero).filePath(nombre);
        if (QFileInfo::exists(destino)) continue;
        QFile::copy(QStringLiteral(":/aero/") + nombre, destino);
        QFile::setPermissions(destino, QFile::permissions(destino) | QFileDevice::WriteOwner);
    }

    // Temas Aero creados por versiones anteriores apuntaban a qrc:/ o a fondos/…:
    // se redirigen a las imágenes de la carpeta aero.
    const QString rutaJson = QDir(carpetaTemas()).filePath(QStringLiteral("aero.json"));
    QFile f(rutaJson);
    if (!f.open(QIODevice::ReadOnly)) return;
    const QJsonDocument doc = QJsonDocument::fromJson(f.readAll());
    f.close();
    if (!doc.isObject()) return;

    QJsonObject obj = doc.object();
    bool cambiado = false;
    auto corregir = [&](const QString &clave, const QString &correcta) {
        if (obj.value(clave).toString() != correcta) { obj.insert(clave, correcta); cambiado = true; }
    };
    corregir(QStringLiteral("fondoNormal"), kAeroNormal);
    corregir(QStringLiteral("fondoCompacto"), kAeroCompacto);
    if (!cambiado) return;

    if (f.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        f.write(QJsonDocument(obj).toJson(QJsonDocument::Indented));
        f.close();
    }
}

void Database::recargarTemas()
{
    asegurarTemasPorDefecto();
    QVariantMap nuevosTemas;
    QDir dir(carpetaTemas());
    const QFileInfoList archivos = dir.entryInfoList(QStringList() << QStringLiteral("*.json"), QDir::Files, QDir::Name);
    for (const QFileInfo &info : archivos) {
        QFile f(info.absoluteFilePath());
        if (!f.open(QIODevice::ReadOnly)) continue;
        const QJsonDocument doc = QJsonDocument::fromJson(f.readAll());
        f.close();
        if (!doc.isObject()) continue;
        QVariantMap mapa = doc.object().toVariantMap();
        const QString clave = info.baseName();
        if (!mapa.contains(QStringLiteral("nombre"))) mapa.insert(QStringLiteral("nombre"), clave);

        // Imágenes de fondo: rutas absolutas, qrc:/... o relativas a la carpeta del tema
        const QStringList clavesFondo = { QStringLiteral("fondoNormal"), QStringLiteral("fondoCompacto") };
        for (const QString &claveFondo : clavesFondo) {
            if (!mapa.contains(claveFondo)) continue;
            const QString valor = mapa.value(claveFondo).toString().trimmed();
            if (valor.isEmpty()) { mapa.remove(claveFondo); continue; }
            const QString esquema = QUrl(valor).scheme();
            if (esquema == QStringLiteral("qrc") || esquema == QStringLiteral("file")
                || esquema == QStringLiteral("http") || esquema == QStringLiteral("https")) {
                mapa.insert(claveFondo, valor);
            } else {
                const QFileInfo archivoFondo(QDir(info.absolutePath()).filePath(valor));
                QUrl url = QUrl::fromLocalFile(archivoFondo.absoluteFilePath());
                // Si el archivo se reemplaza, la nueva fecha fuerza a QML a recargarlo
                if (archivoFondo.exists())
                    url.setQuery(QStringLiteral("v=%1").arg(archivoFondo.lastModified().toMSecsSinceEpoch()));
                mapa.insert(claveFondo, url.toString());
            }
        }

        nuevosTemas.insert(clave, mapa);
    }
    m_temas = nuevosTemas;
    emit temasChanged();
}

void Database::abrirCarpetaTemas()
{
    asegurarTemasPorDefecto();
    QDesktopServices::openUrl(QUrl::fromLocalFile(carpetaTemas()));
}

bool Database::inicioAutomatico() const
{
#ifdef Q_OS_WIN
    QSettings r("HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Run", QSettings::NativeFormat);
    return r.contains("MiAgendaDigital");
#endif
    const QString autostartFile = QStandardPaths::writableLocation(QStandardPaths::ConfigLocation)
                                + QStringLiteral("/autostart/miagendadigital.desktop");
    return QFile::exists(autostartFile);
}

void Database::setInicioAutomatico(bool activar)
{
#ifdef Q_OS_WIN
    QSettings r("HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Run", QSettings::NativeFormat);
    if (activar) r.setValue("MiAgendaDigital", "\"" + QDir::toNativeSeparators(QCoreApplication::applicationFilePath()) + "\" --minimized");
    else r.remove("MiAgendaDigital");
    emit inicioAutomaticoChanged();
    return;
#endif
    const QString autostartDir = QStandardPaths::writableLocation(QStandardPaths::ConfigLocation)
                               + QStringLiteral("/autostart");
    const QString autostartFile = autostartDir + QStringLiteral("/miagendadigital.desktop");

    if (activar) {
        QDir().mkpath(autostartDir);
        QFile f(autostartFile);
        if (f.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
            QString contenido = QStringLiteral(
                "[Desktop Entry]\n"
                "Type=Application\n"
                "Name=Mi Agenda Digital\n"
                "Exec=\"%1\" --minimized\n"
                "Icon=%2\n"
                "Terminal=false\n"
                "Categories=Utility;Office;\n"
                "X-GNOME-Autostart-enabled=true\n"
            ).arg(qEnvironmentVariableIsEmpty("APPIMAGE") ? QCoreApplication::applicationFilePath() : qEnvironmentVariable("APPIMAGE"), rutaIconoApp());
            f.write(contenido.toUtf8());
            f.close();
        }
    } else {
        QFile::remove(autostartFile);
    }
    emit inicioAutomaticoChanged();
}

bool Database::exportarZip(const QUrl &destinoUrl, const QString &categoria)
{
    if (!m_databaseManager.isOpen() && !initDatabase()) return false;

    QString destPath = destinoUrl.toLocalFile();
    if (destPath.isEmpty()) {
        setError(QStringLiteral("Ruta de destino vacía."));
        return false;
    }
    if (!destPath.endsWith(QStringLiteral(".zip"), Qt::CaseInsensitive))
        destPath += QStringLiteral(".zip");

    QTemporaryDir tempDir;
    if (!tempDir.isValid()) {
        setError(QStringLiteral("No se pudo crear directorio temporal."));
        return false;
    }

    const QString exportRoot = tempDir.path();
    const QString exportImgDir = exportRoot + QStringLiteral("/imagenes");
    QDir().mkpath(exportImgDir);

    QJsonArray notasArray;
    const QList<Event> eventos = m_eventRepository.fetchAll();
    int notasExportadas = 0;
    for (const Event &ev : eventos) {
        // Exportación por categoría: se omiten las notas de otras categorías.
        if (!categoria.isEmpty() && ev.category().compare(categoria, Qt::CaseInsensitive) != 0)
            continue;
        ++notasExportadas;

        QJsonObject obj;
        obj[QStringLiteral("titulo")] = ev.title();
        obj[QStringLiteral("fecha")] = ev.date();
        obj[QStringLiteral("hora")] = ev.time();
        obj[QStringLiteral("notas")] = ev.notes();
        obj[QStringLiteral("fechaCreacion")] = ev.creationDate();
        obj[QStringLiteral("categoria")] = ev.category();
        obj[QStringLiteral("fijada")] = ev.pinned();

        QJsonArray imgsArray;
        const QVariantList imgs = m_imageRepository.fetchForEvent(ev.id());
        for (const QVariant &v : imgs) {
            const QVariantMap m = v.toMap();
            QString srcAbsPath = m.value(QStringLiteral("ruta")).toString();
            QFileInfo fi(srcAbsPath);
            if (!fi.exists()) {
                QString alt = QDir(QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + QStringLiteral("/MiAgendaDigital/imagenes")).filePath(fi.fileName());
                if (QFile::exists(alt)) fi.setFile(alt);
            }
            if (fi.exists() && fi.isFile()) {
                const QString fileName = fi.fileName();
                QFile::copy(fi.absoluteFilePath(), QDir(exportImgDir).filePath(fileName));
                imgsArray.append(fileName);
            }
        }
        obj[QStringLiteral("imagenes")] = imgsArray;
        notasArray.append(obj);
    }

    if (!categoria.isEmpty() && notasExportadas == 0) {
        setError(QStringLiteral("No hay notas en la categoría «%1».").arg(categoria));
        return false;
    }

    QJsonObject rootObj;
    if (!categoria.isEmpty())
        rootObj[QStringLiteral("categoriaExportada")] = categoria;
    rootObj[QStringLiteral("version")] = 2;
    rootObj[QStringLiteral("exportado")] = QDateTime::currentDateTime().toString(Qt::ISODate);
    rootObj[QStringLiteral("notas")] = notasArray;

    QFile jsonFile(QDir(exportRoot).filePath(QStringLiteral("agenda.json")));
    if (!jsonFile.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        setError(QStringLiteral("No se pudo escribir agenda.json."));
        return false;
    }
    jsonFile.write(QJsonDocument(rootObj).toJson(QJsonDocument::Indented));
    jsonFile.close();

    QFile::remove(destPath);

    bool zipOk = false;
#ifdef MIAGENDA_HAS_QZIP
    zipOk = crearZipQt(exportRoot, destPath);
#endif
    if (!zipOk) {
        QFile::remove(destPath);
        zipOk = crearZipNativo(exportRoot, destPath);
    }

    if (!zipOk || !QFile::exists(destPath)) {
        setError(QStringLiteral("No se pudo generar el archivo ZIP en: ") + destPath);
        return false;
    }

    setError(QString());
    emit operacionCompletada(categoria.isEmpty()
        ? QStringLiteral("ZIP exportado correctamente.")
        : QStringLiteral("ZIP de la categoría «%1» exportado correctamente (%2 notas).").arg(categoria).arg(notasExportadas));
    return true;
}

bool Database::importarZip(const QUrl &origenUrl)
{
    const QString srcPath = origenUrl.toLocalFile();
    if (srcPath.isEmpty() || !QFile::exists(srcPath)) {
        setError(QStringLiteral("Archivo ZIP no encontrado."));
        emit operacionCompletada(QStringLiteral("No se pudo importar: archivo ZIP no encontrado."));
        return false;
    }

    QTemporaryDir tempDir;
    if (!tempDir.isValid()) return false;

    bool extracted = extraerZipNativo(srcPath, tempDir.path());
#ifdef MIAGENDA_HAS_QZIP
    if (!extracted) extracted = extraerZipQt(srcPath, tempDir.path());
#endif
    if (!extracted) {
        QProcess unzipProc;
        unzipProc.start(QStringLiteral("unzip"), QStringList() << QStringLiteral("-o") << srcPath << QStringLiteral("-d") << tempDir.path());
        if (unzipProc.waitForFinished(120000) && unzipProc.exitCode() == 0) {
            extracted = true;
        } else {
#ifdef Q_OS_WIN
            // Windows no incluye unzip.exe de forma predeterminada. Expand-Archive
            // está disponible en Windows PowerShell y admite los ZIP creados aquí.
            QProcess powershellProc;
            QString escapedSrcPath = srcPath;
            escapedSrcPath.replace(QLatin1Char('\''), QStringLiteral("''"));
            QString escapedDestinationPath = tempDir.path();
            escapedDestinationPath.replace(QLatin1Char('\''), QStringLiteral("''"));
            const QString script = QStringLiteral("Expand-Archive -LiteralPath '%1' -DestinationPath '%2' -Force")
                .arg(escapedSrcPath, escapedDestinationPath);
            powershellProc.start(QStringLiteral("powershell.exe"),
                QStringList() << QStringLiteral("-NoProfile") << QStringLiteral("-NonInteractive")
                              << QStringLiteral("-ExecutionPolicy") << QStringLiteral("Bypass")
                              << QStringLiteral("-Command") << script);
            if (powershellProc.waitForFinished(120000) && powershellProc.exitStatus() == QProcess::NormalExit
                && powershellProc.exitCode() == 0) extracted = true;
#endif
            if (!extracted) {
                QProcess bsdtarProc;
                bsdtarProc.start(QStringLiteral("tar"), QStringList() << QStringLiteral("-xf") << srcPath << QStringLiteral("-C") << tempDir.path());
                if (bsdtarProc.waitForFinished(120000) && bsdtarProc.exitCode() == 0) extracted = true;
            }
        }
    }

    if (!extracted) {
        setError(QStringLiteral("No se pudo leer el ZIP: el archivo está dañado o no es un respaldo de la agenda."));
        emit operacionCompletada(QStringLiteral("No se pudo importar: el ZIP está dañado o no es un respaldo."));
        return false;
    }

    QFile jsonFile(QDir(tempDir.path()).filePath(QStringLiteral("agenda.json")));
    if (!jsonFile.open(QIODevice::ReadOnly)) {
        setError(QStringLiteral("El ZIP no contiene agenda.json."));
        emit operacionCompletada(QStringLiteral("No se pudo importar: el ZIP no contiene agenda.json."));
        return false;
    }

    const QJsonDocument doc = QJsonDocument::fromJson(jsonFile.readAll());
    jsonFile.close();
    if (!doc.isObject()) {
        setError(QStringLiteral("JSON inválido."));
        emit operacionCompletada(QStringLiteral("No se pudo importar: agenda.json no es válido."));
        return false;
    }

    const QJsonArray notasArray = doc.object().value(QStringLiteral("notas")).toArray();
    const QList<Event> existentes = m_eventRepository.fetchAll();

    int importadas = 0, omitidas = 0;
    for (const QJsonValue &val : notasArray) {
        if (!val.isObject()) continue;
        const QJsonObject obj = val.toObject();
        const QString titulo = obj.value(QStringLiteral("titulo")).toString().trimmed();
        const QString notas = obj.value(QStringLiteral("notas")).toString().trimmed();
        const QString fechaCreacion = obj.value(QStringLiteral("fechaCreacion")).toString();
        const QString categoria = obj.value(QStringLiteral("categoria")).toString().trimmed();
        const bool fijada = obj.value(QStringLiteral("fijada")).toBool(false);

        bool duplicada = false;
        for (const Event &ex : existentes) {
            if (ex.title().trimmed() == titulo && ex.notes().trimmed() == notas &&
                (fechaCreacion.isEmpty() || ex.creationDate() == fechaCreacion)) {
                duplicada = true;
                break;
            }
        }
        if (duplicada) { ++omitidas; continue; }

        if (!categoria.isEmpty()) agregarCategoria(categoria);

        Event nuevo(0, titulo, obj.value(QStringLiteral("fecha")).toString(),
                    obj.value(QStringLiteral("hora")).toString(), notas, fechaCreacion, categoria, fijada);

        if (m_eventRepository.addWithCreationDate(nuevo, fechaCreacion)) {
            const int nuevoId = m_eventRepository.lastInsertedId();
            const QJsonArray imgs = obj.value(QStringLiteral("imagenes")).toArray();
            for (const QJsonValue &imgVal : imgs) {
                const QString extractedImg = QDir(tempDir.path()).filePath(QStringLiteral("imagenes/") + imgVal.toString());
                if (QFile::exists(extractedImg)) m_imageRepository.addFromFile(nuevoId, QUrl::fromLocalFile(extractedImg));
            }
            ++importadas;
        }
    }

    cargarCategorias();
    reloadEventos();
    setError(QString());
    emit operacionCompletada(QStringLiteral("Importación: %1 nuevas, %2 duplicadas omitidas.").arg(importadas).arg(omitidas));
    return true;
}

bool Database::exportarPdf(const QUrl &destinoUrl, const QString &categoria)
{
    QString destPath = destinoUrl.toLocalFile();
    if (destPath.isEmpty()) return false;

    // Exportación por categoría: solo las notas de esa categoría.
    QList<Event> listaNotas;
    for (const Event &ev : m_eventRepository.fetchAll()) {
        if (categoria.isEmpty() || ev.category().compare(categoria, Qt::CaseInsensitive) == 0)
            listaNotas.append(ev);
    }
    if (!categoria.isEmpty() && listaNotas.isEmpty()) {
        setError(QStringLiteral("No hay notas en la categoría «%1».").arg(categoria));
        return false;
    }
    if (!destPath.endsWith(QStringLiteral(".pdf"), Qt::CaseInsensitive)) destPath += QStringLiteral(".pdf");

    QPdfWriter writer(destPath);
    writer.setPageSize(QPageSize(QPageSize::A4));
    writer.setPageMargins(QMarginsF(15, 15, 15, 15), QPageLayout::Millimeter);
    writer.setResolution(150);

    QPainter painter(&writer);
    if (!painter.isActive()) { setError(QStringLiteral("No se pudo crear el PDF.")); return false; }

    const int pageWidth = writer.width();
    const int pageHeight = writer.height();
    int y = 0;

    QFont titleFont(QStringLiteral("Sans"), 18, QFont::Bold);
    QFont noteTitleFont(QStringLiteral("Sans"), 12, QFont::Bold);
    QFont metaFont(QStringLiteral("Sans"), 9, QFont::StyleItalic);
    QFont bodyFont(QStringLiteral("Sans"), 10);

    painter.setFont(titleFont);
    painter.setPen(QColor("#1e293b"));
    painter.drawText(QRect(0, y, pageWidth, 60), Qt::AlignLeft | Qt::AlignVCenter,
                     QStringLiteral("Mi Agenda Digital — ") + (categoria.isEmpty() ? QString() : categoria + QStringLiteral(" — "))
                     + QDateTime::currentDateTime().toString(QStringLiteral("dd/MM/yyyy HH:mm")));
    y += 75;

    for (const Event &ev : listaNotas) {
        if (y > pageHeight - 250) { writer.newPage(); y = 0; }
        painter.setPen(QPen(QColor("#cbd5e1"), 2));
        painter.drawLine(0, y, pageWidth, y);
        y += 15;

        painter.setFont(noteTitleFont);
        painter.setPen(QColor("#0f172a"));
        const QString tituloTexto = (ev.pinned() ? QStringLiteral("📌 ") : QString()) + ev.title();
        QRect titleRect = painter.boundingRect(QRect(0, y, pageWidth, 200), Qt::TextWordWrap, tituloTexto);
        painter.drawText(titleRect, Qt::TextWordWrap, tituloTexto);
        y += titleRect.height() + 6;

        painter.setFont(metaFont);
        painter.setPen(QColor("#64748b"));
        QString meta = ev.creationDate().left(16).replace(QLatin1Char('T'), QLatin1Char(' '));
        if (!ev.category().isEmpty()) meta += QStringLiteral("  |  ") + ev.category();
        painter.drawText(QRect(0, y, pageWidth, 35), Qt::AlignLeft, meta);
        y += 38;

        if (!ev.notes().isEmpty()) {
            painter.setFont(bodyFont);
            painter.setPen(QColor("#334155"));
            QRect bodyRect = painter.boundingRect(QRect(0, y, pageWidth, pageHeight - y - 40), Qt::TextWordWrap, ev.notes());
            painter.drawText(bodyRect, Qt::TextWordWrap, ev.notes());
            y += bodyRect.height() + 14;
        }

        const QVariantList imgs = m_imageRepository.fetchForEvent(ev.id());
        if (!imgs.isEmpty()) {
            int xImg = 0, maxRowH = 0;
            for (const QVariant &v : imgs) {
                QImage img(v.toMap().value(QStringLiteral("ruta")).toString());
                if (img.isNull()) continue;
                QImage scaled = img.scaled(260, 200, Qt::KeepAspectRatio, Qt::SmoothTransformation);
                if (xImg + scaled.width() > pageWidth) { xImg = 0; y += maxRowH + 12; maxRowH = 0; }
                if (y + scaled.height() > pageHeight - 40) { writer.newPage(); y = 0; xImg = 0; maxRowH = 0; }
                painter.drawImage(xImg, y, scaled);
                xImg += scaled.width() + 15;
                maxRowH = qMax(maxRowH, scaled.height());
            }
            if (maxRowH > 0) y += maxRowH + 18;
        }
        y += 12;
    }

    painter.end();
    setError(QString());
    emit operacionCompletada(categoria.isEmpty()
        ? QStringLiteral("PDF exportado correctamente.")
        : QStringLiteral("PDF de la categoría «%1» exportado correctamente.").arg(categoria));
    return true;
}


void Database::ponerVentanaEncima(QObject *ventana, bool activar)
{
    if (!ventana) return;
    QWindow *win = qobject_cast<QWindow *>(ventana);
    if (!win) {
        win = ventana->property("window").value<QWindow *>();
    }
    if (!win) return;

    win->setFlag(Qt::WindowStaysOnTopHint, activar);
    if (activar) {
        win->show();
        win->raise();
        win->requestActivate();
    }
}

// Escribe (o quita, si valor está vacío) una clave de imagen de fondo en el .json del tema
static bool actualizarFondoEnJson(const QString &rutaJson, const QString &claveFondo, const QString &valor)
{
    QFile f(rutaJson);
    if (!f.open(QIODevice::ReadOnly)) return false;
    const QJsonDocument doc = QJsonDocument::fromJson(f.readAll());
    f.close();
    if (!doc.isObject()) return false;

    QJsonObject obj = doc.object();
    if (valor.isEmpty()) {
        if (!obj.contains(claveFondo)) return true;
        obj.remove(claveFondo);
    } else {
        if (obj.value(claveFondo).toString() == valor) return true;
        obj.insert(claveFondo, valor);
    }

    if (!f.open(QIODevice::WriteOnly | QIODevice::Truncate)) return false;
    f.write(QJsonDocument(obj).toJson(QJsonDocument::Indented));
    f.close();
    return true;
}

static bool claveTemaValida(const QString &clave)
{
    static const QRegularExpression patron(QStringLiteral("^[A-Za-z0-9_-]+$"));
    return patron.match(clave).hasMatch();
}

// Imagen de fondo de cualquier tema: temas/<tema>/<tema>-normal.jpg y <tema>-compacto.jpg.
// Al elegir otra imagen se REEMPLAZA el archivo de la carpeta de temas (no se acumulan copias).
bool Database::guardarFondoTema(const QString &claveTema, const QString &modo, const QUrl &archivo)
{
    const QString rutaJson = QDir(carpetaTemas()).filePath(claveTema + QStringLiteral(".json"));
    if (!claveTemaValida(claveTema) || !QFileInfo::exists(rutaJson)) {
        setError(QStringLiteral("No se encontró el tema."));
        return false;
    }
    if (modo != QStringLiteral("normal") && modo != QStringLiteral("compacto")) {
        setError(QStringLiteral("Modo de fondo no válido."));
        return false;
    }

    const QString origen = archivo.toLocalFile();
    if (origen.isEmpty() || !QFileInfo::exists(origen)) {
        setError(QStringLiteral("No se encontró la imagen."));
        return false;
    }

    QImageReader lector(origen);
    lector.setAutoTransform(true);
    QImage imagen = lector.read();
    if (imagen.isNull()) {
        setError(QStringLiteral("No se pudo leer la imagen: ") + lector.errorString());
        return false;
    }

    // La ventana mide como máximo 1000×680: no hace falta guardar fotos enormes.
    if (imagen.width() > 2400 || imagen.height() > 1600)
        imagen = imagen.scaled(2400, 1600, Qt::KeepAspectRatio, Qt::SmoothTransformation);

    // JPEG no tiene transparencia: se compone sobre blanco
    QImage plana(imagen.size(), QImage::Format_RGB32);
    plana.fill(Qt::white);
    {
        QPainter pintor(&plana);
        pintor.drawImage(0, 0, imagen);
    }

    if (claveTema == QStringLiteral("aero")) asegurarFondosAero();

    const QString nombre = claveTema + (modo == QStringLiteral("compacto") ? QStringLiteral("-compacto.jpg")
                                                                           : QStringLiteral("-normal.jpg"));
    const QString dirTema = QDir(carpetaTemas()).filePath(claveTema);
    QDir().mkpath(dirTema);
    const QString destino = QDir(dirTema).filePath(nombre);
    const QString temporal = destino + QStringLiteral(".tmp");

    // Se guarda primero en un temporal: si algo falla, el fondo anterior queda intacto
    if (!plana.save(temporal, "JPG", 92)) {
        QFile::remove(temporal);
        setError(QStringLiteral("No se pudo guardar la imagen de fondo."));
        return false;
    }
    QFile::remove(destino);
    if (!QFile::rename(temporal, destino)) {
        QFile::remove(temporal);
        setError(QStringLiteral("No se pudo reemplazar la imagen del tema."));
        return false;
    }

    // El .json del tema apunta a esa imagen
    const QString claveFondo = (modo == QStringLiteral("compacto")) ? QStringLiteral("fondoCompacto")
                                                                    : QStringLiteral("fondoNormal");
    if (!actualizarFondoEnJson(rutaJson, claveFondo, claveTema + QStringLiteral("/") + nombre)) {
        setError(QStringLiteral("No se pudo actualizar el archivo del tema."));
        return false;
    }

    recargarTemas();
    setError(QString());
    return true;
}

bool Database::restaurarFondoTema(const QString &claveTema, const QString &modo)
{
    const QString rutaJson = QDir(carpetaTemas()).filePath(claveTema + QStringLiteral(".json"));
    if (!claveTemaValida(claveTema) || !QFileInfo::exists(rutaJson)) {
        setError(QStringLiteral("No se encontró el tema."));
        return false;
    }

    const bool normal = modo.isEmpty() || modo == QStringLiteral("normal");
    const bool compacto = modo.isEmpty() || modo == QStringLiteral("compacto");
    const QString dirTema = QDir(carpetaTemas()).filePath(claveTema);

    if (claveTema == QStringLiteral("aero")) {
        // Aero: se vuelven a copiar las imágenes originales
        QStringList nombres;
        if (normal) nombres << QStringLiteral("aero-normal.jpg");
        if (compacto) nombres << QStringLiteral("aero-compacto.jpg");

        asegurarFondosAero();
        for (const QString &nombre : nombres) {
            const QString destino = QDir(dirTema).filePath(nombre);
            QFile::remove(destino);
            if (!QFile::copy(QStringLiteral(":/aero/") + nombre, destino)) {
                setError(QStringLiteral("No se pudo restaurar ") + nombre);
                return false;
            }
            QFile::setPermissions(destino, QFile::permissions(destino) | QFileDevice::WriteOwner);
        }
    } else {
        // Otros temas: se borra la imagen elegida y el tema vuelve a su color
        if (normal) {
            QFile::remove(QDir(dirTema).filePath(claveTema + QStringLiteral("-normal.jpg")));
            actualizarFondoEnJson(rutaJson, QStringLiteral("fondoNormal"), QString());
        }
        if (compacto) {
            QFile::remove(QDir(dirTema).filePath(claveTema + QStringLiteral("-compacto.jpg")));
            actualizarFondoEnJson(rutaJson, QStringLiteral("fondoCompacto"), QString());
        }
    }

    recargarTemas();
    setError(QString());
    return true;
}

QStringList Database::unidades() const
{
    QStringList lista;
    for (const QFileInfo &unidad : QDir::drives())
        lista << QUrl::fromLocalFile(unidad.absoluteFilePath()).toString();
    return lista;
}


bool Database::syncActivo() const { return m_syncServer.active(); }
QString Database::syncDireccion() const { return m_syncServer.address(); }
QString Database::syncIp() const { return m_syncServer.ipAddress(); }
bool Database::iniciarSincronizacion() {
    QString error;
    const bool ok=m_syncServer.start(&error);
    if(!ok) setError(QStringLiteral("No se pudo abrir el puerto de sincronización: ")+error);
    else { setError(QString()); }
    return ok;
}
void Database::detenerSincronizacion() { m_syncServer.stop(); }

int Database::importarNotasSync(const QJsonArray &notas) {
    if (!m_databaseManager.isOpen() && !initDatabase()) return 0;
    QSqlDatabase db = m_databaseManager.database();
    QString error;
    if (!ensureSyncTables(db, &error)) { setError(error); return 0; }
    if (!db.transaction()) { setError(db.lastError().text()); return 0; }

    int agregadas = 0;
    bool huboCambios = false;
    for (const QJsonValue &value : notas) {
        if (!value.isObject()) {
            db.rollback();
            setError(QStringLiteral("La lista de notas contiene un elemento no válido."));
            return 0;
        }
        const QJsonObject note = value.toObject();
        if (note.value(QStringLiteral("deleted")).toBool()) continue;
        const QJsonValue uidValue = syncField(note, {QStringLiteral("uid"), QStringLiteral("uuid"),
                                                     QStringLiteral("syncId"), QStringLiteral("sync_id"),
                                                     QStringLiteral("id")});
        QString uid = uidValue.toVariant().toString().trimmed();
        if (uidValue.isDouble()) uid.prepend(QStringLiteral("id:"));
        if (uid.isEmpty()) {
            db.rollback();
            setError(QStringLiteral("Una nota sincronizada no incluye uid, uuid ni id."));
            return 0;
        }

        QSqlQuery mapped(db);
        mapped.prepare(QStringLiteral("SELECT event_id FROM sync_ids WHERE uid = ?"));
        mapped.addBindValue(uid);
        if (!mapped.exec()) {
            db.rollback();
            setError(mapped.lastError().text());
            return 0;
        }
        const bool existsLocally = mapped.next();
        const int eventId = existsLocally ? mapped.value(0).toInt() : 0;
        mapped.finish();

        const QJsonValue titleValue = syncField(note, {QStringLiteral("title"), QStringLiteral("titulo"),
                                                        QStringLiteral("name"), QStringLiteral("nombre")});
        const QJsonValue dateValue = syncField(note, {QStringLiteral("date"), QStringLiteral("fecha")});
        const QJsonValue timeValue = syncField(note, {QStringLiteral("time"), QStringLiteral("hora")});
        const QJsonValue notesValue = syncField(note, {QStringLiteral("notes"), QStringLiteral("notas"),
                                                        QStringLiteral("content"), QStringLiteral("contenido"),
                                                        QStringLiteral("body"), QStringLiteral("text")});
        const QJsonValue creationValue = syncField(note, {QStringLiteral("creationDate"),
                                                          QStringLiteral("fechaCreacion"),
                                                          QStringLiteral("fecha_creacion")});
        const QJsonValue categoryValue = syncField(note, {QStringLiteral("category"),
                                                          QStringLiteral("categoria")});
        const QJsonValue pinnedValue = syncField(note, {QStringLiteral("pinned"),
                                                        QStringLiteral("fijada")});
        QString title = titleValue.toString().trimmed();
        if (title.isEmpty() && !existsLocally) title = QStringLiteral("Nota sin título");
        QString date = dateValue.toString();
        QString time = timeValue.toString();
        QString notesText = notesValue.toString();
        QString creation = creationValue.toString();
        QString category = categoryValue.toString().trimmed();
        bool pinned = pinnedValue.toBool();

        if (existsLocally) {
            QSqlQuery current(db);
            current.prepare(QStringLiteral(
                "SELECT titulo, fecha, hora, notas, fecha_creacion, categoria, COALESCE(fijada, 0) "
                "FROM eventos WHERE id = ?"));
            current.addBindValue(eventId);
            if (!current.exec() || !current.next()) {
                db.rollback();
                setError(current.lastError().text().isEmpty()
                             ? QStringLiteral("No se encontró la nota sincronizada.")
                             : current.lastError().text());
                return 0;
            }
            if (titleValue.isUndefined()) title = current.value(0).toString();
            if (dateValue.isUndefined()) date = current.value(1).toString();
            if (timeValue.isUndefined()) time = current.value(2).toString();
            if (notesValue.isUndefined()) notesText = current.value(3).toString();
            if (creation.isEmpty()) creation = current.value(4).toString();
            if (categoryValue.isUndefined()) category = current.value(5).toString();
            if (pinnedValue.isUndefined()) pinned = current.value(6).toBool();
            current.finish();

            const Event event(eventId, title, date, time, notesText, creation, category, pinned);
            if (!m_eventRepository.update(event) || !m_eventRepository.setPinned(eventId, pinned)) {
                db.rollback();
                setError(m_eventRepository.lastError());
                return 0;
            }
        } else {
            const Event event(0, title, date, time, notesText, creation, category, pinned);
            if (!m_eventRepository.addWithCreationDate(event, creation)) {
                db.rollback();
                setError(m_eventRepository.lastError());
                return 0;
            }
            const int newId = m_eventRepository.lastInsertedId();
            QSqlQuery map(db);
            map.prepare(QStringLiteral("INSERT INTO sync_ids(uid, event_id) VALUES(?, ?)"));
            map.addBindValue(uid);
            map.addBindValue(newId);
            if (!map.exec()) {
                db.rollback();
                setError(map.lastError().text());
                return 0;
            }
            ++agregadas;
        }

        QJsonValue imagesValue = syncField(note, {QStringLiteral("images"), QStringLiteral("imagenes"),
                                                  QStringLiteral("attachments"), QStringLiteral("archivos")});
        QJsonArray images;
        if (imagesValue.isArray()) images = imagesValue.toArray();
        else if (imagesValue.isObject()) images.append(imagesValue);
        QSet<QByteArray> existingHashes;
        const QVariantList storedImages = m_imageRepository.fetchForEvent(existsLocally ? eventId : m_eventRepository.lastInsertedId());
        for (const QVariant &stored : storedImages) {
            const QString path = stored.toMap().value(QStringLiteral("ruta")).toString();
            QFile file(path);
            if (!file.open(QIODevice::ReadOnly)) continue;
            const QByteArray bytes = file.read(8 * 1024 * 1024 + 1);
            if (!bytes.isEmpty() && bytes.size() <= 8 * 1024 * 1024)
                existingHashes.insert(QCryptographicHash::hash(bytes, QCryptographicHash::Sha256));
        }
        QSqlQuery knownImageHashes(db);
        knownImageHashes.prepare(QStringLiteral("SELECT image_hash FROM sync_image_hashes WHERE uid = ?"));
        knownImageHashes.addBindValue(uid);
        if (!knownImageHashes.exec()) {
            db.rollback();
            setError(knownImageHashes.lastError().text());
            return 0;
        }
        while (knownImageHashes.next())
            existingHashes.insert(QByteArray::fromHex(knownImageHashes.value(0).toByteArray()));
        knownImageHashes.finish();

        const int imageEventId = existsLocally ? eventId : m_eventRepository.lastInsertedId();
        for (const QJsonValue &image : images) {
            const QString dataUrl = syncImageDataUrl(image);
            if (dataUrl.isEmpty()) {
                db.rollback();
                setError(QStringLiteral("La sincronización recibió una imagen con formato no válido."));
                return 0;
            }
            const QByteArray bytes = QByteArray::fromBase64(
                dataUrl.mid(dataUrl.indexOf(QLatin1Char(',')) + 1).toLatin1());
            if (bytes.isEmpty() || bytes.size() > 8 * 1024 * 1024) {
                db.rollback();
                setError(QStringLiteral("La imagen sincronizada está vacía o supera el límite de 8 MiB."));
                return 0;
            }
            const QByteArray hash = QCryptographicHash::hash(bytes, QCryptographicHash::Sha256);
            if (existingHashes.contains(hash)) continue;
            if (!m_imageRepository.addFromDataUrl(imageEventId, dataUrl)) {
                db.rollback();
                setError(m_imageRepository.lastError());
                return 0;
            }
            QSqlQuery saveImageHash(db);
            saveImageHash.prepare(QStringLiteral(
                "INSERT INTO sync_image_hashes(uid, image_hash) VALUES(?, ?)"));
            saveImageHash.addBindValue(uid);
            saveImageHash.addBindValue(QString::fromLatin1(hash.toHex()));
            if (!saveImageHash.exec()) {
                db.rollback();
                setError(saveImageHash.lastError().text());
                return 0;
            }
            existingHashes.insert(hash);
            huboCambios = true;
        }

        if (!category.isEmpty()) {
            QSqlQuery categoryQuery(db);
            categoryQuery.prepare(QStringLiteral(
                "INSERT OR IGNORE INTO categorias(nombre, orden) "
                "VALUES(?, COALESCE((SELECT MAX(orden) + 1 FROM categorias), 0))"));
            categoryQuery.addBindValue(category);
            if (!categoryQuery.exec()) {
                db.rollback();
                setError(categoryQuery.lastError().text());
                return 0;
            }
        }
        huboCambios = true;
    }

    if (!db.commit()) {
        db.rollback();
        setError(QStringLiteral("No se pudo confirmar la sincronización."));
        return 0;
    }
    setError(QString());
    if (huboCambios) {
        cargarCategorias();
        reloadEventos();
    }
    return agregadas;
}

QJsonArray Database::exportarNotasSync() {
    QJsonArray result;
    if (!m_databaseManager.isOpen() && !initDatabase()) return result;
    QSqlDatabase db = m_databaseManager.database();
    QString error;
    if (!ensureSyncTables(db, &error)) { setError(error); return result; }
    const QList<Event> events = m_eventRepository.fetchAll();
    for (const Event &e : events) {
        QString uid;
        QSqlQuery find(db);
        find.prepare(QStringLiteral("SELECT uid FROM sync_ids WHERE event_id = ?"));
        find.addBindValue(e.id());
        if (!find.exec()) { setError(find.lastError().text()); return {}; }
        if (find.next()) uid = find.value(0).toString();
        if (uid.isEmpty()) {
            uid = QUuid::createUuid().toString(QUuid::WithoutBraces);
            QSqlQuery add(db);
            add.prepare(QStringLiteral("INSERT INTO sync_ids(uid, event_id) VALUES(?, ?)"));
            add.addBindValue(uid);
            add.addBindValue(e.id());
            if (!add.exec()) { setError(add.lastError().text()); return {}; }
        }
        QJsonObject o;
        o.insert(QStringLiteral("uid"), uid);
        o.insert(QStringLiteral("title"), e.title());
        o.insert(QStringLiteral("category"), e.category());
        o.insert(QStringLiteral("notes"), e.notes());
        QJsonArray images;
        const QVariantList storedImages = m_imageRepository.fetchForEvent(e.id());
        for (const QVariant &iv : storedImages) {
            const QVariantMap im = iv.toMap();
            QFile file(im.value(QStringLiteral("ruta")).toString());
            if (file.open(QIODevice::ReadOnly)) {
                const QByteArray bytes = file.read(8 * 1024 * 1024 + 1);
                if (bytes.size() <= 8 * 1024 * 1024) {
                    const QString ext = QFileInfo(file.fileName()).suffix().toLower();
                    const QString mime = ext == QStringLiteral("jpg") || ext == QStringLiteral("jpeg")
                        ? QStringLiteral("image/jpeg") : QStringLiteral("image/png");
                    images.append(QStringLiteral("data:") + mime + QStringLiteral(";base64,")
                                  + QString::fromLatin1(bytes.toBase64()));
                }
            }
        }
        o.insert(QStringLiteral("images"), images);
        o.insert(QStringLiteral("pinned"), e.pinned());
        o.insert(QStringLiteral("deleted"), false);
        o.insert(QStringLiteral("creationDate"), e.creationDate());
        o.insert(QStringLiteral("date"), e.date());
        o.insert(QStringLiteral("time"), e.time());
        result.append(o);
    }

    setError(QString());
    return result;
}


void Database::importarCategoriasSync(const QJsonArray &categorias) {
    if(!m_databaseManager.isOpen() && !initDatabase()) return;
    QSqlQuery q(m_databaseManager.database());
    q.prepare(QStringLiteral("INSERT OR IGNORE INTO categorias(nombre, orden) VALUES(?, COALESCE((SELECT MAX(orden) + 1 FROM categorias), 0))"));
    for(const QJsonValue &v:categorias) {
        const QString name=v.toString().trimmed();
        if(name.isEmpty() || name.size()>80) continue;
        q.bindValue(0,name); q.exec(); q.finish();
    }
    cargarCategorias();
}
QJsonArray Database::exportarCategoriasSync() const {
    QJsonArray result;
    for(const QString &name:m_categorias) result.append(name);
    return result;
}

#include "databasemanager.h"
#include <QDir>
#include <QSqlError>
#include <QSqlQuery>
#include <QStandardPaths>
#include <QString>
#include <QFileInfo>
#include <QFile>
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

DatabaseManager::DatabaseManager(const QString &connectionName)
    : m_connectionName(connectionName)
{}

DatabaseManager::~DatabaseManager()
{
    close();
}

bool DatabaseManager::open()
{
    if (m_db.isOpen())
        return true;

    const QString dataDir =
        QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation)
        + QStringLiteral("/MiAgendaDigital");

    if (!QSysInfo::productType().startsWith("windows") && !QDir().mkpath(dataDir)) {
        setError(QStringLiteral("No se pudo crear la carpeta de datos."));
        return false;
    }

    if (QSqlDatabase::contains(m_connectionName)) {
        m_db = QSqlDatabase::database(m_connectionName);
    } else {
        m_db = QSqlDatabase::addDatabase(QStringLiteral("QSQLITE"), m_connectionName);
    }

    const QString agendaHomeDir = resolverCarpetaAgendaHome();
#ifndef Q_OS_WIN
    // Linux: ~/.agenda_digital/database/agenda.db (igual que Windows: data/database).
    // Si solo existe la base antigua (~/.agenda_digital/agenda.db) se copia; la original no se borra.
    const QString dbLinux = agendaHomeDir + QStringLiteral("/database/agenda.db");
    QDir().mkpath(agendaHomeDir + QStringLiteral("/database"));
    {
        const QString antigua = agendaHomeDir + QStringLiteral("/agenda.db");
        if (!QFile::exists(dbLinux) && QFile::exists(antigua))
            QFile::copy(antigua, dbLinux);
    }
#endif
    m_db.setDatabaseName(
#ifdef Q_OS_WIN
        winData("database") + "/miagenda.db"
#else
        dbLinux
#endif
        );
    if (!m_db.open()) {
        setError(QStringLiteral("Error abriendo SQLite: ") + m_db.lastError().text());
        return false;
    }

    // Ajustes conservadores para lecturas ágiles sin sacrificar la durabilidad normal.
    QSqlQuery perfQuery(m_db);
    perfQuery.exec(QStringLiteral("PRAGMA journal_mode = WAL"));
    perfQuery.exec(QStringLiteral("PRAGMA synchronous = NORMAL"));
    perfQuery.exec(QStringLiteral("PRAGMA cache_size = -12000"));
    perfQuery.exec(QStringLiteral("PRAGMA busy_timeout = 3000"));
    perfQuery.exec(QStringLiteral("PRAGMA temp_store = MEMORY"));
    perfQuery.finish();

    QSqlQuery foreignKeysQuery(m_db);
    if (!foreignKeysQuery.exec(QStringLiteral("PRAGMA foreign_keys = ON"))) {
        setError(QStringLiteral("No se pudieron activar las claves foráneas: ")
                 + foreignKeysQuery.lastError().text());
        close();
        return false;
    }

    if (!createSchema()) {
        close();
        return false;
    }

    setError(QString());
    return true;
}

void DatabaseManager::close()
{
    if (m_db.isOpen())
        m_db.close();
}

bool DatabaseManager::isOpen() const
{
    return m_db.isOpen();
}

QSqlDatabase DatabaseManager::database() const
{
    return m_db;
}

QString DatabaseManager::lastError() const
{
    return m_lastError;
}

bool DatabaseManager::createSchema()
{
    QSqlQuery query(m_db);
    const QString sql = QStringLiteral(
        "CREATE TABLE IF NOT EXISTS eventos ("
        "id INTEGER PRIMARY KEY AUTOINCREMENT,"
        "titulo TEXT NOT NULL,"
        "fecha TEXT DEFAULT '',"
        "hora TEXT DEFAULT '',"
        "notas TEXT DEFAULT '',"
        "fecha_creacion TEXT DEFAULT '',"
        "categoria TEXT DEFAULT '',"
        "fijada INTEGER DEFAULT 0"
        ")"
    );

    if (!query.exec(sql)) {
        setError(QStringLiteral("Error creando tabla eventos: ") + query.lastError().text());
        return false;
    }

    bool tieneFechaCreacion = false;
    bool tieneCategoria = false;
    bool tieneFijada = false;

    if (!query.exec(QStringLiteral("PRAGMA table_info(eventos)"))) {
        setError(QStringLiteral("No se pudo revisar la estructura de eventos: ") + query.lastError().text());
        return false;
    }

    while (query.next()) {
        const QString col = query.value(1).toString();
        if (col == QStringLiteral("fecha_creacion")) tieneFechaCreacion = true;
        if (col == QStringLiteral("categoria")) tieneCategoria = true;
        if (col == QStringLiteral("fijada")) tieneFijada = true;
    }

    if (!tieneFechaCreacion) {
        query.exec(QStringLiteral("ALTER TABLE eventos ADD COLUMN fecha_creacion TEXT DEFAULT ''"));
    }
    query.exec(QStringLiteral(
        "UPDATE eventos SET fecha_creacion = datetime('now', 'localtime') "
        "WHERE fecha_creacion IS NULL OR fecha_creacion = ''"
    ));

    if (!query.exec(QStringLiteral("CREATE TABLE IF NOT EXISTS categorias (nombre TEXT PRIMARY KEY COLLATE NOCASE, orden INTEGER NOT NULL DEFAULT 0)"))) {
        setError(QStringLiteral("Error creando tabla categorias: ") + query.lastError().text());
        return false;
    }

    bool tieneOrdenCategoria = false;
    if (!query.exec(QStringLiteral("PRAGMA table_info(categorias)"))) {
        setError(QStringLiteral("No se pudo revisar la estructura de categorias: ") + query.lastError().text());
        return false;
    }
    while (query.next()) {
        if (query.value(1).toString() == QStringLiteral("orden")) tieneOrdenCategoria = true;
    }
    if (!tieneOrdenCategoria) {
        if (!query.exec(QStringLiteral("ALTER TABLE categorias ADD COLUMN orden INTEGER NOT NULL DEFAULT 0"))
            || !query.exec(QStringLiteral("UPDATE categorias SET orden = rowid"))) {
            setError(QStringLiteral("No se pudo migrar el orden de las categorías: ") + query.lastError().text());
            return false;
        }
    }

    if (!tieneCategoria) {
        query.exec(QStringLiteral("ALTER TABLE eventos ADD COLUMN categoria TEXT DEFAULT ''"));
    }
    query.exec(QStringLiteral("CREATE INDEX IF NOT EXISTS idx_eventos_fecha_creacion ON eventos(fecha_creacion, id)"));
    query.exec(QStringLiteral("CREATE INDEX IF NOT EXISTS idx_eventos_categoria ON eventos(categoria COLLATE NOCASE)"));

    if (!tieneFijada) {
        query.exec(QStringLiteral("ALTER TABLE eventos ADD COLUMN fijada INTEGER DEFAULT 0"));
    }

    if (!query.exec(QStringLiteral(
        "CREATE TABLE IF NOT EXISTS imagenes_eventos ("
        "id INTEGER PRIMARY KEY AUTOINCREMENT,"
        "evento_id INTEGER NOT NULL,"
        "ruta TEXT NOT NULL,"
        "fecha_creacion TEXT DEFAULT '',"
        "FOREIGN KEY (evento_id) REFERENCES eventos (id) ON DELETE CASCADE"
        ")"
    ))) {
        setError(QStringLiteral("Error creando tabla imagenes_eventos: ") + query.lastError().text());
        return false;
    }

    if (!query.exec(QStringLiteral(
        "CREATE TABLE IF NOT EXISTS recordatorios ("
        "id INTEGER PRIMARY KEY AUTOINCREMENT,"
        "evento_id INTEGER NOT NULL,"
        "proxima TEXT NOT NULL,"
        "repeticion TEXT NOT NULL DEFAULT 'none',"
        "activo INTEGER NOT NULL DEFAULT 1,"
        "fecha_creacion TEXT DEFAULT '',"
        "FOREIGN KEY (evento_id) REFERENCES eventos (id) ON DELETE CASCADE"
        ")"
    ))) {
        setError(QStringLiteral("Error creando tabla recordatorios: ") + query.lastError().text());
        return false;
    }

    return true;
}

void DatabaseManager::setError(const QString &error)
{
    m_lastError = error;
}

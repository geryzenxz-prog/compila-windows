#include "eventrepository.h"
#include "databasemanager.h"
#include <QDateTime>
#include <QSqlDatabase>
#include <QSqlError>
#include <QSqlQuery>
#include <QVariant>

namespace {
QString escapeLike(const QString &text)
{
    QString out;
    out.reserve(text.size() + 4);
    for (const QChar c : text) {
        if (c == QLatin1Char('%') || c == QLatin1Char('_') || c == QLatin1Char('\\'))
            out += QLatin1Char('\\');
        out += c;
    }
    return out;
}

// SQLite solo ignora mayúsculas en ASCII: se prueban las variantes
// minúscula, MAYÚSCULA y Capitalizada para que "ñ", "é"... también coincidan.
QStringList caseVariants(const QString &word)
{
    QStringList v;
    const QString lower = word.toLower();
    const QString upper = word.toUpper();
    QString title = lower;
    if (!title.isEmpty()) title[0] = title.at(0).toUpper();
    for (const QString &x : {word, lower, upper, title})
        if (!v.contains(x)) v << x;
    return v;
}

// Construye el WHERE y los valores a enlazar, en orden.
QString buildWhere(const EventFilter &f, QVariantList &binds)
{
    QStringList cond;
    if (!f.day.isEmpty()) {
        cond << QStringLiteral("substr(fecha_creacion, 1, 10) = ?");
        binds << f.day;
    }
    if (f.category == QStringLiteral("__FIJADAS__")) {
        cond << QStringLiteral("COALESCE(fijada, 0) = 1");
    } else if (!f.category.isEmpty()) {
        cond << QStringLiteral("categoria = ? COLLATE NOCASE");
        binds << f.category;
    }
    const QStringList words = f.query.simplified().split(QLatin1Char(' '), Qt::SkipEmptyParts);
    for (const QString &w : words) {
        QStringList alt;
        for (const QString &variant : caseVariants(w)) {
            alt << QStringLiteral("titulo LIKE ? ESCAPE '\\'")
                << QStringLiteral("notas LIKE ? ESCAPE '\\'");
            const QString pattern = QLatin1Char('%') + escapeLike(variant) + QLatin1Char('%');
            binds << pattern << pattern;
        }
        cond << QLatin1Char('(') + alt.join(QStringLiteral(" OR ")) + QLatin1Char(')');
    }
    return cond.isEmpty() ? QString() : QStringLiteral(" WHERE ") + cond.join(QStringLiteral(" AND "));
}
}

EventRepository::EventRepository(DatabaseManager *manager)
    : m_manager(manager)
{}

QList<Event> EventRepository::fetchAll()
{
    QList<Event> eventos;
    if (!m_manager || !m_manager->isOpen()) {
        m_lastError = QStringLiteral("La base de datos no está abierta.");
        return eventos;
    }

    QSqlDatabase db = m_manager->database();
    QSqlQuery query(db);
    if (!query.exec(QStringLiteral(
        "SELECT id, titulo, fecha, hora, notas, fecha_creacion, categoria, COALESCE(fijada, 0) "
        "FROM eventos ORDER BY id DESC"
    ))) {
        m_lastError = QStringLiteral("Error al consultar eventos: ") + query.lastError().text();
        return eventos;
    }

    while (query.next()) {
        eventos.append(Event(
            query.value(0).toInt(),
            query.value(1).toString(),
            query.value(2).toString(),
            query.value(3).toString(),
            query.value(4).toString(),
            query.value(5).toString(),
            query.value(6).toString(),
            query.value(7).toInt() != 0
        ));
    }

    m_lastError.clear();
    return eventos;
}

QList<Event> EventRepository::fetchPage(const EventFilter &filter, int limit, int offset)
{
    QList<Event> eventos;
    if (!m_manager || !m_manager->isOpen()) {
        m_lastError = QStringLiteral("La base de datos no está abierta.");
        return eventos;
    }

    QVariantList binds;
    const QString where = buildWhere(filter, binds);
    const QString dir = filter.descending ? QStringLiteral("DESC") : QStringLiteral("ASC");

    QSqlQuery query(m_manager->database());
    query.prepare(QStringLiteral(
        "SELECT id, titulo, fecha, hora, notas, fecha_creacion, categoria, COALESCE(fijada, 0) "
        "FROM eventos") + where
        + QStringLiteral(" ORDER BY replace(fecha_creacion, 'T', ' ') ") + dir
        + QStringLiteral(", id ") + dir + QStringLiteral(" LIMIT ? OFFSET ?"));
    for (const QVariant &b : binds) query.addBindValue(b);
    query.addBindValue(qMax(1, limit));
    query.addBindValue(qMax(0, offset));

    if (!query.exec()) {
        m_lastError = QStringLiteral("Error al consultar eventos: ") + query.lastError().text();
        return eventos;
    }
    while (query.next()) {
        eventos.append(Event(
            query.value(0).toInt(), query.value(1).toString(), query.value(2).toString(),
            query.value(3).toString(), query.value(4).toString(), query.value(5).toString(),
            query.value(6).toString(), query.value(7).toInt() != 0));
    }
    m_lastError.clear();
    return eventos;
}

QList<Event> EventRepository::fetchPageAfter(const EventFilter &filter, int limit,
                                            const QString &creationDate, int id)
{
    QList<Event> eventos;
    if (!m_manager || !m_manager->isOpen()) {
        m_lastError = QStringLiteral("La base de datos no está abierta.");
        return eventos;
    }

    QVariantList binds;
    QString where = buildWhere(filter, binds);
    where += where.isEmpty() ? QStringLiteral(" WHERE ") : QStringLiteral(" AND ");
    const QString comparador = filter.descending ? QStringLiteral("<") : QStringLiteral(">");
    where += QStringLiteral("(replace(fecha_creacion, 'T', ' '), id) ")
        + comparador + QStringLiteral(" (?, ?)");

    const QString dir = filter.descending ? QStringLiteral("DESC") : QStringLiteral("ASC");
    QSqlQuery query(m_manager->database());
    query.prepare(QStringLiteral(
        "SELECT id, titulo, fecha, hora, notas, fecha_creacion, categoria, COALESCE(fijada, 0) "
        "FROM eventos") + where
        + QStringLiteral(" ORDER BY replace(fecha_creacion, 'T', ' ') ") + dir
        + QStringLiteral(", id ") + dir + QStringLiteral(" LIMIT ?"));
    for (const QVariant &bind : binds) query.addBindValue(bind);
    query.addBindValue(creationDate);
    query.addBindValue(id);
    query.addBindValue(qMax(1, limit));

    if (!query.exec()) {
        m_lastError = QStringLiteral("Error al consultar eventos: ") + query.lastError().text();
        return eventos;
    }
    while (query.next()) {
        eventos.append(Event(
            query.value(0).toInt(), query.value(1).toString(), query.value(2).toString(),
            query.value(3).toString(), query.value(4).toString(), query.value(5).toString(),
            query.value(6).toString(), query.value(7).toInt() != 0));
    }
    m_lastError.clear();
    return eventos;
}

int EventRepository::count(const EventFilter &filter)
{
    if (!m_manager || !m_manager->isOpen()) return 0;
    QVariantList binds;
    const QString where = buildWhere(filter, binds);
    QSqlQuery query(m_manager->database());
    query.prepare(QStringLiteral("SELECT COUNT(*) FROM eventos") + where);
    for (const QVariant &b : binds) query.addBindValue(b);
    if (!query.exec() || !query.next()) {
        m_lastError = QStringLiteral("Error al contar eventos: ") + query.lastError().text();
        return 0;
    }
    return query.value(0).toInt();
}

QStringList EventRepository::creationDays()
{
    QStringList days;
    if (!m_manager || !m_manager->isOpen()) return days;
    QSqlQuery query(m_manager->database());
    if (!query.exec(QStringLiteral(
            "SELECT DISTINCT substr(fecha_creacion, 1, 10) FROM eventos "
            "WHERE fecha_creacion <> ''"))) {
        return days;
    }
    while (query.next()) days << query.value(0).toString();
    return days;
}

bool EventRepository::add(const Event &event)
{
    return addWithCreationDate(event, QDateTime::currentDateTime().toString(Qt::ISODate));
}

bool EventRepository::addWithCreationDate(const Event &event, const QString &creationDate)
{
    m_lastInsertedId = -1;
    if (!m_manager || !m_manager->isOpen()) {
        m_lastError = QStringLiteral("La base de datos no está abierta.");
        return false;
    }

    QSqlDatabase db = m_manager->database();
    QSqlQuery query(db);
    query.prepare(QStringLiteral(
        "INSERT INTO eventos (titulo, fecha, hora, notas, fecha_creacion, categoria, fijada) "
        "VALUES (:titulo, :fecha, :hora, :notas, :fecha_creacion, :categoria, :fijada)"
    ));

    query.bindValue(QStringLiteral(":titulo"), event.title());
    query.bindValue(QStringLiteral(":fecha"), event.date());
    query.bindValue(QStringLiteral(":hora"), event.time());
    query.bindValue(QStringLiteral(":notas"), event.notes());
    query.bindValue(QStringLiteral(":categoria"), event.category());
    query.bindValue(QStringLiteral(":fijada"), event.pinned() ? 1 : 0);
    query.bindValue(QStringLiteral(":fecha_creacion"),
                    creationDate.isEmpty() ? QDateTime::currentDateTime().toString(Qt::ISODate) : creationDate);

    if (!query.exec()) {
        m_lastError = QStringLiteral("Error al guardar evento: ") + query.lastError().text();
        return false;
    }

    m_lastInsertedId = query.lastInsertId().toInt();
    if (m_lastInsertedId <= 0) {
        m_lastError = QStringLiteral("No se pudo obtener el identificador del evento.");
        return false;
    }

    m_lastError.clear();
    return true;
}

bool EventRepository::update(const Event &event)
{
    if (!m_manager || !m_manager->isOpen()) {
        m_lastError = QStringLiteral("La base de datos no está abierta.");
        return false;
    }

    QSqlDatabase db = m_manager->database();
    QSqlQuery query(db);
    query.prepare(QStringLiteral(
        "UPDATE eventos SET titulo = :titulo, fecha = :fecha, hora = :hora, "
        "notas = :notas, categoria = :categoria WHERE id = :id"
    ));
    query.bindValue(QStringLiteral(":titulo"), event.title());
    query.bindValue(QStringLiteral(":fecha"), event.date());
    query.bindValue(QStringLiteral(":hora"), event.time());
    query.bindValue(QStringLiteral(":notas"), event.notes());
    query.bindValue(QStringLiteral(":categoria"), event.category());
    query.bindValue(QStringLiteral(":id"), event.id());

    if (!query.exec()) {
        m_lastError = QStringLiteral("Error al actualizar evento: ") + query.lastError().text();
        return false;
    }

    m_lastError.clear();
    return true;
}

bool EventRepository::setPinned(int id, bool pinned)
{
    if (!m_manager || !m_manager->isOpen()) {
        m_lastError = QStringLiteral("La base de datos no está abierta.");
        return false;
    }
    QSqlQuery query(m_manager->database());
    query.prepare(QStringLiteral("UPDATE eventos SET fijada = :fijada WHERE id = :id"));
    query.bindValue(QStringLiteral(":fijada"), pinned ? 1 : 0);
    query.bindValue(QStringLiteral(":id"), id);
    if (!query.exec()) {
        m_lastError = query.lastError().text();
        return false;
    }
    m_lastError.clear();
    return true;
}

bool EventRepository::remove(int id)
{
    if (!m_manager || !m_manager->isOpen()) {
        m_lastError = QStringLiteral("La base de datos no está abierta.");
        return false;
    }

    QSqlDatabase db = m_manager->database();
    QSqlQuery query(db);
    query.prepare(QStringLiteral("DELETE FROM eventos WHERE id = :id"));
    query.bindValue(QStringLiteral(":id"), id);

    if (!query.exec()) {
        m_lastError = QStringLiteral("Error al eliminar evento: ") + query.lastError().text();
        return false;
    }

    m_lastError.clear();
    return true;
}

int EventRepository::lastInsertedId() const { return m_lastInsertedId; }
QString EventRepository::lastError() const { return m_lastError; }

#include "remindermanager.h"
#include "../database/databasemanager.h"
#include <QDateTime>
#include <QDebug>
#include <QList>
#include <QLocale>
#include <QSqlDatabase>
#include <QSqlError>
#include <QSqlQuery>
#include <QVariant>
#include <QVariantMap>

namespace {
QString dateFormat() { return QStringLiteral("yyyy-MM-dd HH:mm"); }

bool isValidRepeat(const QString &repeat)
{
    return repeat == QStringLiteral("none")
        || repeat == QStringLiteral("daily")
        || repeat == QStringLiteral("weekly")
        || repeat == QStringLiteral("monthly")
        || repeat == QStringLiteral("yearly");
}

QString repeatText(const QString &repeat)
{
    if (repeat == QStringLiteral("daily")) return QStringLiteral("Todos los días");
    if (repeat == QStringLiteral("weekly")) return QStringLiteral("Cada semana");
    if (repeat == QStringLiteral("monthly")) return QStringLiteral("Cada mes");
    if (repeat == QStringLiteral("yearly")) return QStringLiteral("Cada año");
    return QStringLiteral("Una sola vez");
}

QDateTime nextOccurrence(const QDateTime &from, const QString &repeat)
{
    if (repeat == QStringLiteral("daily")) return from.addDays(1);
    if (repeat == QStringLiteral("weekly")) return from.addDays(7);
    if (repeat == QStringLiteral("monthly")) return from.addMonths(1);
    if (repeat == QStringLiteral("yearly")) return from.addYears(1);
    return QDateTime();
}

struct DueReminder {
    int id = 0;
    int eventId = 0;
    QString scheduled;
    QString repeat;
    QString title;
    QString notes;
};
}

ReminderManager::ReminderManager(DatabaseManager *manager, QObject *parent)
    : QObject(parent), m_manager(manager)
{
    // Un solo disparo hacia el próximo recordatorio, en vez de consultar la base cada 10 s
    m_timer.setSingleShot(true);
    m_timer.setTimerType(Qt::VeryCoarseTimer);
    connect(&m_timer, &QTimer::timeout, this, &ReminderManager::checkDue);
}

QString ReminderManager::lastError() const { return m_lastError; }

void ReminderManager::setError(const QString &error)
{
    m_lastError = error;
    if (!error.isEmpty()) qWarning() << "[Recordatorios]" << error;
}

void ReminderManager::start()
{
    checkDue();
}

QVariantList ReminderManager::fetchForEvent(int eventId)
{
    QVariantList result;
    if (!m_manager || !m_manager->isOpen()) return result;

    QSqlQuery query(m_manager->database());
    query.prepare(QStringLiteral(
        "SELECT id, proxima, repeticion FROM recordatorios "
        "WHERE evento_id = :evento_id AND activo = 1 ORDER BY proxima ASC"
    ));
    query.bindValue(QStringLiteral(":evento_id"), eventId);
    if (!query.exec()) {
        setError(query.lastError().text());
        return result;
    }

    while (query.next()) {
        const QString scheduled = query.value(1).toString();
        const QString repeat = query.value(2).toString();
        const QDateTime when = QDateTime::fromString(scheduled, dateFormat());

        QVariantMap item;
        item.insert(QStringLiteral("id"), query.value(0));
        item.insert(QStringLiteral("proxima"), scheduled);
        item.insert(QStringLiteral("texto"), QLocale().toString(when, QStringLiteral("d MMM yyyy HH:mm")));
        item.insert(QStringLiteral("repeticion"), repeat);
        item.insert(QStringLiteral("repeticionTexto"), repeatText(repeat));
        result.append(item);
    }
    return result;
}

bool ReminderManager::add(int eventId, const QString &dateTime, const QString &repeat)
{
    if (!m_manager || !m_manager->isOpen()) {
        setError(QStringLiteral("La base de datos no está abierta."));
        return false;
    }
    if (eventId <= 0) {
        setError(QStringLiteral("La nota no es válida."));
        return false;
    }

    const QDateTime when = QDateTime::fromString(dateTime, dateFormat());
    if (!when.isValid()) {
        setError(QStringLiteral("La fecha u hora del recordatorio no es válida."));
        return false;
    }
    if (when <= QDateTime::currentDateTime()) {
        setError(QStringLiteral("Elige una fecha y hora que todavía no hayan pasado."));
        return false;
    }

    const QString cleanRepeat = isValidRepeat(repeat) ? repeat : QStringLiteral("none");
    QSqlQuery query(m_manager->database());
    query.prepare(QStringLiteral(
        "INSERT INTO recordatorios (evento_id, proxima, repeticion, activo, fecha_creacion) "
        "VALUES (:evento_id, :proxima, :repeticion, 1, datetime('now', 'localtime'))"
    ));
    query.bindValue(QStringLiteral(":evento_id"), eventId);
    query.bindValue(QStringLiteral(":proxima"), when.toString(dateFormat()));
    query.bindValue(QStringLiteral(":repeticion"), cleanRepeat);

    if (!query.exec()) {
        setError(QStringLiteral("No se pudo guardar el recordatorio: ") + query.lastError().text());
        return false;
    }

    m_lastError.clear();
    scheduleNext();
    emit changed();
    return true;
}

bool ReminderManager::snooze(int eventId, const QString &title, int minutes)
{
    if (!m_manager || !m_manager->isOpen()) return false;
    int targetEventId = eventId;
    if (targetEventId <= 0) {
        QSqlQuery findQ(m_manager->database());
        findQ.prepare(QStringLiteral("SELECT id FROM eventos WHERE titulo = :t ORDER BY id DESC LIMIT 1"));
        findQ.bindValue(QStringLiteral(":t"), title);
        if (findQ.exec() && findQ.next()) {
            targetEventId = findQ.value(0).toInt();
        }
    }
    if (targetEventId <= 0) return false;

    const QDateTime nextTime = QDateTime::currentDateTime().addSecs(minutes * 60);
    QSqlQuery query(m_manager->database());
    query.prepare(QStringLiteral(
        "INSERT INTO recordatorios (evento_id, proxima, repeticion, activo, fecha_creacion) "
        "VALUES (:evento_id, :proxima, 'none', 1, datetime('now', 'localtime'))"
    ));
    query.bindValue(QStringLiteral(":evento_id"), targetEventId);
    query.bindValue(QStringLiteral(":proxima"), nextTime.toString(dateFormat()));
    if (!query.exec()) return false;

    scheduleNext();
    emit changed();
    return true;
}

bool ReminderManager::remove(int id)
{
    if (!m_manager || !m_manager->isOpen()) return false;
    QSqlQuery query(m_manager->database());
    query.prepare(QStringLiteral("DELETE FROM recordatorios WHERE id = :id"));
    query.bindValue(QStringLiteral(":id"), id);
    if (!query.exec()) {
        setError(query.lastError().text());
        return false;
    }
    m_lastError.clear();
    scheduleNext();
    emit changed();
    return true;
}

void ReminderManager::checkDue()
{
    processDue();
    scheduleNext();
}

void ReminderManager::scheduleNext()
{
    m_timer.stop();
    if (!m_manager || !m_manager->isOpen()) return;

    QSqlQuery query(m_manager->database());
    if (!query.exec(QStringLiteral("SELECT MIN(proxima) FROM recordatorios WHERE activo = 1"))
        || !query.next() || query.value(0).isNull())
        return;   // sin recordatorios: el temporizador queda parado (add/snooze lo reactivan)

    const QDateTime when = QDateTime::fromString(query.value(0).toString(), dateFormat());
    qint64 ms = when.isValid() ? QDateTime::currentDateTime().msecsTo(when) : 1000;

    // Entre 1 s y 5 min: el tope compensa suspensiones del equipo o cambios de hora
    ms = qBound(qint64(1000), ms, qint64(5 * 60 * 1000));
    m_timer.start(int(ms));
}

void ReminderManager::processDue()
{
    if (!m_manager || !m_manager->isOpen()) return;
    const QDateTime now = QDateTime::currentDateTime();
    QList<DueReminder> due;

    {
        QSqlQuery query(m_manager->database());
        query.prepare(QStringLiteral(
            "SELECT r.id, r.evento_id, r.proxima, r.repeticion, e.titulo, e.notas "
            "FROM recordatorios r JOIN eventos e ON e.id = r.evento_id "
            "WHERE r.activo = 1 AND r.proxima <= :ahora ORDER BY r.proxima ASC"
        ));
        query.bindValue(QStringLiteral(":ahora"), now.toString(dateFormat()));
        if (!query.exec()) return;

        while (query.next()) {
            DueReminder item;
            item.id = query.value(0).toInt();
            item.eventId = query.value(1).toInt();
            item.scheduled = query.value(2).toString();
            item.repeat = query.value(3).toString();
            item.title = query.value(4).toString();
            item.notes = query.value(5).toString();
            due.append(item);
        }
    }

    const bool wasFirstCheck = m_firstCheck;
    m_firstCheck = false;

    if (due.isEmpty()) return;

    for (const DueReminder &item : due) {
        const QDateTime scheduled = QDateTime::fromString(item.scheduled, dateFormat());
        QString body = item.notes.simplified();
        if (body.isEmpty()) body = QStringLiteral("(Sin contenido adicional)");
        if (body.size() > 180) body = body.left(177) + QStringLiteral("...");

        const bool esPerdida = wasFirstCheck && scheduled.isValid() && scheduled.secsTo(now) > 90;
        if (esPerdida) {
            body += QStringLiteral("\n⏰ Alarma perdida (programada: ")
                  + QLocale().toString(scheduled, QStringLiteral("d MMM HH:mm")) + QStringLiteral(")");
        }

        emit fired(item.eventId, item.title, body, esPerdida);

        QDateTime next = scheduled.isValid() ? nextOccurrence(scheduled, item.repeat) : QDateTime();
        while (next.isValid() && next <= now)
            next = nextOccurrence(next, item.repeat);

        QSqlQuery update(m_manager->database());
        if (next.isValid()) {
            update.prepare(QStringLiteral("UPDATE recordatorios SET proxima = :proxima WHERE id = :id"));
            update.bindValue(QStringLiteral(":proxima"), next.toString(dateFormat()));
        } else {
            update.prepare(QStringLiteral("DELETE FROM recordatorios WHERE id = :id"));
        }
        update.bindValue(QStringLiteral(":id"), item.id);
        update.exec();
    }
    emit changed();
}

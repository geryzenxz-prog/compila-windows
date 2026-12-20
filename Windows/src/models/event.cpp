#include "event.h"

Event::Event(int id,
             const QString &title,
             const QString &date,
             const QString &time,
             const QString &notes,
             const QString &creationDate,
             const QString &category,
             bool pinned)
    : m_id(id),
      m_title(title),
      m_date(date),
      m_time(time),
      m_notes(notes),
      m_creationDate(creationDate),
      m_category(category),
      m_pinned(pinned)
{}

int Event::id() const { return m_id; }
QString Event::title() const { return m_title; }
QString Event::date() const { return m_date; }
QString Event::time() const { return m_time; }
QString Event::notes() const { return m_notes; }
QString Event::creationDate() const { return m_creationDate; }
QString Event::category() const { return m_category; }
bool Event::pinned() const { return m_pinned; }

QVariantMap Event::toVariantMap() const
{
    QVariantMap item;
    item.insert(QStringLiteral("id"), m_id);
    item.insert(QStringLiteral("titulo"), m_title);
    item.insert(QStringLiteral("fecha"), m_date);
    item.insert(QStringLiteral("hora"), m_time);
    item.insert(QStringLiteral("notas"), m_notes);
    item.insert(QStringLiteral("fechaCreacion"), m_creationDate);
    item.insert(QStringLiteral("categoria"), m_category);
    item.insert(QStringLiteral("fijada"), m_pinned);
    return item;
}

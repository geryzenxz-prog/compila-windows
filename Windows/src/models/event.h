#pragma once
#include <QString>
#include <QVariantMap>

class Event
{
public:
    Event(int id,
          const QString &title,
          const QString &date,
          const QString &time,
          const QString &notes,
          const QString &creationDate = QString(),
          const QString &category = QString(),
          bool pinned = false);

    int id() const;
    QString title() const;
    QString date() const;
    QString time() const;
    QString notes() const;
    QString creationDate() const;
    QString category() const;
    bool pinned() const;
    QVariantMap toVariantMap() const;

private:
    int m_id;
    QString m_title;
    QString m_date;
    QString m_time;
    QString m_notes;
    QString m_creationDate;
    QString m_category;
    bool m_pinned;
};

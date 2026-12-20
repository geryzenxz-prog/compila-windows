#pragma once
#include <QString>
#include <QList>
#include <QStringList>
#include "../models/event.h"

class DatabaseManager;

// Filtro que se aplica directamente en SQL para no cargar todas las notas.
struct EventFilter
{
    QString category;            // "" = todas, "__FIJADAS__" = solo fijadas
    QString day;                 // "yyyy-MM-dd" de creación, "" = cualquiera
    QString query;               // palabras separadas por espacios (todas deben aparecer)
    bool descending = true;      // más recientes primero
};

class EventRepository
{
public:
    explicit EventRepository(DatabaseManager *manager);
    QList<Event> fetchAll();
    QList<Event> fetchPage(const EventFilter &filter, int limit, int offset);
    QList<Event> fetchPageAfter(const EventFilter &filter, int limit,
                                const QString &creationDate, int id);
    int count(const EventFilter &filter);
    QStringList creationDays();
    bool add(const Event &event);
    bool addWithCreationDate(const Event &event, const QString &creationDate);
    bool update(const Event &event);
    bool setPinned(int id, bool pinned);
    bool remove(int id);
    int lastInsertedId() const;
    QString lastError() const;

private:
    DatabaseManager *m_manager;
    QString m_lastError;
    int m_lastInsertedId = -1;
};

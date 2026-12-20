#pragma once
#include <QObject>
#include <QString>
#include <QTimer>
#include <QVariantList>

class DatabaseManager;

class ReminderManager : public QObject
{
    Q_OBJECT
public:
    explicit ReminderManager(DatabaseManager *manager, QObject *parent = nullptr);

    QVariantList fetchForEvent(int eventId);
    bool add(int eventId, const QString &dateTime, const QString &repeat);
    bool snooze(int eventId, const QString &title, int minutes);
    bool remove(int id);
    void start();
    QString lastError() const;

signals:
    void changed();
    void fired(int eventId, const QString &title, const QString &body, bool esPerdida);

private slots:
    void checkDue();

private:
    void processDue();
    void scheduleNext();   // programa el temporizador para el próximo recordatorio

    void setError(const QString &error);
    DatabaseManager *m_manager;
    QTimer m_timer;
    QString m_lastError;
    bool m_firstCheck = true;
};

#pragma once

#include <QSqlDatabase>
#include <QString>

class DatabaseManager
{
public:
    explicit DatabaseManager(
        const QString &connectionName = QStringLiteral("MiAgendaConnection")
    );
    ~DatabaseManager();

    bool open();
    void close();
    bool isOpen() const;

    QSqlDatabase database() const;
    QString lastError() const;

private:
    bool createSchema();
    void setError(const QString &error);

    QString m_connectionName;
    QSqlDatabase m_db;
    QString m_lastError;
};

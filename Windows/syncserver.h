#pragma once
#include <QObject>
#include <QTcpServer>
#include <QUdpSocket>
#include <QHash>
#include <QJsonArray>
#include <QJsonObject>
#include <QDateTime>

class Database;
class SyncServer : public QObject {
    Q_OBJECT
public:
    explicit SyncServer(Database *database, QObject *parent=nullptr);
    bool start(QString *error=nullptr);
    void stop();
    bool active() const;
    QString address() const;
    QString ipAddress() const;
signals:
    void activeChanged();
    void pairingFinished(const QString &message);
private slots:
    void acceptConnections();
    void answerMdns();
private:
    void handleSocket(class QTcpSocket *socket);
    QByteArray mdnsAnswer(const QByteArray &query) const;
    QTcpServer m_server;
    QUdpSocket m_mdns;
    Database *m_database;
    QHash<QString, QString> m_pairTokens;
    QHash<QString, int> m_failedAttempts;
};

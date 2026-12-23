#include "syncserver.h"
#include "database.h"
#include <QTcpSocket>
#include <QNetworkInterface>
#include <QJsonDocument>
#include <QJsonArray>
#include <QJsonObject>
#include <QRandomGenerator>
#include <QUrl>
#include <QHostAddress>

static QString randomKey() {
    return QString::number(QRandomGenerator::global()->generate64(), 16) + QString::number(QRandomGenerator::global()->generate64(), 16);
}
static QList<QHostAddress> lanAddresses() {
    QList<QHostAddress> result;
    for (const auto &entry : QNetworkInterface::allAddresses()) {
        if (entry.protocol()!=QAbstractSocket::IPv4Protocol || entry.isLoopback()) continue;
        const QString ip=entry.toString();
        if (ip.startsWith("169.254.")) continue;
        result << entry;
    }
    return result;
}
SyncServer::SyncServer(Database *db, QObject *parent) : QObject(parent), m_database(db) {
    connect(&m_server, &QTcpServer::newConnection, this, &SyncServer::acceptConnections);
    connect(&m_mdns, &QUdpSocket::readyRead, this, &SyncServer::answerMdns);
}
bool SyncServer::start(QString *error) {
    if (m_server.isListening()) { return true; }
    if (!m_server.listen(QHostAddress::AnyIPv4, 43821)) { if(error)*error=m_server.errorString(); return false; }
    
    m_pairTokens.clear(); m_failedAttempts.clear();
    // No se requiere mDNS: el otro dispositivo se conecta con la IP LAN indicada.
    m_mdns.close();
    emit activeChanged(); return true;
}
void SyncServer::stop() { m_server.close(); m_mdns.close(); m_pairTokens.clear(); m_failedAttempts.clear(); emit activeChanged(); }
bool SyncServer::active() const { return m_server.isListening(); }
QString SyncServer::address() const { return QStringLiteral("http://miagendadigital.local:43821"); }
QString SyncServer::ipAddress() const {
    const auto ips = lanAddresses();
    return ips.isEmpty() ? QString() : ips.first().toString();
}
void SyncServer::answerMdns() {
    while (m_mdns.hasPendingDatagrams()) {
        QByteArray query; query.resize(int(m_mdns.pendingDatagramSize())); QHostAddress sender; quint16 port=0;
        m_mdns.readDatagram(query.data(),query.size(),&sender,&port);
        if (!active() || query.size()<17) continue;
        const QByteArray response=mdnsAnswer(query);
        if (!response.isEmpty()) {
            const QHostAddress group(QStringLiteral("224.0.0.251"));
            for (const QNetworkInterface &iface : QNetworkInterface::allInterfaces()) {
                if (!(iface.flags() & QNetworkInterface::IsUp) || !(iface.flags() & QNetworkInterface::IsRunning) || !(iface.flags() & QNetworkInterface::CanMulticast)) continue;
                m_mdns.setMulticastInterface(iface);
                m_mdns.writeDatagram(response,group,5353);
            }
        }
    }
}
QByteArray SyncServer::mdnsAnswer(const QByteArray &q) const {
    if (q.size()<17) return {};
    int pos=12; bool wanted=false;
    const quint16 qd=(quint8(q[4])<<8)|quint8(q[5]);
    for (quint16 i=0;i<qd && pos<q.size();++i) {
        QByteArray name;
        while (pos<q.size()) { const int n=quint8(q[pos++]); if(n==0)break; if((n&0xC0)!=0 || pos+n>q.size())return {}; if(!name.isEmpty())name.append('.'); name.append(q.mid(pos,n).toLower()); pos+=n; }
        if(pos+4>q.size())return {};
        const quint16 type=(quint8(q[pos])<<8)|quint8(q[pos+1]); pos+=4;
        if(name=="miagendadigital.local" && (type==1 || type==255)) wanted=true;
    }
    if(!wanted)return {};
    QByteArray out=q.left(pos); out[2]=char(0x84); out[3]=char(0x00);
    const auto ips=lanAddresses(); const quint16 count=quint16(qMin(ips.size(),qsizetype(8)));
    out[6]=char(count>>8); out[7]=char(count); out[8]=char(0);out[9]=char(0);out[10]=char(0);out[11]=char(0);
    for(const auto &ip:ips.mid(0,count)) {
        const quint32 a=ip.toIPv4Address();
        out.append(char(0xC0));out.append(char(0x0C));
        out.append(char(0));out.append(char(1));out.append(char(0));out.append(char(1));
        out.append(char(0));out.append(char(0));out.append(char(0));out.append(char(120));
        out.append(char(0));out.append(char(4));
        out.append(char((a>>24)&255));out.append(char((a>>16)&255));out.append(char((a>>8)&255));out.append(char(a&255));
    }
    return out;
}
void SyncServer::acceptConnections() { while (m_server.hasPendingConnections()) { auto *s=m_server.nextPendingConnection(); connect(s,&QTcpSocket::readyRead,this,[this,s]{handleSocket(s);}); connect(s,&QTcpSocket::disconnected,s,&QObject::deleteLater); } }
void SyncServer::handleSocket(QTcpSocket *s) {
    if(!active()) { s->disconnectFromHost(); return; }
    QByteArray raw=s->property("httpBuffer").toByteArray()+s->readAll(); s->setProperty("httpBuffer",raw); if (!raw.contains("\r\n\r\n")) return;
    const int split=raw.indexOf("\r\n\r\n"); const QByteArray head=raw.left(split); QByteArray body=raw.mid(split+4);
    const QList<QByteArray> lines=head.split('\n'); if(lines.isEmpty()) return;
    const QList<QByteArray> first=lines.first().trimmed().split(' '); if(first.size()<2)return;
    const QByteArray method=first[0]; const QUrl url=QUrl::fromEncoded(first[1]); const QString path=url.path();
    int contentLength=0;
    for(const auto &line:lines) { if(line.toLower().startsWith("content-length:")) contentLength=line.mid(line.indexOf(':')+1).trimmed().toInt(); }
    if(contentLength < 0 || contentLength > 64*1024*1024) { s->disconnectFromHost(); return; }
    if(body.size()<contentLength) return;
    QJsonObject input; if(contentLength>0) input=QJsonDocument::fromJson(body.left(contentLength)).object();
    QJsonObject out; int status=200;
    if(method=="OPTIONS") { }
    else if(method=="POST" && path=="/api/pair") {
        // La conexión se inicia con la IP LAN indicada por el usuario; no se solicita PIN.
        const QString token=randomKey();
        m_pairTokens.insert(token,token);
        out.insert("token",token);
        out.insert("expiresIn",0);
    } else if(method=="POST" && path=="/api/sync") {
        const QString token=input.value("token").toString();
        if(token.isEmpty() || !m_pairTokens.contains(token)) status=401;
        else {
            QJsonValue notesValue = input.value("notes");
            if (notesValue.isUndefined()) notesValue = input.value("events");
            if (notesValue.isUndefined()) notesValue = input.value("notas");
            QJsonArray incoming;
            if (notesValue.isArray()) {
                incoming = notesValue.toArray();
            } else if (notesValue.isObject()) {
                const QJsonObject notesObject = notesValue.toObject();
                for (auto it = notesObject.constBegin(); it != notesObject.constEnd(); ++it) {
                    if (it.value().isObject()) {
                        QJsonObject note = it.value().toObject();
                        if (note.value("uid").isUndefined() && note.value("uuid").isUndefined()
                            && note.value("id").isUndefined())
                            note.insert("uid", it.key());
                        incoming.append(note);
                    } else {
                        incoming.append(it.value());
                    }
                }
            }
            if (notesValue.isUndefined() || (!notesValue.isArray() && !notesValue.isObject())) {
                status=400;
                out.insert("error",QStringLiteral("La solicitud no contiene una lista de notas."));
            } else {
                const int added=m_database->importarNotasSync(incoming);
                if (!m_database->ultimoError().isEmpty()) {
                    status=500;
                    out.insert("error",m_database->ultimoError());
                } else {
                    m_database->importarCategoriasSync(input.value("categories").toArray());
                    out.insert("notes",m_database->exportarNotasSync());
                    if (!m_database->ultimoError().isEmpty()) {
                        status=500;
                        out.insert("error",m_database->ultimoError());
                        out.remove("notes");
                    } else {
                        out.insert("categories",m_database->exportarCategoriasSync());
                        out.insert("added",added);
                    }
                }
            }
        }
    } else status=404;
    const QByteArray payload=QJsonDocument(out).toJson(QJsonDocument::Compact);
    const QByteArray reason=status==200?" OK":status==400?" Bad Request":status==401?" Unauthorized":status==429?" Too Many Requests":status==500?" Internal Server Error":" Error";
    QByteArray response="HTTP/1.1 "+QByteArray::number(status)+reason+"\r\n";
    response+="Content-Type: application/json; charset=utf-8\r\nAccess-Control-Allow-Origin: *\r\nAccess-Control-Allow-Methods: GET, POST, OPTIONS\r\nAccess-Control-Allow-Headers: Content-Type\r\nAccess-Control-Allow-Private-Network: true\r\nConnection: close\r\nContent-Length: "+QByteArray::number(payload.size())+"\r\n\r\n"+payload;
    s->write(response); s->disconnectFromHost();
}

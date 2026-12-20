#include "notificationservice.h"

#include <QDebug>

#ifdef MIAGENDA_HAS_DBUS
#include <QDBusConnection>
#include <QDBusMessage>
#include <QStringList>
#include <QVariantMap>
#endif

bool NotificationService::show(const QString &title, const QString &body)
{
#ifdef MIAGENDA_HAS_DBUS
    QDBusConnection bus = QDBusConnection::sessionBus();

    if (!bus.isConnected()) {
        qWarning() << "[Notificaciones] Sin conexión con el bus de sesión.";
        return false;
    }

    QDBusMessage message = QDBusMessage::createMethodCall(
        QStringLiteral("org.freedesktop.Notifications"),
        QStringLiteral("/org/freedesktop/Notifications"),
        QStringLiteral("org.freedesktop.Notifications"),
        QStringLiteral("Notify")
    );

    // Notify(app_name, replaces_id, app_icon, summary, body,
    //        actions, hints, expire_timeout)
    message << QStringLiteral("Mi Agenda Digital")
            << uint(0)
            << QStringLiteral("appointment-soon")
            << title
            << body
            << QStringList()
            << QVariantMap()
            << int(-1);

    const QDBusMessage reply = bus.call(message, QDBus::Block, 3000);

    if (reply.type() != QDBusMessage::ReplyMessage) {
        qWarning() << "[Notificaciones] No se pudo enviar:"
                   << reply.errorMessage();
        return false;
    }

    return true;
#else
    Q_UNUSED(title)
    Q_UNUSED(body)

    qWarning() << "[Notificaciones] Las notificaciones del sistema"
               << "todavía no están implementadas en esta plataforma.";

    return false;
#endif
}

#pragma once

#include <QString>

// Envía notificaciones al sistema operativo.
// En Linux usa el servicio de notificaciones del escritorio (D-Bus).
// En otros sistemas todavía no está implementado y devuelve false.
class NotificationService
{
public:
    static bool show(const QString &title, const QString &body);
};

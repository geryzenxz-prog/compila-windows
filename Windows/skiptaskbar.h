#pragma once

class QObject;

// Evita que las ventanas de la aplicación aparezcan en la barra de tareas
// (solo en X11/XWayland; en otras plataformas no hace nada).
namespace SkipTaskbar {

void install(QObject *app);

}

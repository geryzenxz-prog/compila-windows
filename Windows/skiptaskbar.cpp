#include "skiptaskbar.h"

#include <QEvent>
#include <QGuiApplication>
#include <QObject>
#include <QTimer>
#include <QWindow>

#ifdef MIAGENDA_HAS_XCB
#include <QtGui/qguiapplication_platform.h>

#include "skiptaskbar_xcb.h"
#endif

namespace {

#ifdef MIAGENDA_HAS_XCB
void aplicar(QWindow *window)
{
    if (!window)
        return;

    auto *x11 = qGuiApp->nativeInterface<QNativeInterface::QX11Application>();

    if (!x11)
        return;

    skiptaskbar::omitirDeBarraDeTareas(x11->connection(),
                                       xcb_window_t(window->winId()));
}
#endif

class Filtro : public QObject
{
public:
    explicit Filtro(QObject *parent) : QObject(parent) {}

protected:
    bool eventFilter(QObject *obj, QEvent *event) override
    {
#ifdef MIAGENDA_HAS_XCB
        // Cada vez que una ventana se muestra (también al volver de la
        // bandeja) se vuelve a pedir que no salga en la barra de tareas.
        if (event->type() == QEvent::Show) {
            if (auto *window = qobject_cast<QWindow *>(obj)) {
                QTimer::singleShot(0, window, [window]() { aplicar(window); });
                QTimer::singleShot(250, window, [window]() { aplicar(window); });
            }
        }
#else
        Q_UNUSED(obj)
        Q_UNUSED(event)
#endif
        return false;
    }
};

} // namespace

void SkipTaskbar::install(QObject *app)
{
    if (app)
        app->installEventFilter(new Filtro(app));
}

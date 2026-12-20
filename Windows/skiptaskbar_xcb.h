#pragma once

// Pide al gestor de ventanas (KWin, etc.) que no muestre la ventana en la
// barra de tareas (_NET_WM_STATE_SKIP_TASKBAR). Solo usa xcb, sin Qt.

#include <xcb/xcb.h>

#include <cstdlib>
#include <cstring>

namespace skiptaskbar {

inline xcb_atom_t internAtom(xcb_connection_t *c, const char *name)
{
    const xcb_intern_atom_cookie_t cookie =
        xcb_intern_atom(c, 0, uint16_t(std::strlen(name)), name);

    xcb_intern_atom_reply_t *reply = xcb_intern_atom_reply(c, cookie, nullptr);

    if (!reply)
        return XCB_ATOM_NONE;

    const xcb_atom_t atom = reply->atom;
    std::free(reply);

    return atom;
}

inline bool omitirDeBarraDeTareas(xcb_connection_t *c, xcb_window_t window)
{
    if (!c || xcb_connection_has_error(c) || window == XCB_WINDOW_NONE)
        return false;

    const xcb_atom_t estado = internAtom(c, "_NET_WM_STATE");
    const xcb_atom_t omitir = internAtom(c, "_NET_WM_STATE_SKIP_TASKBAR");

    if (estado == XCB_ATOM_NONE || omitir == XCB_ATOM_NONE)
        return false;

    // 1) Si la ventana todavía no se mostró, el gestor lee esta propiedad
    //    al mostrarla.
    xcb_change_property(c, XCB_PROP_MODE_APPEND, window, estado,
                        XCB_ATOM_ATOM, 32, 1, &omitir);

    // 2) Si ya está visible, hay que avisar al gestor con un mensaje.
    const xcb_screen_t *pantalla =
        xcb_setup_roots_iterator(xcb_get_setup(c)).data;

    if (pantalla) {
        xcb_client_message_event_t ev;
        std::memset(&ev, 0, sizeof(ev));

        ev.response_type = XCB_CLIENT_MESSAGE;
        ev.format = 32;
        ev.window = window;
        ev.type = estado;
        ev.data.data32[0] = 1;       // _NET_WM_STATE_ADD
        ev.data.data32[1] = omitir;
        ev.data.data32[2] = 0;
        ev.data.data32[3] = 1;       // origen: aplicación normal

        xcb_send_event(c, 0, pantalla->root,
                       XCB_EVENT_MASK_SUBSTRUCTURE_REDIRECT
                           | XCB_EVENT_MASK_SUBSTRUCTURE_NOTIFY,
                       reinterpret_cast<const char *>(&ev));
    }

    xcb_flush(c);
    return true;
}

} // namespace skiptaskbar

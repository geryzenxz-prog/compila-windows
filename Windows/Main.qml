import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import QtCore
import QtQuick.Shapes
import Qt.labs.folderlistmodel
import QtMultimedia

ApplicationWindow {
    id: root
    width: 1000
    height: 680
    minimumWidth: 350
    maximumWidth: 1000
    minimumHeight: 680
    maximumHeight: 680
    visible: false
    title: root.tituloAgenda

    flags: Qt.Window
    | Qt.FramelessWindowHint
    | Qt.WindowMinimizeButtonHint

    color: "transparent"

    property int eventIdPendienteImagen: -1
    property int expandedEventId: -1
    property bool cargaPaginacionEnCurso: false
    property string errorPaginacion: ""

    // Doble clic en una categoría: renombrar (no aplica a "Todas" ni a "Fijas")
    property string ultimoClicCategoria: "\u0001"
    property double ultimoClicCategoriaMs: 0
    function renombrarCategoriaChip(nombre) {
        if (nombre === "" || nombre === "__FIJADAS__") return
        dialogoRenombrarCategoria.original = nombre
        dialogoRenombrarCategoria.open()
    }
    function clicEnCategoria(nombre) {
        var ahora = Date.now()
        var esDoble = (root.ultimoClicCategoria === nombre) && (ahora - root.ultimoClicCategoriaMs < 450)
        root.ultimoClicCategoria = nombre
        root.ultimoClicCategoriaMs = esDoble ? 0 : ahora
        root.categoriaFiltro = nombre
        if (esDoble) root.renombrarCategoriaChip(nombre)
    }
    function reordenarCategoria(dragged, target, despues) {
        if (!dragged || !target || dragged === "" || dragged === "__FIJADAS__" || target === "" || target === "__FIJADAS__") return
        if (typeof database === "undefined") return
        var orden = database.categorias.slice(0)
        var origen = orden.indexOf(String(dragged))
        var destino = orden.indexOf(String(target))
        if (origen < 0 || destino < 0 || origen === destino) return
        orden.splice(origen, 1)
        destino = orden.indexOf(String(target)) + (despues ? 1 : 0)
        orden.splice(destino, 0, String(dragged))
        database.reordenarCategorias(orden)
    }
    // true mientras el puntero está sobre el texto desplazable de una nota expandida
    property bool lecturaNotaActiva: false
    property url imagenAmpliada: ""
    property string errorImagen: ""
    property bool selectorParaEventoExistente: false
    property bool creandoNota: false
    // Cada modo conserva su propio tablero de stickers.
    property var stickersCorcho: [] // Compatibilidad: stickers del modo normal.
    property var stickersCorchoCompacto: []
    property bool edicionCorchoActiva: false
    // Conserva el modo en el que se inició la edición para mostrar únicamente sus guías.
    property bool modoEdicionCompacto: false
    property int stickerSeleccionado: -1

    // Personalización persistente
    property string tituloAgenda: "Mi agenda"
    property bool editandoTituloAgenda: false
    property string temaActual: "noche"
    property string categoriaFiltro: ""

    // Categoría a exportar ("" = todas). La fija el diálogo "Exportar una categoría".
    property string categoriaExportar: ""
    property bool modoCompacto: false
    property bool siempreEncima: false
    property bool ordenDescendente: true
    property string fechaFiltro: ""

    // Reloj digital
    property string horaActual: ""
    property string fechaActualTexto: ""
    property string fechaActualIso: ""

    // Toast de aviso rápido
    property string mensajeToast: ""

    Settings {
        id: preferencias
        category: "Interfaz"
        property alias temaActual: root.temaActual
        property alias tituloAgenda: root.tituloAgenda
        property alias categoriaFiltro: root.categoriaFiltro
        property alias modoCompacto: root.modoCompacto
        property alias siempreEncima: root.siempreEncima
        property alias stickersCorcho: root.stickersCorcho
        property alias stickersCorchoCompacto: root.stickersCorchoCompacto
    }

    readonly property var temaFallback: ({
        "nombre": "Noche",
        "corcho": false,
        "grosorMarco": 1,
        "radioNota": 12,
        "fondoVentana": "#0f172a",
        "marco": "#334155",
        "panel": "#1e293b",
        "panelBorde": "#334155",
        "tarjeta": "#0f172a",
        "tarjetaBorde": "#334155",
        "notasAdhesivas": [],
        "texto": "#f8fafc",
        "textoSuave": "#cbd5e1",
        "textoTenue": "#94a3b8",
        "textoPanel": "#f8fafc",
        "textoPanelTenue": "#94a3b8",
        "acento": "#38bdf8",
        "acentoPresionado": "#0ea5e9",
        "acentoTexto": "#0f172a",
        "seleccion": "#1e3a5f",
        "aviso": "#fbbf24",
        "peligro": "#f87171",
        "lineaGrupo": "#334155",
        "dialogoFondo": "#1e293b",
        "campo": "#0b1324",
        "boton": "#334155",
        "textoBoton": "#e2e8f0",
        "relojFondo": "#1affffff",
        "relojBorde": "#33ffffff",
        "cristal": false,
        "fondoDesenfoque": 0.10
    })

    readonly property var temas: (typeof database !== "undefined" && Object.keys(database.temasDisponibles).length > 0)
    ? database.temasDisponibles
    : ({ "noche": temaFallback })

    readonly property var tema: temas[temaActual] || temas["noche"] || temaFallback
    // En modo normal siempre hay dos columnas; compacto conserva una columna legible.
    readonly property int columnasTarjetas: root.modoCompacto ? 1 : 2

    readonly property bool estiloGlassLimpiado: {
        var nombre = String(root.temaActual || (root.tema || ({})).nombre || "").toLowerCase()
        // El acabado Glass se reserva exclusivamente para Aero y Transparente.
        return nombre === "aero" || nombre === "transparente" || nombre === "transparent"
    }

    // Las notas solo usan acabado Glass en los temas Aero y Cristal.
    readonly property bool estiloNotasGlass: {
        var nombre = String(root.temaActual || "").toLowerCase()
        return nombre === "aero" || nombre === "cristal"
    }

    readonly property bool esAero: root.temaActual === "aero"

    // Imagen de fondo del tema: una para el modo normal y otra para el compacto
    readonly property string rutaFondo: {
        var t = root.tema || ({})
        var normal = (t.fondoNormal !== undefined && t.fondoNormal !== null) ? String(t.fondoNormal) : ""
        var compacto = (t.fondoCompacto !== undefined && t.fondoCompacto !== null) ? String(t.fondoCompacto) : ""
        var elegido = root.modoCompacto ? compacto : normal
        if (elegido.length === 0) elegido = root.modoCompacto ? normal : compacto
            return elegido
    }
    readonly property real opacidadFondo: {
        var v = (root.tema || ({}))["fondoImagenOpacidad"]
        if (v !== undefined && v !== null && !isNaN(Number(v))) return Number(v)
        // Temas sin cristal: la imagen se mezcla con el color del tema para que los colores sigan acordes
        return root.estiloGlassLimpiado ? 1.0 : 0.45
    }
    // En estilo glass/imagen de referencia el fondo NO se desenfoca para mantener nitidez
    readonly property real desenfoqueFondo: {
        if (root.estiloGlassLimpiado) return 0.0
            var v = (root.tema || ({}))["fondoDesenfoque"]
            return (v !== undefined && v !== null && !isNaN(Number(v))) ? Number(v) : 0.0
    }
    readonly property color brilloCristal: {
        var v = (root.tema || ({}))["cristalBrillo"]
        return (v !== undefined && v !== null) ? v : "#d9f1ff"
    }
    readonly property bool modoCristal: root.estiloGlassLimpiado

    palette {
        window: root.tema.dialogoFondo
        windowText: root.tema.texto
        base: root.tema.campo
        alternateBase: root.tema.campo
        text: root.tema.texto
        button: root.tema.boton
        buttonText: root.tema.textoBoton
        highlight: root.tema.acento
        highlightedText: root.tema.acentoTexto
        placeholderText: root.tema.textoTenue
        toolTipBase: root.tema.dialogoFondo
        toolTipText: root.tema.texto
        // Bordes, pulsado y resaltado de los controles: también siguen el tema
        mid: root.tema.panelBorde
        midlight: root.tema.seleccion
        light: Qt.lighter(root.tema.boton, 1.2)
        dark: Qt.darker(root.tema.boton, 1.2)
        shadow: root.tema.panelBorde
        link: root.tema.acento
    }

    property bool accesoPendiente: typeof securityController !== "undefined"
        && securityController.securityMode !== "none"
    property bool inicioPreparado: false
    property string errorAcceso: ""
    property string claveNueva: ""
    property string claveConfirmar: ""
    property string claveInicio: ""

    function mostrarPantallaAcceso() {
        var altoDisponible = Screen.desktopAvailableHeight || 768
        root.minimumWidth = 410
        root.maximumWidth = 410
        root.minimumHeight = 250
        root.maximumHeight = Math.max(250, Math.min(470, altoDisponible - 40))
        root.width = 410
        root.height = Math.min(columnaAcceso.implicitHeight + 52, root.maximumHeight)
        root.x = Math.max(0, Math.round(((Screen.desktopAvailableWidth || 1366) - root.width) / 2))
        root.y = Math.max(0, Math.round((altoDisponible - root.height) / 2))
        root.visible = true
        root.raise()
        root.requestActivate()
        Qt.callLater(function() {
            if (securityController.securityMode === "setup"
                    || securityController.securityMode === "enable")
                campoClaveNueva.forceActiveFocus()
            else
                campoClaveInicio.forceActiveFocus()
        })
    }

    function mostrarAgenda() {
        root.aplicarGeometriaModo()
        root.visible = true
        root.raise()
        root.requestActivate()
    }

    function desbloquear() {
        errorAcceso = ""
        if (typeof securityController === "undefined") return
        if (securityController.securityMode === "disable") {
            if (!securityController.desactivarInicioSesion(claveInicio))
                errorAcceso = "La contraseña no es correcta."
        } else if (!securityController.iniciarSesion(claveInicio)) {
            errorAcceso = "La contraseña no es correcta."
        }
        claveInicio = ""
    }

    function crearClaveAcceso() {
        errorAcceso = ""
        if (claveNueva.length < 8) {
            errorAcceso = "Usa al menos 8 caracteres."
            return
        }
        if (claveNueva !== claveConfirmar) {
            errorAcceso = "Las contraseñas no coinciden."
            return
        }
        var creada = securityController.securityMode === "enable"
            ? securityController.activarInicioSesion(claveNueva, claveConfirmar)
            : securityController.crearClaveDesdeQml(claveNueva, claveConfirmar)
        if (!creada)
            errorAcceso = "No se pudo guardar la contraseña."
        claveNueva = ""
        claveConfirmar = ""
    }

    Connections {
        target: typeof securityController !== "undefined" ? securityController : null
        function onSecurityModeChanged() {
            if (!root.inicioPreparado) return
            if (securityController.securityMode === "none")
                root.mostrarAgenda()
            else
                root.mostrarPantallaAcceso()
        }
    }

    Rectangle {
        id: capaAcceso
        anchors.fill: parent
        z: 100000
        visible: root.accesoPendiente
        color: root.tema.fondoVentana
        border.width: root.tema.grosorMarco
        border.color: root.tema.marco

        MouseArea { anchors.fill: parent }

        Rectangle {
            anchors.centerIn: parent
            width: Math.min(parent.width - 28, 410)
            height: columnaAcceso.implicitHeight + 44
            radius: 16
            color: root.tema.dialogoFondo
            border.width: 1
            border.color: root.tema.panelBorde

            ColumnLayout {
                id: columnaAcceso
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 22
                spacing: 12

                Text {
                    text: "✦  MI AGENDA DIGITAL"
                    color: root.tema.acento
                    font.pixelSize: 10
                    font.bold: true
                    Layout.alignment: Qt.AlignHCenter
                }
                Text {
                    text: typeof securityController !== "undefined"
                        && (securityController.securityMode === "setup"
                            || securityController.securityMode === "enable")
                        ? "Protege tu agenda"
                        : (typeof securityController !== "undefined"
                            && securityController.securityMode === "disable")
                            ? "Desactivar inicio de sesión"
                            : "Bienvenido de nuevo"
                    color: root.tema.texto
                    font.pixelSize: 23
                    font.bold: true
                    Layout.alignment: Qt.AlignHCenter
                }

                TextField {
                    id: campoClaveNueva
                    Layout.fillWidth: true
                    visible: typeof securityController !== "undefined"
                        && (securityController.securityMode === "setup"
                            || securityController.securityMode === "enable")
                    echoMode: TextInput.Password
                    placeholderText: "Nueva contraseña (mín. 8 caracteres)"
                    text: root.claveNueva
                    onTextChanged: root.claveNueva = text
                }
                TextField {
                    Layout.fillWidth: true
                    visible: typeof securityController !== "undefined"
                        && (securityController.securityMode === "setup"
                            || securityController.securityMode === "enable")
                    echoMode: TextInput.Password
                    placeholderText: "Repite la contraseña"
                    text: root.claveConfirmar
                    onTextChanged: root.claveConfirmar = text
                }
                TextField {
                    id: campoClaveInicio
                    Layout.fillWidth: true
                    visible: typeof securityController !== "undefined"
                        && (securityController.securityMode === "login"
                            || securityController.securityMode === "disable")
                    echoMode: TextInput.Password
                    placeholderText: "Contraseña"
                    text: root.claveInicio
                    onTextChanged: root.claveInicio = text
                    onAccepted: root.desbloquear()
                }
                Text {
                    visible: root.errorAcceso !== ""
                    text: root.errorAcceso
                    color: root.tema.peligro
                    wrapMode: Text.WordWrap
                    Layout.fillWidth: true
                }

                Button {
                    Layout.fillWidth: true
                    visible: typeof securityController !== "undefined"
                        && (securityController.securityMode === "setup"
                            || securityController.securityMode === "enable")
                    text: "Guardar contraseña"
                    onClicked: root.crearClaveAcceso()
                }
                Button {
                    Layout.fillWidth: true
                    visible: typeof securityController !== "undefined"
                        && securityController.securityMode === "setup"
                    text: "Continuar sin contraseña"
                    onClicked: securityController.continuarSinClave()
                }
                Button {
                    Layout.fillWidth: true
                    visible: typeof securityController !== "undefined"
                        && (securityController.securityMode === "login"
                            || securityController.securityMode === "disable")
                    text: typeof securityController !== "undefined"
                        && securityController.securityMode === "disable"
                        ? "Desactivar inicio de sesión"
                        : "Desbloquear agenda"
                    onClicked: root.desbloquear()
                }
            }
        }
    }

    // Carpeta "Imágenes" del usuario (si existe) para abrir el selector directamente en ella
    readonly property url carpetaImagenes: {
        var p = StandardPaths.writableLocation(StandardPaths.PicturesLocation)
        return (p && p.toString().length > 0) ? p : root.carpetaInicioUsuario
    }
    readonly property url carpetaDescargas: {
        var p = StandardPaths.writableLocation(StandardPaths.DownloadLocation)
        return (p && p.toString().length > 0) ? p : root.carpetaInicioUsuario
    }

    readonly property url carpetaInicioUsuario: {
        var home = StandardPaths.writableLocation(StandardPaths.HomeLocation)
        return (home && home.toString().length > 0) ? home : "file:///home/"
    }

    // Posicionamiento inteligente: centrado en normal, borde derecho en compacto
    function aplicarGeometriaModo() {
        var targetW = root.modoCompacto ? 350 : 1000
        root.minimumWidth = targetW
        root.maximumWidth = targetW
        root.minimumHeight = 680
        root.maximumHeight = 680
        root.width = targetW
        root.height = 680

        var availW = Screen.desktopAvailableWidth || 1366
        var availH = Screen.desktopAvailableHeight || 768
        if (root.modoCompacto) {
            root.x = Math.max(0, availW - targetW - 8)
            root.y = Math.max(0, Math.round((availH - root.height) / 2))
        } else {
            root.x = Math.max(0, Math.round((availW - targetW) / 2))
            root.y = Math.max(0, Math.round((availH - root.height) / 2))
        }

        if (typeof database !== "undefined") {
            database.enfocarVentana(root, root.modoCompacto && root.siempreEncima)
        }
    }

    function posicionarVentana() {
        aplicarGeometriaModo()
    }

    function alternarCompacto() {
        root.modoCompacto = !root.modoCompacto
        aplicarGeometriaModo()
        Qt.callLater(root.aplicarGeometriaModo)
    }

    onSiempreEncimaChanged: {
        if (typeof database !== "undefined") {
            database.enfocarVentana(root, root.modoCompacto && root.siempreEncima)
        }
    }

    // Sonido de alerta
    SoundEffect {
        id: sonidoAlerta
        source: typeof database !== "undefined" ? database.rutaSonidoAlerta : ""
        volume: 0.85
    }

    // =========================================================================
    // GESTOR DE NOTIFICACIONES FLOTANTES EN CASCADA (NO BORRA ANTERIORES)
    // =========================================================================
    QtObject {
        id: gestorAlarmas
        property int siguienteUid: 1

        function encolarAlarma(evId, titulo, cuerpo, esPerdida) {
            var ahora = new Date()
            var horaStr = root.dosDigitos(ahora.getHours()) + ":" + root.dosDigitos(ahora.getMinutes())
            modeloAlarmas.append({
                "uid": siguienteUid++,
                "eventoId": evId,
                "titulo": titulo || "Recordatorio",
                "cuerpo": cuerpo || "",
                "esPerdida": Boolean(esPerdida),
                                 "horaDisparo": horaStr
            })
            sonidoAlerta.play()
        }

        function descartarPorUid(uid) {
            for (var i = 0; i < modeloAlarmas.count; i++) {
                if (modeloAlarmas.get(i).uid === uid) {
                    modeloAlarmas.remove(i, 1)
                    break
                }
            }
        }

        function posponerPorUid(uid, evId, titulo, minutos) {
            if (typeof database !== "undefined") {
                database.posponerRecordatorio(evId, titulo, minutos)
            }
            descartarPorUid(uid)
        }
    }

    ListModel {
        id: modeloAlarmas
    }

    Instantiator {
        id: repetidorAlarmas
        model: modeloAlarmas

        delegate: Window {
            id: ventanaAlarmaItem
            required property int index
            required property int uid
            required property int eventoId
            required property string titulo
            required property string cuerpo
            required property bool esPerdida
            required property string horaDisparo

            readonly property int anchoAlarma: 370
            readonly property int altoAlarma: 248
            readonly property int pasoCascadaX: 22
            readonly property int pasoCascadaY: 34

            width: anchoAlarma
            height: altoAlarma
            minimumWidth: anchoAlarma
            maximumWidth: anchoAlarma
            minimumHeight: altoAlarma
            maximumHeight: altoAlarma
            visible: true
            color: "transparent"
            flags: Qt.Window | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.Tool

            x: {
                var availW = Screen.desktopAvailableWidth || 1366
                var baseX = availW - anchoAlarma - 24
                var offset = (index % 5) * pasoCascadaX + Math.floor(index / 5) * 12
                return Math.max(12, baseX - offset)
            }

            y: {
                var availH = Screen.desktopAvailableHeight || 768
                var baseY = availH - altoAlarma - 48
                var offset = (index % 5) * pasoCascadaY + Math.floor(index / 5) * 14
                return Math.max(12, baseY - offset)
            }

            Component.onCompleted: {
                if (typeof database !== "undefined") {
                    database.enfocarVentana(ventanaAlarmaItem, true)
                } else {
                    raise()
                    requestActivate()
                }
            }

            Rectangle {
                anchors.fill: parent
                anchors.margins: 6
                radius: Math.max(12, root.tema.radioNota)
                color: root.estiloGlassLimpiado ? Qt.rgba(0.08, 0.20, 0.36, 0.90) : root.tema.dialogoFondo
                border.width: Math.max(2, root.tema.grosorMarco)
                border.color: ventanaAlarmaItem.esPerdida ? root.tema.peligro : root.tema.acento

                // Brillo superior glass
                Rectangle {
                    visible: root.estiloGlassLimpiado
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    height: parent.height * 0.42
                    radius: parent.radius
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.24) }
                        GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, 0.0) }
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    z: -1
                    onPressed: {
                        ventanaAlarmaItem.raise()
                        ventanaAlarmaItem.startSystemMove()
                    }
                }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    z: 2

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            width: 30
                            height: 30
                            radius: 15
                            color: Qt.alpha(ventanaAlarmaItem.esPerdida ? root.tema.peligro : root.tema.acento, 0.22)
                            Icono {
                                anchors.centerIn: parent
                                tipo: "campana"
                                tamano: 16
                                trazo: ventanaAlarmaItem.esPerdida ? root.tema.peligro : root.tema.acento
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0
                            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                                
                                Layout.fillWidth: true
                                text: ventanaAlarmaItem.esPerdida ? "Recordatorio pendiente" : "Recordatorio de agenda"
                                font.pixelSize: 12
                                font.bold: true
                                color: ventanaAlarmaItem.esPerdida ? root.tema.peligro : root.tema.acento
                            }
                            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                                
                                text: "Aviso · " + ventanaAlarmaItem.horaDisparo + (modeloAlarmas.count > 1 ? (" (" + (ventanaAlarmaItem.index + 1) + "/" + modeloAlarmas.count + ")") : "")
                                font.pixelSize: 10
                                color: root.tema.textoTenue
                            }
                        }

                    }

                    Text { opacity: root.edicionCorchoActiva ? 0 : 1;

                        
                        Layout.fillWidth: true
                        text: ventanaAlarmaItem.titulo
                        font.pixelSize: 16
                        font.bold: true
                        color: root.tema.texto
                        elide: Text.ElideRight
                    }

                    Text { opacity: root.edicionCorchoActiva ? 0 : 1;

                        
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        text: ventanaAlarmaItem.cuerpo
                        font.pixelSize: 12
                        color: root.tema.textoSuave
                        wrapMode: Text.WordWrap
                        elide: Text.ElideRight
                    }

                    // Botones de posponer estilizados según el tema
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text { opacity: root.edicionCorchoActiva ? 0 : 1;

                            
                            text: "Posponer:"
                            font.pixelSize: 11
                            color: root.tema.textoTenue
                        }

                        Repeater {
                            model: [
                                { label: "5m", mins: 5 },
                                { label: "10m", mins: 10 },
                                { label: "15m", mins: 15 },
                                { label: "30m", mins: 30 }
                            ]
                            delegate: Rectangle {
                                implicitWidth: 42
                                implicitHeight: 26
                                radius: Math.max(6, root.tema.radioNota / 2)
                                color: maSnooze.containsMouse ? root.tema.acento : root.tema.boton
                                border.width: 1
                                border.color: root.tema.panelBorde

                                Text { opacity: root.edicionCorchoActiva ? 0 : 1;

                                    
                                    anchors.centerIn: parent
                                    text: modelData.label
                                    font.pixelSize: 11
                                    font.bold: true
                                    color: maSnooze.containsMouse ? root.tema.acentoTexto : root.tema.textoBoton
                                }

                                MouseArea {
                                    id: maSnooze
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        ventanaAlarmaItem.visible = false
                                        gestorAlarmas.posponerPorUid(
                                            ventanaAlarmaItem.uid,
                                            ventanaAlarmaItem.eventoId,
                                            ventanaAlarmaItem.titulo,
                                            modelData.mins
                                        )
                                    }
                                }
                            }
                        }

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            implicitWidth: 74
                            implicitHeight: 28
                            radius: Math.max(6, root.tema.radioNota / 2)
                            color: maOk.pressed ? root.tema.acentoPresionado : root.tema.acento

                            Text { opacity: root.edicionCorchoActiva ? 0 : 1;

                                
                                anchors.centerIn: parent
                                text: "Listo"
                                font.pixelSize: 12
                                font.bold: true
                                color: root.tema.acentoTexto
                            }

                            MouseArea {
                                id: maOk
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    ventanaAlarmaItem.visible = false
                                    gestorAlarmas.descartarPorUid(ventanaAlarmaItem.uid)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    Connections {
        target: typeof database !== "undefined" ? database : null
        function onRecordatorioDisparado(eventId, titulo, cuerpo, esPerdida) {
            gestorAlarmas.encolarAlarma(eventId, titulo, cuerpo, esPerdida)
        }
        function onEventosChanged() {
            root.cargaPaginacionEnCurso = false
            root.errorPaginacion = ""
            root.reconstruirPaginas()
        }
        function onPaginaAgregada(indice) {
            var paginasNecesarias = Math.ceil(database.cargados / database.tamanoPagina)
            while (modeloPaginas.count < paginasNecesarias)
                modeloPaginas.append({ "indice": modeloPaginas.count })
            root.cargaPaginacionEnCurso = false
            root.errorPaginacion = ""
            if (listaFlick.contentHeight <= listaFlick.height + 1)
                Qt.callLater(function() { root.revisarCargarMas(true) })
        }
        function onOperacionCompletada(mensaje) {
            root.mensajeToast = mensaje
            timerToast.restart()
        }
    }

    Timer {
        id: timerToast
        interval: 2800
        onTriggered: root.mensajeToast = ""
    }

    // =========================================================================
    // FECHAS, ENLACES Y FILTROS
    // =========================================================================
    readonly property var nombresMeses: [
        "enero", "febrero", "marzo", "abril", "mayo", "junio",
        "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre"
    ]
    readonly property var mesesCortos: ["ene", "feb", "mar", "abr", "may", "jun", "jul", "ago", "sep", "oct", "nov", "dic"]
    readonly property var diasCortos: ["dom", "lun", "mar", "mié", "jue", "vie", "sáb"]

    function dosDigitos(n) { return (n < 10 ? "0" : "") + n }

    function isoDeFecha(d) {
        return d.getFullYear() + "-" + root.dosDigitos(d.getMonth() + 1) + "-" + root.dosDigitos(d.getDate())
    }

    function diaCreacion(evento) {
        var m = String(evento.fechaCreacion || "").match(/^(\d{4}-\d{2}-\d{2})/)
        return m ? m[1] : ""
    }

    function etiquetaDia(dia) {
        var m = String(dia).match(/^(\d{4})-(\d{2})-(\d{2})$/)
        if (!m) return "sin fecha"
            var anio = parseInt(m[1], 10)
            var mes = parseInt(m[2], 10) - 1
            var numero = parseInt(m[3], 10)
            var texto = numero + " de " + root.nombresMeses[mes]
            if (anio !== new Date().getFullYear()) texto += ", " + anio
                if (dia === root.isoDeFecha(new Date())) texto += " · hoy"
                    return texto
    }

    // Convierte URLs en texto plano a enlaces clicables en RichText
    function formatearTextoConEnlaces(texto) {
        if (!texto) return ""
            var escapado = String(texto)
            .replace(/&/g, "&amp;")
            .replace(/</g, "&lt;")
            .replace(/>/g, "&gt;")
            .replace(/\n/g, "<br/>")
            var colorEnlace = root.tema.acento
            return escapado.replace(/((?:https?:\/\/|file:\/\/)[^\s<]+)/g,
                                    '<a href="$1" style="color:' + colorEnlace + '; text-decoration:underline;">$1</a>')
    }

    readonly property var diasConNotas: {
        var marcados = ({})
        if (typeof database !== "undefined") {
            var dias = database.diasConNotas
            for (var i = 0; i < dias.length; i++) marcados[dias[i]] = true
        }
        return marcados
    }

    // =========================================================================
    // CARGA PROGRESIVA: el filtrado y la paginación se hacen en SQLite.
    // Solo se leen y se dibujan las notas que se van viendo; al llegar al final
    // de la lista se pide la página siguiente.
    // =========================================================================
    function aplicarFiltros() {
        if (typeof database === "undefined") return
        timerCargarMas.stop()
        root.cargaPaginacionEnCurso = false
        root.errorPaginacion = ""
        listaFlick.contentY = 0
        database.aplicarFiltro(root.categoriaFiltro, root.fechaFiltro, buscarField.text, root.ordenDescendente)
    }
    onCategoriaFiltroChanged: {
        aplicarFiltros()
        Qt.callLater(function() { flowCategorias.distribuir() })
    }
    onFechaFiltroChanged: aplicarFiltros()
    onOrdenDescendenteChanged: aplicarFiltros()

    // Espera a que el usuario deje de escribir antes de consultar
    Timer { id: timerBusqueda; interval: 250; onTriggered: root.aplicarFiltros() }

    ListModel { id: modeloPaginas }

    function reconstruirPaginas() {
        var y = listaFlick.contentY      // se conserva la posición al recargar tras editar/fijar/borrar
        modeloPaginas.clear()
        if (typeof database === "undefined") return
        var n = Math.ceil(database.cargados / database.tamanoPagina)
        for (var i = 0; i < n; i++) modeloPaginas.append({ "indice": i })
        Qt.callLater(function() {
            listaFlick.contentY = Math.max(0, Math.min(y, listaFlick.contentHeight - listaFlick.height))
        })
    }

    // Crea filas de dos notas, aunque sus fechas sean distintas. El separador
    // conserva la fecha de cada tarjeta en su lado correspondiente.
    function agruparEventos(lista, diaPrevio) {
        var filas = []
        if (!lista) return filas
        var columnas = root.columnasTarjetas
        for (var i = 0; i < lista.length; i += columnas) {
            var izquierda = lista[i]
            var derecha = columnas > 1 && i + 1 < lista.length ? lista[i + 1] : null
            var diaIzquierdo = root.diaCreacion(izquierda)
            var diaDerecho = derecha ? root.diaCreacion(derecha) : ""
            filas.push({
                "dia": diaIzquierdo,
                "etiqueta": root.etiquetaDia(diaIzquierdo),
                "etiquetaDerecha": diaDerecho !== "" && diaDerecho !== diaIzquierdo ? root.etiquetaDia(diaDerecho) : "",
                "eventos": derecha ? [izquierda, derecha] : [izquierda],
                "ocultarEtiqueta": false
            })
        }
        return filas
    }

    function diaFinalDePagina(indice) {
        if (indice < 0 || typeof database === "undefined") return ""
        var lista = database.paginaEventos(indice)
        return lista.length > 0 ? root.diaCreacion(lista[lista.length - 1]) : ""
    }

    Timer {
        id: timerCargarMas
        interval: 80
        onTriggered: {
            if (typeof database === "undefined") {
                root.cargaPaginacionEnCurso = false
                return
            }
            var cargadosAntes = database.cargados
            database.cargarMas()
            root.cargaPaginacionEnCurso = false
            if (database.cargados === cargadosAntes && database.hayMas) {
                root.errorPaginacion = database.lastError !== ""
                    ? database.lastError
                    : "No se pudieron cargar más notas."
            }
        }
    }
    function revisarCargarMas(rellenarVista) {
        if (typeof database === "undefined" || !database.hayMas
                || timerCargarMas.running || root.cargaPaginacionEnCurso
                || root.errorPaginacion !== "")
            return
        var cercaDelFinal = listaFlick.contentY + listaFlick.height
            > listaFlick.contentHeight - 180
        var faltaRellenarVista = rellenarVista
            && listaFlick.contentHeight <= listaFlick.height + 1
        if (cercaDelFinal || faltaRellenarVista) {
            root.cargaPaginacionEnCurso = true
            timerCargarMas.start()
        }
    }

    // Fecha visible por tarjeta: Lun-16-May-26 (sin hora de creación).
    function fechaCorta(iso) {
        var p = String(iso || "").split("-")
        if (p.length < 3) return "SIN-FECHA"
        var anio = parseInt(p[0], 10), mes = parseInt(p[1], 10) - 1, dia = parseInt(p[2], 10)
        if (mes < 0 || mes > 11 || dia < 1 || dia > 31) return "SIN-FECHA"
        var d = new Date(anio, mes, dia)
        var dias = ["Dom","Lun","Mar","Mié","Jue","Vie","Sáb"]
        var meses = ["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"]
        return dias[d.getDay()] + "-" + root.dosDigitos(dia) + "-" + meses[mes] + "-" + String(anio).slice(-2)
    }

    function fechaDeNotaActiva() {
        if (typeof database !== "undefined" && root.expandedEventId > 0) {
            var lista = database.eventos
            for (var i = 0; i < lista.length; ++i) {
                if (Number(lista[i].id) === Number(root.expandedEventId)) {
                    var fecha = String(lista[i].fechaCreacion || "").substring(0, 10)
                    if (/^\\d{4}-\\d{2}-\\d{2}$/.test(fecha)) return fecha
                }
            }
        }
        var hoy = new Date()
        return hoy.getFullYear() + "-" + root.dosDigitos(hoy.getMonth() + 1) + "-" + root.dosDigitos(hoy.getDate())
    }

    function formatoFechaCreacion(fecha) {
        if (!fecha) return "Fecha no disponible"
            return String(fecha).replace("T", " ").substring(0, 19)
    }

    // =========================================================================
    // EXPLORADOR DE IMÁGENES
    // =========================================================================
    // Modo del selector: "notas" (varias imágenes) o "normal"/"compacto" (fondo de Aero, una imagen)
    property string modoSelector: "notas"
    property bool modoSelectorStickers: false
    readonly property bool selectorDeFondo: root.modoSelector !== "notas"

    function abrirSelectorFondo(modo) {
        root.modoSelector = modo
        selectorImagenPendiente.selectedImageUrls = []
        exploradorImagenes.folder = root.carpetaImagenes
        listaImagenes.positionViewAtBeginning()
        selectorImagenPendiente.open()
    }

    // Aplica la imagen elegida: reemplaza el archivo de Aero del modo correspondiente
    function aplicarFondoElegido(url) {
        if (typeof database === "undefined") return
        var modo = root.modoSelector
        if (database.guardarFondoTema(root.temaActual, modo, url))
            root.mensajeToast = modo === "compacto" ? "Fondo del modo compacto reemplazado" : "Fondo del modo normal reemplazado"
        else
            root.mensajeToast = database.lastError.length > 0 ? database.lastError : "No se pudo usar esa imagen"
        timerToast.restart()
        selectorImagenPendiente.close()
    }

    function abrirSelectorImagen(paraEvento, eventId) {
        root.modoSelectorStickers = false
        exploradorImagenes.nameFilters = ["*.png", "*.PNG", "*.jpg", "*.JPG", "*.jpeg", "*.JPEG", "*.webp", "*.WEBP", "*.bmp", "*.BMP", "*.gif", "*.GIF"]
        root.modoSelector = "notas"
        selectorParaEventoExistente = paraEvento
        eventIdPendienteImagen = paraEvento ? eventId : -1
        selectorImagenPendiente.selectedImageUrls = []
        exploradorImagenes.folder = root.carpetaImagenes
        listaImagenes.positionViewAtBeginning()
        selectorImagenPendiente.open()
    }

    function abrirSelectorStickerCorcho() {
        root.modoSelector = "notas"
        root.modoSelectorStickers = true
        selectorImagenPendiente.selectedImageUrls = []
        exploradorImagenes.nameFilters = ["*.png", "*.PNG", "*.jpg", "*.JPG", "*.jpeg", "*.JPEG"]
        exploradorImagenes.folder = database.carpetaStickersCorcho()
        listaImagenes.positionViewAtBeginning()
        selectorImagenPendiente.open()
    }

    function selectorEstaEnCarpetaStickers() {
        if (typeof database === "undefined") return false
        var actual = String(exploradorImagenes.folder).replace(/\\/g, "/").replace(/[\\/]+$/, "")
        var carpeta = String(database.carpetaStickersCorcho()).replace(/\\/g, "/").replace(/[\\/]+$/, "")
        return actual.toLowerCase() === carpeta.toLowerCase()
    }

    function alternarImagenSeleccionada(url) {
        var seleccionadas = selectorImagenPendiente.selectedImageUrls.slice()
        var posicion = seleccionadas.indexOf(url)
        if (posicion >= 0) seleccionadas.splice(posicion, 1)
            else seleccionadas.push(url)
                selectorImagenPendiente.selectedImageUrls = seleccionadas
    }

    function procesarImagenesSeleccionadas(archivos) {
        if (typeof database === "undefined") return
            var correcto = true
            for (var i = 0; i < archivos.length; i++) {
                if (selectorParaEventoExistente)
                    correcto = database.agregarImagenDesdeArchivo(eventIdPendienteImagen, archivos[i])
                    else
                        correcto = database.agregarImagenPendienteDesdeArchivo(archivos[i])
                        if (!correcto) {
                            root.errorImagen = database.lastError
                            break
                        }
            }
            if (correcto) {
                root.errorImagen = ""
                // La señal imagenesChanged ya refresca la galería de la nota
            }
    }

    function confirmarImagenesSeleccionadas() {
        var seleccion = selectorImagenPendiente.selectedImageUrls.slice(0)
        if (root.modoSelectorStickers) {
            selectorImagenPendiente.close()
            if (seleccion.length > 0) root.seleccionarArchivoCorcho(seleccion[0])
            root.modoSelectorStickers = false
            return
        }
        procesarImagenesSeleccionadas(seleccion)
        selectorImagenPendiente.close()
    }

    function subirCarpeta() {
        var ruta = exploradorImagenes.folder.toString()
        if (!ruta || ruta === "file:///" || ruta === "file://") {
            exploradorImagenes.folder = "file:///"
            return
        }
        if (ruta.endsWith("/") && ruta.length > "file:///".length)
            ruta = ruta.substring(0, ruta.length - 1)
            var prefijo = "file://"
            if (!ruta.startsWith(prefijo)) return
                var sinPrefijo = ruta.substring(prefijo.length)
                var ultimaBarra = sinPrefijo.lastIndexOf("/")
                exploradorImagenes.folder = (ultimaBarra <= 0) ? "file:///" : (prefijo + sinPrefijo.substring(0, ultimaBarra))
                listaImagenes.positionViewAtBeginning()
    }

    function abrirCarpeta(url) {
        if (!url || url.toString().trim() === "") return
            exploradorImagenes.folder = url
            listaImagenes.positionViewAtBeginning()
    }

    function rutaVisible(url) {
        if (!url) return "/"
            var ruta = url.toString()
            if (ruta.startsWith("file:///")) ruta = ruta.substring("file://".length)
                else if (ruta.startsWith("file://")) ruta = "/" + ruta.substring("file://".length)
                    try { ruta = decodeURIComponent(ruta) } catch (e) {}
                    if (ruta === "") return "/"
                        if (ruta.length > 1 && ruta.endsWith("/")) ruta = ruta.substring(0, ruta.length - 1)
                            return ruta
    }

    FolderListModel {
        id: exploradorImagenes
        folder: root.carpetaInicioUsuario
        showDirs: true
        showDirsFirst: true
        showFiles: true
        showDotAndDotDot: false
        showHidden: false
        showOnlyReadable: true
        nameFilters: ["*.png", "*.PNG", "*.jpg", "*.JPG", "*.jpeg", "*.JPEG", "*.webp", "*.WEBP", "*.bmp", "*.BMP", "*.gif", "*.GIF"]
        sortField: FolderListModel.Name
        sortReversed: false
    }

    Dialog {
        id: selectorImagenPendiente
        property var selectedImageUrls: []
        title: root.modoSelectorStickers ? "Seleccionar sticker para el corcho" : (root.selectorDeFondo
               ? (root.modoSelector === "compacto" ? "Fondo del tema · modo compacto" : "Fondo del tema · modo normal")
               : "Seleccionar imágenes")
        modal: true
        anchors.centerIn: parent
        width: Math.min(root.width * 0.90, 780)
        height: Math.min(root.height * 0.90, 610)
        standardButtons: Dialog.NoButton
        padding: 12
        palette.window: root.tema.dialogoFondo
        palette.windowText: root.tema.texto
        palette.text: root.tema.texto
        palette.base: root.tema.campo
        palette.button: root.tema.boton
        palette.buttonText: root.tema.textoBoton
        palette.highlight: root.tema.acento
        palette.highlightedText: root.tema.acentoTexto
        palette.mid: root.tema.panelBorde
        palette.midlight: root.tema.seleccion
        palette.dark: Qt.darker(root.tema.boton, 1.2)
        palette.light: Qt.lighter(root.tema.boton, 1.2)
        background: Rectangle { radius: 12; color: root.tema.dialogoFondo; border.color: root.tema.panelBorde }
        contentItem: ColumnLayout {
            spacing: 10
            // Flow (no RowLayout): los botones pasan a otra línea si no caben, también en modo compacto
            Flow {
                Layout.fillWidth: true
                spacing: 6
                Button {
                    text: "Subir"
                    enabled: exploradorImagenes.folder.toString() !== "file:///"
                    onClicked: root.subirCarpeta()
                }
                Button {
                    text: "Inicio"
                    onClicked: root.abrirCarpeta(root.carpetaInicioUsuario)
                }
                Button {
                    text: "Imágenes"
                    onClicked: root.abrirCarpeta(root.carpetaImagenes)
                }
                Button {
                    text: "Descargas"
                    onClicked: root.abrirCarpeta(root.carpetaDescargas)
                }
                ComboTema {
                    id: comboUnidades
                    siempreVisible: true
                    formato: function(u) {
                        var t = decodeURIComponent(String(u).replace("file:///", ""))
                        return t.length > 1 ? t.replace(/\/$/, "") : "/"
                    }
                    visible: model.length > 1
                    width: 96
                    model: typeof database !== "undefined" ? database.unidades() : []
                    displayText: "Unidades"
                    onActivated: (i) => root.abrirCarpeta(model[i])
                }
            }
            Text {
                
                Layout.fillWidth: true
                text: root.rutaVisible(exploradorImagenes.folder)
                color: root.tema.textoSuave
                font.pixelSize: 11
                elide: Text.ElideMiddle
            }
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 9
                color: root.tema.tarjeta
                border.color: root.tema.panelBorde
                clip: true
                GridView {
                    id: listaImagenes
                    anchors.fill: parent
                    anchors.margins: 8
                    readonly property int columnas: Math.max(2, Math.floor(width / 128))
                    cellWidth: Math.floor(width / columnas)
                    cellHeight: cellWidth + 24
                    clip: true
                    cacheBuffer: 0          // solo se crean las miniaturas visibles
                    reuseItems: true
                    model: exploradorImagenes
                    ScrollBar.vertical: BarraScroll {}
                    delegate: Item {
                        id: elementoArchivo
                        required property int index
                        required property string fileName
                        required property bool fileIsDir
                        required property url fileUrl
                        readonly property string direccionTexto: fileUrl.toString()
                        readonly property bool seleccionada: !fileIsDir && !root.selectorDeFondo && selectorImagenPendiente.selectedImageUrls.indexOf(direccionTexto) >= 0
                        width: listaImagenes.cellWidth
                        height: listaImagenes.cellHeight
                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: 4
                            radius: 8
                            color: elementoArchivo.seleccionada ? root.tema.seleccion : root.tema.panel
                            border.color: elementoArchivo.seleccionada ? root.tema.acento : root.tema.panelBorde
                            border.width: elementoArchivo.seleccionada ? 2 : 1
                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 6
                                spacing: 4
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    radius: 8
                                    color: root.tema.tarjeta
                                    clip: true
                                    Image {
                                        anchors.fill: parent
                                        anchors.margins: 2
                                        visible: !elementoArchivo.fileIsDir
                                        source: elementoArchivo.fileIsDir ? "" : elementoArchivo.fileUrl
                                        sourceSize: Qt.size(160, 160)   // se decodifica ya reducida
                                        fillMode: Image.PreserveAspectFit
                                        asynchronous: true
                                    }
                                    Icono {
                                        anchors.centerIn: parent
                                        visible: elementoArchivo.fileIsDir
                                        tipo: "carpeta"
                                        tamano: 42
                                        trazo: root.tema.textoSuave
                                    }
                                }
                                Text {
                                    
                                    Layout.fillWidth: true
                                    text: elementoArchivo.fileName || "(Sin nombre)"
                                    color: root.tema.texto
                                    font.pixelSize: 11
                                    elide: Text.ElideMiddle
                                    horizontalAlignment: Text.AlignHCenter
                                }
                            }
                            Rectangle {
                                visible: elementoArchivo.seleccionada
                                anchors.top: parent.top
                                anchors.right: parent.right
                                anchors.margins: 8
                                width: 22
                                height: 22
                                radius: 11
                                color: root.tema.acento
                                Icono { anchors.centerIn: parent; tipo: "check"; tamano: 13; trazo: root.tema.acentoTexto }
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (elementoArchivo.fileIsDir) root.abrirCarpeta(elementoArchivo.fileUrl)
                                    else if (root.selectorDeFondo) root.aplicarFondoElegido(elementoArchivo.fileUrl)
                                    else root.alternarImagenSeleccionada(elementoArchivo.direccionTexto)
                                }
                            }
                        }
                    }
                }
                Text {
                    
                    anchors.centerIn: parent
                    visible: exploradorImagenes.count === 0
                    text: "Esta carpeta no contiene imágenes compatibles."
                    color: root.tema.textoTenue
                    font.pixelSize: 12
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 6
                Text {
                    
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    text: root.modoSelectorStickers ? "Selecciona una imagen para colocarla como sticker" : (root.selectorDeFondo
                          ? "Pulsa una imagen para usarla como fondo"
                          : selectorImagenPendiente.selectedImageUrls.length +
                            (selectorImagenPendiente.selectedImageUrls.length === 1 ? " imagen seleccionada" : " imágenes seleccionadas"))
                    color: root.tema.acento
                    font.pixelSize: 12
                }
                Flow {
                Layout.fillWidth: true
                layoutDirection: Qt.RightToLeft
                spacing: 6
                Button { text: "Cancelar"; onClicked: selectorImagenPendiente.close() }
                Button {
                    visible: root.modoSelectorStickers
                    text: "Eliminar permanentemente"
                    enabled: selectorImagenPendiente.selectedImageUrls.length === 1 && root.selectorEstaEnCarpetaStickers()
                    onClicked: {
                        root.archivoCorchoEliminar = selectorImagenPendiente.selectedImageUrls[0]
                        dialogoEliminarArchivoCorcho.open()
                    }
                }
                Button {
                    visible: !root.selectorDeFondo
                    text: root.modoSelectorStickers ? "Colocar sticker" : "Añadir seleccionadas"
                    enabled: selectorImagenPendiente.selectedImageUrls.length > 0
                    highlighted: true
                    onClicked: root.confirmarImagenesSeleccionadas()
                }
                }
            }
        }
    }

    // Diálogo propio de archivos (estilo del tema, sin diálogo nativo del sistema)
    Dialog {
        id: dialogoArchivoApp
        property string modo: "exportarZip" // exportarZip | exportarPdf | importarZip | importarSticker
        property string archivoElegidoUrl: ""
        readonly property bool esGuardar: modo === "exportarZip" || modo === "exportarPdf"
        readonly property string extension: modo === "exportarPdf" ? ".pdf" : ".zip"
        title: modo === "exportarZip" ? "Exportar respaldo en ZIP"
             : modo === "exportarPdf" ? "Exportar notas a PDF"
             : modo === "importarSticker" ? "Importar sticker al corcho" : "Importar notas desde ZIP"
        modal: true
        anchors.centerIn: parent
        width: Math.min(root.width * 0.90, 680)
        height: Math.min(root.height * 0.90, 560)
        standardButtons: Dialog.NoButton
        padding: 14
        background: Rectangle { radius: 12; color: root.tema.dialogoFondo; border.width: 1; border.color: root.tema.panelBorde }

        function abrir(modoDestino) {
            modo = modoDestino
            archivoElegidoUrl = ""
            var prefijo = modoDestino === "exportarPdf" ? "MiAgendaDigital" : "respaldo_agenda"
            campoNombreArchivo.text = modoDestino === "importarSticker" ? "" : prefijo + extension
            modeloArchivosApp.folder = root.carpetaInicioUsuario
            listaArchivosApp.positionViewAtBeginning()
            open()
        }

        function confirmar() {
            if (typeof database === "undefined") { close(); return }
            var dirUrl = modeloArchivosApp.folder.toString()
            if (!dirUrl.endsWith("/")) dirUrl += "/"
            var nombre = campoNombreArchivo.text.trim()
            if (esGuardar) {
                if (nombre === "") return
                if (!nombre.toLowerCase().endsWith(extension)) nombre += extension
                var destinoUrl = dirUrl + nombre
                if (modo === "exportarZip") database.exportarZip(destinoUrl, root.categoriaExportar)
                else if (modo === "exportarPdf") database.exportarPdf(destinoUrl, root.categoriaExportar)
                root.categoriaExportar = ""
            } else {
                var abrirUrl = archivoElegidoUrl !== "" ? archivoElegidoUrl : (nombre !== "" ? dirUrl + nombre : "")
                if (abrirUrl !== "") {
                    if (modo === "importarSticker") root.seleccionarArchivoCorcho(abrirUrl)
                    else database.importarZip(abrirUrl)
                }
            }
            close()
        }

        onRejected: root.categoriaExportar = ""

        contentItem: ColumnLayout {
            spacing: 10
            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                Layout.fillWidth: true; text: dialogoArchivoApp.title; color: root.tema.texto; font.pixelSize: 15; font.bold: true }
            Flow {
                Layout.fillWidth: true
                spacing: 6
                Button {
                    text: "Subir"
                    enabled: modeloArchivosApp.folder.toString() !== "file:///"
                    onClicked: {
                        var ruta = modeloArchivosApp.folder.toString()
                        if (ruta.endsWith("/") && ruta.length > "file:///".length) ruta = ruta.substring(0, ruta.length - 1)
                        var sinPrefijo = ruta.startsWith("file://") ? ruta.substring("file://".length) : ruta
                        var idx = sinPrefijo.lastIndexOf("/")
                        modeloArchivosApp.folder = (idx <= 0) ? "file:///" : ("file://" + sinPrefijo.substring(0, idx))
                        dialogoArchivoApp.archivoElegidoUrl = ""
                        campoNombreArchivo.text = ""
                    }
                }
                Button { text: "Raíz"; onClicked: { modeloArchivosApp.folder = "file:///"; dialogoArchivoApp.archivoElegidoUrl = "" } }
                Button { text: "Inicio"; onClicked: { modeloArchivosApp.folder = root.carpetaInicioUsuario; dialogoArchivoApp.archivoElegidoUrl = "" } }
                Button { text: "Descargas"; onClicked: { modeloArchivosApp.folder = root.carpetaDescargas; dialogoArchivoApp.archivoElegidoUrl = "" } }
                ComboTema {
                    siempreVisible: true
                    visible: model.length > 1
                    width: 96
                    model: typeof database !== "undefined" ? database.unidades() : []
                    displayText: "Unidades"
                    formato: function(u) {
                        var t = decodeURIComponent(String(u).replace("file:///", ""))
                        return t.length > 1 ? t.replace(/\/$/, "") : "/"
                    }
                    onActivated: (i) => { modeloArchivosApp.folder = model[i]; dialogoArchivoApp.archivoElegidoUrl = "" }
                }
            }
            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                
                Layout.fillWidth: true
                text: root.rutaVisible(modeloArchivosApp.folder)
                color: root.tema.textoSuave
                font.pixelSize: 11
                elide: Text.ElideMiddle
            }
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 9
                color: root.tema.tarjeta
                border.width: 1
                border.color: root.tema.panelBorde
                clip: true
                FolderListModel {
                    id: modeloArchivosApp
                    folder: root.carpetaInicioUsuario
                    showDirs: true
                    showDirsFirst: true
                    showFiles: true
                    showDotAndDotDot: false
                    showHidden: false
                    showOnlyReadable: true
                    nameFilters: dialogoArchivoApp.modo === "exportarPdf" ? ["*.pdf", "*.PDF"] : dialogoArchivoApp.modo === "importarSticker" ? ["*.png", "*.PNG", "*.jpg", "*.JPG", "*.jpeg", "*.JPEG"] : ["*.zip", "*.ZIP"]
                    sortField: FolderListModel.Name
                }
                ListView {
                    id: listaArchivosApp
                    anchors.fill: parent
                    anchors.margins: 6
                    clip: true
                    model: modeloArchivosApp
                    ScrollBar.vertical: BarraScroll {}
                    delegate: Rectangle {
                        required property string fileName
                        required property bool fileIsDir
                        required property url fileUrl
                        readonly property bool elegida: !fileIsDir && dialogoArchivoApp.archivoElegidoUrl === fileUrl.toString()
                        width: listaArchivosApp.width
                        height: 34
                        radius: 6
                        color: elegida ? root.tema.seleccion : (maFilaApp.containsMouse ? root.tema.panel : "transparent")
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 8
                            Icono { tipo: fileIsDir ? "carpeta" : "archivo"; tamano: 15; trazo: root.tema.textoSuave }
                            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                                
                                Layout.fillWidth: true
                                text: fileName
                                color: elegida ? root.tema.acento : root.tema.texto
                                font.pixelSize: 12
                                elide: Text.ElideMiddle
                            }
                        }
                        MouseArea {
                            id: maFilaApp
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (fileIsDir) {
                                    modeloArchivosApp.folder = fileUrl
                                    dialogoArchivoApp.archivoElegidoUrl = ""
                                    campoNombreArchivo.text = ""
                                }
                                else {
                                    dialogoArchivoApp.archivoElegidoUrl = fileUrl.toString()
                                    campoNombreArchivo.text = fileName
                                }
                            }
                        }
                    }
                }
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                    text: "Archivo:"; color: root.tema.textoSuave; font.pixelSize: 12 }
                TextField {
                    id: campoNombreArchivo
                    Layout.fillWidth: true
                    selectByMouse: true
                    onAccepted: dialogoArchivoApp.confirmar()
                    MenuTextoArea {
                        anchors.fill: parent
                        editor: parent
                    }
                }
            }
            Flow {
                Layout.fillWidth: true
                layoutDirection: Qt.RightToLeft
                spacing: 8
                Button {
                    text: dialogoArchivoApp.esGuardar ? "Guardar" : "Abrir"
                    highlighted: true
                    onClicked: dialogoArchivoApp.confirmar()
                }
                Button { text: "Cancelar"; onClicked: dialogoArchivoApp.close() }
            }
        }
    }

    // Exportar solo una categoría (ZIP o PDF). El ZIP resultante se importa igual que cualquier otro.
    Dialog {
        id: dialogoExportarCategoria
        modal: true; anchors.centerIn: parent; width: Math.min(root.width * 0.92, 340); padding: 14; standardButtons: Dialog.NoButton
        background: Rectangle { radius: 12; color: root.tema.dialogoFondo; border.color: root.tema.panelBorde }
        contentItem: ColumnLayout {
            spacing: 10
            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                text: "Exportar una categoría"; color: root.tema.texto; font.pixelSize: 15; font.bold: true }
            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                Layout.fillWidth: true; text: "Se guardan solo las notas de la categoría elegida, con sus imágenes."; color: root.tema.textoSuave; font.pixelSize: 12; wrapMode: Text.WordWrap }
            ComboTema {
                id: comboExportarCategoria
                Layout.fillWidth: true
                model: typeof database !== "undefined" ? database.categorias : []
            }
            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                Layout.fillWidth: true; visible: comboExportarCategoria.count === 0; text: "Todavía no hay categorías."; color: root.tema.peligro; font.pixelSize: 11 }
            Flow {
                Layout.fillWidth: true
                layoutDirection: Qt.RightToLeft
                spacing: 8
                Button {
                    text: "PDF"; enabled: comboExportarCategoria.count > 0
                    onClicked: { root.categoriaExportar = comboExportarCategoria.currentText; dialogoExportarCategoria.close(); dialogoArchivoApp.abrir("exportarPdf") }
                }
                Button {
                    text: "ZIP"; enabled: comboExportarCategoria.count > 0
                    onClicked: { root.categoriaExportar = comboExportarCategoria.currentText; dialogoExportarCategoria.close(); dialogoArchivoApp.abrir("exportarZip") }
                }
                Button { text: "Cancelar"; onClicked: dialogoExportarCategoria.close() }
            }
        }
    }

    function agregarImagenPendienteDesdePortapapeles() {
        if (typeof database === "undefined") return
            if (!database.portapapelesContieneImagen()) {
                root.errorImagen = "El portapapeles no contiene una imagen."
                return
            }
            if (!database.pegarImagenPendienteDesdePortapapeles()) root.errorImagen = database.lastError
                else root.errorImagen = ""
    }

    function abrirNuevaNota() {
        if (typeof database !== "undefined") database.limpiarImagenesPendientes()
            root.errorImagen = ""
            nuevaTitulo.text = ""
            nuevaNotas.text = ""
            scrollNuevaNotas.contentY = 0
            var catActual = (root.categoriaFiltro === "__FIJADAS__") ? "" : root.categoriaFiltro
            var posicionCategoria = typeof database !== "undefined" ? database.categorias.indexOf(catActual) : -1
            nuevaCategoriaCombo.currentIndex = (catActual !== "" && posicionCategoria >= 0) ? posicionCategoria + 1 : 0
            nuevaFijadaCheck.fijada = (root.categoriaFiltro === "__FIJADAS__")
            notaNueva.errorNueva = ""
            root.creandoNota = true
            listaFlick.contentY = 0
            nuevaTitulo.forceActiveFocus()
    }

    function cerrarNuevaNota() {
        if (typeof database !== "undefined") database.limpiarImagenesPendientes()
            root.errorImagen = ""
            notaNueva.errorNueva = ""
            root.creandoNota = false
    }

    Component.onCompleted: {
        // main.cpp ya abrió la base de datos: aquí solo se carga la primera página
        root.aplicarFiltros()
        root.posicionarVentana()
        root.inicioPreparado = true
        var accesoObligatorio = root.accesoPendiente
        if (accesoObligatorio) {
            Qt.callLater(root.mostrarPantallaAcceso)
        } else if (!(typeof iniciarMinimizado !== "undefined" && iniciarMinimizado)) {
            Qt.callLater(root.mostrarAgenda)
        }
    }

    // Abre el menú contextual exactamente bajo el puntero, usando coordenadas
    // relativas al Overlay (root es ApplicationWindow y NO es QQuickItem).
    function abrirMenuTexto(editor, mouse) {
        if (!editor || !mouse) return
        menuTextoNota.targetEditor = editor
        var pos = editor.mapToItem(menuTextoNota.parent, mouse.x, mouse.y)
        var ancho = menuTextoNota.implicitWidth > 0 ? menuTextoNota.implicitWidth : 200
        var alto = menuTextoNota.implicitHeight > 0 ? menuTextoNota.implicitHeight : 180
        menuTextoNota.x = Math.max(4, Math.min(menuTextoNota.parent.width - ancho - 4, pos.x))
        menuTextoNota.y = Math.max(4, Math.min(menuTextoNota.parent.height - alto - 4, pos.y))
        menuTextoNota.open()
    }

    function cerrarEdicionCorcho() {
        // Confirmar el estado final; Settings persiste el alias stickersCorcho.
        root.guardarListaStickersActiva(root.listaStickersActiva().slice(0))
        if (selectorStickerCorchoAgenda.visible) selectorStickerCorchoAgenda.close()
        if (selectorImagenPendiente.visible) selectorImagenPendiente.close()
        root.modoSelectorStickers = false
        root.edicionCorchoActiva = false
        root.stickerSeleccionado = -1
    }

    Popup {
        id: menuTextoNota
        property var targetEditor: null
        parent: Overlay.overlay
        modal: false
        focus: true
        padding: 5
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        enter: Transition { }
        exit: Transition { }
        background: Rectangle { radius: 8; color: root.tema.dialogoFondo; border.color: root.tema.panelBorde; border.width: 1 }
        contentItem: Column {
            spacing: 2
            function accion(texto, habilitado, callback) { return null }
            Repeater {
                model: [
                    {label:"Cortar", key:"cut"},
                    {label:"Copiar", key:"copy"},
                    {label:"Copiar nota completa", key:"copyAll"},
                    {label:"Pegar", key:"paste"},
                    {label:"Seleccionar todo", key:"all"}
                ]
                delegate: Rectangle {
                    width: 190; height: 32; radius: 5
                    color: areaMenuTexto.containsMouse ? root.tema.seleccion : "transparent"
                    Icono {
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        tamano: 16
                        grosor: 1.9
                        trazo: root.tema.textoSuave
                        tipo: modelData.key === "cut" ? "cortar"
                            : modelData.key === "copy" ? "copiar"
                            : modelData.key === "copyAll" ? "duplicar"
                            : modelData.key === "paste" ? "pegar" : "seleccionar"
                    }
                    Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                        anchors.left: parent.left; anchors.leftMargin: 11; anchors.right: parent.right; anchors.rightMargin: 34; anchors.verticalCenter: parent.verticalCenter; text: modelData.label; color: root.tema.texto; font.pixelSize: 12 }
                    MouseArea {
                        id: areaMenuTexto; anchors.fill: parent; hoverEnabled: true
                        onClicked: {
                            var editor = menuTextoNota.targetEditor
                            if (!editor) { menuTextoNota.close(); return }
                            editor.forceActiveFocus()
                            if (modelData.key === "cut") editor.cut()
                            else if (modelData.key === "copy") editor.copy()
                            else if (modelData.key === "copyAll" && typeof database !== "undefined") database.copiarTextoAlPortapapeles(editor.text)
                            else if (modelData.key === "paste") editor.paste()
                            else if (modelData.key === "all") editor.selectAll()
                            menuTextoNota.close()
                        }
                    }
                }
            }
        }
    }

    Shortcut {
        sequences: [StandardKey.Paste]
        context: Qt.WindowShortcut
        enabled: root.creandoNota && typeof database !== "undefined" && database.portapapelesContieneImagen()
        onActivated: root.agregarImagenPendienteDesdePortapapeles()
    }

    function actualizarStickerSeleccionado(mutator) {
        var lista = root.listaStickersActiva()
        var i=root.stickerSeleccionado
        if (i<0 || i>=lista.length) return
        var a=lista.slice(0); var v=a[i]
        mutator(v); a[i]=v; root.guardarListaStickersActiva(a)
    }
    function ajustarStickerSeleccionado(factor) {
        var limite=Math.min(root.width,root.height)*0.78
        actualizarStickerSeleccionado(function(v){ var w=Math.max(28,Math.min(limite,v.w*factor)); var h=Math.max(28,Math.min(limite,v.h*factor)); v.w=w; v.h=h })
    }
    function girarStickerSeleccionado() { actualizarStickerSeleccionado(function(v){ v.giro=(v.giro+15)%360 }) }
    function eliminarStickerSeleccionado() {
        var lista = root.listaStickersActiva()
        var i = root.stickerSeleccionado
        if (i < 0 || i >= lista.length) return
        var nuevaLista = lista.slice(0)
        nuevaLista.splice(i, 1)
        root.guardarListaStickersActiva(nuevaLista)
        root.stickerSeleccionado = -1
    }

    // =========================================================================
    // COMPONENTES REUTILIZABLES
    // =========================================================================
    component MenuTextoArea: MouseArea {
        property var editor
        acceptedButtons: Qt.RightButton
        hoverEnabled: true
        cursorShape: Qt.ArrowCursor
        onPressed: (mouse) => {
            mouse.accepted = true
            root.abrirMenuTexto(editor, mouse)
        }
    }

    component Icono: Item {
        id: ico
        property string tipo: ""
        property color trazo: "#ffffff"
        property real tamano: 20
        property real grosor: 2
        property string rutaSvg: {
            if (tipo === "carpeta") return "M3 6a2 2 0 0 1 2-2h5l2 2h7a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z M3 9h18"
            if (tipo === "archivo") return "M6 2h8l4 4v16H6z M14 2v5h5 M9 12h6 M9 16h6"
            if (tipo === "check") return "M5 12l4 4L19 6"
            if (tipo === "campana") return "M18 8A6 6 0 0 0 6 8c0 7-3 9-3 9h18s-3-2-3-9 M13.73 21a2 2 0 0 1-3.46 0"
                if (tipo === "imagen") return "M5 3h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2z M7 8.5a1.5 1.5 0 1 0 3 0a1.5 1.5 0 1 0-3 0 M21 15l-5-5L5 21"
                    if (tipo === "pegar") return "M8 4H6a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V6a2 2 0 0 0-2-2h-2 M9 3h6v4H9z M8 12h8 M8 16h8"
                        if (tipo === "copiar") return "M9 8V5a2 2 0 0 1 2-2h8l3 3v10a2 2 0 0 1-2 2h-2 M17 3v4h5 M5 8h9a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V10a2 2 0 0 1 2-2z"
                            if (tipo === "calendario") return "M5 4h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z M16 2v4 M8 2v4 M3 10h18"
                                if (tipo === "editar") return "M17 3a2.828 2.828 0 1 1 4 4L7.5 20.5 2 22l1.5-5.5L17 3z"
                                    if (tipo === "cerrar") return "M18 6L6 18 M6 6l12 12"
                                        if (tipo === "minimizar") return "M5 12h14"
                                            if (tipo === "papelera") return "M3 6h18 M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6m3 0V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2 M10 11v6 M14 11v6"
                                                if (tipo === "mas") return "M12 5v14 M5 12h14"
                                                    if (tipo === "menos") return "M5 12h14"
                                                        if (tipo === "girar") return "M20 7v5h-5 M20 12a8 8 0 1 1-2.3-5.7L20 7"
                                                    if (tipo === "izquierda") return "M15 18l-6-6 6-6"
                                                        if (tipo === "derecha") return "M9 18l6-6-6-6"
                                                            if (tipo === "abajo") return "M6 9l6 6 6-6"
                                                                if (tipo === "arriba") return "M18 15l-6-6-6 6"
                                                                    if (tipo === "flechaAbajo") return "M12 5v14 M19 12l-7 7-7-7"
                                                                        if (tipo === "flechaArriba") return "M12 19V5 M5 12l7-7 7 7"
                                                                            if (tipo === "guardar") return "M19 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h11l5 5v11a2 2 0 0 1-2 2z M17 21v-8H7v8 M7 3v5h8"
                                                                                if (tipo === "compactar") return "M3 12h7.5 M6.5 8.5l4 3.5-4 3.5 M21 12h-7.5 M17.5 8.5l-4 3.5 4 3.5"
                                                                                    if (tipo === "expandir") return "M10.5 12H3 M7 8.5L3 12l4 3.5 M13.5 12H21 M17 8.5l4 3.5-4 3.5"
                                                                                        if (tipo === "etiqueta") return "M20.59 13.41l-7.17 7.17a2 2 0 0 1-2.83 0L2 12V2h10l8.59 8.59a2 2 0 0 1 0 2.82z M7 7h.01"
                                                                                            if (tipo === "chincheta") return "M12 2.2a4.1 4.1 0 0 0-4.1 4.1c0 1.65.98 3.08 2.39 3.73L8.1 15.2h7.8l-2.19-5.17a4.1 4.1 0 0 0-1.7-7.83z M12 15.2v6.6"
                                                                                            if (tipo === "cortar") return "M6 6a3 3 0 1 0 0 .01 M6 18a3 3 0 1 0 0 .01 M8.12 8.12 12 12 M14.8 14.8 21 21 M14.8 9.2 21 3 M8.12 15.88 12 12"
                                                                                            if (tipo === "duplicar") return "M8 7V5a2 2 0 0 1 2-2h8l3 3v9a2 2 0 0 1-2 2h-2 M15 3v4h6 M5 8h9a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V10a2 2 0 0 1 2-2z M7 12h5 M7 16h5"
                                                                                            if (tipo === "seleccionar") return "M4 4l6 16 2-7 7-2z"
                                                                                            if (tipo === "pin") return "M12 17v5 M9 10.76a2 2 0 0 1-1.11 1.79l-1.78.9A2 2 0 0 0 5 15.24V16a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-.76a2 2 0 0 0-1.11-1.79l-1.78-.9A2 2 0 0 1 15 10.76V7a1 1 0 0 1 1-1 2 2 0 0 0 0-4H8a2 2 0 0 0 0 4 1 1 0 0 1 1 1z"
                                                                                                if (tipo === "ajustar") return "M8 3H5a2 2 0 0 0-2 2v3 M21 8V5a2 2 0 0 0-2-2h-3 M3 16v3a2 2 0 0 0 2 2h3 M16 21h3a2 2 0 0 0 2-2v-3"
                                                                                                if (tipo === "menu") return "M4 6h16 M4 12h16 M4 18h16"
                                                                                                if (tipo === "sincronizar") return "M20 7v5h-5 M4 17v-5h5 M5.6 9A7 7 0 0 1 18.4 6L20 7 M4 17l1.6 1A7 7 0 0 0 18.4 15"
                                                                                                    return ""
        }
        implicitWidth: tamano
        implicitHeight: tamano
        Shape {
            width: 24
            height: 24
            scale: ico.tamano / 24
            transformOrigin: Item.TopLeft
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeColor: ico.trazo
                strokeWidth: ico.grosor
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap
                joinStyle: ShapePath.RoundJoin
                PathSvg { path: ico.rutaSvg }
            }
        }
    }

    // Capa glass reutilizable para elementos (reflejo superior + borde brillante sutil, sin desenfocar el fondo)
    component CapaGlassElemento: Item {
        property real radio: 12
        property bool activo: false
        property color colorAcento: "#38bdf8"
        anchors.fill: parent
        visible: root.estiloGlassLimpiado
        z: 1

        // Reflejo diagonal/superior estilo cristal Aero
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: Math.min(parent.height * 0.48, 48)
            radius: parent.radio
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, activo ? 0.34 : 0.22) }
                GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, 0.0) }
            }
        }

        // Borde interno luminoso
        Rectangle {
            anchors.fill: parent
            anchors.margins: 1
            radius: Math.max(0, parent.radio - 1)
            color: "transparent"
            border.width: 1
            border.color: activo ? Qt.alpha(colorAcento, 0.55) : Qt.rgba(1, 1, 1, 0.22)
        }
    }

    component InsigniaCerrar: Rectangle {
        id: insignia
        signal clicked()
        width: 22
        height: 22
        radius: 6
        color: areaInsignia.containsMouse ? Qt.rgba(0.75, 0.12, 0.12, 0.78) : Qt.rgba(0, 0, 0, 0.50)
        border.width: 1
        border.color: Qt.rgba(1, 1, 1, 0.25)
        Behavior on color { ColorAnimation { duration: 120 } }
        Icono { anchors.centerIn: parent; tipo: "cerrar"; tamano: 12; grosor: 2.6; trazo: Qt.rgba(1, 1, 1, 0.90) }
        MouseArea {
            id: areaInsignia
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: insignia.clicked()
        }
    }

    // Barra de desplazamiento INVISIBLE: se desplaza con la rueda, el touchpad o arrastrando,
    // pero no se dibuja ninguna barra.
    component BarraScroll: ScrollBar {
        id: barra
        policy: ScrollBar.AlwaysOff
        visible: false
        implicitWidth: 0
        implicitHeight: 0
        padding: 0
        contentItem: Item {}
        background: Item {}
    }

    // ComboBox con los colores del tema y lista desplegable sin barra de desplazamiento
    component ComboTema: ComboBox {
        id: combo
        // Texto visible aunque el corcho esté en edición (p. ej. dentro del selector de stickers).
        property bool siempreVisible: false
        // Cómo se muestra cada elemento de la lista (por defecto, tal cual).
        property var formato: function(t) { return t }
        implicitHeight: 34
        background: Rectangle {
            radius: Math.max(6, root.tema.radioNota / 2)
            color: root.tema.campo
            border.width: combo.pressed || combo.activeFocus ? 2 : 1
            border.color: combo.pressed || combo.activeFocus ? root.tema.acento : root.tema.panelBorde
        }
        contentItem: Text { opacity: (root.edicionCorchoActiva && !combo.siempreVisible) ? 0 : 1;
            leftPadding: 10; rightPadding: 28
            text: combo.displayText
            font.pixelSize: 13
            color: root.tema.texto
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
        }
        indicator: Icono {
            x: combo.width - 24
            y: (combo.height - height) / 2
            tipo: "abajo"
            tamano: 13
            trazo: root.tema.textoSuave
        }
        delegate: ItemDelegate {
            width: combo.width
            highlighted: combo.highlightedIndex === index
            contentItem: Text {
                text: combo.formato(modelData)
                color: highlighted ? root.tema.acentoTexto : root.tema.texto
                font.pixelSize: 13
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
            }
            background: Rectangle {
                color: highlighted ? root.tema.acento : "transparent"
            }
        }
        popup: Popup {
            y: combo.height + 2
            width: combo.width
            padding: 4
            background: Rectangle {
                radius: Math.max(6, root.tema.radioNota / 2)
                color: root.tema.dialogoFondo
                border.width: 1
                border.color: root.tema.panelBorde
            }
            contentItem: ListView {
                clip: true
                implicitHeight: Math.min(contentHeight, 220)
                model: combo.popup.visible ? combo.delegateModel : null
                currentIndex: combo.highlightedIndex
                ScrollBar.vertical: BarraScroll {}
            }
        }
    }

    component BotonIcono: AbstractButton {
        id: boton
        property string icono: ""
        property string ayuda: ""
        property bool activo: false
        property bool realce: false
        property int tamanoIcono: 18
        property color tinte: "transparent"
        readonly property color base: boton.tinte.a > 0 ? boton.tinte : boton.palette.buttonText
        implicitWidth: 32
        implicitHeight: 32
        Layout.preferredWidth: implicitWidth
        Layout.preferredHeight: implicitHeight
        padding: 0
        hoverEnabled: true
        background: Rectangle {
            radius: 0
            color: "transparent"
            border.width: 0
        }
        contentItem: Item {
            Icono {
                anchors.centerIn: parent
                tipo: boton.icono
                tamano: boton.tamanoIcono
                trazo: Qt.alpha(boton.base, boton.enabled ? 0.94 : 0.40)
            }
        }
        ToolTip.visible: !root.edicionCorchoActiva && hovered && ayuda !== ""
        ToolTip.text: ayuda
        ToolTip.delay: 450
    }

    component MenuTemaItem: MenuItem {
        id: menuFila
        background: Rectangle {
            radius: 6
            color: menuFila.highlighted ? root.tema.seleccion : "transparent"
        }
        contentItem: Text { opacity: root.edicionCorchoActiva ? 0 : 1;
            text: menuFila.text
            font: menuFila.font
            color: menuFila.enabled ? root.tema.texto : root.tema.textoTenue
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
            leftPadding: 10
            rightPadding: 10
        }
    }

    component MiniCalendario: ColumnLayout {
        id: cal
        property int anio: new Date().getFullYear()
        property int mes: new Date().getMonth()
        property string seleccionada: ""
        property var marcados: ({})
        property var tema: ({ "texto": "#f8fafc", "textoTenue": "#94a3b8", "acento": "#38bdf8", "acentoTexto": "#0f172a", "seleccion": "#334155", "aviso": "#fbbf24" })
        readonly property var idioma: Qt.locale("es_EC")
        readonly property var nombresMeses: ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre"]
        signal diaElegido(string fecha)
        spacing: 6
        function dosDigitos(n) { return (n < 10 ? "0" : "") + n }
        function cambiarMes(delta) {
            var m = cal.mes + delta
            var a = cal.anio
            if (m < 0) { m = 11; a-- } else if (m > 11) { m = 0; a++ }
            cal.mes = m; cal.anio = a
        }
        function irA(fechaIso) {
            var p = String(fechaIso || "").split("-")
            if (p.length === 3 && !isNaN(parseInt(p[0])) && !isNaN(parseInt(p[1]))) {
                cal.anio = parseInt(p[0]); cal.mes = parseInt(p[1]) - 1
            } else {
                var hoy = new Date(); cal.mes = hoy.getMonth(); cal.anio = hoy.getFullYear()
            }
        }
        function isoDe(mes0, dia) {
            var a = cal.anio
            if (mes0 < cal.mes && cal.mes > 6) a++
                else if (mes0 > cal.mes && mes0 > 6) a--
                    return a + "-" + dosDigitos(mes0 + 1) + "-" + dosDigitos(dia)
        }
        RowLayout {
            Layout.fillWidth: true
            BotonIcono { icono: "izquierda"; tamanoIcono: 14; implicitWidth: 28; implicitHeight: 28; onClicked: cal.cambiarMes(-1) }
            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: { var nombre = cal.nombresMeses[cal.mes]; return nombre.charAt(0).toUpperCase() + nombre.slice(1) + " " + cal.anio }
                color: cal.tema.texto; font.bold: true; font.pixelSize: 14
            }
            BotonIcono { icono: "derecha"; tamanoIcono: 14; implicitWidth: 28; implicitHeight: 28; onClicked: cal.cambiarMes(1) }
        }
        DayOfWeekRow {
            Layout.fillWidth: true; locale: cal.idioma
            delegate: Text { opacity: root.edicionCorchoActiva ? 0 : 1; required property var model; horizontalAlignment: Text.AlignHCenter; text: model.narrowName.toUpperCase(); color: cal.tema.textoTenue; font.pixelSize: 11 }
        }
        MonthGrid {
            id: cuadricula
            Layout.fillWidth: true; Layout.preferredHeight: 186; month: cal.mes; year: cal.anio; locale: cal.idioma
            delegate: Item {
                id: dia
                required property var model
                readonly property string iso: cal.isoDe(model.month, model.day)
                readonly property bool elegido: dia.iso === cal.seleccionada
                Rectangle {
                    anchors.centerIn: parent; width: Math.min(parent.width, parent.height) - 4; height: width; radius: width / 2
                    color: dia.elegido ? cal.tema.acento : areaDia.containsMouse ? cal.tema.seleccion : "transparent"
                    border.width: 1; border.color: model.today ? cal.tema.aviso : "transparent"
                }
                Text {
                    anchors.centerIn: parent; text: model.day; color: dia.elegido ? cal.tema.acentoTexto : cal.tema.texto; opacity: root.edicionCorchoActiva ? 0 : (model.month === cal.mes ? 1.0 : 0.3); font.pixelSize: 12 }
                Rectangle { visible: cal.marcados[dia.iso] === true && !dia.elegido; anchors.horizontalCenter: parent.horizontalCenter; anchors.bottom: parent.bottom; anchors.bottomMargin: 2; width: 4; height: 4; radius: 2; color: cal.tema.acento }
                MouseArea { id: areaDia; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: cal.diaElegido(dia.iso) }
            }
        }
    }

    // Reloj
    Timer {
        interval: 1000; running: true; repeat: true; triggeredOnStart: true
        onTriggered: {
            var ahora = new Date()
            root.horaActual = root.dosDigitos(ahora.getHours()) + ":" + root.dosDigitos(ahora.getMinutes()) + ":" + root.dosDigitos(ahora.getSeconds())
            root.fechaActualTexto = root.diasCortos[ahora.getDay()] + " " + ahora.getDate() + " " + root.mesesCortos[ahora.getMonth()] + " " + ahora.getFullYear()
            root.fechaActualIso = root.isoDeFecha(ahora)
        }
    }

    // =========================================================================
    // MENÚ PRINCIPAL (Temas externos, Importar/Exportar, Autoarranque)
    // =========================================================================
    Menu {
        id: menuTemas
        parent: botonMenuTemas
        y: botonMenuTemas.height + 4
        width: 245

        // Los menús no heredan la paleta de la ventana: se fija aquí para que el texto
        // siempre contraste con el fondo del tema elegido.
        palette.window: root.tema.dialogoFondo
        palette.windowText: root.tema.texto
        palette.text: root.tema.texto
        palette.buttonText: root.tema.texto
        palette.base: root.tema.dialogoFondo
        palette.mid: root.tema.seleccion
        palette.midlight: root.tema.seleccion
        palette.highlight: root.tema.acento
        palette.highlightedText: root.tema.acentoTexto

        background: Rectangle {
            implicitWidth: 245
            radius: 10
            color: root.tema.dialogoFondo
            border.width: 1
            border.color: root.tema.panelBorde
        }

        // Lista del menú sin barra visible (se desplaza con la rueda si no cabe)
        contentItem: ListView {
            implicitHeight: contentHeight
            model: menuTemas.contentModel
            interactive: Window.window ? contentHeight + menuTemas.topPadding + menuTemas.bottomPadding > Window.window.height : false
            clip: true
            currentIndex: menuTemas.currentIndex
            ScrollBar.vertical: BarraScroll {}
        }

        MenuTemaItem {
            text: "Temas"
            enabled: false
            font.bold: true
            contentItem: Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                text: parent.text
                font: parent.font
                color: root.tema.textoTenue
                verticalAlignment: Text.AlignVCenter
                leftPadding: 10
            }
        }

        Instantiator {
            model: Object.keys(root.temas)
            delegate: MenuTemaItem {
                id: itemTema
                required property string modelData
                readonly property var infoTema: root.temas[modelData]
                readonly property bool esActivo: root.temaActual === modelData
                text: (esActivo ? "Activo · " : "") + (infoTema && infoTema.nombre ? infoTema.nombre : modelData)
                onTriggered: root.temaActual = modelData
                background: Rectangle {
                    radius: 6
                    color: itemTema.highlighted ? root.tema.seleccion : "transparent"
                }
                contentItem: Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                    text: itemTema.text
                    font.pixelSize: 13
                    font.bold: itemTema.esActivo
                    color: itemTema.esActivo ? root.tema.acento : root.tema.texto
                    elide: Text.ElideRight
                    verticalAlignment: Text.AlignVCenter
                    leftPadding: 10
                    rightPadding: 10
                }
            }
            onObjectAdded: (index, object) => menuTemas.insertItem(index + 1, object)
            onObjectRemoved: (index, object) => menuTemas.removeItem(object)
        }

        MenuTemaItem {
            text: "Abrir carpeta de temas..."
            onTriggered: {
                if (typeof database !== "undefined") {
                    database.abrirCarpetaTemas()
                    database.recargarTemas()
                }
            }
        }

        MenuTemaItem {
            text: "Recargar temas"
            onTriggered: if (typeof database !== "undefined") database.recargarTemas()
        }

        // Fondo de imagen: disponible en todos los temas (reemplaza la imagen guardada en la carpeta de temas)
        MenuSeparator {}
        MenuTemaItem { text: "Fondo de imagen (tema actual)"; enabled: false; font.bold: true; contentItem: Text { opacity: root.edicionCorchoActiva ? 0 : 1; text: parent.text; font: parent.font; color: root.tema.textoTenue; verticalAlignment: Text.AlignVCenter; leftPadding: 10 } }
        MenuTemaItem {
            text: "Fondo del modo normal..."
            onTriggered: root.abrirSelectorFondo("normal")
        }
        MenuTemaItem {
            text: "Fondo del modo compacto..."
            onTriggered: root.abrirSelectorFondo("compacto")
        }
        MenuTemaItem {
            text: "Restaurar fondos del tema"
            onTriggered: {
                if (typeof database !== "undefined") {
                    root.mensajeToast = database.restaurarFondoTema(root.temaActual, "") ? "Fondos del tema restaurados" : database.lastError
                    timerToast.restart()
                }
            }
        }

        MenuSeparator {}
        MenuTemaItem {
            id: itemMenuSync
            text: "Sincronización web"
            onTriggered: {
                if (typeof database !== "undefined") {
                    dialogoSyncInfo.open()
                }
            }
            contentItem: Row {
                spacing: 9
                Icono { anchors.verticalCenter: parent.verticalCenter; tipo: "sincronizar"; tamano: 16; trazo: root.tema.acento }
                Text { anchors.verticalCenter: parent.verticalCenter; text: itemMenuSync.text; color: root.tema.texto; font.pixelSize: 13 }
            }
        }

        MenuSeparator {}
        MenuTemaItem { text: "Respaldo e Importación"; enabled: false; font.bold: true; contentItem: Text { opacity: root.edicionCorchoActiva ? 0 : 1; text: parent.text; font: parent.font; color: root.tema.textoTenue; verticalAlignment: Text.AlignVCenter; leftPadding: 10 } }

        MenuTemaItem {
            text: "    Exportar notas a ZIP..."
            onTriggered: dialogoArchivoApp.abrir("exportarZip")
        }
        MenuTemaItem {
            text: "    Exportar notas a PDF..."
            onTriggered: dialogoArchivoApp.abrir("exportarPdf")
        }
        MenuTemaItem {
            text: "    Exportar una categoría..."
            onTriggered: dialogoExportarCategoria.open()
        }
        MenuTemaItem {
            text: "    Importar notas desde ZIP..."
            onTriggered: dialogoArchivoApp.abrir("importarZip")
        }

        MenuSeparator {}
        MenuTemaItem {
            text: "Editar corcho y stickers…"
            enabled: root.tema.corcho
            onTriggered: root.abrirEdicionCorcho()
        }
        MenuTemaItem { text: "Sistema"; enabled: false; font.bold: true; contentItem: Text { opacity: root.edicionCorchoActiva ? 0 : 1; text: parent.text; font: parent.font; color: root.tema.textoTenue; verticalAlignment: Text.AlignVCenter; leftPadding: 10 } }

        MenuTemaItem {
            text: (typeof securityController !== "undefined" && securityController.loginEnabled ? "Desactivar" : "Activar") + " inicio de sesión"
            onTriggered: if (typeof securityController !== "undefined") securityController.configurarLogin()
        }

        MenuTemaItem {
            text: (typeof database !== "undefined" && database.inicioAutomatico ? "Activo · " : "") + "Iniciar con el sistema"
            onTriggered: {
                if (typeof database !== "undefined") {
                    database.inicioAutomatico = !database.inicioAutomatico
                }
            }
        }
    }

    Dialog {
        id: dialogoSyncInfo
        title: "Sincronización web"
        modal: true
        anchors.centerIn: parent
        width: Math.min(390, root.width - 32)
        standardButtons: Dialog.NoButton
        closePolicy: Popup.NoAutoClose
        onOpened: {
            if (typeof database !== "undefined" && !database.iniciarSincronizacion()) {
                root.mensajeToast = database.ultimoError
                timerToast.restart()
                close()
            }
        }
        onClosed: if (typeof database !== "undefined") database.detenerSincronizacion()
        background: Rectangle { radius: 12; color: root.tema.dialogoFondo; border.color: root.tema.panelBorde }
        contentItem: ColumnLayout {
            spacing: 8
            Text { Layout.fillWidth: true; text: "Sincronización en curso"; font.bold: true; font.pixelSize: 16; horizontalAlignment: Text.AlignHCenter; color: root.tema.texto }
            Text { Layout.fillWidth: true; text: "Introduce la IP de este equipo en el otro dispositivo. La sincronización seguirá activa mientras esta ventana permanezca abierta."; wrapMode: Text.WordWrap; color: root.tema.texto }
            Text { Layout.fillWidth: true; text: typeof database !== "undefined" ? "IP de este equipo: " + (database.syncIp || "No se detectó una IP local") : ""; color: root.tema.acento; font.bold: true; font.pixelSize: 16; horizontalAlignment: Text.AlignHCenter }
            Text { Layout.fillWidth: true; text: "Ambos equipos deben estar en la misma red local y el firewall debe permitir el puerto 43821."; wrapMode: Text.WordWrap; color: root.tema.textoSuave; font.pixelSize: 12 }
            Button { Layout.alignment: Qt.AlignHCenter; text: "Cerrar"; onClicked: dialogoSyncInfo.close() }
        }

    }

    Connections {
        target: database
        function onSyncMensaje(mensaje) {
            if (dialogoSyncInfo.visible) return
            root.mensajeToast = mensaje
            timerToast.restart()
        }
    }

    // Popups y Diálogos existentes
    Popup {
        id: popupCalendarioBusqueda
        parent: botonCalendarioBusqueda
        x: parent ? parent.width - width : 0
        y: parent ? parent.height + 6 : 0
        width: 276; padding: 12
        onAboutToShow: { calendarioBusqueda.seleccionada = root.fechaFiltro; calendarioBusqueda.irA(root.fechaFiltro) }
        background: Rectangle { radius: 12; color: root.tema.dialogoFondo; border.color: root.tema.panelBorde }
        contentItem: ColumnLayout {
            spacing: 8
            MiniCalendario { id: calendarioBusqueda; Layout.fillWidth: true; marcados: root.diasConNotas; tema: root.tema; onDiaElegido: function(fecha) { root.fechaFiltro = fecha; popupCalendarioBusqueda.close() } }
            Button { Layout.fillWidth: true; visible: root.fechaFiltro !== ""; text: "Quitar filtro de fecha"; onClicked: { root.fechaFiltro = ""; popupCalendarioBusqueda.close() } }
        }
    }

    Dialog {
        id: dialogoRecordatorio
        property int eventoId: -1
        property string eventoTitulo: ""
        property string error: ""
        readonly property var valoresRepeticion: ["none", "daily", "weekly", "monthly", "yearly"]
        readonly property string resumenProgramado: {
            if (calendarioRecordatorio.seleccionada === "") return "Selecciona un día en el calendario"
                return root.etiquetaDia(calendarioRecordatorio.seleccionada) + " · " +
                root.dosDigitos(spinHora.value) + ":" + root.dosDigitos(spinMinuto.value) +
                " (" + comboRepeticion.currentText + ")"
        }
        function sumarMinutosDesdeAhora(deltaMin) {
            var base = new Date(Date.now() + deltaMin * 60000)
            var iso = root.isoDeFecha(base)
            calendarioRecordatorio.seleccionada = iso
            calendarioRecordatorio.irA(iso)
            spinHora.value = base.getHours()
            spinMinuto.value = base.getMinutes()
        }
        function abrirPara(id, titulo) {
            eventoId = id; eventoTitulo = titulo; error = ""
            var d = new Date(Date.now() + 3600 * 1000)
            var iso = root.isoDeFecha(d)
            calendarioRecordatorio.seleccionada = iso; calendarioRecordatorio.irA(iso)
            spinHora.value = d.getHours(); spinMinuto.value = 0; comboRepeticion.currentIndex = 0
            open()
        }
        function crear() {
            if (typeof database === "undefined") return
                if (calendarioRecordatorio.seleccionada === "") { error = "Elige un día en el calendario."; return }
                var fechaHora = calendarioRecordatorio.seleccionada + " " + root.dosDigitos(spinHora.value) + ":" + root.dosDigitos(spinMinuto.value)
                if (database.agregarRecordatorio(eventoId, fechaHora, valoresRepeticion[comboRepeticion.currentIndex])) close()
                    else error = database.lastError
        }
        modal: true; anchors.centerIn: parent; width: Math.min(root.width * 0.92, 345); padding: 14; standardButtons: Dialog.NoButton
        background: Rectangle { radius: 12; color: root.tema.dialogoFondo; border.width: 1; border.color: root.tema.panelBorde }
        contentItem: ColumnLayout {
            spacing: 10
            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                Layout.fillWidth: true; text: "Crear recordatorio"; color: root.tema.texto; font.pixelSize: 16; font.bold: true }
            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                Layout.fillWidth: true; text: dialogoRecordatorio.eventoTitulo; color: root.tema.textoTenue; font.pixelSize: 12; elide: Text.ElideRight }
            MiniCalendario { id: calendarioRecordatorio; Layout.fillWidth: true; tema: root.tema; onDiaElegido: function(fecha) { calendarioRecordatorio.seleccionada = fecha } }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: filaResumenRec.implicitHeight + 12
                radius: Math.max(6, root.tema.radioNota / 2)
                color: root.tema.seleccion
                border.width: 1
                border.color: root.tema.acento
                RowLayout {
                    id: filaResumenRec
                    anchors.fill: parent
                    anchors.margins: 6
                    spacing: 6
                    Icono { tipo: "campana"; tamano: 14; grosor: 2.2; trazo: root.tema.acento }
                    Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                        
                        Layout.fillWidth: true
                        text: dialogoRecordatorio.resumenProgramado
                        color: root.tema.texto
                        font.pixelSize: 12
                        font.bold: true
                        wrapMode: Text.WordWrap
                    }
                }
            }

            // Atajos rápidos de tiempo: 15 minutos, 30 minutos, 1 hora
            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                Repeater {
                    model: [
                        { texto: "15 minutos", min: 15 },
                        { texto: "30 minutos", min: 30 },
                        { texto: "1 hora", min: 60 }
                    ]
                    delegate: Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 28
                        radius: 14
                        color: maAtajoHora.containsMouse ? root.tema.acento : root.tema.boton
                        border.width: 1
                        border.color: root.tema.panelBorde
                        Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                            
                            anchors.centerIn: parent
                            text: modelData.texto
                            font.pixelSize: 11
                            font.bold: true
                            color: maAtajoHora.containsMouse ? root.tema.acentoTexto : root.tema.textoBoton
                        }
                        MouseArea {
                            id: maAtajoHora
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: dialogoRecordatorio.sumarMinutosDesdeAhora(modelData.min)
                        }
                    }
                }
            }

            // Hora y minutos manuales: basta escribir el número para actualizar la hora
            RowLayout {
                Layout.fillWidth: true; spacing: 6
                Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                    text: "Hora"; color: root.tema.textoSuave; font.pixelSize: 12 }
                SpinBox {
                    id: spinHora
                    from: 0; to: 23; wrap: true; editable: true
                    implicitWidth: 96; implicitHeight: 34
                    textFromValue: function(v) { return root.dosDigitos(v) }
                    valueFromText: function(t) { var n = parseInt(t, 10); return isNaN(n) ? 0 : Math.max(0, Math.min(23, n)) }
                    background: Rectangle {
                        radius: Math.max(6, root.tema.radioNota / 2)
                        color: root.tema.campo
                        border.width: spinHora.activeFocus ? 2 : 1
                        border.color: spinHora.activeFocus ? root.tema.acento : root.tema.panelBorde
                    }
                    contentItem: TextInput {
                        text: spinHora.textFromValue(spinHora.value, spinHora.locale)
                        font.pixelSize: 13; font.bold: true
                        color: root.tema.texto
                        horizontalAlignment: Qt.AlignHCenter; verticalAlignment: Qt.AlignVCenter
                        readOnly: !spinHora.editable; validator: spinHora.validator
                        inputMethodHints: Qt.ImhDigitsOnly
                        onTextEdited: {
                            var limpio = text.replace(/\D/g, "")
                            if (limpio.length > 0) {
                                var n = parseInt(limpio, 10)
                                if (!isNaN(n)) spinHora.value = Math.max(0, Math.min(23, n))
                            }
                        }
                        MenuTextoArea {
                            anchors.fill: parent
                            editor: parent
                        }
                    }
                    up.indicator: Rectangle {
                        x: spinHora.mirrored ? 0 : parent.width - width
                        height: parent.height / 2; width: 24; radius: 4
                        color: spinHora.up.pressed ? root.tema.acento : (spinHora.up.hovered ? root.tema.seleccion : "transparent")
                        Icono { anchors.centerIn: parent; tipo: "arriba"; tamano: 9; trazo: spinHora.up.pressed ? root.tema.acentoTexto : root.tema.textoSuave }
                    }
                    down.indicator: Rectangle {
                        x: spinHora.mirrored ? 0 : parent.width - width
                        y: parent.height / 2
                        height: parent.height / 2; width: 24; radius: 4
                        color: spinHora.down.pressed ? root.tema.acento : (spinHora.down.hovered ? root.tema.seleccion : "transparent")
                        Icono { anchors.centerIn: parent; tipo: "abajo"; tamano: 9; trazo: spinHora.down.pressed ? root.tema.acentoTexto : root.tema.textoSuave }
                    }
                }
                Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                    text: ":"; color: root.tema.texto; font.bold: true }
                SpinBox {
                    id: spinMinuto
                    from: 0; to: 59; wrap: true; editable: true
                    implicitWidth: 96; implicitHeight: 34
                    textFromValue: function(v) { return root.dosDigitos(v) }
                    valueFromText: function(t) { var n = parseInt(t, 10); return isNaN(n) ? 0 : Math.max(0, Math.min(59, n)) }
                    background: Rectangle {
                        radius: Math.max(6, root.tema.radioNota / 2)
                        color: root.tema.campo
                        border.width: spinMinuto.activeFocus ? 2 : 1
                        border.color: spinMinuto.activeFocus ? root.tema.acento : root.tema.panelBorde
                    }
                    contentItem: TextInput {
                        text: spinMinuto.textFromValue(spinMinuto.value, spinMinuto.locale)
                        font.pixelSize: 13; font.bold: true
                        color: root.tema.texto
                        horizontalAlignment: Qt.AlignHCenter; verticalAlignment: Qt.AlignVCenter
                        readOnly: !spinMinuto.editable; validator: spinMinuto.validator
                        inputMethodHints: Qt.ImhDigitsOnly
                        onTextEdited: {
                            var limpio = text.replace(/\D/g, "")
                            if (limpio.length > 0) {
                                var n = parseInt(limpio, 10)
                                if (!isNaN(n)) spinMinuto.value = Math.max(0, Math.min(59, n))
                            }
                        }
                        MenuTextoArea {
                            anchors.fill: parent
                            editor: parent
                        }
                    }
                    up.indicator: Rectangle {
                        x: spinMinuto.mirrored ? 0 : parent.width - width
                        height: parent.height / 2; width: 24; radius: 4
                        color: spinMinuto.up.pressed ? root.tema.acento : (spinMinuto.up.hovered ? root.tema.seleccion : "transparent")
                        Icono { anchors.centerIn: parent; tipo: "arriba"; tamano: 9; trazo: spinMinuto.up.pressed ? root.tema.acentoTexto : root.tema.textoSuave }
                    }
                    down.indicator: Rectangle {
                        x: spinMinuto.mirrored ? 0 : parent.width - width
                        y: parent.height / 2
                        height: parent.height / 2; width: 24; radius: 4
                        color: spinMinuto.down.pressed ? root.tema.acento : (spinMinuto.down.hovered ? root.tema.seleccion : "transparent")
                        Icono { anchors.centerIn: parent; tipo: "abajo"; tamano: 9; trazo: spinMinuto.down.pressed ? root.tema.acentoTexto : root.tema.textoSuave }
                    }
                }
            }

            ComboBox {
                id: comboRepeticion
                Layout.fillWidth: true
                implicitHeight: 34
                model: ["Una sola vez", "Todos los días", "Cada semana", "Cada mes", "Cada año"]
                background: Rectangle {
                    radius: Math.max(6, root.tema.radioNota / 2)
                    color: root.tema.campo
                    border.width: comboRepeticion.pressed || comboRepeticion.activeFocus ? 2 : 1
                    border.color: comboRepeticion.pressed || comboRepeticion.activeFocus ? root.tema.acento : root.tema.panelBorde
                }
                contentItem: Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                    leftPadding: 10; rightPadding: 28
                    text: comboRepeticion.displayText
                    font.pixelSize: 13
                    color: root.tema.texto
                    verticalAlignment: Text.AlignVCenter
                    elide: Text.ElideRight
                }
                indicator: Icono {
                    x: comboRepeticion.width - 24
                    y: (comboRepeticion.height - height) / 2
                    tipo: "abajo"
                    tamano: 13
                    trazo: root.tema.textoSuave
                }
                delegate: ItemDelegate {
                    width: comboRepeticion.width
                    highlighted: comboRepeticion.highlightedIndex === index
                    contentItem: Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                        text: modelData
                        color: highlighted ? root.tema.acentoTexto : root.tema.texto
                        font.pixelSize: 13
                        verticalAlignment: Text.AlignVCenter
                    }
                    background: Rectangle {
                        color: highlighted ? root.tema.acento : "transparent"
                    }
                }
                popup: Popup {
                    y: comboRepeticion.height + 2
                    width: comboRepeticion.width
                    padding: 4
                    background: Rectangle {
                        radius: Math.max(6, root.tema.radioNota / 2)
                        color: root.tema.dialogoFondo
                        border.width: 1
                        border.color: root.tema.panelBorde
                    }
                    contentItem: ListView {
                        clip: true
                        implicitHeight: contentHeight
                        model: comboRepeticion.popup.visible ? comboRepeticion.delegateModel : null
                        currentIndex: comboRepeticion.highlightedIndex
                        ScrollBar.vertical: BarraScroll {}
                    }
                }
            }

            Text { opacity: root.edicionCorchoActiva ? 0 : 1;

                Layout.fillWidth: true; visible: dialogoRecordatorio.error !== ""; text: dialogoRecordatorio.error; color: root.tema.peligro; font.pixelSize: 11; wrapMode: Text.WordWrap }

            RowLayout {
                Layout.fillWidth: true; spacing: 8
                Rectangle {
                    implicitWidth: 88; implicitHeight: 34
                    radius: Math.max(6, root.tema.radioNota / 2)
                    color: maCancelRec.pressed ? root.tema.seleccion : root.tema.boton
                    border.width: 1; border.color: root.tema.panelBorde
                    Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                        anchors.centerIn: parent; text: "Cancelar"; font.pixelSize: 12; font.bold: true; color: root.tema.textoBoton }
                    MouseArea { id: maCancelRec; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: dialogoRecordatorio.close() }
                }
                Rectangle {
                    Layout.fillWidth: true; implicitHeight: 34
                    radius: Math.max(6, root.tema.radioNota / 2)
                    color: maCrearRec.pressed ? root.tema.acentoPresionado : root.tema.acento
                    Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                        anchors.centerIn: parent; text: "Crear recordatorio"; font.pixelSize: 12; font.bold: true; color: root.tema.acentoTexto }
                    MouseArea { id: maCrearRec; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: dialogoRecordatorio.crear() }
                }
            }
        }
    }

    Dialog {
        id: dialogoBorrarImagen
        property int imagenId: -1
        modal: true; anchors.centerIn: parent; width: Math.min(root.width * 0.92, 340); padding: 14; standardButtons: Dialog.NoButton
        background: Rectangle { radius: 12; color: root.tema.dialogoFondo; border.color: root.tema.panelBorde }
        contentItem: ColumnLayout {
            spacing: 10
            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                text: "¿Eliminar esta imagen?"; color: root.tema.texto; font.pixelSize: 15; font.bold: true }
            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                Layout.fillWidth: true; text: "Se quitará de la nota y se borrará el archivo de la carpeta. No se puede deshacer."; color: root.tema.textoSuave; font.pixelSize: 12; wrapMode: Text.WordWrap }
            RowLayout {
                Layout.fillWidth: true; spacing: 8
                Item { Layout.fillWidth: true }
                Button { text: "Cancelar"; onClicked: dialogoBorrarImagen.close() }
                Button { text: "Eliminar"; onClicked: { if (typeof database !== "undefined" && !database.eliminarImagen(dialogoBorrarImagen.imagenId)) root.errorImagen = database.lastError; dialogoBorrarImagen.close() } }
            }
        }
    }

    Dialog {
        id: dialogoNuevaCategoria
        property string error: ""
        function crear() {
            if (typeof database === "undefined") return
                if (database.agregarCategoria(campoNuevaCategoria.text)) close()
                    else error = database.lastError
        }
        modal: true; anchors.centerIn: parent; width: Math.min(root.width * 0.92, 320); padding: 14; standardButtons: Dialog.NoButton
        onAboutToShow: { campoNuevaCategoria.text = ""; error = "" }
        onOpened: campoNuevaCategoria.forceActiveFocus()
        background: Rectangle { radius: 12; color: root.tema.dialogoFondo; border.color: root.tema.panelBorde }
        contentItem: ColumnLayout {
            spacing: 10
            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                text: "Nueva categoría"; color: root.tema.texto; font.pixelSize: 15; font.bold: true }
            TextField {
                id: campoNuevaCategoria
                Layout.fillWidth: true
                placeholderText: "Por ejemplo: Escuela"
                maximumLength: 30
                selectByMouse: true
                onAccepted: dialogoNuevaCategoria.crear()
                MenuTextoArea { anchors.fill: parent; editor: parent }
            }
            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                Layout.fillWidth: true; visible: dialogoNuevaCategoria.error !== ""; text: dialogoNuevaCategoria.error; color: root.tema.peligro; font.pixelSize: 11; wrapMode: Text.WordWrap }
            RowLayout {
                Layout.fillWidth: true; spacing: 8
                Item { Layout.fillWidth: true }
                BotonIcono { icono: "cerrar"; ayuda: "Cancelar"; onClicked: dialogoNuevaCategoria.close() }
                BotonIcono { icono: "guardar"; ayuda: "Crear categoría"; tinte: root.tema.acento; onClicked: dialogoNuevaCategoria.crear() }
            }
        }
    }

    Dialog {
        id: dialogoOrdenCategorias
        title: "Ordenar categorías"
        modal: true
        anchors.centerIn: parent
        width: Math.min(root.width - 32, 360)
        height: Math.min(root.height - 48, 420)
        standardButtons: Dialog.Close
        background: Rectangle { radius: 12; color: root.tema.dialogoFondo; border.color: root.tema.panelBorde }
        contentItem: ColumnLayout {
            spacing: 8
            Text {
                Layout.fillWidth: true
                text: "Arrastra las categorías para cambiar su orden. Todas y Fijas permanecen fijas."
                color: root.tema.textoSuave
                wrapMode: Text.WordWrap
                font.pixelSize: 12
            }
            ListView {
                id: listaOrdenCategorias
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                spacing: 4
                model: typeof database !== "undefined" ? database.categorias : []
                delegate: Rectangle {
                    id: filaOrdenCategoria
                    required property string modelData
                    property string nombreCategoria: modelData
                    width: listaOrdenCategorias.width
                    height: 38
                    radius: 7
                    color: root.tema.campo
                    border.width: 1
                    border.color: root.tema.panelBorde
                    Drag.active: areaArrastreCategoria.drag.active
                    Drag.source: filaOrdenCategoria
                    Drag.hotSpot.x: width / 2
                    Drag.hotSpot.y: height / 2
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        Text { text: "⋮⋮"; color: root.tema.textoTenue; font.pixelSize: 16 }
                        Text { Layout.fillWidth: true; text: filaOrdenCategoria.nombreCategoria; color: root.tema.texto; font.pixelSize: 13; elide: Text.ElideRight }
                    }
                    DropArea {
                        anchors.fill: parent
                        z: 2
                        onDropped: function(drop) {
                            if (drop.source && drop.source.nombreCategoria)
                                root.reordenarCategoria(drop.source.nombreCategoria, filaOrdenCategoria.nombreCategoria, drop.y > height / 2)
                        }
                    }
                    MouseArea {
                        id: areaArrastreCategoria
                        anchors.fill: parent
                        z: 1
                        cursorShape: Qt.OpenHandCursor
                        drag.target: filaOrdenCategoria
                        drag.axis: Drag.YAxis
                    }
                }
            }
        }
    }

    Dialog {
        id: dialogoRenombrarCategoria
        property string original: ""
        property string error: ""
        function guardar() {
            if (typeof database === "undefined") return
            var nuevo = campoRenombrarCategoria.text.trim()
            var eraFiltro = root.categoriaFiltro.toLowerCase() === original.toLowerCase()
            if (database.renombrarCategoria(original, nuevo)) {
                if (eraFiltro) root.categoriaFiltro = nuevo
                close()
            } else error = database.lastError
        }
        modal: true; anchors.centerIn: parent; width: Math.min(root.width * 0.92, 320); padding: 14; standardButtons: Dialog.NoButton
        onAboutToShow: { campoRenombrarCategoria.text = original; error = "" }
        onOpened: { campoRenombrarCategoria.forceActiveFocus(); campoRenombrarCategoria.selectAll() }
        background: Rectangle { radius: 12; color: root.tema.dialogoFondo; border.color: root.tema.panelBorde }
        contentItem: ColumnLayout {
            spacing: 10
            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                text: "Renombrar categoría"; color: root.tema.texto; font.pixelSize: 15; font.bold: true }
            TextField {
                id: campoRenombrarCategoria
                Layout.fillWidth: true
                maximumLength: 30
                selectByMouse: true
                onAccepted: dialogoRenombrarCategoria.guardar()
                MenuTextoArea { anchors.fill: parent; editor: parent }
            }
            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                Layout.fillWidth: true; visible: dialogoRenombrarCategoria.error !== ""; text: dialogoRenombrarCategoria.error; color: root.tema.peligro; font.pixelSize: 11; wrapMode: Text.WordWrap }
            RowLayout {
                Layout.fillWidth: true; spacing: 8
                Item { Layout.fillWidth: true }
                BotonIcono { icono: "cerrar"; ayuda: "Cancelar"; onClicked: dialogoRenombrarCategoria.close() }
                BotonIcono { icono: "guardar"; ayuda: "Guardar nombre"; tinte: root.tema.acento; onClicked: dialogoRenombrarCategoria.guardar() }
            }
        }
    }

    Dialog {
        id: dialogoBorrarCategoria
        property string nombre: ""
        modal: true; anchors.centerIn: parent; width: Math.min(root.width * 0.92, 340); padding: 14; standardButtons: Dialog.NoButton
        background: Rectangle { radius: 12; color: root.tema.dialogoFondo; border.color: root.tema.panelBorde }
        contentItem: ColumnLayout {
            spacing: 10
            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                Layout.fillWidth: true; text: "¿Eliminar la categoría «" + dialogoBorrarCategoria.nombre + "»?"; color: root.tema.texto; font.pixelSize: 15; font.bold: true; wrapMode: Text.WordWrap }
            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                Layout.fillWidth: true; text: "Se eliminarán todas las notas de esta categoría, junto con sus imágenes y recordatorios."; color: root.tema.textoSuave; font.pixelSize: 12; wrapMode: Text.WordWrap }
            RowLayout {
                Layout.fillWidth: true; spacing: 8
                Item { Layout.fillWidth: true }
                BotonIcono { icono: "cerrar"; ayuda: "Cancelar"; onClicked: dialogoBorrarCategoria.close() }
                BotonIcono {
                    icono: "papelera"; ayuda: "Eliminar categoría"; tinte: root.tema.peligro
                    onClicked: {
                        if (typeof database !== "undefined") {
                            if (root.categoriaFiltro.toLowerCase() === dialogoBorrarCategoria.nombre.toLowerCase()) root.categoriaFiltro = ""
                                database.eliminarCategoria(dialogoBorrarCategoria.nombre)
                        }
                        dialogoBorrarCategoria.close()
                    }
                }
            }
        }
    }

    Dialog {
        id: dialogoBorrarNota
        property int eventoId: -1
        property bool conImagenes: false
        property bool seElimino: false
        function abrirPara(id, hayImagenes) {
            eventoId = id
            conImagenes = hayImagenes
            seElimino = false
            open()
        }
        modal: true; anchors.centerIn: parent; width: Math.min(root.width * 0.92, 340); padding: 14; standardButtons: Dialog.NoButton
        background: Rectangle { radius: 12; color: root.tema.dialogoFondo; border.color: root.tema.panelBorde }
        contentItem: ColumnLayout {
            spacing: 10
            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                text: "¿Eliminar esta nota?"; color: root.tema.texto; font.pixelSize: 15; font.bold: true }
            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                Layout.fillWidth: true; text: dialogoBorrarNota.conImagenes ? "Se borrará la nota con sus recordatorios y sus imágenes, también del disco. No se puede deshacer." : "Se borrará la nota con sus recordatorios. No se puede deshacer."; color: root.tema.textoSuave; font.pixelSize: 12; wrapMode: Text.WordWrap }
            RowLayout {
                Layout.fillWidth: true; spacing: 8
                Item { Layout.fillWidth: true }
                BotonIcono { icono: "cerrar"; ayuda: "Cancelar"; onClicked: dialogoBorrarNota.close() }
                BotonIcono {
                    icono: "papelera"; ayuda: "Eliminar nota"; tinte: root.tema.peligro
                    onClicked: {
                        if (typeof database !== "undefined") {
                            dialogoBorrarNota.seElimino = database.eliminarEvento(dialogoBorrarNota.eventoId)
                            if (root.expandedEventId === dialogoBorrarNota.eventoId) root.expandedEventId = -1
                        }
                        dialogoBorrarNota.close()
                    }
                }
            }
        }
    }

    // Visor de imagen con esquinas redondeadas y botón de copiar al portapapeles
    Dialog {
        id: visorImagen
        title: "Vista de imagen"
        modal: true
        anchors.centerIn: parent
        width: Math.min(root.width * 0.88, 760)
        height: Math.min(root.height * 0.88, 560)
        standardButtons: Dialog.NoButton
        palette.window: root.tema.dialogoFondo
        palette.windowText: root.tema.texto
        palette.button: root.tema.boton
        palette.buttonText: root.tema.textoBoton
        background: Rectangle { radius: 14; color: root.tema.dialogoFondo; border.color: root.tema.panelBorde }
        // Zoom del visor (1 = ajustado a la ventana)
        property real zoom: 1.0
        readonly property real zoomMax: 8.0
        onOpened: zoom = 1.0

        function cambiarZoom(nuevo) {
            nuevo = Math.max(1.0, Math.min(zoomMax, nuevo))
            if (nuevo === zoom) return
            var f = flickVisor
            var fx = f.contentWidth > 0 ? (f.contentX + f.width / 2) / f.contentWidth : 0.5
            var fy = f.contentHeight > 0 ? (f.contentY + f.height / 2) / f.contentHeight : 0.5
            zoom = nuevo
            Qt.callLater(function() {
                f.contentX = Math.max(0, Math.min(f.contentWidth - f.width, fx * f.contentWidth - f.width / 2))
                f.contentY = Math.max(0, Math.min(f.contentHeight - f.height, fy * f.contentHeight - f.height / 2))
            })
        }

        contentItem: ColumnLayout {
            spacing: 8
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 12
                color: Qt.alpha(root.tema.tarjeta, 0.55)
                border.width: 1
                border.color: root.tema.panelBorde
                clip: true
                Flickable {
                    id: flickVisor
                    anchors.fill: parent
                    anchors.margins: 4
                    contentWidth: Math.max(width, imagenVisor.width)
                    contentHeight: Math.max(height, imagenVisor.height)
                    boundsBehavior: Flickable.StopAtBounds
                    interactive: visorImagen.zoom > 1.0
                    clip: true
                    ScrollBar.vertical: BarraScroll {}
                    ScrollBar.horizontal: BarraScroll {}

                    // La foto original no se toca: aquí solo se decodifica a la resolución que
                    // realmente se ve (tamaño en pantalla × zoom), sin pérdida visible de calidad.
                    Image {
                        id: imagenVisor
                        width: flickVisor.width * visorImagen.zoom
                        height: flickVisor.height * visorImagen.zoom
                        source: visorImagen.opened ? root.imagenAmpliada : ""
                        sourceSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio), Math.ceil(height * Screen.devicePixelRatio))
                        fillMode: Image.PreserveAspectFit
                        autoTransform: true
                        asynchronous: true
                        smooth: true
                        mipmap: true
                    }
                }
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                BotonIcono {
                    icono: "copiar"
                    ayuda: "Copiar imagen al portapapeles"
                    tinte: root.tema.acento
                    onClicked: if (typeof database !== "undefined") database.copiarImagenAlPortapapeles(root.imagenAmpliada)
                }
                Item { Layout.fillWidth: true }
                BotonIcono {
                    icono: "minimizar"
                    ayuda: "Alejar"
                    enabled: visorImagen.zoom > 1.0
                    opacity: enabled ? 1.0 : 0.4
                    onClicked: visorImagen.cambiarZoom(visorImagen.zoom / 1.5)
                }
                BotonIcono {
                    icono: "ajustar"
                    ayuda: "Ajustar a la ventana"
                    enabled: visorImagen.zoom !== 1.0
                    opacity: enabled ? 1.0 : 0.4
                    onClicked: visorImagen.cambiarZoom(1.0)
                }
                BotonIcono {
                    icono: "mas"
                    ayuda: "Acercar"
                    enabled: visorImagen.zoom < visorImagen.zoomMax
                    opacity: enabled ? 1.0 : 0.4
                    onClicked: visorImagen.cambiarZoom(visorImagen.zoom * 1.5)
                }
                Item { Layout.fillWidth: true }
                Button { text: "Cerrar"; onClicked: visorImagen.close() }
            }
        }
    }

    function listaStickersActiva() {
        return root.modoCompacto ? root.stickersCorchoCompacto : root.stickersCorcho
    }

    function guardarListaStickersActiva(lista) {
        if (root.modoCompacto) root.stickersCorchoCompacto = lista
        else root.stickersCorcho = lista
    }

    function abrirEdicionCorcho() {
        if (!root.tema.corcho) return
        root.edicionCorchoActiva = true
        root.modoEdicionCompacto = root.modoCompacto
        root.stickerSeleccionado = -1
        // La edición se controla desde la barra fija inferior; no abre un diálogo automáticamente.
    }

    property url archivoCorchoPendiente: ""
    property url archivoCorchoEliminar: ""

    function colocarStickerCorcho(url) {
        var lista = root.listaStickersActiva().slice(0)
        var ladoInicial = Math.max(54, Math.min(76, Math.min(root.width, root.height) * 0.12))
        lista.push({ url: String(url), x: Math.max(12, root.width / 2 - ladoInicial / 2), y: Math.max(70, root.height / 2 - ladoInicial / 2), w: ladoInicial, h: ladoInicial, giro: 0 })
        root.guardarListaStickersActiva(lista)
        root.stickerSeleccionado = lista.length - 1
        selectorStickerCorchoAgenda.close()
    }

    function procesarImportacionCorcho(url, filtro) {
        var destino = database.importarStickerCorcho(url, filtro || "ninguno")
        if (!destino || String(destino) === "") { root.mensajeToast = database.lastError; return }
        colocarStickerCorcho(destino)
        modeloStickersAgenda.folder = database.carpetaStickersCorcho()
    }

    function seleccionarArchivoCorcho(url) {
        var texto = String(url).toLowerCase()
        var carpetaStickers = String(database.carpetaStickersCorcho()).replace(/\\/g, "/").replace(/\/$/, "")
        var rutaSeleccionada = texto.replace(/^file:\/\//, "").replace(/\\/g, "/")
        var rutaBiblioteca = carpetaStickers.toLowerCase().replace(/^file:\/\//, "")
        // Los archivos que ya pertenecen a la biblioteca se colocan directamente,
        // sin volver a mostrar el selector de forma/recorte.
        if (rutaSeleccionada === rutaBiblioteca || rutaSeleccionada.indexOf(rutaBiblioteca + "/") === 0) {
            colocarStickerCorcho(url)
            return
        }
        root.archivoCorchoPendiente = url
        dialogoFiltroImagenCorcho.open()
    }

    FolderListModel {
        id: modeloStickersAgenda
        folder: typeof database !== "undefined" ? database.carpetaStickersCorcho() : ""
        showDirs: false
        showFiles: true
        nameFilters: ["*.png", "*.PNG", "*.jpg", "*.JPG", "*.jpeg", "*.JPEG"]
        sortField: FolderListModel.Name
    }


    Dialog {
        id: dialogoFiltroImagenCorcho
        title: "Forma del sticker PNG/JPEG"
        modal: true
        anchors.centerIn: parent
        width: Math.min(root.width - 40, 390)
        height: Math.min(root.height - 40, 470)
        standardButtons: Dialog.NoButton
        background: Rectangle { radius: 12; color: root.tema.dialogoFondo; border.color: root.tema.panelBorde }
        contentItem: ColumnLayout {
            spacing: 8
            Text {
                Layout.fillWidth: true
                text: "Elige la forma del sticker. Puedes conservar la imagen original sin recorte."
                color: root.tema.texto
                wrapMode: Text.WordWrap
            }
            ScrollView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: availableWidth
                ColumnLayout {
                    width: parent.width
                    spacing: 6
                    Repeater {
                        model: [{t:"Ninguno (original)",v:"ninguno"},{t:"Corazón",v:"corazon"},{t:"Círculo",v:"circulo"},{t:"Rectángulo",v:"rectangulo"},{t:"Cuadrado",v:"cuadrado"},{t:"Bordes redondeados",v:"redondeado"},{t:"Foto Polaroid con pin",v:"polaroid"}]
                        delegate: Button {
                            Layout.fillWidth: true
                            text: modelData.t
                            onClicked: {
                                dialogoFiltroImagenCorcho.close()
                                root.procesarImportacionCorcho(root.archivoCorchoPendiente, modelData.v)
                                root.archivoCorchoPendiente = ""
                            }
                        }
                    }
                }
            }
            Button {
                Layout.fillWidth: true
                text: "Cancelar"
                onClicked: { dialogoFiltroImagenCorcho.close(); root.archivoCorchoPendiente = "" }
            }
        }
    }

    Dialog {
        id: selectorStickerCorchoAgenda
        property url folder: ""
        title: "Stickers · .agenda_digital/stickers"
        modal: true
        anchors.centerIn: parent
        width: Math.max(280, Math.min(root.width - 24, 650))
        height: Math.max(300, Math.min(root.height - 24, root.modoCompacto ? 420 : 520))
        padding: 12
        standardButtons: Dialog.NoButton
        palette.window: root.tema.dialogoFondo
        palette.windowText: root.tema.texto
        background: Rectangle { radius: 12; color: root.tema.dialogoFondo; border.color: root.tema.panelBorde }
        onOpened: { modeloStickersAgenda.folder = folder }
        contentItem: ColumnLayout {
            spacing: 8
            Text {
                Layout.fillWidth: true
                text: "Elige una miniatura para colocar el sticker. Puedes usar el mismo archivo varias veces."
                color: root.tema.texto
                font.pixelSize: 13
                wrapMode: Text.WordWrap
            }
            GridView {
                id: gridStickersAgenda
                Layout.fillWidth: true; Layout.fillHeight: true
                clip: true
                cellWidth: root.modoCompacto ? 88 : 116
                cellHeight: root.modoCompacto ? 96 : 128
                model: modeloStickersAgenda
                delegate: Rectangle {
                    width: gridStickersAgenda.cellWidth - 8
                    height: gridStickersAgenda.cellHeight - 8
                    radius: 8
                    color: gridStickersAgenda.currentIndex === index ? root.tema.seleccion : root.tema.campo
                    border.width: gridStickersAgenda.currentIndex === index ? 2 : 1
                    border.color: gridStickersAgenda.currentIndex === index ? root.tema.acento : root.tema.panelBorde
                    clip: true
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 4
                        spacing: 2
                        Image {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            source: fileUrl
                            fillMode: Image.PreserveAspectFit
                            asynchronous: true
                            smooth: true
                        }
                        Text {
                            Layout.fillWidth: true
                            text: fileName
                            color: root.tema.texto
                            font.pixelSize: 10
                            elide: Text.ElideMiddle
                            horizontalAlignment: Text.AlignHCenter
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 3
                            Button {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 23
                                padding: 2
                                text: "Usar"
                                font.pixelSize: 10
                                onClicked: {
                                    gridStickersAgenda.currentIndex = index
                                    root.colocarStickerCorcho(fileUrl)
                                }
                            }
                            Item { Layout.fillWidth: true }
                        }
                    }
                    Rectangle {
                        anchors.left: parent.left
                        anchors.top: parent.top
                        anchors.leftMargin: 3
                        anchors.topMargin: 3
                        width: 27
                        height: 27
                        radius: 7
                        color: root.tema.peligro
                        border.color: "#ffffff"
                        border.width: 1
                        z: 10
                        Text {
                            anchors.centerIn: parent
                            text: "🗑"
                            color: "#ffffff"
                            font.pixelSize: 17
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.archivoCorchoEliminar = fileUrl
                                dialogoEliminarArchivoCorcho.open()
                            }
                        }
                    }
                }
            }
            Flow {
                Layout.fillWidth: true
                spacing: 6
                Button { text: "Importar PNG/JPEG…"; onClicked: dialogoArchivoApp.abrir("importarSticker") }
                Button { text: "Actualizar"; onClicked: modeloStickersAgenda.folder = database.carpetaStickersCorcho() }
                Button { text: "Cerrar"; onClicked: selectorStickerCorchoAgenda.close() }
            }
        }
    }

    Dialog {
        id: dialogoEliminarArchivoCorcho
        title: "Eliminar imagen permanentemente"
        modal: true
        anchors.centerIn: parent
        standardButtons: Dialog.Yes | Dialog.No
        onAccepted: {
            if (database.eliminarStickerCorcho(root.archivoCorchoEliminar)) {
                var lista = root.stickersCorcho.slice(0)
                for (var i = lista.length - 1; i >= 0; --i) if (String(lista[i].url) === String(root.archivoCorchoEliminar)) lista.splice(i, 1)
                root.stickersCorcho = lista
                var listaCompacta = root.stickersCorchoCompacto.slice(0)
                for (var j = listaCompacta.length - 1; j >= 0; --j) if (String(listaCompacta[j].url) === String(root.archivoCorchoEliminar)) listaCompacta.splice(j, 1)
                root.stickersCorchoCompacto = listaCompacta
                root.stickerSeleccionado = -1
                modeloStickersAgenda.folder = ""
                modeloStickersAgenda.folder = database.carpetaStickersCorcho()
                root.mensajeToast = "Sticker eliminado permanentemente"
                timerToast.restart()
            } else {
                root.mensajeToast = database.lastError
                timerToast.restart()
            }
            root.archivoCorchoEliminar = ""
        }
        contentItem: Text { opacity: root.edicionCorchoActiva ? 0 : 1; text: "El archivo seleccionado se borrará permanentemente de la carpeta stickers y desaparecerán del corcho todas sus instancias. Esta acción no se puede deshacer."; color: root.tema.texto; wrapMode: Text.WordWrap }
    }

    // =========================================================================
    // INTERFAZ PRINCIPAL (Sin bordes del sistema, arrastrable desde zonas vacías)
    // =========================================================================
    Rectangle {
        id: panelPrincipal
        anchors.fill: parent
        radius: root.tema.corcho ? 8 : 14
        color: root.estiloGlassLimpiado ? Qt.rgba(0.06, 0.22, 0.42, 0.35) : root.tema.panel
        border.color: root.tema.corcho ? root.tema.marco : (root.estiloGlassLimpiado ? Qt.rgba(1, 1, 1, 0.32) : root.tema.panelBorde)
        border.width: Math.max(1, root.tema.grosorMarco)
        clip: true

        // FONDO DEL TEMA: imagen nítida sin desenfoque en estilo glass
        Loader {
            id: cargadorFondo
            anchors.fill: parent
            active: root.rutaFondo.length > 0
            sourceComponent: componenteFondo
        }

        Component {
            id: componenteFondo
            FondoAero {
                anchors.fill: parent
                fuente: root.rutaFondo
                opacidadImagen: root.opacidadFondo
                desenfoque: root.desenfoqueFondo
                radio: panelPrincipal.radius
                brillo: root.brilloCristal
                tinte: root.tema.panel
                cristal: false
            }
        }

        // ARRASTRAR LA VENTANA DESDE CUALQUIER ZONA VACÍA
        MouseArea {
            anchors.fill: parent
            z: -5
            onPressed: root.startSystemMove()
        }

        // Textura de corcho
        Canvas {
            id: texturaCorcho
            anchors.fill: parent
            anchors.margins: root.tema.grosorMarco
            visible: root.tema.corcho
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            onVisibleChanged: if (visible) requestPaint()
            onPaint: {
                var ctx = getContext("2d")
                ctx.reset()
                ctx.clearRect(0, 0, width, height)
                var semilla = 12345
                function azar() { semilla = (semilla * 16807) % 2147483647; return semilla / 2147483647 }
                var colores = ["#a97b45", "#d9b27c", "#b88a52", "#8f6232", "#e0bd88"]
                var puntos = Math.floor(width * height / 90)
                for (var i = 0; i < puntos; i++) {
                    ctx.fillStyle = colores[Math.floor(azar() * colores.length)]
                    ctx.globalAlpha = 0.25 + azar() * 0.35
                    ctx.beginPath()
                    ctx.arc(azar() * width, azar() * height, 0.6 + azar() * 2.2, 0, 6.2832)
                    ctx.fill()
                }
            }
        }


        // Los stickers viven en una capa baja del tablero: quedan detrás de notas y controles.
        Item {
            id: stickersCorchoPersistentes
            anchors.fill: parent
            z: 0
            visible: root.tema.corcho
            clip: true
            Repeater {
                model: root.listaStickersActiva()
                delegate: Item {
                    id: stickerItem
                    x: modelData.x; y: modelData.y
                    width: modelData.w; height: modelData.h
                    rotation: modelData.giro
                    z: 0
                    Image {
                        anchors.fill: parent
                        source: modelData.url
                        fillMode: Image.PreserveAspectFit
                        smooth: true; asynchronous: true
                    }
                    MouseArea {
                        anchors.fill: parent
                        enabled: root.edicionCorchoActiva
                        onPressed: root.stickerSeleccionado = index
                    }
                    DragHandler {
                        target: stickerItem
                        enabled: root.edicionCorchoActiva
                        onActiveChanged: {
                            if (active) root.stickerSeleccionado = index
                            else stickerItem.guardar()
                        }
                    }
                    function guardar() {
                        var a=root.listaStickersActiva().slice(0)
                        a[index]={url:modelData.url,x:stickerItem.x,y:stickerItem.y,w:stickerItem.width,h:stickerItem.height,giro:stickerItem.rotation}
                        root.guardarListaStickersActiva(a)
                    }
                }
            }
        }

        // En edición solo aparece un pequeño grupo de acciones junto al sticker seleccionado.
        Item {
            id: editorCorchoOverlay
            anchors.fill: parent
            z: 9000
            visible: root.edicionCorchoActiva && root.tema.corcho

            // Sombras guía únicamente para controles del encabezado y la barra de búsqueda.
            // No se dibuja ninguna guía sobre el área de las notas.
            Item {
                anchors.fill: parent
                z: 1
                visible: root.modoEdicionCompacto === root.modoCompacto

                Rectangle {
                    visible: !root.modoEdicionCompacto
                    x: 14; y: 10
                    width: Math.min(270, parent.width * 0.30); height: 62
                    radius: 13
                    color: "#55000000"
                    border.color: "#99ffffff"; border.width: 1
                }
                Rectangle {
                    visible: !root.modoEdicionCompacto
                    x: (parent.width - width) / 2; y: 10
                    width: 158; height: 62
                    radius: 13
                    color: "#55000000"
                    border.color: "#99ffffff"; border.width: 1
                }
                Rectangle {
                    visible: !root.modoEdicionCompacto
                    x: parent.width - width - 14; y: 12
                    width: 126; height: 58
                    radius: 10
                    color: "#55000000"
                    border.color: "#99ffffff"; border.width: 1
                }
                Rectangle {
                    visible: !root.modoEdicionCompacto
                    x: 14; y: 88
                    width: parent.width - 28; height: 38
                    radius: 8
                    color: "#55000000"
                    border.color: "#99ffffff"; border.width: 1
                }

                Rectangle {
                    visible: root.modoEdicionCompacto
                    x: parent.width - width - 10; y: 8
                    width: 116; height: 48
                    radius: 10
                    color: "#66000000"
                    border.color: "#aaffffff"; border.width: 1
                }
                Rectangle {
                    visible: root.modoEdicionCompacto
                    x: parent.width - 10 - 116 - 82; y: 8
                    width: 76; height: 48
                    radius: 10
                    color: "#66000000"
                    border.color: "#aaffffff"; border.width: 1
                }
                Rectangle {
                    visible: root.modoEdicionCompacto
                    x: 10; y: 74
                    width: parent.width - 20; height: 34
                    radius: 8
                    color: "#66000000"
                    border.color: "#aaffffff"; border.width: 1
                }
            }

            // Una única barra inferior reúne absolutamente todas las acciones de edición.
            Rectangle {
                id: barraEdicionCorcho
                anchors.bottom: parent.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottomMargin: 10
                width: Math.min(parent.width - 20, 390)
                height: 64
                radius: 15
                color: "#d2d2d2"
                border.width: 1
                border.color: "#a8a8a8"
                z: 10000
                Row {
                    anchors.centerIn: parent
                    spacing: 7
                    readonly property bool haySticker: root.stickerSeleccionado >= 0 && root.stickerSeleccionado < root.listaStickersActiva().length
                    Repeater {
                        model: ["menos", "mas", "girar", "papelera", "imagen", "check"]
                        delegate: Rectangle {
                            width: 44; height: 44; radius: 11
                            color: "#e87924"
                            opacity: (index < 4 && !parent.haySticker) ? 0.48 : 1
                            BotonIcono {
                                anchors.fill: parent
                                enabled: index >= 4 || parent.parent.haySticker
                                icono: modelData
                                ayuda: ["Reducir tamaño", "Aumentar tamaño", "Girar sticker", "Eliminar sticker", "Añadir sticker", "Aplicar cambios y salir"][index]
                                tamanoIcono: 19
                                tinte: "#ffffff"
                                onClicked: {
                                    if (index === 0) root.ajustarStickerSeleccionado(0.85)
                                    else if (index === 1) root.ajustarStickerSeleccionado(1.20)
                                    else if (index === 2) root.girarStickerSeleccionado()
                                    else if (index === 3) root.eliminarStickerSeleccionado()
                                    else if (index === 4) root.abrirSelectorStickerCorcho()
                                    else root.cerrarEdicionCorcho()
                                }
                            }
                        }
                    }
                }
            }
        }

        // Toast flotante de confirmación
        Rectangle {
            z: 50
            visible: root.mensajeToast !== ""
            anchors.bottom: parent.bottom
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottomMargin: 18
            implicitWidth: textoToast.implicitWidth + 28
            implicitHeight: 34
            radius: 17
            color: root.tema.acento
            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                
                id: textoToast
                anchors.centerIn: parent
                text: root.mensajeToast
                font.pixelSize: 12
                font.bold: true
                color: root.tema.acentoTexto
            }
            CapaGlassElemento { radio: parent.radius; activo: true; colorAcento: root.tema.acento }
        }

        // BOTÓN + PARA AGREGAR NOTAS
        Rectangle {
            id: botonMas
            z: 10
            visible: !root.creandoNota && !root.edicionCorchoActiva
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 18
            width: 50
            height: 50
            radius: 25
            color: botonMasArea.pressed ? root.tema.acentoPresionado : (root.estiloGlassLimpiado ? Qt.rgba(0.65, 0.85, 1.0, 0.38) : Qt.alpha(root.tema.acento, 0.90))
            border.width: 1
            border.color: root.estiloGlassLimpiado ? Qt.rgba(1, 1, 1, 0.55) : Qt.rgba(1, 1, 1, 0.35)
            scale: botonMasArea.containsMouse ? 1.08 : 1.0
            Behavior on scale { NumberAnimation { duration: 120 } }
            Icono {
                anchors.centerIn: parent
                tipo: "mas"
                tamano: 24
                grosor: 2.4
                trazo: root.estiloGlassLimpiado ? "#ffffff" : root.tema.acentoTexto
            }
            CapaGlassElemento { radio: parent.radius; activo: botonMasArea.containsMouse; colorAcento: "#ffffff" }
            MouseArea {
                id: botonMasArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.abrirNuevaNota()
            }
        }

        // Crédito centrado en el pie; hereda el color de texto del tema para mantener contraste.
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: (root.modoCompacto ? 19 : 22) + (root.tema.corcho ? root.tema.grosorMarco : 0)
            text: "by GerDark"
            font.pixelSize: root.modoCompacto ? 16 : 20
            color: root.tema.textoTenue
            opacity: root.edicionCorchoActiva ? 0 : 1
            enabled: false
        }

        ColumnLayout {
            visible: !root.edicionCorchoActiva
            anchors.fill: parent
            anchors.margins: (root.modoCompacto ? 10 : 16) + (root.tema.corcho ? root.tema.grosorMarco : 0)
            spacing: 10

            // =================================================================
            // ENCABEZADO: Título editable, Reloj, Pin, Compacto, Minimizar, Cerrar
            // =================================================================
            Item {
                Layout.fillWidth: true
                implicitHeight: root.modoCompacto ? 54 : 62

                // Zona vacía del encabezado también arrastra la ventana
                MouseArea {
                    anchors.fill: parent
                    onPressed: root.startSystemMove()
                }

                // TÍTULO PERSONALIZABLE CON DOBLE CLIC (máx 22 caracteres)
                ColumnLayout {
                    id: bloqueTitulo
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2

                    RowLayout {
                        spacing: 4

                        Text { opacity: root.edicionCorchoActiva ? 0 : 1;

                            
                            visible: !root.editandoTituloAgenda
                            text: root.tituloAgenda
                            font.pixelSize: root.modoCompacto ? 17 : 22
                            font.bold: true
                            color: root.tema.textoPanel
                            maximumLineCount: 1

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.IBeamCursor
                                onDoubleClicked: {
                                    campoTituloAgenda.text = root.tituloAgenda
                                    root.editandoTituloAgenda = true
                                    campoTituloAgenda.forceActiveFocus()
                                    campoTituloAgenda.selectAll()
                                }
                            }
                            ToolTip.visible: hoverTitulo.hovered && !root.editandoTituloAgenda
                            ToolTip.text: "Doble clic para personalizar el nombre"
                            HoverHandler { id: hoverTitulo }
                        }

                        TextField {
                            id: campoTituloAgenda
                            visible: root.editandoTituloAgenda
                            implicitWidth: root.modoCompacto ? 140 : 210
                            maximumLength: 22
                            font.pixelSize: root.modoCompacto ? 15 : 18
                            font.bold: true
                            selectByMouse: true
                            MenuTextoArea { anchors.fill: parent; editor: parent }
                            function guardarTitulo() {
                                var limpio = text.trim()
                                if (limpio.length > 0) root.tituloAgenda = limpio
                                    root.editandoTituloAgenda = false
                            }
                            onAccepted: guardarTitulo()
                            onActiveFocusChanged: if (!activeFocus && root.editandoTituloAgenda) guardarTitulo()
                            Keys.onEscapePressed: root.editandoTituloAgenda = false
                        }

                        BotonIcono {
                            id: botonMenuTemas
                            icono: "menu"
                            ayuda: "Temas, respaldo y opciones"
                            tamanoIcono: 15
                            implicitWidth: 26
                            implicitHeight: 26
                            onClicked: menuTemas.open()
                        }
                    }

                    Text { opacity: root.edicionCorchoActiva ? 0 : 1;

                        
                        visible: !root.modoCompacto
                        text: "Tus notas y recordatorios"
                        font.pixelSize: 11
                        color: root.tema.textoPanelTenue
                    }
                }

                // RELOJ DIGITAL CON ESTILO GLASS (centrado en modo normal; compacto en modo estrecho)
                Rectangle {
                    x: root.modoCompacto
                    ? controlesVentana.x - width - 8
                    : (parent.width - width) / 2
                    y: (parent.height - height) / 2
                    implicitWidth: columnaReloj.implicitWidth + (root.modoCompacto ? 18 : 28)
                    implicitHeight: columnaReloj.implicitHeight + (root.modoCompacto ? 8 : 12)
                    radius: root.modoCompacto ? 9 : 14
                    color: root.estiloGlassLimpiado ? Qt.rgba(0.65, 0.85, 1.0, 0.22) : root.tema.relojFondo
                    border.width: 1
                    border.color: root.estiloGlassLimpiado ? Qt.rgba(1, 1, 1, 0.45) : root.tema.relojBorde

                    CapaGlassElemento { radio: parent.radius; activo: false; colorAcento: "#ffffff" }

                    Column {
                        id: columnaReloj
                        anchors.centerIn: parent
                        spacing: 0
                        Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                            
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: root.modoCompacto ? root.horaActual.substring(0, 5) : root.horaActual
                            color: "#ffffff"
                            font.pixelSize: root.modoCompacto ? 16 : 25
                            font.bold: true
                            font.family: "monospace"
                        }
                        Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                            
                            visible: !root.modoCompacto
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: root.fechaActualTexto
                            color: Qt.rgba(1, 1, 1, 0.85)
                            font.pixelSize: 10
                        }
                    }
                }

                // CONTROLES DE VENTANA INTEGRADOS (Pin en compacto, Compactar/Expandir, Minimizar al Tray, Cerrar)
                RowLayout {
                    id: controlesVentana
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 5

                    // Pin "Siempre visible" exclusivo del modo compacto
                    BotonIcono {
                        visible: root.modoCompacto
                        icono: "pin"
                        ayuda: root.siempreEncima ? "Desfijar ventana de encima" : "Mantener siempre encima de otras ventanas"
                        activo: root.siempreEncima
                        tinte: root.siempreEncima ? root.tema.acento : "transparent"
                        tamanoIcono: 14
                        implicitWidth: 28
                        implicitHeight: 28
                        onClicked: root.siempreEncima = !root.siempreEncima
                    }

                    // Alternar modo normal / compacto
                    BotonIcono {
                        icono: root.modoCompacto ? "expandir" : "compactar"
                        ayuda: root.modoCompacto ? "Modo normal (centrado)" : "Modo compacto (borde derecho)"
                        tamanoIcono: 15
                        implicitWidth: 28
                        implicitHeight: 28
                        onClicked: root.alternarCompacto()
                    }

                    // Minimizar a la bandeja del sistema
                    BotonIcono {
                        visible: !root.modoCompacto
                        icono: "minimizar"
                        realce: root.estiloGlassLimpiado && Qt.platform.os === "windows"
                        ayuda: Qt.platform.os === "windows" ? "Minimizar" : "Minimizar a la bandeja del sistema"
                        tamanoIcono: 14
                        implicitWidth: 28
                        implicitHeight: 28
                        onClicked: Qt.platform.os === "windows" ? root.showMinimized() : root.hide()
                    }

                    // Cerrar aplicación
                    BotonIcono {
                        visible: !root.modoCompacto
                        icono: "cerrar"
                        realce: root.estiloGlassLimpiado && Qt.platform.os === "windows"
                        ayuda: "Cerrar agenda"
                        tinte: root.tema.peligro
                        tamanoIcono: 14
                        implicitWidth: 28
                        implicitHeight: 28
                        onClicked: Qt.quit()
                    }
                }
            }

            // =================================================================
            // BUSCADOR CON ESTILO GLASS
            // =================================================================
            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                TextField {
                    id: buscarField
                    onTextChanged: timerBusqueda.restart()
                    Layout.fillWidth: true
                    placeholderText: "Buscar por palabra..."
                    placeholderTextColor: root.estiloGlassLimpiado ? Qt.rgba(1, 1, 1, 0.72) : root.tema.textoTenue
                    color: root.tema.texto
                    selectByMouse: true
                    MenuTextoArea { anchors.fill: parent; editor: parent }
                    background: Rectangle {
                        implicitHeight: 34
                        radius: Math.max(6, root.tema.radioNota / 2)
                        color: root.estiloGlassLimpiado ? Qt.rgba(0.10, 0.30, 0.52, 0.42) : root.tema.campo
                        border.width: buscarField.activeFocus ? 2 : 1
                        border.color: buscarField.activeFocus
                        ? root.tema.acento
                        : (root.estiloGlassLimpiado ? Qt.rgba(1, 1, 1, 0.35) : root.tema.panelBorde)
                        CapaGlassElemento { radio: parent.radius; activo: buscarField.activeFocus; colorAcento: root.tema.acento }
                    }
                }
                BotonIcono { visible: buscarField.text !== ""; icono: "cerrar"; ayuda: "Borrar búsqueda"; onClicked: buscarField.clear() }
                BotonIcono {
                    icono: root.ordenDescendente ? "flechaAbajo" : "flechaArriba"
                    ayuda: root.ordenDescendente ? "Más recientes primero" : "Más antiguas primero"
                    onClicked: root.ordenDescendente = !root.ordenDescendente
                }
                BotonIcono { id: botonCalendarioBusqueda; icono: "calendario"; ayuda: "Buscar por fecha"; activo: root.fechaFiltro !== ""; onClicked: popupCalendarioBusqueda.open() }
            }

            // =================================================================
            // CATEGORÍAS CON ESTILO GLASS (Incluye "Todas", "Fijas" y las personalizadas)
            // =================================================================
            Flow {
                id: flowCategorias
                Layout.fillWidth: true
                Layout.leftMargin: 8
                Layout.rightMargin: 8
                Layout.preferredHeight: implicitHeight
                Layout.maximumHeight: 10000
                spacing: 8
                clip: false
                property var categoriasVisibles: ["", "__FIJADAS__"]
                property var categoriasOcultas: []
                TextMetrics { id: metricasChipCategoria; font.pixelSize: 12 }

                function ajustarDistribucion(reservaDesplegable) {
                    // Todas las categorías se muestran; Flow las ordena de izquierda a derecha
                    // y crea nuevas filas sin recortarlas.
                    return { visibles: ["", "__FIJADAS__"].concat(typeof database !== "undefined" ? database.categorias : []), ocultas: [] }
                }
                function distribuir() {
                    if (width <= 0) return
                    categoriasVisibles = ["", "__FIJADAS__"].concat(typeof database !== "undefined" ? database.categorias : [])
                    categoriasOcultas = []
                }
                onWidthChanged: Qt.callLater(distribuir)
                Component.onCompleted: Qt.callLater(distribuir)
                Connections {
                    target: database
                    function onCategoriasChanged() { Qt.callLater(flowCategorias.distribuir) }
                }

                Repeater {
                    model: flowCategorias.categoriasVisibles
                    delegate: Rectangle {
                        id: chip
                        readonly property bool esFijas: modelData === "__FIJADAS__"
                        readonly property bool activa: root.categoriaFiltro === modelData
                        readonly property bool borrable: activa && modelData !== "" && !esFijas
                        implicitWidth: etiquetaChip.implicitWidth + (esFijas ? 34 : 22) + (borrable ? 18 : 0)
                        implicitHeight: 26
                        radius: 13
                        color: activa
                        ? (esFijas ? root.tema.aviso : (root.estiloGlassLimpiado ? Qt.rgba(0.55, 0.80, 1.0, 0.45) : root.tema.acento))
                        : (root.estiloGlassLimpiado ? Qt.rgba(1, 1, 1, 0.14) : Qt.alpha(root.tema.textoPanel, 0.09))
                        border.width: 1
                        border.color: activa
                        ? (root.estiloGlassLimpiado ? Qt.rgba(1, 1, 1, 0.60) : "transparent")
                        : (root.estiloGlassLimpiado ? Qt.rgba(1, 1, 1, 0.28) : Qt.alpha(root.tema.textoPanel, 0.18))
                        Behavior on color { ColorAnimation { duration: 120 } }

                        CapaGlassElemento { radio: parent.radius; activo: chip.activa; colorAcento: "#ffffff" }

                        Icono {
                            visible: chip.esFijas
                            x: 9
                            anchors.verticalCenter: parent.verticalCenter
                            tipo: "pin"
                            tamano: 16
                            grosor: 2.2
                            trazo: "#ffffff"
                        }

                        Text { opacity: root.edicionCorchoActiva ? 0 : 1;

                            
                            id: etiquetaChip
                            x: chip.esFijas ? 29 : 11
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData === "" ? "Todas" : (chip.esFijas ? "Fijas" : modelData)
                            font.pixelSize: 12
                            font.bold: chip.activa
                            color: chip.activa
                            ? (root.estiloGlassLimpiado && !chip.esFijas ? "#ffffff" : root.tema.acentoTexto)
                            : root.tema.textoPanel
                        }

                        MouseArea {
                            id: areaCategoriaChip
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            // El clic cambia el filtro y eso reconstruye los chips, por lo que el doble clic
                            // se detecta con la hora del último clic guardada en la ventana (no en el chip).
                            onClicked: root.clicEnCategoria(modelData)
                            onDoubleClicked: root.renombrarCategoriaChip(modelData)
                        }

                        Icono {
                            visible: chip.borrable
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.right: parent.right
                            anchors.rightMargin: 9
                            tipo: "papelera"
                            tamano: 12
                            grosor: 2.2
                            trazo: root.estiloGlassLimpiado ? "#ffffff" : root.tema.acentoTexto
                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -5
                                cursorShape: Qt.PointingHandCursor
                                onClicked: { dialogoBorrarCategoria.nombre = modelData; dialogoBorrarCategoria.open() }
                            }
                        }
                    }
                }
                ComboTema {
                    id: comboCategoriasOcultas
                    visible: flowCategorias.categoriasOcultas.length > 0
                    width: 98
                    height: 26
                    model: ["Más…"].concat(flowCategorias.categoriasOcultas)
                    currentIndex: {
                        var indice = flowCategorias.categoriasOcultas.indexOf(root.categoriaFiltro)
                        return indice >= 0 ? indice + 1 : 0
                    }
                    onActivated: function(indice) {
                        if (indice > 0) root.clicEnCategoria(flowCategorias.categoriasOcultas[indice - 1])
                    }
                }
                BotonIcono {
                    id: botonOpcionesCategoriaOculta
                    visible: flowCategorias.categoriasOcultas.length > 0
                    enabled: flowCategorias.categoriasOcultas.indexOf(root.categoriaFiltro) >= 0
                             && root.categoriaFiltro !== "__FIJADAS__" && root.categoriaFiltro !== ""
                    icono: "menu"
                    ayuda: "Acciones para la categoría seleccionada"
                    tamanoIcono: 13
                    implicitWidth: 24
                    implicitHeight: 26
                    onClicked: menuCategoriaOculta.open()
                }
                Menu {
                    id: menuCategoriaOculta
                    parent: botonOpcionesCategoriaOculta
                    y: parent.height + 2
                    width: 190
                    palette.window: root.tema.dialogoFondo
                    palette.windowText: root.tema.texto
                    background: Rectangle { radius: 8; color: root.tema.dialogoFondo; border.color: root.tema.panelBorde }
                    MenuTemaItem {
                        text: "Renombrar categoría"
                        onTriggered: root.renombrarCategoriaChip(root.categoriaFiltro)
                    }
                    MenuTemaItem {
                        text: "Eliminar categoría"
                        onTriggered: { dialogoBorrarCategoria.nombre = root.categoriaFiltro; dialogoBorrarCategoria.open() }
                    }
                    MenuSeparator {}
                    MenuTemaItem {
                        text: "Ordenar categorías…"
                        enabled: typeof database !== "undefined" && database.categorias.length > 1
                        onTriggered: dialogoOrdenCategorias.open()
                    }
                }
                BotonIcono { icono: "mas"; ayuda: "Nueva categoría"; tamanoIcono: 13; implicitWidth: 26; implicitHeight: 26; onClicked: dialogoNuevaCategoria.open() }
            }

            // =================================================================
            // BARRA DE RESULTADOS
            // =================================================================
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                    
                    text: (typeof database !== "undefined" ? database.totalEventos : 0) + ((typeof database !== "undefined" && database.totalEventos === 1) ? " nota" : " notas")
                    font.pixelSize: 11
                    color: root.tema.textoPanelTenue
                }
                Rectangle {
                    visible: root.fechaFiltro !== ""
                    implicitWidth: textoChipFecha.implicitWidth + 52
                    implicitHeight: 22
                    radius: 11
                    color: root.tema.seleccion
                    Icono { x: 8; anchors.verticalCenter: parent.verticalCenter; tipo: "calendario"; tamano: 12; grosor: 2.2; trazo: root.tema.texto }
                    Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                        id: textoChipFecha; x: 25; anchors.verticalCenter: parent.verticalCenter; text: root.etiquetaDia(root.fechaFiltro); color: root.tema.texto; font.pixelSize: 11 }
                    Icono { anchors.right: parent.right; anchors.rightMargin: 8; anchors.verticalCenter: parent.verticalCenter; tipo: "cerrar"; tamano: 11; grosor: 2.4; trazo: root.tema.texto }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.fechaFiltro = "" }
                }
                Item { Layout.fillWidth: true }
            }

            // =================================================================
            // LISTA DE NOTAS
            // =================================================================
            Flickable {
                id: listaFlick
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.bottomMargin: 48
                clip: true
                contentWidth: width
                // El viewport termina sobre minimizar/cerrar; solo deja un margen breve.
                contentHeight: columnaNotas.implicitHeight + 8
                boundsBehavior: Flickable.StopAtBounds
                // Mientras se lee una nota expandida, la lista no se mueve
                interactive: !root.lecturaNotaActiva
                ScrollBar.vertical: BarraScroll {}
                // Al acercarse al final se pide la siguiente página de notas
                onContentYChanged: root.revisarCargarMas(false)
                onContentHeightChanged: {
                    if (contentHeight <= height + 1)
                        Qt.callLater(function() { root.revisarCargarMas(true) })
                }
                onHeightChanged: {
                    if (contentHeight <= height + 1)
                        Qt.callLater(function() { root.revisarCargarMas(true) })
                }

                Column {
                    id: columnaNotas
                    width: listaFlick.width - 8
                    spacing: 16

                    // TARJETA NUEVA NOTA
                    Rectangle {
                        id: notaNueva
                        visible: root.creandoNota
                        property string errorNueva: ""
                        width: columnaNotas.width
                        height: contenidoNueva.implicitHeight + 24
                        radius: root.tema.radioNota
                        color: root.estiloGlassLimpiado ? Qt.rgba(0.10, 0.30, 0.54, 0.45) : root.tema.tarjeta
                        border.color: root.tema.aviso
                        border.width: 2

                        CapaGlassElemento { radio: parent.radius; activo: true; colorAcento: root.tema.aviso }

                        ColumnLayout {
                            id: contenidoNueva
                            anchors.fill: parent
                            anchors.margins: 12
                            spacing: 7
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                                    Layout.fillWidth: true; text: "Nueva nota"; font.pixelSize: 15; font.bold: true; color: root.tema.texto }
                                BotonIcono {
                                    id: nuevaFijadaCheck
                                    property bool fijada: false
                                    icono: "pin"; tamanoIcono: 14
                                    ayuda: fijada ? "Quitar de Fijas" : "Fijar nota importante"
                                    activo: fijada
                                    tinte: fijada ? root.tema.aviso : "transparent"
                                    onClicked: fijada = !fijada
                                }
                                BotonIcono { icono: "cerrar"; ayuda: "Cancelar"; onClicked: root.cerrarNuevaNota() }
                                BotonIcono {
                                    icono: "guardar"; ayuda: "Guardar nota"; tinte: root.tema.acento
                                    onClicked: {
                                        if (typeof database === "undefined") return
                                            var correcto = database.agregarEvento(
                                                nuevaTitulo.text, "", "", nuevaNotas.text,
                                                nuevaCategoriaCombo.currentIndex > 0 ? nuevaCategoriaCombo.currentText : "",
                                                nuevaFijadaCheck.fijada
                                            )
                                            if (correcto) { root.errorImagen = ""; notaNueva.errorNueva = ""; root.creandoNota = false }
                                            else notaNueva.errorNueva = database.lastError
                                    }
                                }
                            }
                            TextField {
                                id: nuevaTitulo
                                Layout.fillWidth: true
                                placeholderText: "Título"
                                selectByMouse: true
                                MenuTextoArea { anchors.fill: parent; editor: parent }
                            }
                            ComboTema { id: nuevaCategoriaCombo; Layout.fillWidth: true; model: ["Sin categoría"].concat(typeof database !== "undefined" ? database.categorias : []) }
                            Rectangle { Layout.fillWidth: true; height: 1; color: root.estiloGlassLimpiado ? Qt.rgba(1, 1, 1, 0.25) : root.tema.tarjetaBorde }
                            Flickable {
                                id: scrollNuevaNotas
                                Layout.fillWidth: true
                                Layout.preferredHeight: 100
                                contentWidth: width
                                contentHeight: Math.max(height, nuevaNotas.implicitHeight)
                                clip: true
                                boundsBehavior: Flickable.StopAtBounds
                                ScrollBar.vertical: BarraScroll {}
                                ScrollBar.horizontal: BarraScroll {}
                                function seguirCursor() {
                                    var rect = nuevaNotas.cursorRectangle
                                    var fondoVisible = contentY + height
                                    if (rect.y + rect.height > fondoVisible) {
                                        contentY = Math.max(0, Math.min(contentHeight - height, rect.y + rect.height - height))
                                    } else if (rect.y < contentY) {
                                        contentY = Math.max(0, rect.y)
                                    }
                                }
                                TextArea {
                                    id: nuevaNotas
                                    width: scrollNuevaNotas.width
                                    height: Math.max(scrollNuevaNotas.height, implicitHeight)
                                    placeholderText: "Contenido, notas o enlaces (https://...)..."
                                    wrapMode: TextEdit.Wrap
                                    selectByMouse: true
                                    onCursorRectangleChanged: scrollNuevaNotas.seguirCursor()
                                    onContentHeightChanged: scrollNuevaNotas.seguirCursor()
                                    MenuTextoArea {
                                        anchors.fill: parent
                                        editor: nuevaNotas
                                    }
                                }
                            }
                            Flow {
                                Layout.fillWidth: true; Layout.preferredHeight: visible ? implicitHeight : 0
                                visible: typeof database !== "undefined" && database.imagenesPendientes.length > 0
                                spacing: 8
                                Repeater {
                                    model: typeof database !== "undefined" ? database.imagenesPendientes : []
                                    delegate: Rectangle {
                                        width: 80; height: 80; radius: 10; color: Qt.alpha(root.tema.texto, 0.12); border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.25); clip: true
                                        Image { anchors.fill: parent; anchors.margins: 3; source: modelData.url; sourceSize: Qt.size(160, 160); fillMode: Image.PreserveAspectCrop; asynchronous: true }
                                        InsigniaCerrar { anchors.right: parent.right; anchors.top: parent.top; anchors.margins: 4; onClicked: database.eliminarImagenPendiente(modelData.index) }
                                    }
                                }
                            }
                            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                                Layout.fillWidth: true; visible: root.errorImagen !== ""; text: root.errorImagen; color: root.tema.peligro; font.pixelSize: 11; wrapMode: Text.WordWrap }
                            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                                Layout.fillWidth: true; visible: notaNueva.errorNueva !== ""; text: notaNueva.errorNueva; color: root.tema.peligro; font.pixelSize: 11; wrapMode: Text.WordWrap }
                            RowLayout {
                                Layout.fillWidth: true; spacing: 6
                                BotonIcono { icono: "imagen"; ayuda: "Añadir imagen"; onClicked: { root.errorImagen = ""; root.abrirSelectorImagen(false, -1) } }
                                BotonIcono { icono: "pegar"; ayuda: "Pegar imagen del portapapeles"; onClicked: root.agregarImagenPendienteDesdePortapapeles() }
                            }
                        }
                    }

                    // GRUPOS DE NOTAS POR DÍA
                    Repeater {
                        model: modeloPaginas
                        delegate: Item {
                            id: paginaItem
                            required property int indice
                            width: columnaNotas.width
                            height: cargadorPagina.item ? cargadorPagina.item.implicitHeight : 0
                            Loader {
                                id: cargadorPagina
                                width: parent.width
                                active: true
                                sourceComponent: componentePagina
                            }

                            Component {
                            id: componentePagina
                            Column {
                            id: pagina
                            height: implicitHeight
                            readonly property int indice: paginaItem.indice
                            width: columnaNotas.width
                            spacing: 16
                            readonly property var eventosPagina: database.paginaEventos(pagina.indice)
                            readonly property var grupos: root.agruparEventos(eventosPagina, root.diaFinalDePagina(pagina.indice - 1))

                        Repeater {
                        model: pagina.grupos
                        delegate: Column {
                            id: grupo
                            width: columnaNotas.width
                            spacing: 10

                            Item {
                                width: grupo.width
                                visible: !modelData.ocultarEtiqueta
                                height: visible ? filaFechas.implicitHeight + 6 : 0
                                RowLayout {
                                    id: filaFechas
                                    anchors.fill: parent
                                    anchors.leftMargin: 2
                                    anchors.rightMargin: 2
                                    spacing: 12
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 6
                                        Text {
                                            opacity: root.edicionCorchoActiva ? 0 : 1
                                            text: modelData.etiqueta
                                            font.pixelSize: 12
                                            color: root.tema.textoPanelTenue
                                        }
                                        Rectangle {
                                            Layout.fillWidth: true
                                            height: 1
                                            color: root.estiloGlassLimpiado ? Qt.rgba(1, 1, 1, 0.22) : root.tema.lineaGrupo
                                            opacity: 0.75
                                        }
                                    }
                                    RowLayout {
                                        Layout.fillWidth: true
                                        visible: modelData.etiquetaDerecha !== ""
                                        spacing: 6
                                        Text {
                                            opacity: root.edicionCorchoActiva ? 0 : 1
                                            text: modelData.etiquetaDerecha
                                            font.pixelSize: 12
                                            color: root.tema.textoPanelTenue
                                        }
                                        Rectangle {
                                            Layout.fillWidth: true
                                            height: 1
                                            color: root.estiloGlassLimpiado ? Qt.rgba(1, 1, 1, 0.22) : root.tema.lineaGrupo
                                            opacity: 0.75
                                        }
                                    }
                                }
                            }

                            Flow {
                                id: tarjetas
                                width: root.modoCompacto ? Math.min(grupo.width, 320) : grupo.width
                                x: (grupo.width - width) / 2
                                spacing: 12

                                Repeater {
                                    model: modelData.eventos
                                    delegate: Rectangle {
                                        id: tarjeta
                                        property bool expanded: root.expandedEventId === modelData.id
                                        property bool editing: false
                                        property bool mostrarCreacion: false
                                        property bool mostrarRecordatorios: false
                                        property string editTitulo: ""
                                        property string editNotas: ""
                                        property string editCategoria: ""
                                        property string editError: ""
                                        readonly property bool esFijada: Boolean(modelData.fijada)
                                        // Las imágenes solo se consultan cuando la nota está abierta
                                        property var imagenes: {
                                            if (typeof database === "undefined") return []
                                            var _ = database.imagenesVersion
                                            if (!tarjeta.expanded && !tarjeta.editing) return []
                                            return database.imagenesEvento(modelData.id)
                                        }
                                        readonly property int eventoId: modelData.id
                                        readonly property string categoria: String(modelData.categoria || "")
                                        property var recordatorios: {
                                            if (typeof database === "undefined") return []
                                                var _ = database.recordatoriosVersion
                                                return database.recordatoriosEvento(modelData.id)
                                        }
                                        readonly property color colorNotaBase: root.tema.notasAdhesivas.length > 0
                                        ? root.tema.notasAdhesivas[modelData.id % root.tema.notasAdhesivas.length]
                                        : root.tema.tarjeta
                                        readonly property color colorNota: root.estiloNotasGlass
                                        ? Qt.rgba(0.11, 0.31, 0.56, 0.42)
                                        : colorNotaBase

                                        width: root.columnasTarjetas === 1 ? tarjetas.width : Math.max(100, (tarjetas.width - 12) / 2)
                                        height: contenido.implicitHeight + 24
                                        radius: root.tema.radioNota
                                        // En edición se conserva únicamente una sombra de referencia muy suave.
                                        color: root.edicionCorchoActiva ? Qt.rgba(0, 0, 0, 0.035) : colorNota
                                        rotation: root.tema.corcho ? ((modelData.id * 7) % 5 - 2) * 0.8 : 0
                                        border.color: root.edicionCorchoActiva ? "transparent" : (editing
                                        ? root.tema.aviso
                                        : (expanded
                                        ? root.tema.acento
                                        : (esFijada
                                        ? root.tema.aviso
                                        : (root.estiloNotasGlass ? Qt.rgba(1, 1, 1, 0.34) : root.tema.tarjetaBorde))))
                                        border.width: root.edicionCorchoActiva ? 0 : ((editing || expanded || esFijada) ? 2 : (root.tema.corcho ? 0 : 1))

                                        Behavior on height { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

                                        CapaGlassElemento {
                                            visible: root.estiloNotasGlass && !root.edicionCorchoActiva
                                            radio: parent.radius
                                            activo: tarjeta.expanded || tarjeta.editing || tarjeta.esFijada
                                            colorAcento: tarjeta.esFijada ? root.tema.aviso : root.tema.acento
                                        }

                                        // Sombra en corcho
                                        Rectangle { z: -2; visible: root.tema.corcho && !root.edicionCorchoActiva; x: 3; y: 4; width: parent.width; height: parent.height; radius: parent.radius; color: "#40000000" }
                                        // Chincheta visual en corcho
                                        Rectangle {
                                            z: 5; visible: root.tema.corcho && !root.edicionCorchoActiva; x: parent.width / 2 - 7; y: -6; width: 14; height: 14; radius: 7; color: "#c62828"; border.width: 1; border.color: "#7f1d1d"
                                            Rectangle { x: 3; y: 3; width: 4; height: 4; radius: 2; color: "#ffcdd2" }
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            z: -1
                                            onClicked: if (!tarjeta.editing) root.expandedEventId = tarjeta.expanded ? -1 : modelData.id
                                        }

                                        ColumnLayout {
                                            id: contenido
                                            anchors.fill: parent
                                            anchors.margins: 12
                                            spacing: 7
                                            z: 2

                                            // ENCABEZADO DE LA TARJETA
                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 3

                                                Text { opacity: root.edicionCorchoActiva ? 0 : 1;

                                                    
                                                    Layout.fillWidth: true
                                                    visible: !tarjeta.editing
                                                    text: modelData.titulo || "Sin título"
                                                    font.pixelSize: 15
                                                    font.bold: true
                                                    color: root.tema.texto
                                                    elide: Text.ElideRight
                                                }

                                                Text {
                                                    visible: !tarjeta.editing
                                                    text: root.etiquetaDia(root.diaCreacion(modelData))
                                                    font.pixelSize: 10
                                                    color: root.tema.textoTenue
                                                    horizontalAlignment: Text.AlignRight
                                                    Layout.alignment: Qt.AlignVCenter
                                                }

                                                TextField {
                                                    Layout.fillWidth: true
                                                    visible: tarjeta.editing
                                                    text: tarjeta.editTitulo
                                                    placeholderText: "Título"
                                                    onTextChanged: tarjeta.editTitulo = text
                                                    MenuTextoArea { anchors.fill: parent; editor: parent }
                                                }

                                                BotonIcono {
                                                    visible: tarjeta.editing
                                                    icono: "pin"
                                                    ayuda: tarjeta.esFijada ? "Quitar de Fijas" : "Fijar nota importante"
                                                    tamanoIcono: 14
                                                    implicitWidth: 28
                                                    implicitHeight: 28
                                                    activo: tarjeta.esFijada
                                                    tinte: tarjeta.esFijada ? root.tema.aviso : "transparent"
                                                    onClicked: if (typeof database !== "undefined") database.alternarFijada(modelData.id, !tarjeta.esFijada)
                                                }

                                                BotonIcono {
                                                    visible: tarjeta.editing
                                                    icono: "cerrar"
                                                    ayuda: "Cancelar"
                                                    tamanoIcono: 14
                                                    implicitWidth: 28
                                                    implicitHeight: 28
                                                    onClicked: { tarjeta.editing = false; tarjeta.editError = "" }
                                                }

                                                BotonIcono {
                                                    visible: tarjeta.editing
                                                    icono: "guardar"
                                                    ayuda: "Guardar cambios"
                                                    tamanoIcono: 14
                                                    implicitWidth: 28
                                                    implicitHeight: 28
                                                    tinte: root.tema.acento
                                                    onClicked: {
                                                        var correcto = database.actualizarEvento(
                                                            modelData.id, tarjeta.editTitulo, modelData.fecha || "",
                                                            modelData.hora || "", tarjeta.editNotas, tarjeta.editCategoria
                                                        )
                                                        if (correcto) { tarjeta.editing = false; tarjeta.editError = "" }
                                                        else tarjeta.editError = database.lastError
                                                    }
                                                }
                                            }

                                            // CATEGORÍA
                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 5
                                                visible: !tarjeta.editing && tarjeta.categoria !== ""
                                                Icono { tipo: "etiqueta"; tamano: 12; grosor: 2.2; trazo: root.tema.textoTenue }
                                                Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                                                    text: tarjeta.categoria; font.pixelSize: 11; color: root.tema.textoTenue }
                                                Item { Layout.fillWidth: true }
                                            }

                                            ComboTema {
                                                id: comboEditCategoria
                                                Layout.fillWidth: true
                                                visible: tarjeta.editing
                                                model: ["Sin categoría"].concat(typeof database !== "undefined" ? database.categorias : [])
                                                onActivated: function(indice) { tarjeta.editCategoria = indice > 0 ? comboEditCategoria.model[indice] : "" }
                                            }

                                            Rectangle { Layout.fillWidth: true; height: 1; color: root.estiloGlassLimpiado ? Qt.rgba(1, 1, 1, 0.25) : root.tema.tarjetaBorde }

                                            // CONTENIDO CON ENLACES CLICABLES (Abre navegador o app asociada)
                                            Item {
                                                id: vistaPrevia
                                                Layout.fillWidth: true
                                                visible: !tarjeta.expanded && !tarjeta.editing && String(modelData.notas || "").trim() !== ""
                                                readonly property real limite: Math.ceil(metricasPrevia.lineSpacing * 3) + 1
                                                Layout.preferredHeight: Math.min(textoPrevia.implicitHeight, limite)
                                                clip: true

                                                FontMetrics { id: metricasPrevia; font: textoPrevia.font }

                                                Text { opacity: root.edicionCorchoActiva ? 0 : 1;

                                                    
                                                    id: textoPrevia
                                                    width: parent.width
                                                    text: root.formatearTextoConEnlaces(modelData.notas)
                                                    textFormat: Text.RichText
                                                    font.pixelSize: 12
                                                    color: root.tema.textoSuave
                                                    wrapMode: Text.WordWrap
                                                    onLinkActivated: (link) => Qt.openUrlExternally(link)
                                                    MouseArea {
                                                        anchors.fill: parent
                                                        acceptedButtons: Qt.NoButton
                                                        cursorShape: parent.hoveredLink ? Qt.PointingHandCursor : Qt.ArrowCursor
                                                    }
                                                }

                                                Rectangle {
                                                    visible: textoPrevia.implicitHeight > vistaPrevia.limite
                                                    anchors.right: parent.right
                                                    anchors.bottom: parent.bottom
                                                    width: puntosPrevia.implicitWidth + 8
                                                    height: puntosPrevia.implicitHeight
                                                    color: root.estiloGlassLimpiado ? Qt.rgba(0.11, 0.31, 0.56, 0.85) : tarjeta.colorNota
                                                    radius: 4
                                                    Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                                                        id: puntosPrevia; anchors.centerIn: parent; text: "…"; font.pixelSize: 12; color: root.tema.textoTenue }
                                                }
                                            }

                                            // Texto completo con altura máxima: si es muy largo, la nota no se estira, se hace scroll
                                            Flickable {
                                                id: scrollContenido
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: Math.min(contentHeight, Math.ceil(metricasTexto.lineSpacing * 12) + 2)
                                                visible: tarjeta.expanded && !tarjeta.editing && String(modelData.notas || "").trim() !== ""
                                                contentWidth: width
                                                contentHeight: textoCompleto.implicitHeight
                                                clip: true
                                                boundsBehavior: Flickable.StopAtBounds
                                                interactive: true
                                                ScrollBar.vertical: BarraScroll {}

                                                // Con el puntero encima, la lista de notas queda quieta
                                                HoverHandler {
                                                    id: lecturaHover
                                                    enabled: scrollContenido.visible && scrollContenido.contentHeight > scrollContenido.height + 1
                                                    onHoveredChanged: root.lecturaNotaActiva = hovered
                                                    onEnabledChanged: if (!enabled && root.lecturaNotaActiva && !hovered) root.lecturaNotaActiva = false
                                                }
                                                Component.onDestruction: if (lecturaHover.hovered) root.lecturaNotaActiva = false

                                                // La rueda desplaza solo el texto de esta nota (no la lista completa)
                                                WheelHandler {
                                                    enabled: scrollContenido.contentHeight > scrollContenido.height + 1
                                                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                                                    onWheel: (event) => {
                                                        var maximo = scrollContenido.contentHeight - scrollContenido.height
                                                        scrollContenido.contentY = Math.max(0, Math.min(maximo, scrollContenido.contentY - event.angleDelta.y * 0.5))
                                                        event.accepted = true
                                                    }
                                                }

                                                FontMetrics { id: metricasTexto; font: textoCompleto.font }

                                                Text { opacity: root.edicionCorchoActiva ? 0 : 1;

                                                    
                                                    id: textoCompleto
                                                    width: scrollContenido.width
                                                    text: root.formatearTextoConEnlaces(modelData.notas)
                                                    textFormat: Text.RichText
                                                    font.pixelSize: 13
                                                    color: root.tema.textoSuave
                                                    wrapMode: Text.WordWrap
                                                    onLinkActivated: (link) => Qt.openUrlExternally(link)
                                                    MouseArea {
                                                        anchors.fill: parent
                                                        acceptedButtons: Qt.NoButton
                                                        cursorShape: parent.hoveredLink ? Qt.PointingHandCursor : Qt.ArrowCursor
                                                    }
                                                }
                                            }

                                            // GALERÍA DE IMÁGENES CON ESQUINAS REDONDEADAS
                                            Flow {
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: visible ? implicitHeight : 0
                                                spacing: 8
                                                visible: tarjeta.expanded && !tarjeta.editing && tarjeta.imagenes.length > 0
                                                Repeater {
                                                    model: tarjeta.expanded && !tarjeta.editing ? tarjeta.imagenes : []
                                                    delegate: Rectangle {
                                                        width: 84; height: 84; radius: 10
                                                        color: Qt.alpha(root.tema.texto, 0.10)
                                                        border.width: 1
                                                        border.color: Qt.rgba(1, 1, 1, 0.25)
                                                        clip: true
                                                        Image {
                                                            anchors.fill: parent
                                                            anchors.margins: 3
                                                            source: modelData.url
                                                            sourceSize: Qt.size(168, 168)
                                                            autoTransform: true
                                                            fillMode: Image.PreserveAspectCrop
                                                            asynchronous: true
                                                        }
                                                        MouseArea {
                                                            anchors.fill: parent
                                                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: (mouse) => {
                                                                if (mouse.button === Qt.RightButton) {
                                                                    if (typeof database !== "undefined") database.copiarImagenAlPortapapeles(modelData.url)
                                                                } else {
                                                                    root.imagenAmpliada = modelData.url
                                                                    visorImagen.open()
                                                                }
                                                            }
                                                        }
                                                        InsigniaCerrar {
                                                            anchors.right: parent.right; anchors.top: parent.top; anchors.margins: 4
                                                            onClicked: {
                                                                root.eventIdPendienteImagen = tarjeta.eventoId; root.errorImagen = ""
                                                                dialogoBorrarImagen.imagenId = modelData.id; dialogoBorrarImagen.open()
                                                            }
                                                        }
                                                    }
                                                }
                                            }

                                            ColumnLayout {
                                                Layout.fillWidth: true; spacing: 4
                                                visible: !tarjeta.editing && tarjeta.mostrarRecordatorios && tarjeta.recordatorios.length > 0
                                                Repeater {
                                                    model: tarjeta.recordatorios
                                                    delegate: RowLayout {
                                                        Layout.fillWidth: true; spacing: 6
                                                        Icono { tipo: "campana"; tamano: 13; grosor: 2.2; trazo: root.tema.aviso }
                                                        Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                                                            
                                                            Layout.fillWidth: true
                                                            text: modelData.texto + " · " + modelData.repeticionTexto
                                                            color: root.tema.aviso
                                                            font.pixelSize: 11
                                                            elide: Text.ElideRight
                                                        }
                                                        BotonIcono {
                                                            icono: "cerrar"
                                                            ayuda: "Quitar recordatorio"
                                                            tamanoIcono: 11; implicitWidth: 22; implicitHeight: 22
                                                            onClicked: database.eliminarRecordatorio(modelData.id)
                                                        }
                                                    }
                                                }
                                            }

                                            Text { opacity: root.edicionCorchoActiva ? 0 : 1;

                                                Layout.fillWidth: true; visible: tarjeta.expanded && !tarjeta.editing && root.eventIdPendienteImagen === modelData.id && root.errorImagen !== ""; text: root.errorImagen; color: root.tema.peligro; font.pixelSize: 11; wrapMode: Text.WordWrap }

                                            // Editor con desplazamiento: si el texto es más largo que el área, se puede hacer scroll
                                            ScrollView {
                                                id: scrollEdicion
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: 105
                                                visible: tarjeta.editing
                                                clip: true
                                                ScrollBar.vertical: BarraScroll {}
                                                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                                                HoverHandler {
                                                    id: editorHover
                                                    enabled: scrollEdicion.visible
                                                    onHoveredChanged: root.lecturaNotaActiva = hovered
                                                    onEnabledChanged: if (!enabled && root.lecturaNotaActiva && !hovered) root.lecturaNotaActiva = false
                                                }
                                                WheelHandler {
                                                    enabled: scrollEdicion.visible
                                                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                                                    onWheel: (event) => {
                                                        var flick = scrollEdicion.contentItem
                                                        if (flick) {
                                                            flick.contentY = Math.max(0, Math.min(flick.contentHeight - flick.height, flick.contentY - event.angleDelta.y * 0.5))
                                                            event.accepted = true
                                                        }
                                                    }
                                                }
                                                Component.onDestruction: if (editorHover.hovered) root.lecturaNotaActiva = false
                                                function seguirCursorEdicion() {
                                                    var flick = scrollEdicion.contentItem
                                                    if (!flick) return
                                                        var rect = areaEditNotas.cursorRectangle
                                                        var fondoVisible = flick.contentY + flick.height
                                                        if (rect.y + rect.height > fondoVisible) {
                                                            flick.contentY = Math.max(0, Math.min(flick.contentHeight - flick.height, rect.y + rect.height - flick.height))
                                                        } else if (rect.y < flick.contentY) {
                                                            flick.contentY = Math.max(0, rect.y)
                                                        }
                                                }
                                                TextArea {
                                                    id: areaEditNotas
                                                    text: tarjeta.editNotas
                                                    placeholderText: "Contenido y notas..."
                                                    wrapMode: TextEdit.Wrap
                                                    selectByMouse: true
                                                    onTextChanged: {
                                                        tarjeta.editNotas = text
                                                        scrollEdicion.seguirCursorEdicion()
                                                    }
                                                    onCursorRectangleChanged: scrollEdicion.seguirCursorEdicion()
                                                    MenuTextoArea {
                                                        anchors.fill: parent
                                                        editor: areaEditNotas
                                                    }
                                                }
                                            }
                                            Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                                                Layout.fillWidth: true; visible: tarjeta.editing && tarjeta.editError !== ""; text: tarjeta.editError; color: root.tema.peligro; font.pixelSize: 11; wrapMode: Text.WordWrap }

                                            RowLayout {
                                                Layout.fillWidth: true; spacing: 4
                                                BotonIcono {
                                                    visible: tarjeta.editing
                                                    icono: "imagen"; ayuda: "Añadir imagen"
                                                    onClicked: { root.errorImagen = ""; root.abrirSelectorImagen(true, modelData.id) }
                                                }
                                                BotonIcono {
                                                    visible: tarjeta.editing
                                                    icono: "pegar"; ayuda: "Pegar imagen del portapapeles"
                                                    onClicked: {
                                                        root.eventIdPendienteImagen = modelData.id; root.errorImagen = ""
                                                        if (!database.pegarImagenDesdePortapapeles(modelData.id)) root.errorImagen = database.lastError
                                                    }
                                                }
                                                Item { Layout.fillWidth: true; visible: !tarjeta.editing }
                                                BotonIcono {
                                                    visible: !tarjeta.editing && tarjeta.recordatorios.length > 0
                                                    icono: "campana"
                                                    ayuda: tarjeta.mostrarRecordatorios ? "Ocultar recordatorios programados" : "Ver recordatorios programados (" + tarjeta.recordatorios.length + ")"
                                                    tamanoIcono: 13
                                                    implicitWidth: 24
                                                    implicitHeight: 24
                                                    activo: tarjeta.mostrarRecordatorios
                                                    tinte: root.tema.aviso
                                                    onClicked: tarjeta.mostrarRecordatorios = !tarjeta.mostrarRecordatorios
                                                }

                                                // Acciones de la nota, abajo a la derecha
                                                BotonIcono {
                                                    visible: !tarjeta.editing
                                                    icono: "pin"
                                                    ayuda: tarjeta.esFijada ? "Quitar de Fijas" : "Fijar nota importante"
                                                    tamanoIcono: 14
                                                    implicitWidth: 28
                                                    implicitHeight: 28
                                                    activo: tarjeta.esFijada
                                                    tinte: tarjeta.esFijada ? root.tema.aviso : "transparent"
                                                    onClicked: if (typeof database !== "undefined") database.alternarFijada(modelData.id, !tarjeta.esFijada)
                                                }

                                                BotonIcono {
                                                    visible: !tarjeta.editing
                                                    icono: "copiar"
                                                    ayuda: "Copiar texto de la nota"
                                                    tamanoIcono: 14
                                                    implicitWidth: 28
                                                    implicitHeight: 28
                                                    onClicked: {
                                                        if (typeof database !== "undefined") {
                                                            var fullText = modelData.titulo + (modelData.notas ? "\n\n" + modelData.notas : "")
                                                            database.copiarTextoAlPortapapeles(fullText)
                                                        }
                                                    }
                                                }

                                                BotonIcono {
                                                    visible: !tarjeta.editing
                                                    icono: "campana"
                                                    ayuda: "Crear recordatorio"
                                                    tamanoIcono: 14
                                                    implicitWidth: 28
                                                    implicitHeight: 28
                                                    tinte: tarjeta.recordatorios.length > 0 ? root.tema.aviso : "transparent"
                                                    activo: tarjeta.recordatorios.length > 0
                                                    onClicked: dialogoRecordatorio.abrirPara(modelData.id, modelData.titulo || "Sin título")
                                                }

                                                BotonIcono {
                                                    visible: !tarjeta.editing
                                                    icono: "editar"
                                                    ayuda: "Editar nota"
                                                    tamanoIcono: 14
                                                    implicitWidth: 28
                                                    implicitHeight: 28
                                                    onClicked: {
                                                        tarjeta.editTitulo = modelData.titulo || ""
                                                        tarjeta.editNotas = modelData.notas || ""
                                                        tarjeta.editError = ""
                                                        var lista = typeof database !== "undefined" ? database.categorias : []
                                                        var posicion = lista.indexOf(tarjeta.categoria)
                                                        tarjeta.editCategoria = posicion >= 0 ? tarjeta.categoria : ""
                                                        comboEditCategoria.currentIndex = posicion >= 0 ? posicion + 1 : 0
                                                        root.expandedEventId = modelData.id
                                                        tarjeta.editing = true
                                                    }
                                                }

                                                BotonIcono {
                                                    visible: !tarjeta.editing
                                                    icono: "papelera"
                                                    ayuda: "Eliminar nota"
                                                    tamanoIcono: 14
                                                    implicitWidth: 28
                                                    implicitHeight: 28
                                                    tinte: root.tema.peligro
                                                    onClicked: dialogoBorrarNota.abrirPara(modelData.id, database.imagenesEvento(modelData.id).length > 0)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                        }   // Column de la página
                        }   // Component
                        }   // Item de la página
                    }       // Repeater de páginas

                    Item {
                        width: columnaNotas.width
                        visible: typeof database !== "undefined" && database.hayMas
                            && root.errorPaginacion === ""
                        height: visible ? 30 : 0
                        Text { opacity: root.edicionCorchoActiva ? 0 : 1;
                            
                            anchors.centerIn: parent
                            text: root.cargaPaginacionEnCurso
                                ? "Cargando más notas…"
                                : "Desplázate para cargar más notas"
                            font.pixelSize: 11
                            color: root.tema.textoPanelTenue
                        }
                    }

                    Text {
                        width: columnaNotas.width
                        visible: root.errorPaginacion !== ""
                        text: "No se pudieron cargar más notas: " + root.errorPaginacion
                        color: root.tema.peligro
                        font.pixelSize: 11
                        wrapMode: Text.WordWrap
                        horizontalAlignment: Text.AlignHCenter
                    }

                    Text {
                        width: columnaNotas.width
                        visible: typeof database !== "undefined"
                            && database.totalEventos > 0 && !database.hayMas
                        text: "Fin de las notas · " + database.cargados + " notas cargadas"
                        color: root.tema.textoPanelTenue
                        font.pixelSize: 11
                        horizontalAlignment: Text.AlignHCenter
                    }

                    Text { opacity: root.edicionCorchoActiva ? 0 : 1;

                        
                        width: columnaNotas.width
                        visible: typeof database !== "undefined" && database.totalEventos === 0 && !root.creandoNota
                        text: buscarField.text.trim() === "" && root.fechaFiltro === "" && root.categoriaFiltro === ""
                        ? "Todavía no hay notas. Pulsa + para crear una."
                        : "No se encontraron notas."
                        color: root.tema.textoPanelTenue
                        font.pixelSize: 13
                        horizontalAlignment: Text.AlignHCenter
                    }
                }
            }
        }

        // Controles del modo compacto: permanecen a la izquierda y alineados con el crédito.
        RowLayout {
            visible: root.modoCompacto
            z: 30
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            anchors.leftMargin: 14
            anchors.bottomMargin: 12
            spacing: 4

            BotonIcono {
                icono: "minimizar"
                realce: root.estiloGlassLimpiado && Qt.platform.os === "windows"
                ayuda: Qt.platform.os === "windows" ? "Minimizar" : "Minimizar a la bandeja del sistema"
                tamanoIcono: 18
                implicitWidth: 36
                implicitHeight: 36
                onClicked: Qt.platform.os === "windows" ? root.showMinimized() : root.hide()
            }

            BotonIcono {
                icono: "cerrar"
                realce: root.estiloGlassLimpiado && Qt.platform.os === "windows"
                ayuda: "Cerrar agenda"
                tinte: root.tema.peligro
                tamanoIcono: 18
                implicitWidth: 36
                implicitHeight: 36
                onClicked: Qt.quit()
            }
        }

        // El marco de corcho se pinta al final para quedar por encima de stickers e imágenes.
        // No intercepta clics: solo garantiza que el borde visual nunca quede tapado.
        Rectangle {
            anchors.fill: parent
            z: 100000
            color: "transparent"
            radius: panelPrincipal.radius
            border.width: root.tema.corcho ? Math.max(5, root.tema.grosorMarco) : 0
            border.color: root.tema.corcho ? root.tema.marco : "transparent"
        }


    }
}

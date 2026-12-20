import QtQuick

// Fondo de cristal estilo Aero: imagen del tema, velo azul y filo brillante.
// Si el módulo de efectos no está disponible, se muestra la imagen sin difuminar.
Item {
    id: capa

    property url fuente: ""
    property real opacidadImagen: 1.0
    property real desenfoque: 0.10
    property real radio: 14
    property color tinte: "#163d63"
    property color brillo: "#d9f1ff"
    property bool cristal: true

    Image {
        id: imagenBase
        anchors.fill: parent
        source: capa.fuente
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        smooth: true
        mipmap: true
        opacity: capa.opacidadImagen
        visible: efecto.status !== Loader.Ready
    }

    Loader {
        id: efecto
        anchors.fill: parent
        active: imagenBase.status === Image.Ready
        sourceComponent: componenteEfecto
    }

    Component {
        id: componenteEfecto
        FondoAeroEfecto {
            anchors.fill: parent
            fuente: capa.fuente
            opacidadImagen: capa.opacidadImagen
            desenfoque: capa.desenfoque
            radio: capa.radio
        }
    }

    // Velo azul: mantiene el texto legible sobre cualquier imagen
    Rectangle {
        anchors.fill: parent
        radius: capa.radio
        visible: capa.cristal
        gradient: Gradient {
            GradientStop { position: 0.00; color: Qt.rgba(capa.brillo.r, capa.brillo.g, capa.brillo.b, 0.20) }
            GradientStop { position: 0.10; color: Qt.rgba(capa.tinte.r, capa.tinte.g, capa.tinte.b, 0.46) }
            GradientStop { position: 0.50; color: Qt.rgba(capa.tinte.r, capa.tinte.g, capa.tinte.b, 0.38) }
            GradientStop { position: 1.00; color: Qt.rgba(capa.tinte.r, capa.tinte.g, capa.tinte.b, 0.84) }
        }
    }

    // Filo superior de cristal
    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        anchors.topMargin: 1
        height: 1
        visible: capa.cristal
        color: Qt.rgba(1, 1, 1, 0.55)
    }
}

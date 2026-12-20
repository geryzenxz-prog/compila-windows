import QtQuick
import QtQuick.Effects

// Imagen del tema con esquinas redondeadas y un difuminado suave de cristal.
Item {
    id: raiz

    property url fuente: ""
    property real opacidadImagen: 1.0
    property real desenfoque: 0.10
    property real radio: 14

    // Se captura el recorte ya centrado: usar la Image directamente como
    // fuente del efecto ignora fillMode y deforma la imagen.
    Item {
        id: origen
        anchors.fill: parent
        visible: false
        layer.enabled: true
        layer.smooth: true

        Image {
            anchors.fill: parent
            source: raiz.fuente
            fillMode: Image.PreserveAspectCrop
            horizontalAlignment: Image.AlignHCenter
            verticalAlignment: Image.AlignVCenter
            clip: true
            asynchronous: true
            smooth: true
            mipmap: true
        }
    }

    Item {
        id: mascara
        anchors.fill: parent
        visible: false
        layer.enabled: true
        Rectangle {
            anchors.fill: parent
            radius: raiz.radio
            color: "white"
            antialiasing: true
        }
    }

    MultiEffect {
        anchors.fill: parent
        source: origen
        opacity: raiz.opacidadImagen
        blurEnabled: raiz.desenfoque > 0.01
        blur: Math.max(0.01, raiz.desenfoque)
        blurMax: 32
        maskEnabled: true
        maskSource: mascara
    }
}

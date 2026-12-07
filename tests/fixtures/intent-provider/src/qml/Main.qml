import QtQuick

// Test fixture: tests/intents.mjs sets the answers through `backend` and reads what was delivered.
Rectangle {
    id: root
    objectName: "provider.root"
    color: "white"

    readonly property var backend: logos.module("bitcoin_intent_provider")
    property bool ready: false

    Connections {
        target: logos
        function onViewModuleReadyChanged(moduleName, isReady) {
            if (moduleName === "bitcoin_intent_provider") root.ready = isReady && root.backend !== null
        }
    }
    Component.onCompleted: root.ready = root.backend !== null && logos.isViewModuleReady("bitcoin_intent_provider")

    Text {
        objectName: "provider.delivered"
        anchors.fill: parent
        anchors.margins: 16
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
        text: root.ready ? "Delivered: " + root.backend.deliveredJson : "Backend: connecting"
    }
}

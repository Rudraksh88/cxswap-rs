// Renders CodexLogo at panel sizes on dark and light, saves a PNG, quits.
//   qml LogoHarness.qml -- --out=O
import QtQuick
import QtQuick.Window
import "../com.rudraksh.cxswap/contents/ui"

Window {
    id: win
    width: 260; height: 120
    visible: true
    color: "#202124"
    function arg(name, fallback) {
        for (const a of Qt.application.arguments)
            if (a.startsWith("--" + name + "=")) return a.slice(name.length + 3)
        return fallback
    }
    Column {
        Repeater {
            model: [["#202124", "#f2f2f2"], ["#f4f1ec", "#1e1b17"]]
            Rectangle {
                id: band
                required property var modelData
                readonly property color ink: modelData[1]
                width: 260; height: 60
                color: modelData[0]
                Row {
                    anchors.centerIn: parent
                    spacing: 18
                    Repeater {
                        model: [16, 22, 30, 44]
                        CodexLogo {
                            required property int modelData
                            width: modelData; height: modelData
                            color: band.ink
                            animated: false
                            Rectangle { anchors.fill: parent; color: "transparent"; border.color: "#40ff0000"; border.width: 0.5 }
                        }
                    }
                }
            }
        }
    }
    Timer {
        interval: 600; running: true
        onTriggered: win.contentItem.grabToImage(r => { r.saveToFile(win.arg("out", "/tmp/logo.png")); Qt.quit() })
    }
}

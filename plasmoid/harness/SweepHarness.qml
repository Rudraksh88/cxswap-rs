// Renders BlossomLogo frames in a grid, saves a PNG, quits.
//   qml SweepHarness.qml -- --out=O [--size=96] [--rot=60] [--reach=8] [--spin=1] [--cloud=0.25]
// Row 1: the shutter opening (open 0 .. 1). Row 2: the face flooding in,
// the bot looking ahead / left / right / up / down, wondering (squint and
// tilt), blinking, ^^, and the mark drifted 20°.
import QtQuick
import QtQuick.Window
import "../com.rudraksh.cxswap/contents/ui"

Window {
    id: win
    function arg(name, fallback) {
        for (const a of Qt.application.arguments)
            if (a.startsWith("--" + name + "=")) return a.slice(name.length + 3)
        return fallback
    }
    readonly property int cell: Number(arg("size", "96"))
    readonly property var opens: [0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1]
    // [fill, lid, gazeX, gazeY, roll, happy, spin]   (open = 1)
    readonly property var poses: [[0.5, 0, 0, 0, 0, 0, 0], [1.03, 1, 0, 0, 0, 0, 0], [1.03, 1, -1, 0.05, 0, 0, 0], [1.03, 1, 1, 0.05, 0, 0, 0],
                                  [1.03, 1, 0.75, -0.5, 0, 0, 0], [1.03, 0.62, -0.55, -0.75, -7, 0, 0], [1.03, 1, 0.6, 0.45, 0, 0, 0],
                                  [1.03, 0.05, 0, 0, 0, 0, 0], [1.03, 1, 0, 0, 0, 1, 0], [1.03, 1, 0, 0, 0, 0, 20]]
    width: cell * opens.length + 20
    height: cell * 2 + 30
    visible: true
    color: "#1b1c20"
    component Logo: BlossomLogo {
        width: win.cell; height: win.cell
        manual: true
        color: "#f2f2f2"
        rotMax: Number(win.arg("rot", "60"))
        reach: Number(win.arg("reach", "8"))
        slotSpin: Number(win.arg("spin", "1"))
        cloudFrom: Number(win.arg("cloud", "0.25"))
    }
    Column {
        x: 10; y: 10; spacing: 10
        Row {
            Repeater {
                model: win.opens
                Logo { required property real modelData; open: modelData }
            }
        }
        Row {
            Repeater {
                model: win.poses
                Logo {
                    required property var modelData
                    open: 1; fill: modelData[0]; eyesOn: modelData[1] > 0; lid: modelData[1]
                    gazeX: modelData[2]; gazeY: modelData[3]; roll: modelData[4]
                    happy: modelData[5] > 0; arcOpen: 1; spin: modelData[6]
                }
            }
        }
    }
    Timer {
        interval: 900; running: true
        onTriggered: win.contentItem.grabToImage(r => { r.saveToFile(win.arg("out", "/tmp/sweep.png")); Qt.quit() })
    }
}

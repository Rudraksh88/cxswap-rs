// README media: one or more BlossomLogos side by side, each run once with
// its own outcome, recorded to PNG frames named f<NNNN>_<ms>.png (<ms> is
// the time since launch, so a GIF can keep real timing). Quits when done.
//   qml HeroHarness.qml -- --dir=D [--outcomes=changed,same,error] [--captions=A|B|C]
//     [--size=180] [--gap=56] [--pad=40] [--bg=#16171b] [--fg=#f2f2f2] [--muted=#8b8d94]
//     [--on=600] [--off=1600] [--mode=fetch|switch] [--playful] [--ms=5200] [--dt=33]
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
    readonly property var outcomes: arg("outcomes", "changed").split(",")
    readonly property var captions: arg("captions", "") === "" ? [] : arg("captions", "").split("|")
    readonly property int size: Number(arg("size", "180"))
    readonly property int gap: Number(arg("gap", "56"))
    readonly property int pad: Number(arg("pad", "40"))
    readonly property int captionH: captions.length ? 44 : 0
    width: pad * 2 + outcomes.length * size + (outcomes.length - 1) * gap
    height: pad * 2 + size + captionH
    visible: true
    color: arg("bg", "#16171b")
    // grabToImage leaves out the window's clear colour; paint it as an item
    Rectangle { anchors.fill: parent; color: win.color }

    Row {
        x: win.pad; y: win.pad
        spacing: win.gap
        Repeater {
            id: logos
            model: win.outcomes
            Column {
                required property string modelData
                required property int index
                property alias logo: logo
                spacing: 14
                BlossomLogo {
                    id: logo
                    width: win.size; height: win.size
                    color: win.arg("fg", "#f2f2f2")
                    outcome: parent.modelData
                    playful: Qt.application.arguments.indexOf("--playful") >= 0
                }
                Text {
                    visible: win.captions.length > 0
                    width: win.size
                    horizontalAlignment: Text.AlignHCenter
                    text: win.captions[parent.index] || ""
                    color: win.arg("muted", "#8b8d94")
                    font.pixelSize: 15
                    font.family: "Inter"
                }
            }
        }
    }

    function work(on) {
        const p = arg("mode", "fetch") === "switch" ? "spinning" : "breathing"
        for (let i = 0; i < logos.count; i++) logos.itemAt(i).logo[p] = on
    }
    readonly property double t0: Date.now()
    property int frame: 0
    Timer { interval: Number(win.arg("on", "600")); running: true; onTriggered: win.work(true) }
    Timer { interval: Number(win.arg("off", "1600")); running: true; onTriggered: win.work(false) }
    Timer {
        interval: Number(win.arg("dt", "33")); running: true; repeat: true
        onTriggered: {
            const ms = Date.now() - win.t0
            if (ms > Number(win.arg("ms", "5200"))) { Qt.quit(); return }
            const name = "/f" + String(win.frame++).padStart(4, "0") + "_" + ms + ".png"
            win.contentItem.grabToImage(r => r.saveToFile(win.arg("dir", "/tmp") + name))
        }
    }
}

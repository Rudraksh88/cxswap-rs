// Records BlossomLogo's real animations to numbered PNG frames, then quits.
//   qml AnimHarness.qml -- --dir=D [--frames=130] [--dt=40] [--fetch-on=400] [--fetch-off=1400] [--outcome=changed]
//     [--mode=fetch|switch]   (switch drives `spinning` instead of `breathing`)
//     [--playful]             (the full show every time)
// Logs "run start/end <ms>" for the big logo, from launch.
//     [--rot=60] [--spin=1] [--cloud=0.25] [--reach=8]
// Left: 160 px. Middle: panel size (22 px) blown up 4x, nearest. Right: 22 px as is.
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
    width: 400; height: 200
    visible: true
    color: "#1b1c20"
    component Logo: BlossomLogo {
        color: "#f2f2f2"
        rotMax: Number(win.arg("rot", "60"))
        slotSpin: Number(win.arg("spin", "1"))
        cloudFrom: Number(win.arg("cloud", "0.25"))
        reach: Number(win.arg("reach", "8"))
        outcome: win.arg("outcome", "changed")
        playful: Qt.application.arguments.indexOf("--playful") >= 0
    }
    readonly property double t0: Date.now()
    Logo {
        id: big; x: 20; y: 20; width: 160; height: 160
        onBusyChanged: console.log("run", busy ? "start" : "end", Date.now() - win.t0)
    }
    Logo { id: small; x: 330; y: 89; width: 22; height: 22 }
    ShaderEffectSource {
        x: 200; y: 56; width: 88; height: 88
        sourceItem: small
        sourceRect: Qt.rect(0, 0, 22, 22)
        smooth: false
    }
    function work(on) {
        const p = win.arg("mode", "fetch") === "switch" ? "spinning" : "breathing"
        big[p] = on; small[p] = on
    }
    property int frame: 0
    readonly property int frames: Number(arg("frames", "130"))
    Timer {
        interval: Number(win.arg("fetch-on", "400")); running: true
        onTriggered: win.work(true)
    }
    Timer {
        interval: Number(win.arg("fetch-off", "1400")); running: true
        onTriggered: win.work(false)
    }
    Timer {
        interval: Number(win.arg("dt", "40")); running: true; repeat: true
        onTriggered: {
            const n = win.frame++
            if (n >= win.frames) { Qt.quit(); return }
            win.contentItem.grabToImage(r => r.saveToFile(win.arg("dir", "/tmp") + "/f" + String(n).padStart(4, "0") + ".png"))
        }
    }
}

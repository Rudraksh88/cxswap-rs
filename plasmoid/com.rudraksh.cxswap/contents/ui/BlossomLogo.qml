import QtQuick
import QtQuick.Shapes
import "blossom_paths.js" as P

// The OpenAI Blossom that opens like a camera iris into a little bot.
//
// The Blossom's outline is also the ChatGPT Dots outline (tools/logo_paths.py
// puts both in one 24-unit frame). The Blossom is that silhouette with holes
// cut in it: the centre hexagon (the aperture) and six slots between the
// blades. Opening (`open` 0 -> 1):
//   - the aperture grows (apothem 2.5 -> `reach`) and turns `rotMax`, and the
//     blades turn with it, so the pinwheel spins open;
//   - late in the opening a second aperture in the ring's own shape grows
//     from the centre and clears what is left of the blades at the lobes;
//   - holes only cut inside the ring's inner contour, so the rim stays.
// Then the face floods in solid from the centre (`fill`), the eyes open as
// cut-outs, and the whole mark drifts round (`spin`) while the bot looks
// about. Closing: a happy ^^, the eyes shut, the face drains, and the
// shutter closes back into the Blossom, the drift easing on to the next 60°
// (the Blossom is 6-fold symmetric, so it lands where it started).
// shaders/blossom.frag composites the masks.
//
// The eyes are two level pills on an unturning face: `gazeX` / `gazeY` dart
// them about (the far eye narrows on a side glance), `lid` blinks and
// squints, `roll` tips the face for a moment while wondering, `happy` swaps
// them for ^^ arcs.
//
// Same API as the cswap widget's AnimatedLogo, plus `outcome` and `playful`:
//   breathing / spinning: start the bot (after `startDelay`); it looks
//       around (breathing) or scans side to side (spinning) while either
//       holds, for at least one glance. Once started it plays to the end.
//   outcome: "changed" / "same" / "error", read when the work ends; picks
//       the goodbye (^^, a plain blink, a droopy look down)
//   playful: the full show every time, however quick the work: no start
//       delay, a 3-5 glance look with a wonder and a blink, holds never cut
//       short, and ^^ unless it went wrong
//   pulse(): a blink while the bot is out
//   animated: false keeps the still Blossom
//   manual: true leaves every animated property to the caller (design harness)
Item {
    id: logo
    property color color: "white"
    property bool breathing: false
    property bool spinning: false
    property bool animated: true
    property bool manual: false
    readonly property bool active: animated && !manual && (breathing || spinning)

    // ---- shutter ----------------------------------------------------------------
    property real open: 0           // 0 = Blossom, 1 = open iris (the ring)
    property real rotMax: 60        // degrees the aperture turns while opening
    property real reach: 8          // aperture apothem when open, units
    property real slotSpin: 1       // share of that turn the blades take
    property real cloudFrom: 0.25   // when the ring-shaped aperture starts to grow (open)
    property real clipSlack: 0.16   // the inner contour starts this much larger, so it cuts nothing at rest
    property real spin: 0           // the whole mark's drift while the bot is out, degrees
    property int driftMs: 26000     // one drift turn

    // ---- bot ------------------------------------------------------------------------
    property real fill: 0           // the face, 0 .. 1 (grown from the centre)
    property real fillOpacity: 1
    property bool eyesOn: false
    property real lid: 0            // 1 open .. 0 shut
    property real gazeX: 0          // -1 left .. 1 right
    property real gazeY: 0          // -1 up .. 1 down
    property real roll: 0           // face tilt, degrees (only ever for a moment)
    property bool happy: false      // ^^ instead of the pills
    property real arcOpen: 0        // the ^^ arcs' height, 0 .. 1
    property real bloom: 1          // whole-mark scale, for the closing snap
    // a round hole through the mark (a status badge sits in it), in this
    // item's pixels; cutR 0 = none
    property real cutX: 0
    property real cutY: 0
    property real cutR: 0

    // eyes, units: face centre, pill size, spacing; bigger at panel sizes
    readonly property real eyeScale: width < 40 ? 1.15 : 1
    readonly property real faceX: 12
    readonly property real faceY: 11.3
    readonly property real eyeW: 2.2 * eyeScale
    readonly property real eyeH: 3.4 * eyeScale
    readonly property real eyeGap: 3.1
    readonly property real arcStroke: (width < 40 ? 1.15 : 0.85)

    implicitWidth: 24
    implicitHeight: 24

    readonly property real u: Math.min(width, height) / P.data.box
    readonly property real cx: P.data.center[0] * u
    readonly property real cy: P.data.center[1] * u
    readonly property real spinRad: spin * Math.PI / 180
    readonly property real theta: rotMax * open * Math.PI / 180
    readonly property real aperture: P.data.apothem + (reach - P.data.apothem) * open
    readonly property real clipScale: {
        const x = Math.max(0, Math.min(1, open / 0.3))
        return 1 + clipSlack * (1 - x * x * (3 - 2 * x))
    }
    readonly property real cloud: {
        const x = Math.max(0, Math.min(1, (open - cloudFrom) / (1 - cloudFrom)))
        return x * x * (3 - 2 * x)
    }

    function mat(a00, a01, a10, a11, b0, b1) {
        return Qt.matrix4x4(a00, a01, 0, b0, a10, a11, 0, b1, 0, 0, 1, 0, 0, 0, 0, 1)
    }
    // p' = c + kR(t)(p - c)
    function about(k, t) {
        const c = Math.cos(t) * k, s = Math.sin(t) * k
        return mat(c, -s, s, c, cx - (c * cx - s * cy), cy - (s * cx + c * cy))
    }
    readonly property matrix4x4 silMatrix: about(1, spinRad)
    readonly property matrix4x4 hexMatrix: about(aperture / P.data.apothem, theta + spinRad)
    readonly property matrix4x4 slotMatrix: about(1, theta * slotSpin + spinRad)
    readonly property matrix4x4 clipMatrix: about(clipScale, spinRad)
    readonly property matrix4x4 cloudMatrix: about(cloud, spinRad)
    readonly property matrix4x4 fillMatrix: about(fill, spinRad)

    // One eye (side -1 left, 1 right) as a pill, in units: {x, y, w, h}.
    // A side glance moves both, draws them a little closer and narrows the
    // eye on the far side, as on a round head.
    function eyeBox(side) {
        const a = Math.abs(gazeX)
        const far = side * gazeX > 0
        const w = eyeW * (far ? 1 - 0.24 * a : 1 + 0.04 * a)
        const h = eyeH * (far ? 1 - 0.06 * a : 1) * Math.max(lid, 0.1)
        const ex = faceX + side * eyeGap * (1 - 0.1 * a) + gazeX * 2.2
        const ey = faceY + gazeY * 1.5
        return { x: ex - w / 2, y: ey - h / 2, w: w, h: h, cx: ex, cy: ey }
    }

    // ---- drawing ------------------------------------------------------------------
    component Fill: Shape {
        property string d
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            fillColor: "white"
            strokeWidth: -1
            scale: Qt.size(logo.u, logo.u)
            PathSvg { path: d }
        }
    }
    component Mask: ShaderEffectSource {
        hideSource: true
        smooth: true
        visible: false
        textureSize: frame.tex
    }

    Item {
        id: frame
        x: (logo.width - width) / 2
        y: (logo.height - height) / 2
        width: P.data.box * logo.u
        height: width
        scale: logo.bloom
        readonly property size tex: Qt.size(Math.ceil(width * 3), Math.ceil(height * 3))

        Item {
            id: silSrc
            anchors.fill: parent
            Fill {
                d: P.data.silhouette
                transform: Matrix4x4 { matrix: logo.silMatrix }
            }
        }
        Item {
            id: innerSrc
            anchors.fill: parent
            Fill {
                d: P.data.inner
                transform: Matrix4x4 { matrix: logo.clipMatrix }
            }
        }
        Item {
            id: holesSrc
            anchors.fill: parent
            Fill {
                d: P.data.hexagon
                transform: Matrix4x4 { matrix: logo.hexMatrix }
            }
            Fill {
                d: P.data.inner
                visible: logo.cloud > 0
                transform: Matrix4x4 { matrix: logo.cloudMatrix }
            }
            Repeater {
                model: P.data.slots
                Fill {
                    required property var modelData
                    d: modelData.path
                    transform: Matrix4x4 { matrix: logo.slotMatrix }
                }
            }
        }
        Item {
            id: fillSrc
            anchors.fill: parent
            Fill {
                d: P.data.inner
                visible: logo.fill > 0
                transform: Matrix4x4 { matrix: logo.fillMatrix }
            }
        }
        // the eyes stay level while the mark drifts
        Item {
            id: eyesSrc
            anchors.fill: parent
            Item {
                anchors.fill: parent
                visible: logo.eyesOn
                transform: Rotation { origin.x: logo.faceX * logo.u; origin.y: logo.faceY * logo.u; angle: logo.roll }
                Repeater {
                    model: [-1, 1]
                    Rectangle {
                        required property real modelData
                        readonly property var b: logo.eyeBox(modelData)
                        visible: !logo.happy
                        x: b.x * logo.u; y: b.y * logo.u
                        width: b.w * logo.u; height: b.h * logo.u
                        radius: Math.min(width, height) / 2
                        antialiasing: true
                        color: "white"
                    }
                }
                // ^^: an arch over each eye's place, squashed by arcOpen
                Repeater {
                    model: [-1, 1]
                    Shape {
                        required property real modelData
                        readonly property real ex: logo.faceX + modelData * logo.eyeGap
                        readonly property real ey: logo.faceY + 0.2
                        anchors.fill: parent
                        visible: logo.happy
                        preferredRendererType: Shape.CurveRenderer
                        transform: Scale { origin.x: ex * logo.u; origin.y: ey * logo.u; yScale: Math.max(0.05, logo.arcOpen) }
                        ShapePath {
                            fillColor: "transparent"
                            strokeColor: "white"
                            strokeWidth: logo.arcStroke * logo.eyeScale * logo.u
                            capStyle: ShapePath.RoundCap
                            scale: Qt.size(logo.u, logo.u)
                            PathSvg {
                                path: {
                                    const w = 1.25 * logo.eyeScale, h = 1.3 * logo.eyeScale
                                    const x0 = ex - w, x1 = ex + w, y0 = ey + h * 0.45, yt = ey - h
                                    return "M" + x0 + " " + y0 + "C" + (ex - w * 0.75) + " " + yt + " " + (ex + w * 0.75) + " " + yt + " " + x1 + " " + y0
                                }
                            }
                        }
                    }
                }
            }
        }
        Mask { id: silTex; sourceItem: silSrc }
        Mask { id: innerTex; sourceItem: innerSrc }
        Mask { id: holesTex; sourceItem: holesSrc }
        Mask { id: fillTex; sourceItem: fillSrc }
        Mask { id: eyesTex; sourceItem: eyesSrc }
        ShaderEffect {
            anchors.fill: parent
            property var sil: silTex
            property var inner: innerTex
            property var holes: holesTex
            property var fillMask: fillTex
            property var eyes: eyesTex
            property color tint: logo.color
            property real fillOpacity: logo.fillOpacity
            property real fillFull: logo.fill >= 1 ? 1 : 0
            // in the frame's uv (the frame is the item's centred square)
            property vector4d cut: logo.cutR > 0
                ? Qt.vector4d((logo.cutX - frame.x) / frame.width, (logo.cutY - frame.y) / frame.height,
                              logo.cutR / frame.width, 0.9 / frame.width)
                : Qt.vector4d(0, 0, 0, 0)
            fragmentShader: Qt.resolvedUrl("shaders/blossom.frag.qsb")
        }
    }

    // ---- motion -----------------------------------------------------------------------
    // How a run goes:
    //   start    `breathing` / `spinning` has to hold for `startDelay` ms first,
    //            so instant refreshes show nothing at all
    //   wake     the iris opens, the face floods in, the eyes open
    //   look     one step at a time (a dart and a hold, a blink, a wonder) for
    //            as long as the work runs, and at least one glance; when the
    //            work ends mid-hold, the hold is cut short
    //   goodbye  picked by `outcome`: "changed" a happy ^^, "same" a plain
    //            blink, "error" a droopy look down
    //   close    the face drains, the shutter closes into the Blossom
    // Once woken, a run always plays to the end. `playful` makes every run
    // the full show (see the header).
    property bool playful: false
    property int startDelay: playful ? 0 : 250
    property string outcome: "changed"
    readonly property bool busy: wake.running || step.running || holdTimer.running || blinkStep.running
                                 || happyBye.running || plainBye.running || sadBye.running || close.running
    property int glances: 0
    property int minGlances: 1      // playful runs pick 3-5 at wake
    property bool wondered: false
    property bool blinked: false
    property double lookStart: 0
    property double lastBlink: 0
    property real spinTarget: 0
    property var queued: []         // follow-up steps (a wonder's recovery, a dart after its blink)
    property real toX: 0
    property real toY: 0
    property real toLid: 1
    property real toRoll: 0
    property int moveMs: 160
    property int holdMs: 400

    function stopAll() {
        for (const a of [wake, step, blinkStep, happyBye, plainBye, sadBye, close, blinkOnce, drift]) a.stop()
        holdTimer.stop()
        startTimer.stop()
        queued = []
    }
    function reset() {
        stopAll()
        open = 0; fill = 0; eyesOn = false; lid = 0; gazeX = 0; gazeY = 0; roll = 0
        happy = false; arcOpen = 0; spin = 0; bloom = 1
    }
    function pulse() {
        if (!animated || manual) return
        if ((step.running || holdTimer.running) && !blinkOnce.running) blinkOnce.start()
    }
    onActiveChanged: {
        if (active) {
            if (!busy && !startTimer.running) startTimer.restart()
        } else {
            startTimer.stop()
            // the work is done: a hold in progress ends soon, then goodbye
            if (holdTimer.running && !playful && glances >= 1) {
                holdTimer.interval = 180
                holdTimer.restart()
            }
        }
    }
    onAnimatedChanged: if (!animated) reset()
    onManualChanged: if (manual) stopAll()

    Timer {
        id: startTimer
        interval: logo.startDelay
        onTriggered: if (logo.active && !logo.busy) { logo.open = 0; wake.start() }
    }

    function rand(a, b) { return a + Math.random() * (b - a) }
    function pose(gx, gy, lid, roll, move, hold) { return { gx: gx, gy: gy, lid: lid, roll: roll, move: move, hold: hold } }
    readonly property var places: [[-1, 0.05], [1, 0.05], [-0.75, -0.5], [0.75, -0.5], [-0.6, 0.45], [0.6, 0.45], [0, -0.6], [0, 0]]

    // The next thing to do while looking around: mostly a quick dart to
    // somewhere on the other side and a pause; a blink now and then (often
    // with a big dart, as eyes do); once a run, if it lasts, a wondering
    // glance upward with a squint and a tip of the face.
    function lookStep() {
        const now = Date.now()
        if (now - lastBlink > 2200 && Math.random() < 0.45) return { blink: true }
        if (!wondered && ((playful && glances >= 2) || (now - lookStart > 1600 && Math.random() < 0.35))) {
            wondered = true
            const side = Math.random() < 0.5 ? -1 : 1
            queued = [pose(side * 0.2, -0.1, 1, 0, 260, 200)]
            return pose(side * 0.55, -0.75, 0.62, side * 7, 300, Math.round(rand(650, 900)))
        }
        let p
        do { p = places[Math.floor(Math.random() * places.length)] }
        while (Math.abs(p[0] - gazeX) < 0.5 && Math.random() < 0.85)
        const jump = Math.abs(p[0] - gazeX)
        const dart = pose(p[0], p[1], 1, 0, Math.round(rand(120, 170) + jump * 30), Math.round(rand(380, 820)))
        if (jump > 1.2 && now - lastBlink > 900 && Math.random() < 0.6) {
            queued = [dart]
            return { blink: true }
        }
        return dart
    }
    // a scan, side to side (a switch running, or a restart waiting)
    function scanStep() {
        if (Date.now() - lastBlink > 2000 && Math.random() < 0.3) return { blink: true }
        return pose(gazeX <= 0 ? 1 : -1, 0.05, 1, 0, 300, 160)
    }
    function nextStep() {
        if (manual || !animated) return
        if (!queued.length && !active && lookDone()) {
            goodbye()
            return
        }
        let s
        if (queued.length) {
            s = queued[0]
            queued = queued.slice(1)
        } else {
            s = spinning ? scanStep() : lookStep()
        }
        if (s.blink) {
            lastBlink = Date.now()
            blinked = true
            blinkStep.start()
            return
        }
        glances++
        toX = s.gx; toY = s.gy; toLid = s.lid; toRoll = s.roll
        moveMs = s.move; holdMs = s.hold
        step.start()
    }
    // enough looking: one glance, or for a playful run the whole wander
    function lookDone() {
        if (!playful) return glances >= 1
        if (glances >= minGlances && !blinked) { queued = [{ blink: true }]; return false }
        return glances >= minGlances && (wondered || spinning)
    }
    function goodbye() {
        // land the drift on a 60° step, with room for the goodbye
        spinTarget = Math.ceil((spin + 30) / 60) * 60
        if (outcome === "error") sadBye.start()
        else if (outcome === "same" && !playful) plainBye.start()
        else happyBye.start()
    }

    // a slow turn of the whole mark while the bot is out
    NumberAnimation {
        id: drift
        target: logo; property: "spin"
        loops: Animation.Infinite
        duration: logo.driftMs
        function begin() { from = logo.spin; to = logo.spin + 360; start() }
    }
    // the iris opens, the face floods in, the eyes open
    SequentialAnimation {
        id: wake
        ScriptAction {
            script: {
                logo.glances = 0; logo.wondered = false; logo.blinked = false; logo.queued = []
                logo.minGlances = logo.playful ? 3 + Math.floor(Math.random() * 3) : 1
                logo.gazeX = 0; logo.gazeY = 0; logo.roll = 0; logo.happy = false
            }
        }
        NumberAnimation { target: logo; property: "open"; to: 1; duration: 480; easing.type: Easing.InOutCubic }
        ScriptAction { script: drift.begin() }
        NumberAnimation { target: logo; property: "fill"; to: 1.03; duration: 260; easing.type: Easing.OutCubic }
        PropertyAction { target: logo; property: "eyesOn"; value: true }
        NumberAnimation { target: logo; property: "lid"; from: 0; to: 1; duration: 220; easing.type: Easing.OutBack; easing.overshoot: 1.8 }
        ScriptAction { script: { logo.lookStart = Date.now(); logo.lastBlink = Date.now() } }
        PauseAnimation { duration: 60 }
        onFinished: logo.nextStep()
    }
    // a dart; the hold after it is a timer, so it can be cut short
    ParallelAnimation {
        id: step
        NumberAnimation { target: logo; property: "gazeX"; to: logo.toX; duration: logo.moveMs; easing.type: Easing.OutQuart }
        NumberAnimation { target: logo; property: "gazeY"; to: logo.toY; duration: logo.moveMs; easing.type: Easing.OutQuart }
        NumberAnimation { target: logo; property: "lid"; to: logo.toLid; duration: logo.moveMs + 60; easing.type: Easing.InOutQuad }
        NumberAnimation { target: logo; property: "roll"; to: logo.toRoll; duration: logo.moveMs + 120; easing.type: Easing.InOutSine }
        onFinished: {
            // once the work is done holds are short (not in a playful run);
            // the first glance keeps a beat
            holdTimer.interval = logo.active || logo.playful || logo.queued.length ? logo.holdMs
                               : Math.min(logo.holdMs, logo.glances <= 1 ? 380 : 180)
            holdTimer.start()
        }
    }
    Timer {
        id: holdTimer
        onTriggered: logo.nextStep()
    }
    SequentialAnimation {
        id: blinkStep
        NumberAnimation { target: logo; property: "lid"; to: 0.05; duration: 70; easing.type: Easing.InQuad }
        PauseAnimation { duration: 40 }
        NumberAnimation { target: logo; property: "lid"; to: 1; duration: 120; easing.type: Easing.OutQuad }
        PauseAnimation { duration: 90 }
        onFinished: logo.nextStep()
    }
    component Centre: ParallelAnimation {
        property int ms: 200
        NumberAnimation { target: logo; property: "gazeX"; to: 0; duration: ms; easing.type: Easing.OutQuart }
        NumberAnimation { target: logo; property: "gazeY"; to: 0; duration: ms; easing.type: Easing.OutQuart }
        NumberAnimation { target: logo; property: "roll"; to: 0; duration: ms }
        NumberAnimation { target: logo; property: "lid"; to: 1; duration: ms }
    }
    // something new came in: back to the middle, a blink into ^^
    SequentialAnimation {
        id: happyBye
        Centre { ms: 200 }
        NumberAnimation { target: logo; property: "lid"; to: 0.05; duration: 80; easing.type: Easing.InQuad }
        PropertyAction { target: logo; property: "happy"; value: true }
        NumberAnimation { target: logo; property: "arcOpen"; from: 0; to: 1; duration: 220; easing.type: Easing.OutBack; easing.overshoot: 2.2 }
        PauseAnimation { duration: 420 }
        NumberAnimation { target: logo; property: "arcOpen"; to: 0; duration: 120; easing.type: Easing.InQuad }
        onFinished: close.start()
    }
    // nothing changed: back to the middle, the eyes close
    SequentialAnimation {
        id: plainBye
        Centre { ms: 180 }
        PauseAnimation { duration: 120 }
        NumberAnimation { target: logo; property: "lid"; to: 0.05; duration: 100; easing.type: Easing.InQuad }
        onFinished: close.start()
    }
    // it went wrong: a droopy look down, then the eyes close
    SequentialAnimation {
        id: sadBye
        ParallelAnimation {
            NumberAnimation { target: logo; property: "gazeX"; to: 0; duration: 280; easing.type: Easing.InOutCubic }
            NumberAnimation { target: logo; property: "gazeY"; to: 0.7; duration: 280; easing.type: Easing.InOutCubic }
            NumberAnimation { target: logo; property: "lid"; to: 0.45; duration: 320; easing.type: Easing.InOutQuad }
            NumberAnimation { target: logo; property: "roll"; to: -6; duration: 360; easing.type: Easing.InOutSine }
        }
        PauseAnimation { duration: 520 }
        NumberAnimation { target: logo; property: "lid"; to: 0.05; duration: 140; easing.type: Easing.InQuad }
        onFinished: close.start()
    }
    // the face drains and the shutter closes into the Blossom with a snap
    SequentialAnimation {
        id: close
        ScriptAction { script: { logo.eyesOn = false; logo.happy = false; logo.lid = 0; drift.stop() } }
        ParallelAnimation {
            NumberAnimation { target: logo; property: "fill"; to: 0; duration: 240; easing.type: Easing.InCubic }
            NumberAnimation { target: logo; property: "spin"; to: logo.spinTarget; duration: 900; easing.type: Easing.OutCubic }
            SequentialAnimation {
                PauseAnimation { duration: 180 }
                NumberAnimation { target: logo; property: "open"; to: 0; duration: 640; easing.type: Easing.OutBack; easing.overshoot: 1.15 }
            }
            SequentialAnimation {
                PauseAnimation { duration: 580 }
                NumberAnimation { target: logo; property: "bloom"; to: 1.07; duration: 130; easing.type: Easing.OutQuad }
                NumberAnimation { target: logo; property: "bloom"; to: 1; duration: 260; easing.type: Easing.InOutSine }
            }
        }
        // a whole number of 60° steps from the start: the same picture
        PropertyAction { target: logo; property: "spin"; value: 0 }
        onFinished: if (logo.active) wake.start()
    }
    SequentialAnimation {
        id: blinkOnce
        NumberAnimation { target: logo; property: "lid"; to: 0.05; duration: 70; easing.type: Easing.InQuad }
        NumberAnimation { target: logo; property: "lid"; to: 1; duration: 120; easing.type: Easing.OutQuad }
    }
}

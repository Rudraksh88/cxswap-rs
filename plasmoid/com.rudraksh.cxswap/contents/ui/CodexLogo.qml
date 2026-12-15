import QtQuick
import QtQuick.Shapes

// The Codex prompt, ">_", drawn as two round-capped strokes on a 24-unit
// grid (ink spans 5..19 x 7..17, so it sits centred in the box). Same API as
// the cswap widget's AnimatedLogo:
//   breathing: the cursor blinks (a refresh is running)
//   spinning:  the chevron nudges right and back, like typing (a switch is
//              running, or a restart is waiting for idle chats)
//   pulse():   one blink and one nudge
//   animated:  false keeps it still (the "Animate the Codex logo" setting)
// A cycle that has started plays to its end.
Item {
    id: logo
    property color color: "white"
    property bool breathing: false
    property bool spinning: false
    property bool animated: true
    property int cycleMs: 1000
    readonly property bool active: animated && (breathing || spinning)

    // animated
    property real cursor: 1.0      // cursor opacity
    property real nudge: 0.0       // chevron shift, in grid units

    implicitWidth: 24
    implicitHeight: 24

    function pulse() {
        if (animated && !cycle.running) cycle.start()
    }
    onActiveChanged: if (active) pulse()
    onAnimatedChanged: {
        if (animated) return
        cycle.stop()
        cursor = 1
        nudge = 0
    }

    Shape {
        id: glyph
        readonly property real u: Math.min(logo.width, logo.height) / 24
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeColor: logo.color
            strokeWidth: 2.35 * glyph.u
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin
            startX: (5 + logo.nudge) * glyph.u; startY: 7 * glyph.u
            PathLine { x: (10.5 + logo.nudge) * glyph.u; y: 12 * glyph.u }
            PathLine { x: (5 + logo.nudge) * glyph.u; y: 17 * glyph.u }
        }
        ShapePath {
            strokeColor: Qt.alpha(logo.color, logo.color.a * logo.cursor)
            strokeWidth: 2.35 * glyph.u
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            startX: 13 * glyph.u; startY: 17 * glyph.u
            PathLine { x: 19 * glyph.u; y: 17 * glyph.u }
        }
    }

    SequentialAnimation {
        id: cycle
        onFinished: if (logo.active) cycle.start()
        ParallelAnimation {
            SequentialAnimation {
                NumberAnimation { target: logo; property: "cursor"; to: 0.15; duration: logo.cycleMs * 0.18; easing.type: Easing.OutQuad }
                PauseAnimation { duration: logo.cycleMs * 0.22 }
                NumberAnimation { target: logo; property: "cursor"; to: 1.0; duration: logo.cycleMs * 0.2; easing.type: Easing.InQuad }
            }
            SequentialAnimation {
                PauseAnimation { duration: logo.spinning ? 0 : logo.cycleMs * 0.6 }
                NumberAnimation { target: logo; property: "nudge"; to: logo.spinning ? 1.6 : 0.8; duration: logo.cycleMs * 0.16; easing.type: Easing.OutCubic }
                NumberAnimation { target: logo; property: "nudge"; to: 0; duration: logo.cycleMs * 0.24; easing.type: Easing.OutBack; easing.overshoot: 2.2 }
            }
        }
        PauseAnimation { duration: logo.cycleMs * 0.4 }
    }
}

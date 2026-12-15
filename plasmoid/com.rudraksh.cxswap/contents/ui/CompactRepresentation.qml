import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.kirigami as Kirigami

// Panel/tray face: the Blossom, optionally inside a usage ring. Hovering
// refreshes and clicks the shutter; while a refresh runs the iris opens into
// the Dots bot, which looks around (or scans while a switch runs or a
// restart waits for idle chats) and closes back into the Blossom.
MouseArea {
    id: compact
    readonly property bool vertical: Plasmoid.formFactor === PlasmaCore.Types.Vertical
    readonly property var w: root.panelWindow()
    readonly property real pct: w ? w.pct : -1
    readonly property bool hot: pct >= 90
    readonly property bool showRing: Plasmoid.configuration.showRing && pct >= 0
    readonly property bool showPercent: Plasmoid.configuration.showPercent && pct >= 0 && (!vertical || root.squareIcon)
    // one px over the space the panel or tray gives the icon
    readonly property real box: Math.min(root.squareIcon ? Math.min(width, height) : (vertical ? width : height),
                                         Kirigami.Units.iconSizes.medium + 2) + 1
    readonly property color glyph: Plasmoid.configuration.panelIconStyle === 1 ? Kirigami.Theme.highlightColor : Kirigami.Theme.textColor
    readonly property var colors: hot ? [theme.red, "#FFB3A8"] : (w ? theme.ringColors(w.key) : theme.ringColors("5h"))
    property bool wasOpen: false
    property double lastHoverRefresh: 0

    Layout.minimumWidth: vertical || root.squareIcon ? -1 : layout.implicitWidth + Kirigami.Units.smallSpacing * 2
    Layout.preferredWidth: Layout.minimumWidth
    Layout.minimumHeight: vertical && !root.squareIcon ? box : -1
    hoverEnabled: true
    // In the tray the tray's own MouseArea takes the press and forwards it
    // here once; accepting it directly as well toggled the popup twice.
    acceptedButtons: root.squareIcon ? Qt.NoButton : (Qt.LeftButton | Qt.MiddleButton)
    onPressed: mouse => { compact.wasOpen = root.popupShown }
    onClicked: mouse => {
        if (mouse.button === Qt.MiddleButton) root.refresh(true)
        else root.togglePopup(compact.wasOpen)
    }
    onContainsMouseChanged: {
        if (!containsMouse) return
        logo.pulse()
        if (Date.now() - lastHoverRefresh > 10000) {
            lastHoverRefresh = Date.now()
            root.refresh(true)
        }
    }

    GridLayout {
        id: layout
        anchors.centerIn: parent
        // Centre exactly. The icon box is a px larger than the tray cell, and
        // the default pixel snap rounds the -0.5 offset to -1 at each centring
        // level (here and the logo below): the icon sat ~1 px above the
        // other tray icons.
        anchors.alignWhenCentered: false
        columns: root.squareIcon ? 1 : 2
        rowSpacing: 0
        columnSpacing: Kirigami.Units.smallSpacing

        Item {
            Layout.alignment: Qt.AlignCenter
            Layout.preferredWidth: root.squareIcon && compact.showPercent ? Math.max(0, compact.box - percent.implicitHeight) : compact.box
            Layout.preferredHeight: Layout.preferredWidth

            Ring {
                anchors.fill: parent
                anchors.margins: parent.width * 0.04
                visible: compact.showRing
                thickness: Math.max(2, parent.width * 0.11)
                value: Math.max(compact.pct, 0)
                c1: compact.colors[0]; c2: compact.colors[1]
                trackColor: Qt.alpha(compact.glyph, 0.16)
                layer.enabled: compact.hot
                layer.effect: MultiEffect {
                    shadowEnabled: true; shadowColor: theme.red; shadowBlur: 0.6; shadowOpacity: 0.9
                    shadowHorizontalOffset: 0; shadowVerticalOffset: 0; blurMax: 12
                }
            }
            BlossomLogo {
                id: logo
                // the Blossom fills 22 of its 24 units; the same ink as the
                // cswap amoeba (1.5 px under the old glyph)
                readonly property real visual: compact.showRing ? parent.width * 0.5 : parent.width * 0.84 - 1.5
                anchors.centerIn: parent
                anchors.alignWhenCentered: false
                width: Math.round(visual * 24 / 22)
                height: width
                color: compact.glyph
                animated: root.animateLogo
                breathing: root.fetching
                spinning: root.busyNumber !== "" || !!root.hotswap.pending
                outcome: root.fetchOutcome
                playful: root.playfulBot
                cutR: badge.visible ? badge.width / 2 + badge.gap : 0
                cutX: badge.x + badge.width / 2 - x
                cutY: badge.y + badge.height / 2 - y
                opacity: root.errorText !== "" && !root.payload ? 0.45 : 1
            }
            // The status badge, in a hole cut through the mark (a little
            // wider than the dot): red when the account in use needs signing
            // in again, amber when a switch hasn't reached the running chats
            Rectangle {
                id: badge
                readonly property bool signIn: !!root.activeAccount && root.activeAccount.usageStatus === "auth_rejected"
                readonly property bool notApplied: !!root.hotswap.pending || root.hotswap.stale
                readonly property real gap: 1
                // 1 px in from the corner: the icon box is a px wider than
                // the tray cell (half a px each side), so a dot on its edge
                // got clipped
                readonly property real inset: 1
                visible: signIn || notApplied
                width: Math.round(parent.width * 0.26); height: width; radius: width / 2
                anchors.right: parent.right; anchors.bottom: parent.bottom
                anchors.rightMargin: inset; anchors.bottomMargin: inset
                color: signIn ? "#EF5350" : theme.amber
            }
        }

        Text {
            id: percent
            Layout.alignment: Qt.AlignCenter
            visible: compact.showPercent
            text: Math.round(compact.pct) + "%"
            font.family: theme.sans
            font.weight: Font.DemiBold
            font.pixelSize: Math.max(1, Math.round(compact.box * (root.squareIcon ? 0.32 : 0.5)))
            font.features: { "tnum": 1 }
            color: compact.hot ? theme.red : Kirigami.Theme.textColor
        }
    }
}

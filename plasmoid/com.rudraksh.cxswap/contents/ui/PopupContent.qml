import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Window
import "logic.js" as L

// The menu. The header keeps the proportions of docs/ref/target-zoundry-menu.png
// (bold title and grey subtitle), scaled up to the menu's text size; the
// items below it take the metrics of the user's Kvantum menu
// (~/.config/Kvantum/Rancho, the liquid glass one): 11 pt text, 25.5 px
// items, 14 px separators, and a highlight 8.2 px inside the surface whose
// squircle corners are concentric with it. All text is MenuLabel (the
// Kvantum menu's font, weight and vibrancy).
// Everything is placed in panel coordinates: `body` sits at the window's
// origin, so the surface's padding (the glass's, or the theme frame's) only
// decides how far the item reaches, not where things land.
Item {
    id: menu

    readonly property real panelW: 365

    // The surface: plasmaglassrc [General] Inset=1, Radius=18.
    readonly property real bodyInset: 1
    readonly property real surfaceRadius: 18
    // Kvantum (Rancho.kvconfig): the highlight sits menu frame 6 +
    // menu_highlight_hmargin 2.2 inside the menu, with corners concentric with
    // the menu's (menu_highlight_concentric: radius = surface's - that gap,
    // superellipse of menu_squircle_k 0.757); its vertical margin is 0.2.
    // Text starts frame 6 + item frame 2 + text margin 12 in, and ends
    // frame 6 + item frame 8 + text margin 6 before the other side. An item is
    // the font's height (~18 px at 11 pt) + 2 x menu_item_vpadding 3.8.
    readonly property real hlGap: 8.2
    readonly property real hlX: bodyInset + hlGap
    readonly property real hlRadius: surfaceRadius - hlGap
    readonly property real vmargin: 0.2
    readonly property real textX: bodyInset + 20
    readonly property real textR: panelW - bodyInset - 20
    readonly property real itemH: 25.5
    // PlasmaWindow (AppletPopup) exposes its padding; elsewhere (desktop,
    // design harness) assume the Zephyr frame's 4 / 8.
    readonly property var win: Window.window
    readonly property bool hasPadding: !!win && win.leftPadding !== undefined
    readonly property real padL: hasPadding ? win.leftPadding : 4
    readonly property real padR: hasPadding ? win.rightPadding : 4
    readonly property real padT: hasPadding ? win.topPadding : 8
    readonly property real padB: hasPadding ? win.bottomPadding : 8

    readonly property var accounts: root.shownAccounts
    readonly property var best: L.bestCandidate(accounts, root.activeAccount, root.now)
    readonly property var hot: root.hotswap
    // whose name the running chats still carry, when that's not the active one
    readonly property string staleName: {
        if (!hot.stale) return ""
        for (const a of root.accounts) if (a.email === hot.daemonEmail) return root.labelFor(a)
        return hot.daemonEmail
    }
    readonly property string subtitle: {
        if (root.errorText !== "") return root.errorText
        if (!root.payload) return "Loading…"
        if (root.activeAccount && root.activeAccount.usageStatus === "auth_rejected")
            return "Sign in again to " + root.labelFor(root.activeAccount)
        if (hot.pending) return "Switch waits for a busy chat"
        if (hot.stale) return "Chats still on " + staleName
        // the count stays put; only the part after the middot changes (and
        // is all SwapText animates)
        const n = accounts.length
        const age = root.fetching ? "Updating…" : L.ageText(root.activeAccount, root.now)
        return (n === 1 ? "1 account" : n + " accounts") + (age ? " · " + age : "")
    }

    implicitWidth: panelW - padL - padR
    implicitHeight: body.height - padT - padB
    Layout.preferredWidth: implicitWidth
    Layout.minimumWidth: implicitWidth
    Layout.maximumWidth: implicitWidth
    Layout.preferredHeight: implicitHeight
    Layout.minimumHeight: implicitHeight
    Layout.maximumHeight: implicitHeight

    Connections {
        target: root
        function onPopupShownChanged() {
            if (root.popupShown) promptLogo.pulse()
        }
    }

    // the header's rule, and Kvantum's separator item (menu_separator_height
    // 14, a 1 px line in the middle)
    component Rule: Rectangle {
        x: 14
        width: menu.panelW - 28
        height: 1
        color: Qt.rgba(1, 1, 1, 0.10)
    }
    component Separator: Item {
        width: menu.panelW
        height: 14
        Rule { y: 6.5 }
    }

    Column {
        id: body
        x: -menu.padL
        y: -menu.padT
        width: menu.panelW

        // ---- header: title, subtitle, Blossom (click to refresh) ------------------
        // The round-3 header scaled by hs so the title meets the menu's 11 pt,
        // balanced like MusiK's full player (title over artist): a bold title
        // (GitLab Sans' Bold instance, wght 660) over a subtitle at ~0.93 of
        // its size, baselines ~1.2 title heights apart. Everything else in the
        // menu is SemiBold, so the popup uses two weights.
        Item {
            id: header
            readonly property real hs: 14.6667 / 13
            // The same space above and below the text: from the glass's top
            // edge (y = bodyInset) to the title's cap top (10.7 px over its
            // baseline), and from the subtitle's baseline to the rule. It was
            // 16.5 over and 12.4 under; the header keeps its 58.6 px.
            readonly property real edge: 14.45
            readonly property real titleBase: menu.bodyInset + edge + 10.7
            readonly property real subBase: titleBase + 18
            width: menu.panelW
            height: subBase + edge
            MenuLabel {
                x: 16.5 * parent.hs
                y: header.titleBase - baselineOffset
                text: "Codex"
                menuFont: true          // GitLab Sans, like the menu items below
                vibrant: true           // MacWhiteLabel "main", like the names
                pt: 11
                instance: "Bold"        // wght 660
            }
            // the status line; notices ("Now using …") replace it for a few
            // seconds, each change swapped in with blur-out-up
            SwapText {
                x: 16.5 * parent.hs
                y: header.subBase - baselineOffset
                maxWidth: refreshHit.x - 8 - x
                text: root.notice !== "" ? root.notice : menu.subtitle
                pt: 10.2
            }
            // the logo refreshes on click: it grows a little under the
            // pointer and sinks while pressed
            Item {
                id: refreshHit
                width: 30; height: 30
                // the Blossom's ink (11 of 24 units right of centre) ends on
                // the text column's right edge, like the plan pills and
                // percentages below
                x: menu.textR - promptLogo.width * 11 / 24 - width / 2
                // centred on the text: title cap top to subtitle baseline
                y: (header.titleBase - 10.7 + header.subBase) / 2 - height / 2
                // drawn like the account names and the check: MacWhiteLabel's
                // "main" vibrancy (white 0.88 at opacity 0.48, pushed by
                // MultiEffect brightness 0.88 / contrast 0.1), so the glass
                // tints the mark and the bot. The hover/press scale sits on
                // this layer, not on the logo inside it, so the logo's growth
                // isn't clipped to the layer's bounds.
                Item {
                    anchors.centerIn: parent
                    width: promptLogo.width; height: promptLogo.height
                    opacity: 0.48
                    layer.enabled: true
                    layer.smooth: true
                    layer.textureSize: Qt.size(width * 3, height * 3)
                    layer.effect: MultiEffect {
                        brightness: 0.88
                        contrast: 0.1
                        saturation: 1.0
                    }
                    scale: refreshMouse.pressed ? 0.88 : (refreshMouse.containsMouse ? 1.12 : 1)
                    Behavior on scale {
                        NumberAnimation {
                            duration: refreshMouse.pressed ? 140 : 220
                            easing.type: refreshMouse.pressed ? Easing.OutQuad : Easing.OutBack
                            easing.overshoot: 1.6
                        }
                    }
                    BlossomLogo {
                        id: promptLogo
                        // the amoeba's 22.8 px of ink
                        width: 25; height: 25
                        color: Qt.rgba(1, 1, 1, 0.88)
                        animated: root.animateLogo
                        breathing: root.fetching
                        spinning: root.busyNumber !== "" || !!menu.hot.pending
                        outcome: root.fetchOutcome
                        playful: root.playfulBot
                    }
                }
                MouseArea {
                    id: refreshMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    onClicked: root.refresh(true)
                }
            }
        }
        Item {
            width: menu.panelW
            height: 1
            Rule {}
        }
        Item { width: 1; height: 5 }

        // ---- accounts -----------------------------------------------------------------
        Repeater {
            model: menu.accounts
            AccountBlock {
                required property var modelData
                acct: modelData
                busy: root.busyNumber === String(modelData.number)
                onActivated: {
                    if (dead) { root.closePopup(); root.signIn() }
                    else root.switchTo(modelData)
                }
            }
        }
        Item {
            visible: menu.accounts.length === 0 && !!root.payload
            width: menu.panelW
            height: menu.itemH
            MenuLabel {
                x: menu.textX
                y: menu.itemH / 2 + 5.3 - baselineOffset
                hint: true
                text: "No accounts yet"
                pt: 11
            }
        }

        // ---- footer -------------------------------------------------------------------------
        Item { width: 1; height: 1 }
        Separator {}
        // Always there with two or more accounts, greyed out (Kvantum's
        // disabled opacity) while no shown account has more room. Appearing
        // and disappearing on a switch resized the popup, and every resize
        // re-places it (PopupPlasmaWindow: Resize -> updatePosition) under the
        // compositor's popup effects, so it twitched sideways.
        MenuRow {
            visible: menu.accounts.length > 1
            enabled: menu.best !== null
            text: menu.best ? "Switch to " + root.labelFor(menu.best.acct) : "Switch to Best Account"
            detail: menu.best ? Math.round(menu.best.pct) + "% used" : ""
            onClicked: if (menu.best) root.switchTo(menu.best.acct)
        }
        // Always there, like the row above: it lights up when a restart
        // waits for busy chats or the chats still use the previous account,
        // and is a plain manual restart otherwise (greyed with no daemon).
        MenuRow {
            enabled: menu.hot.running && root.busyNumber === ""
            text: menu.hot.pending ? "Restart Codex Now" : (menu.hot.stale ? "Move Chats to " + root.labelFor(root.activeAccount) : "Restart Codex")
            detail: {
                if (!menu.hot.running) return "not running"
                if (menu.hot.busy > 0) return menu.hot.busy === 1 ? "1 busy" : menu.hot.busy + " busy"
                return menu.hot.loaded === 1 ? "1 chat" : menu.hot.loaded + " chats"
            }
            onClicked: root.restartCodex()
        }
        MenuRow {
            text: "Add Account…"
            onClicked: { root.closePopup(); root.signIn() }
        }
        MenuRow {
            text: "Open codex-auth…"
            onClicked: { root.closePopup(); root.inTerminal("list --live") }
        }
        MenuRow {
            text: "Settings…"
            onClicked: { root.closePopup(); root.openSettings() }
        }
        // menu_top_inset 8 (it applies to both ends) + the surface's inset,
        // less the highlight's vertical margin
        Item { width: 1; height: menu.bodyInset + 8 - menu.vmargin }
    }
}

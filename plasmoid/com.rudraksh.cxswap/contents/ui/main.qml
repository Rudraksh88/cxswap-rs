import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasma5support as P5Support
import org.kde.kirigami as Kirigami
import "logic.js" as L

PlasmoidItem {
    id: root

    Theme {
        id: theme
        dark: Kirigami.Theme.backgroundColor.hslLightness < 0.5
    }

    // ---- data -------------------------------------------------------------
    property var payload: null
    readonly property var accounts: payload && payload.accounts ? payload.accounts : []
    readonly property var activeAccount: {
        for (let i = 0; i < accounts.length; i++)
            if (accounts[i].active) return accounts[i]
        return null
    }
    // the Codex daemon: busy chats, a restart waiting for them, or chats
    // still on the previous account
    readonly property var hotswap: L.hotswapOf(payload)
    // Accounts the settings hide stay out of the popup, except the one in use.
    readonly property var hiddenEmails: Plasmoid.configuration.hiddenAccounts || []
    readonly property var shownAccounts: accounts.filter(a => a.active || hiddenEmails.indexOf(a.email) < 0)
    readonly property bool showEmails: Plasmoid.configuration.showEmails
    readonly property bool animateLogo: Plasmoid.configuration.animateLogo
    readonly property bool playfulBot: Plasmoid.configuration.botStyle === 1
    readonly property bool barAccent: Plasmoid.configuration.barAccent
    readonly property color barColor: Plasmoid.configuration.barColor
    // Labels from the settings ("email=label"), shown instead of the names.
    readonly property var accountLabels: {
        const m = {}
        for (const e of (Plasmoid.configuration.accountLabels || [])) {
            const i = e.indexOf("=")
            if (i > 0 && e.slice(i + 1).trim() !== "") m[e.slice(0, i)] = e.slice(i + 1).trim()
        }
        return m
    }
    function labelFor(a) {
        return a ? (accountLabels[a.email] || L.displayName(a, accounts)) : ""
    }
    property string errorText: ""
    // a refresh that goes to the network (the logo's bot runs while it does)
    property bool fetching: false
    // what the last refresh or switch brought: "changed", "same" or "error";
    // the bot's goodbye follows it
    property string fetchOutcome: "changed"
    property double payloadAt: 0
    property string busyNumber: ""
    property string notice: ""
    property double now: Date.now()
    property int requestSeq: 0
    property int appliedSeq: 0

    readonly property string cxswap: Plasmoid.configuration.cxswapCommand || "cxswap"
    readonly property bool squareIcon: (Plasmoid.containmentDisplayHints & PlasmaCore.Types.ContainmentForcesSquarePlasmoids) !== 0
    // In the system tray the tray would wrap our popup in its own header, so
    // there the icon opens a popup window of ours instead of setting `expanded`.
    readonly property bool inTray: squareIcon
    readonly property bool popupShown: inTray ? trayPopup.visible : expanded
    readonly property bool onDesktop: !squareIcon && (Plasmoid.formFactor === PlasmaCore.Types.Planar || Plasmoid.formFactor === PlasmaCore.Types.Application)

    function panelWindow() {
        const u = L.usageOf(activeAccount)
        if (!u) return null
        switch (Plasmoid.configuration.panelWindow) {
        case 1: return u.fiveHour ? { key: "5h", pct: L.pct(u.fiveHour) } : L.binding(u)
        case 2: return u.sevenDay ? { key: "7d", pct: L.pct(u.sevenDay) } : L.binding(u)
        default: return L.binding(u)
        }
    }

    // ---- process runner ----------------------------------------------------
    P5Support.DataSource {
        id: exec
        engine: "executable"
        connectedSources: []
        property var callbacks: ({})
        onNewData: (source, data) => {
            const cb = callbacks[source]
            delete callbacks[source]
            disconnectSource(source)
            if (cb) cb(data["exit code"], data["stdout"] || "", data["stderr"] || "")
        }
        function run(cmd, cb) {
            // A trailing shell comment keeps concurrent identical commands apart.
            const source = cmd + " #" + Date.now() + "." + Math.floor(Math.random() * 1e6)
            callbacks[source] = cb
            connectSource(source)
        }
    }

    function shellQuote(s) { return "'" + String(s).replace(/'/g, "'\\''") + "'" }

    // Whether a fetching refresh will reach the network: cxswap reuses
    // readings for a while and says when the next request is due. A cache
    // hit doesn't wake the bot.
    function willFetch() {
        if (!payload || payload.fetchDueInSeconds === undefined) return true
        if (payload.fetchDueInSeconds === null) return false
        return Date.now() >= payloadAt + payload.fetchDueInSeconds * 1000
    }

    // what the bot should make of a new reading
    function readingKey(p) {
        if (!p || !p.accounts) return ""
        return JSON.stringify(p.accounts.map(a => {
            const u = L.usageOf(a)
            const ws = (u && u.windows || []).map(w => [Math.round(w.pct), Math.round(Date.parse(w.resetsAt || "") / 60000)])
            return [a.accountKey || a.email, a.active, a.usageStatus, ws]
        }))
    }
    function outcomeOf(parsed, old) {
        const act = (parsed.accounts || []).find(a => a.active)
        if (act && (act.usageStatus === "auth_rejected" || (act.usageStatus === "unavailable" && act.usageError))) return "error"
        return readingKey(parsed) === readingKey(old) ? "same" : "changed"
    }

    function refresh(fetch) {
        const seq = ++requestSeq
        // playful: every fetching refresh wakes the bot, cache hit or not
        const live = fetch && (playfulBot || willFetch())
        if (live) fetching = true
        exec.run(cxswap + " list --json" + (fetch ? "" : " --no-fetch"), (code, out, err) => {
            // the outcome is set before `fetching` drops, so the bot's
            // goodbye can read it
            let outcome = "error"
            try {
                const parsed = JSON.parse(out)
                if (parsed.error) errorText = parsed.error.message
                else if (seq >= appliedSeq) {
                    outcome = outcomeOf(parsed, payload)
                    appliedSeq = seq
                    payload = parsed
                    payloadAt = Date.now()
                    errorText = ""
                    now = Date.now()
                } else outcome = fetchOutcome
            } catch (e) {
                if (code === 127 || /not found/.test(err))
                    errorText = "cxswap was not found. Install it, or set its path in the widget settings."
                else
                    errorText = (err || out || ("cxswap exited with code " + code)).trim().split("\n").slice(-2).join(" ")
            }
            if (live) {
                fetchOutcome = outcome
                fetching = false
            }
        })
    }

    function flash(text) {
        notice = text
        noticeTimer.restart()
    }

    // What a switch did to the running Codex chats, as a short notice.
    function hotswapNotice(h) {
        if (!h) return ""
        switch (h.state) {
        case "restarted": return "Codex restarted"
        case "pending": return "restarts when chats are idle"
        case "restart_failed": return "Codex restart failed"
        default: return ""
        }
    }

    function switchTo(acct) {
        if (!acct || busyNumber !== "") return
        busyNumber = String(acct.number)
        exec.run(cxswap + " switch " + shellQuote(acct.accountKey || acct.number) + " --json", (code, out, err) => {
            let ok = false
            try { const r = JSON.parse(out); ok = !r.error && !(r.hotswap && r.hotswap.state === "restart_failed") } catch (e) {}
            fetchOutcome = ok ? "changed" : "error"
            busyNumber = ""
            try {
                const r = JSON.parse(out)
                if (r.error) flash(r.error.message)
                else {
                    const extra = hotswapNotice(r.hotswap)
                    flash((r.switched ? "Now using " : "Using ") + labelFor(acct) + (extra ? " · " + extra : ""))
                    if (r.hotswap && r.hotswap.state === "restart_failed") console.warn("cxswap:", r.hotswap.message)
                }
            } catch (e) { flash((err || out).trim()) }
            refresh(false)
        })
    }

    // Restart the Codex daemon now: a pending restart stops waiting, and
    // chats still on the previous account move to the active one.
    function restartCodex() {
        if (busyNumber !== "") return
        busyNumber = "restart"
        exec.run(cxswap + " restart --json", (code, out, err) => {
            let ok = false
            try { const r = JSON.parse(out); ok = !r.error && r.hotswap.state !== "restart_failed" } catch (e) {}
            fetchOutcome = ok ? "changed" : "error"
            busyNumber = ""
            try {
                const r = JSON.parse(out)
                flash(r.error ? r.error.message : (r.hotswap.state === "restarted" ? "Codex restarted" : r.hotswap.message))
            } catch (e) { flash((err || out).trim()) }
            refresh(false)
        })
    }

    function cancelRestart() {
        exec.run(cxswap + " cancel --json", () => refresh(false))
    }

    // The best account among the shown ones (hidden accounts are never picked).
    function switchBest() {
        const best = L.bestCandidate(shownAccounts, activeAccount, Date.now())
        if (best) switchTo(best.acct)
        else flash("Already on the account with the most room")
    }

    // Sign in (a new account, or again to one whose login was revoked) and
    // restart Codex, so open chats move to the account the login activates.
    function signIn() {
        inTerminal("login && " + cxswap + " restart")
    }

    // Commands that need a person at a prompt run in the KDE terminal
    // (cxswap hands everything it doesn't do itself to codex-auth).
    function inTerminal(args) {
        const inner = cxswap + " " + args + "; echo; printf 'Press Enter to close'; read _"
        exec.run("T=$(kreadconfig6 --group General --key TerminalApplication 2>/dev/null); ${T:-konsole} -e sh -c " + shellQuote(inner), () => refresh(false))
    }

    function openSettings() {
        Plasmoid.internalAction("configure").trigger()
    }

    function togglePopup(wasOpen) {
        if (inTray) trayPopup.visible = !wasOpen
        else expanded = !wasOpen
    }

    function closePopup() {
        if (inTray) trayPopup.visible = false
        else expanded = false
    }

    // The same window class Plasma gives panel applets (CompactApplet.qml), so
    // the tray popup wears the same surface: libplasma's Liquid Glass
    // (plasmaglassrc [Popup]) when that is on, else the theme's dialog frame.
    // No appletInterface: that would restore a saved popup size over the
    // menu's own height.
    PlasmaCore.AppletPopup {
        id: trayPopup
        visible: false
        visualParent: root.compactRepresentationItem
        popupDirection: {
            switch (Plasmoid.location) {
            case PlasmaCore.Types.TopEdge: return Qt.BottomEdge
            case PlasmaCore.Types.LeftEdge: return Qt.RightEdge
            case PlasmaCore.Types.RightEdge: return Qt.LeftEdge
            default: return Qt.TopEdge
            }
        }
        margin: (Plasmoid.containmentDisplayHints & PlasmaCore.Types.ContainmentPrefersFloatingApplets) ? Kirigami.Units.largeSpacing : 0
        floating: Plasmoid.location === PlasmaCore.Types.Floating
        removeBorderStrategy: Plasmoid.location === PlasmaCore.Types.Floating
            ? PlasmaCore.AppletPopup.AtScreenEdges
            : PlasmaCore.AppletPopup.AtScreenEdges | PlasmaCore.AppletPopup.AtPanelEdges
        hideOnWindowDeactivate: true
        backgroundHints: PlasmaCore.AppletPopup.StandardBackground
        mainItem: Loader {
            id: trayContent
            active: root.inTray
            focus: true
            sourceComponent: PopupContent {}
            // AppletPopup sizes the window from its main item's Layout hints.
            Layout.minimumWidth: implicitWidth
            Layout.maximumWidth: implicitWidth
            Layout.minimumHeight: implicitHeight
            Layout.maximumHeight: implicitHeight
            Keys.onEscapePressed: root.closePopup()
        }
        onVisibleChanged: {
            root.now = Date.now()
            if (!visible) return
            root.refresh(true)
            trayPopup.requestActivate()
        }
    }

    Timer {
        interval: Math.max(15, Plasmoid.configuration.refreshSeconds) * 1000
        running: true
        repeat: true
        onTriggered: root.refresh(true)
    }
    Timer {
        interval: 20000
        running: true
        repeat: true
        onTriggered: root.now = Date.now()
    }
    // while a restart waits for idle chats, watch it closely (cache only)
    Timer {
        interval: 2500
        running: !!root.hotswap.pending
        repeat: true
        onTriggered: root.refresh(false)
    }
    Timer {
        id: noticeTimer
        interval: 3200
        onTriggered: root.notice = ""
    }

    Component.onCompleted: {
        refresh(false)
        refresh(true)
    }
    onExpandedChanged: {
        now = Date.now()
        if (!root.expanded) return
        if (inTray) {
            // keyboard shortcut or a forwarded activation: use our own popup
            root.expanded = false
            trayPopup.visible = true
            return
        }
        refresh(true)
    }

    // ---- plasmoid surface ----------------------------------------------------
    Plasmoid.icon: "codex-swap"
    Plasmoid.status: PlasmaCore.Types.ActiveStatus
    // The system tray manages expansion when the applet leaves this unset.
    preferredRepresentation: squareIcon ? null : (onDesktop ? fullRepresentation : compactRepresentation)
    Plasmoid.backgroundHints: PlasmaCore.Types.DefaultBackground | PlasmaCore.Types.ConfigurableBackground
    compactRepresentation: CompactRepresentation {}
    fullRepresentation: PopupContent {}

    toolTipMainText: activeAccount ? "Codex · " + labelFor(activeAccount) : "Codex"
    // A problem comes first, on its own line; then the limits (with the
    // reading's age when it isn't fresh), then where the switch stands.
    toolTipSubText: {
        const a = activeAccount
        const lines = []
        if (a && a.usageStatus === "auth_rejected") lines.push("Sign in again: this login was revoked or has run out")
        else if (errorText) lines.push(errorText)
        else if (a && a.usageStatus !== "ok" && L.statusText(a)) lines.push(L.statusText(a))
        const u = L.usageOf(a)
        if (u) {
            const parts = L.windowsOf(u).map(w => w.label.toLowerCase() + " " + Math.round(Math.max(0, L.pct(w.w))) + "% used")
            if (L.isStale(a)) parts.push(L.ageText(a, now).replace(/^updated/, "read"))
            lines.push(parts.join("  ·  "))
        }
        if (hotswap.pending) lines.push("Codex restarts when chats are idle")
        else if (hotswap.stale) lines.push("Chats still on the previous account")
        return lines.filter(l => l).join("\n")
    }

    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: "Refresh"
            icon.name: "view-refresh"
            onTriggered: root.refresh(true)
        },
        PlasmaCore.Action {
            text: "Switch to Best Account"
            icon.name: "go-next"
            onTriggered: root.switchBest()
        },
        PlasmaCore.Action {
            text: root.hotswap.pending ? "Restart Codex Now" : "Restart Codex"
            icon.name: "view-refresh"
            enabled: root.hotswap.running
            onTriggered: root.restartCodex()
        },
        PlasmaCore.Action {
            text: "Keep Chats on the Previous Account"
            icon.name: "dialog-cancel"
            visible: !!root.hotswap.pending
            onTriggered: root.cancelRestart()
        },
        PlasmaCore.Action {
            text: "Add Account…"
            icon.name: "list-add-user"
            onTriggered: root.signIn()
        },
        PlasmaCore.Action {
            text: "Open codex-auth Dashboard"
            icon.name: "utilities-terminal"
            onTriggered: root.inTerminal("list --live")
        }
    ]
}

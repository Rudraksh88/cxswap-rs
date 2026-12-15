.pragma library
// Pure helpers over `cxswap list --json` rows (the row schema of cswap's
// list --json, with Codex's limit windows), shared by the widget and the
// design harness.

function usageOf(a) {
    if (!a) return null
    return a.usage || a.lastGoodUsage || null
}

function isStale(a) {
    return !!a && !a.usage && !!a.lastGoodUsage
}

function pct(w) {
    return w && w.pct !== null && w.pct !== undefined ? w.pct : -1
}

// "5h", "7d", or "w<minutes>" for other windows
function windowKey(w) {
    const m = w ? Math.round(w.windowMinutes || 0) : 0
    if (m === 300) return "5h"
    if (m === 10080) return "7d"
    return "w" + m
}

// The window closest to its limit: {key, label, pct, w}
function binding(u) {
    if (!u) return null
    let best = null
    for (const w of (u.windows || [])) {
        const p = pct(w)
        if (p >= 0 && (best === null || p > best.pct)) best = { key: windowKey(w), label: w.label, pct: p, w: w }
    }
    return best
}

function firstToken(local) {
    const t = local.split(/[._+\-0-9]+/).filter(x => x.length > 1)[0] || local
    return t.charAt(0).toUpperCase() + t.slice(1)
}

// Alias, else a friendly first name from the address ("rinku.tripathi4000"
// -> "Rinku"); two accounts that would share one keep their full local part.
function displayName(a, accounts) {
    if (!a) return ""
    if (a.alias) return a.alias
    const local = a.email.split("@")[0]
    const mine = firstToken(local)
    for (const o of (accounts || []))
        if (o.email !== a.email && !o.alias && firstToken(o.email.split("@")[0]) === mine) return local
    return mine
}

function ageText(a, now) {
    if (!a) return ""
    const stamp = a.usageFetchedAt || a.lastGoodFetchedAt
    if (!stamp) return "never updated"
    const s = Math.max(0, (now - Date.parse(stamp)) / 1000)
    if (s < 60) return "updated just now"
    if (s < 3600) return "updated " + Math.floor(s / 60) + "m ago"
    if (s < 86400) return "updated " + Math.floor(s / 3600) + "h ago"
    return "updated " + Math.floor(s / 86400) + "d ago"
}

function statusText(a) {
    if (!a) return ""
    switch (a.usageStatus) {
    case "ok": return ""
    case "token_expired": return "Stored token expired. Codex renews it once you switch here."
    case "auth_rejected": return "OpenAI turned this login away. Switch to it, or sign in again."
    case "api_key": return "API-key account: no plan limits to show."
    case "no_credentials": return "No stored login for this account."
    default:
        if (a.usageError === "http-429") return "Usage endpoint is rate-limited. Showing the last reading."
        if (a.usageError === "timeout" || a.usageError === "network") return "Couldn't reach OpenAI. Showing the last reading."
        if (!a.usageError && a.lastGoodUsage) return ""
        return a.usageError ? "Usage unavailable (" + a.usageError + ")." : "Usage unavailable."
    }
}

// The highest use among a reading's windows as of `now`: a window whose
// reset has passed since the reading counts as empty. -1 when unknown.
function usedNow(u, now) {
    let worst = -1
    for (const w of (u ? u.windows || [] : [])) {
        const s = secondsToReset(w, now)
        const p = !isNaN(s) && s <= 0 ? 0 : pct(w)
        if (p > worst) worst = p
    }
    return worst
}

// The account with the most room, if it has more than the active one.
// Old readings count too (an account unused for days has its limits reset),
// and so does an expired stored token: Codex renews it after the switch.
function bestCandidate(accounts, active, now) {
    const t = now || Date.now()
    const cur = active ? usedNow(usageOf(active), t) : -1
    let best = null
    for (const a of accounts) {
        if (a.active || a.disabled) continue
        if (["ok", "token_expired", "unavailable"].indexOf(a.usageStatus) < 0) continue
        const p = usedNow(usageOf(a), t)
        if (p < 0) continue
        if (best === null || p < best.pct) best = { acct: a, pct: p }
    }
    if (!best || (cur >= 0 && best.pct >= cur)) return null
    return best
}

function initial(a) {
    return firstToken(a.email.split("@")[0]).charAt(0).toUpperCase()
}

// Every limit window of a reading, in the API's order (primary, then
// secondary): [{key, label, w}]
function windowsOf(u) {
    const out = []
    if (!u) return out
    for (const w of (u.windows || [])) out.push({ key: windowKey(w), label: w.label, w: w })
    return out
}

// The hotswap block of the payload, with defaults.
function hotswapOf(payload) {
    const h = payload && payload.hotswap ? payload.hotswap : {}
    return {
        running: h.daemon === "running",
        busy: h.busyThreads || 0,
        loaded: h.loadedThreads || 0,
        pending: h.pending || null,
        stale: !!h.daemonStale,
        daemonEmail: h.daemonAccountEmail || "",
        lastRestart: h.lastRestart || null
    }
}

// format_countdown (as in cswap): "6d 8h", "3h 52m", "45m"
function formatCountdown(seconds) {
    const t = Math.max(0, Math.floor(seconds))
    const d = Math.floor(t / 86400), h = Math.floor(t % 86400 / 3600), m = Math.floor(t % 3600 / 60)
    if (d > 0) return d + "d " + h + "h"
    if (h > 0) return h + "h " + m + "m"
    return m + "m"
}

// Seconds until a window resets, from its resetsAt (live, unlike the
// countdown string, which is as old as the payload); NaN when unknown.
function secondsToReset(w, now) {
    if (!w || !w.resetsAt) return NaN
    // JS dates take at most milliseconds
    const t = Date.parse(String(w.resetsAt).replace(/\.(\d{3})\d+/, ".$1"))
    return isNaN(t) ? NaN : (t - now) / 1000
}

// One limit window as a line: {pct (0-100 for the bar), text (right side)}.
// A window whose reset has passed since the reading shows as reset, empty.
function windowLine(entry, now) {
    const w = entry.w
    if (entry.spend) {
        const p = pct(w)
        return { pct: Math.max(p, 0), text: "$" + Number(w.used).toFixed(2) + " of $" + Number(w.limit).toFixed(0) }
    }
    const s = secondsToReset(w, now)
    if (!isNaN(s) && s <= 0) return { pct: 0, text: "reset" }
    const p = pct(w)
    const cd = !isNaN(s) ? formatCountdown(s) : (w.countdown || "")
    return { pct: Math.max(p, 0), text: (p < 0 ? "—" : Math.round(p) + "%") + (cd ? " · resets " + cd : "") }
}

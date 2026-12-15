//! `cxswap list`: the widget's JSON (row schema shared with cswap's
//! `list --json`, so the same QML reads both) and a terminal table.

use std::collections::HashMap;

use serde_json::{json, Map, Value};

use crate::daemon;
use crate::hotswap;
use crate::registry::{self, Account};
use crate::usage::{self, Entry};
use crate::util::{iso_z, now_s};

fn window_label(minutes: Option<f64>) -> String {
    match minutes.map(|m| m.round() as i64) {
        Some(300) => "5-hour".into(),
        Some(10080) => "Weekly".into(),
        Some(1440) => "Daily".into(),
        Some(m) if m > 0 && m % 1440 == 0 => format!("{}-day", m / 1440),
        Some(m) if m > 0 && m % 60 == 0 => format!("{}-hour", m / 60),
        Some(m) if m > 0 => format!("{m}-minute"),
        _ => "Limit".into(),
    }
}

fn window_json(w: &Value) -> Value {
    let minutes = w.get("minutes").and_then(Value::as_f64);
    let mut o = Map::new();
    o.insert("label".into(), json!(window_label(minutes)));
    o.insert("pct".into(), w.get("pct").cloned().unwrap_or(Value::Null));
    o.insert("windowMinutes".into(), json!(minutes));
    if let Some(r) = w.get("resets_at").and_then(Value::as_f64) {
        o.insert("resetsAt".into(), json!(iso_z(r)));
    }
    Value::Object(o)
}

/// {windows: [...], fiveHour?, sevenDay?, resetCredits?, credits?}
fn usage_json(u: &Value) -> Value {
    let raw: Vec<&Value> = u.get("windows").and_then(Value::as_array).map(|a| a.iter().collect()).unwrap_or_default();
    let mut o = Map::new();
    let windows: Vec<Value> = raw.iter().map(|w| window_json(w)).collect();
    for (w, j) in raw.iter().zip(&windows) {
        match w.get("minutes").and_then(Value::as_f64).map(|m| m.round() as i64) {
            Some(300) => {
                o.insert("fiveHour".into(), j.clone());
            }
            Some(10080) => {
                o.insert("sevenDay".into(), j.clone());
            }
            _ => {}
        }
    }
    o.insert("windows".into(), Value::Array(windows));
    if let Some(n) = u.get("reset_credits").and_then(Value::as_f64) {
        o.insert("resetCredits".into(), json!(n as i64));
    }
    if let Some(c) = u.get("credits").filter(|c| c.is_object()) {
        o.insert("credits".into(), c.clone());
    }
    Value::Object(o)
}

fn plan_label(plan: &str) -> String {
    match plan {
        "" => String::new(),
        "business_premium" => "Business+".into(),
        "enterprise_automation" => "Enterprise".into(),
        "edu_plus" => "Edu+".into(),
        "prolite" => "Pro Lite".into(),
        "promax" => "Pro Max".into(),
        p => {
            let mut c = p.chars();
            c.next().map(|f| f.to_uppercase().collect::<String>() + c.as_str()).unwrap_or_default().replace('_', " ")
        }
    }
}

fn row(a: &Account, e: Option<&Entry>, now: f64) -> Value {
    let mut r = Map::new();
    r.insert("number".into(), json!(a.number));
    r.insert("accountKey".into(), json!(a.key));
    r.insert("email".into(), json!(a.email));
    if !a.alias.is_empty() {
        r.insert("alias".into(), json!(a.alias));
    }
    if !a.account_name.is_empty() {
        r.insert("accountName".into(), json!(a.account_name));
    }
    r.insert("active".into(), json!(a.active));
    // the usage response's plan is newer than the registry's
    let plan = e
        .and_then(|e| e.usage.as_ref().or(e.last_good.as_ref()))
        .and_then(|u| u.get("plan_type").and_then(Value::as_str))
        .filter(|p| !p.is_empty() && *p != "unknown")
        .unwrap_or(a.plan.as_str());
    r.insert("plan".into(), json!({"label": plan_label(plan), "tier": plan}));
    if let Ok(t) = registry::tokens_for(a) {
        if let Some(exp) = t.expires_at {
            r.insert("tokenExpiresAt".into(), json!(iso_z(exp)));
        }
    }

    let fallback = a.last_usage.as_ref().and_then(usage::from_registry);
    match e {
        Some(e) if e.status == "ok" && e.usage.is_some() => {
            r.insert("usageStatus".into(), json!("ok"));
            r.insert("usage".into(), usage_json(e.usage.as_ref().unwrap()));
            if let Some(at) = e.fetched_at {
                r.insert("usageFetchedAt".into(), json!(iso_z(at)));
                r.insert("usageAgeSeconds".into(), json!(((now - at) * 10.0).round() / 10.0));
            }
        }
        _ => {
            let status = e.map(|e| e.status.as_str()).unwrap_or("unavailable");
            r.insert("usageStatus".into(), json!(status));
            r.insert("usage".into(), Value::Null);
            if let Some(err) = e.and_then(|e| e.error.as_ref()) {
                r.insert("usageError".into(), json!(err));
            }
            let last = e.and_then(|e| e.last_good.clone().zip(e.last_good_at)).or_else(|| fallback.zip(a.last_usage_at));
            if let Some((u, at)) = last {
                r.insert("lastGoodUsage".into(), usage_json(&u));
                r.insert("lastGoodFetchedAt".into(), json!(iso_z(at)));
                r.insert("lastGoodAgeSeconds".into(), json!(((now - at) * 10.0).round() / 10.0));
            }
        }
    }
    Value::Object(r)
}

pub fn hotswap_line(st: &Value) -> String {
    let busy = st.get("busyThreads").and_then(Value::as_u64).unwrap_or(0);
    let loaded = st.get("loadedThreads").and_then(Value::as_u64).unwrap_or(0);
    let email = st.get("daemonAccountEmail").and_then(Value::as_str).unwrap_or("?");
    let mut line = match st.get("daemon").and_then(Value::as_str) {
        Some("running") => format!("Codex daemon: on {email}, {loaded} chat{} loaded, {busy} busy", if loaded == 1 { "" } else { "s" }),
        Some("stopped") => "Codex daemon: not running".into(),
        _ => "Codex daemon: not answering".into(),
    };
    if let Some(p) = st.get("pending").filter(|p| p.is_object()) {
        let t = p.get("targetEmail").and_then(Value::as_str).unwrap_or("?");
        line.push_str(&format!("\nRestart pending: switches to {t} when no chat is busy (`cxswap restart` now, `cxswap cancel` to drop)"));
    } else if st.get("daemonStale").and_then(Value::as_bool) == Some(true) {
        line.push_str("\nRunning chats still use the previous account: `cxswap restart` applies the switch");
    }
    line
}

fn cell(w: Option<&Value>, now: f64) -> String {
    let Some(w) = w else { return "-".into() };
    let pct = w.get("pct").and_then(Value::as_f64).map(|p| format!("{}%", p.round())).unwrap_or("-".into());
    let reset = w
        .get("resetsAt")
        .and_then(Value::as_str)
        .and_then(|s| chrono::DateTime::parse_from_rfc3339(s).ok())
        .map(|t| {
            let secs = t.timestamp() as f64 - now;
            if secs <= 0.0 {
                return String::new();
            }
            let local = t.with_timezone(&chrono::Local);
            if secs < 86400.0 { local.format("%H:%M").to_string() } else { local.format("%b %-d %H:%M").to_string() }
        });
    match reset {
        Some(r) if r.is_empty() => "reset".into(),
        Some(r) => format!("{pct} ({r})"),
        None => pct,
    }
}

fn age_text(s: f64) -> String {
    if s < 3600.0 {
        format!("{}m", (s / 60.0).floor())
    } else if s < 86400.0 {
        format!("{}h", (s / 3600.0).floor())
    } else {
        format!("{}d", (s / 86400.0).floor())
    }
}

pub fn list(fetch: bool, force: bool, json_mode: bool) -> i32 {
    let reg = match registry::load() {
        Ok(r) => r,
        Err(e) => {
            if json_mode {
                println!("{}", json!({"schemaVersion": 1, "error": {"type": "registry", "message": e}}));
            } else {
                eprintln!("cxswap: {e}");
            }
            return 1;
        }
    };
    // the usage requests and the daemon probe run side by side
    let (cache, probe): (HashMap<String, Entry>, daemon::Probe) = std::thread::scope(|s| {
        let p = s.spawn(daemon::probe);
        let c = usage::readings(&reg, fetch, force, usage::DEFAULT_MAX_AGE_S);
        (c, p.join().unwrap_or(daemon::Probe::Unknown("probe panicked".into())))
    });
    let now = now_s();
    let rows: Vec<Value> = reg.accounts.iter().map(|a| row(a, cache.get(&a.key), now)).collect();
    let active = reg.accounts.iter().find(|a| a.active);
    let hot = hotswap::state_json(&probe, active);
    let due = usage::fetch_due_in(&reg, &cache, now, usage::DEFAULT_MAX_AGE_S).map(|d| (d * 10.0).round() / 10.0);

    if json_mode {
        println!(
            "{}",
            json!({
                "schemaVersion": 1,
                "activeAccountNumber": active.map(|a| a.number),
                "fetchDueInSeconds": due,
                "accounts": rows,
                "hotswap": hot,
            })
        );
        return 0;
    }

    let email_w = reg.accounts.iter().map(|a| a.email.len() + if a.alias.is_empty() { 0 } else { a.alias.len() + 3 }).max().unwrap_or(7).max(7);
    println!("    #  {:<email_w$}  {:<9}  {:<20}  {:<22}  {}", "ACCOUNT", "PLAN", "5H USED", "WEEKLY USED", "NOTE");
    for (a, r) in reg.accounts.iter().zip(&rows) {
        let name = if a.alias.is_empty() { a.email.clone() } else { format!("{} ({})", a.alias, a.email) };
        let u = r.get("usage").filter(|u| u.is_object()).or_else(|| r.get("lastGoodUsage"));
        let status = r.get("usageStatus").and_then(Value::as_str).unwrap_or("");
        let note = match status {
            "ok" => String::new(),
            "token_expired" => "token expired".into(),
            "auth_rejected" => "login rejected".into(),
            "no_credentials" => "no stored login".into(),
            "api_key" => "API key".into(),
            _ => match (r.get("usageError").and_then(Value::as_str), r.get("lastGoodAgeSeconds").and_then(Value::as_f64)) {
                (Some(e), _) => format!("stale ({e})"),
                (None, Some(age)) => format!("codex-auth reading, {} old", age_text(age)),
                (None, None) => "no reading".into(),
            },
        };
        println!(
            "{}  {:>2}  {:<email_w$}  {:<9}  {:<20}  {:<22}  {}",
            if a.active { "*" } else { " " },
            a.number,
            name,
            r.pointer("/plan/label").and_then(Value::as_str).unwrap_or(""),
            cell(u.and_then(|u| u.get("fiveHour")), now),
            cell(u.and_then(|u| u.get("sevenDay")), now),
            note
        );
    }
    println!("\n{}", hotswap_line(&hot));
    0
}

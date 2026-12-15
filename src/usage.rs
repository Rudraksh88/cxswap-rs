//! Usage readings for every account, from the endpoint codex-auth and Codex
//! use (`GET /backend-api/wham/usage`), cached in ~/.cache/cxswap/usage.json.
//!
//! Read-only on the account side: no token is ever refreshed here (a
//! refresh rotates the refresh token, and Codex owns that for the active
//! account). An expired access token is reported, not renewed.

use std::collections::HashMap;
use std::path::PathBuf;

use serde_json::{json, Map, Value};

use crate::registry::{self, Account, Registry};
use crate::util::{self, now_s};

const USAGE_URL: &str = "https://chatgpt.com/backend-api/wham/usage";
/// A reading younger than this is reused instead of asking again.
pub const DEFAULT_MAX_AGE_S: f64 = 60.0;
/// After HTTP 429 the account is left alone this long.
const RATE_LIMIT_BACKOFF_S: f64 = 300.0;

#[derive(Clone, Debug, Default)]
pub struct Entry {
    pub fetched_at: Option<f64>,
    /// ok | token_expired | auth_rejected | no_credentials | api_key | unavailable
    pub status: String,
    pub error: Option<String>,
    pub usage: Option<Value>,
    pub last_good: Option<Value>,
    pub last_good_at: Option<f64>,
}

fn cache_path() -> PathBuf {
    util::home_scoped("usage")
}

fn entry_from(v: &Value) -> Entry {
    Entry {
        fetched_at: v.get("fetched_at").and_then(Value::as_f64),
        status: v.get("status").and_then(Value::as_str).unwrap_or("unavailable").to_string(),
        error: v.get("error").and_then(Value::as_str).map(str::to_string),
        usage: v.get("usage").filter(|u| u.is_object()).cloned(),
        last_good: v.get("last_good").filter(|u| u.is_object()).cloned(),
        last_good_at: v.get("last_good_at").and_then(Value::as_f64),
    }
}

fn entry_json(e: &Entry) -> Value {
    json!({
        "fetched_at": e.fetched_at,
        "status": e.status,
        "error": e.error,
        "usage": e.usage,
        "last_good": e.last_good,
        "last_good_at": e.last_good_at,
    })
}

pub fn load_cache() -> HashMap<String, Entry> {
    util::read_json(&cache_path())
        .and_then(|v| v.as_object().cloned())
        .map(|m| m.iter().map(|(k, v)| (k.clone(), entry_from(v))).collect())
        .unwrap_or_default()
}

fn save_cache(cache: &HashMap<String, Entry>, reg: &Registry) {
    // keep only accounts codex-auth still knows
    let mut m = Map::new();
    for a in &reg.accounts {
        if let Some(e) = cache.get(&a.key) {
            m.insert(a.key.clone(), entry_json(e));
        }
    }
    if let Err(e) = util::write_json(&cache_path(), &Value::Object(m)) {
        util::log(format!("cannot write the usage cache: {e}"));
    }
}

fn num(v: Option<&Value>) -> Option<f64> {
    match v? {
        Value::Number(n) => n.as_f64(),
        Value::String(s) => s.trim().parse().ok(),
        _ => None,
    }
}

/// The API's window: {used_percent, limit_window_seconds, reset_at | reset_after_seconds}.
fn api_window(w: Option<&Value>, at: f64) -> Option<Value> {
    let w = w?.as_object()?;
    let pct = num(w.get("used_percent"))?;
    let minutes = num(w.get("limit_window_seconds")).map(|s| (s / 60.0).ceil());
    let resets_at = num(w.get("reset_at")).or_else(|| num(w.get("reset_after_seconds")).map(|s| at + s));
    Some(json!({"pct": pct, "minutes": minutes, "resets_at": resets_at}))
}

/// codex-auth's stored window: {used_percent, window_minutes, resets_at}.
fn stored_window(w: Option<&Value>) -> Option<Value> {
    let w = w?.as_object()?;
    let pct = num(w.get("used_percent"))?;
    Some(json!({"pct": pct, "minutes": num(w.get("window_minutes")), "resets_at": num(w.get("resets_at"))}))
}

fn credits(v: Option<&Value>) -> Value {
    match v.and_then(Value::as_object) {
        Some(c) => json!({
            "has_credits": c.get("has_credits").and_then(Value::as_bool).unwrap_or(false),
            "unlimited": c.get("unlimited").and_then(Value::as_bool).unwrap_or(false),
            "balance": c.get("balance").map(|b| match b { Value::String(s) => s.clone(), other => other.to_string() }),
        }),
        None => Value::Null,
    }
}

/// Normalised reading: {windows: [{pct, minutes, resets_at}], plan_type,
/// reset_credits, credits}. None when the body holds no limit data.
pub fn parse_api(body: &Value, at: f64) -> Option<Value> {
    let rl = body.get("rate_limit");
    let windows: Vec<Value> = [api_window(rl.and_then(|r| r.get("primary_window")), at), api_window(rl.and_then(|r| r.get("secondary_window")), at)]
        .into_iter()
        .flatten()
        .collect();
    let reset_credits = body.get("rate_limit_reset_credits").and_then(|r| num(r.get("available_count")));
    if windows.is_empty() && reset_credits.is_none() {
        return None;
    }
    Some(json!({
        "windows": windows,
        "plan_type": body.get("plan_type").and_then(Value::as_str),
        "reset_credits": reset_credits,
        "credits": credits(body.get("credits")),
    }))
}

pub fn from_registry(last: &Value) -> Option<Value> {
    let windows: Vec<Value> = [stored_window(last.get("primary")), stored_window(last.get("secondary"))].into_iter().flatten().collect();
    if windows.is_empty() {
        return None;
    }
    Some(json!({
        "windows": windows,
        "plan_type": last.get("plan_type").and_then(Value::as_str),
        "reset_credits": num(last.get("reset_credits")),
        "credits": credits(last.get("credits")),
    }))
}

fn needs_fetch(e: Option<&Entry>, now: f64, max_age: f64) -> bool {
    let Some(e) = e else { return true };
    let Some(at) = e.fetched_at else { return true };
    let age = now - at;
    if e.error.as_deref() == Some("http-429") {
        return age >= RATE_LIMIT_BACKOFF_S;
    }
    age >= max_age
}

fn fetch_one(a: &Account, prev: Option<&Entry>) -> Entry {
    let now = now_s();
    let mut e = Entry {
        fetched_at: Some(now),
        last_good: prev.and_then(|p| p.last_good.clone()),
        last_good_at: prev.and_then(|p| p.last_good_at),
        ..Default::default()
    };
    let tokens = match registry::tokens_for(a) {
        Ok(t) => t,
        Err(status) => {
            e.status = status.to_string();
            return e;
        }
    };
    if tokens.expires_at.is_some_and(|exp| exp < now + 30.0) {
        e.status = "token_expired".into();
        return e;
    }
    let headers = [("ChatGPT-Account-Id", tokens.account_id.as_str()), ("Accept", "application/json")];
    match crate::http::get(USAGE_URL, &tokens.access, &headers, 8.0) {
        Ok(r) if r.status == 200 => match serde_json::from_slice::<Value>(&r.body).ok().and_then(|b| parse_api(&b, now)) {
            Some(u) => {
                e.status = "ok".into();
                e.last_good = Some(u.clone());
                e.last_good_at = Some(now);
                e.usage = Some(u);
            }
            None => {
                e.status = "unavailable".into();
                e.error = Some("no-data".into());
            }
        },
        Ok(r) if r.status == 401 || r.status == 403 => {
            e.status = "auth_rejected".into();
            e.error = Some(format!("http-{}", r.status));
        }
        Ok(r) => {
            e.status = "unavailable".into();
            e.error = Some(format!("http-{}", r.status));
        }
        Err(kind) => {
            e.status = "unavailable".into();
            e.error = Some(kind);
        }
    }
    e
}

/// Seconds until `list` sends a usage request again (0: the next call
/// will), or None when no account can send one (expired or missing tokens).
/// The widget uses it to tell a network refresh from a cache hit up front.
pub fn fetch_due_in(reg: &Registry, cache: &HashMap<String, Entry>, now: f64, max_age: f64) -> Option<f64> {
    reg.accounts
        .iter()
        .filter_map(|a| {
            let t = registry::tokens_for(a).ok()?;
            if t.expires_at.is_some_and(|exp| exp < now + 30.0) {
                return None;
            }
            let Some(at) = cache.get(&a.key).and_then(|e| e.fetched_at) else { return Some(0.0) };
            let wait = if cache.get(&a.key).and_then(|e| e.error.as_deref()) == Some("http-429") { RATE_LIMIT_BACKOFF_S } else { max_age };
            Some((at + wait - now).max(0.0))
        })
        .fold(None, |m: Option<f64>, d| Some(m.map_or(d, |m| m.min(d))))
}

/// Readings for every account; asks the endpoint for those older than
/// `max_age` (all of them with `force`), several at once, one connection.
/// Concurrent callers queue on a lock and then reuse the fresh readings.
pub fn readings(reg: &Registry, fetch: bool, force: bool, max_age: f64) -> HashMap<String, Entry> {
    if !fetch {
        return load_cache();
    }
    let _guard = util::lock("fetch.lock");
    let mut cache = load_cache();
    let now = now_s();
    let due: Vec<&Account> = reg.accounts.iter().filter(|a| force || needs_fetch(cache.get(&a.key), now, max_age)).collect();
    if due.is_empty() {
        return cache;
    }
    let fresh: Vec<(String, Entry)> = std::thread::scope(|s| {
        let handles: Vec<_> = due
            .iter()
            .map(|a| {
                let prev = cache.get(&a.key).cloned();
                s.spawn(move || (a.key.clone(), fetch_one(a, prev.as_ref())))
            })
            .collect();
        handles.into_iter().filter_map(|h| h.join().ok()).collect()
    });
    for (k, e) in fresh {
        cache.insert(k, e);
    }
    save_cache(&cache, reg);
    cache
}

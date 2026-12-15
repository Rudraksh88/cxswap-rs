//! codex-auth's account store, read-only: `<codex_home>/accounts/registry.json`
//! and one `<base64url(account_key)>.auth.json` snapshot per account.
//! codex-auth stays the only writer; cxswap never edits these files.

use std::path::PathBuf;

use base64::Engine;
use serde_json::Value;

use crate::util;

#[derive(Clone, Debug)]
pub struct Account {
    pub number: usize,
    pub key: String,
    pub account_id: String,
    pub email: String,
    pub alias: String,
    pub account_name: String,
    pub plan: String,
    pub auth_mode: String,
    pub active: bool,
    /// codex-auth's own last reading, used until cxswap has one.
    pub last_usage: Option<Value>,
    pub last_usage_at: Option<f64>,
}

pub struct Registry {
    pub accounts: Vec<Account>,
}

pub fn accounts_dir() -> PathBuf {
    util::codex_home().join("accounts")
}

pub fn registry_path() -> PathBuf {
    accounts_dir().join("registry.json")
}

pub fn snapshot_path(key: &str) -> PathBuf {
    let name = base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(key.as_bytes());
    accounts_dir().join(format!("{name}.auth.json"))
}

fn s(v: &Value, k: &str) -> String {
    v.get(k).and_then(Value::as_str).unwrap_or_default().to_string()
}

pub fn load() -> Result<Registry, String> {
    let path = registry_path();
    let text = std::fs::read_to_string(&path).map_err(|e| {
        if e.kind() == std::io::ErrorKind::NotFound {
            format!("No codex-auth accounts yet ({} is missing). Add one with `codex-auth login`.", path.display())
        } else {
            format!("Cannot read {}: {e}", path.display())
        }
    })?;
    let doc: Value = serde_json::from_str(&text).map_err(|e| format!("{} is not valid JSON: {e}", path.display()))?;
    let active_key = doc.get("active_account_key").and_then(Value::as_str).map(str::to_string);
    let mut accounts: Vec<Account> = doc
        .get("accounts")
        .and_then(Value::as_array)
        .map(|rows| {
            rows.iter()
                .filter(|r| r.is_object())
                .map(|r| {
                    let key = s(r, "account_key");
                    Account {
                        number: 0,
                        active: active_key.as_deref() == Some(key.as_str()),
                        account_id: s(r, "chatgpt_account_id"),
                        email: s(r, "email"),
                        alias: s(r, "alias"),
                        account_name: s(r, "account_name"),
                        plan: s(r, "plan"),
                        auth_mode: s(r, "auth_mode"),
                        last_usage: r.get("last_usage").filter(|v| v.is_object()).cloned(),
                        last_usage_at: r.get("last_usage_at").and_then(Value::as_f64),
                        key,
                    }
                })
                .collect()
        })
        .unwrap_or_default();
    // codex-auth numbers its rows in email order
    accounts.sort_by(|a, b| {
        (a.email.to_lowercase(), a.account_name.to_lowercase(), a.key.clone()).cmp(&(b.email.to_lowercase(), b.account_name.to_lowercase(), b.key.clone()))
    });
    for (i, a) in accounts.iter_mut().enumerate() {
        a.number = i + 1;
    }
    Ok(Registry { accounts })
}

/// What a usage request needs, or why there is nothing to send.
pub struct Tokens {
    pub access: String,
    pub account_id: String,
    pub expires_at: Option<f64>,
}

pub fn jwt_claims(token: &str) -> Option<Value> {
    let payload = token.split('.').nth(1)?;
    let bytes = base64::engine::general_purpose::URL_SAFE_NO_PAD.decode(payload.trim_end_matches('=')).ok()?;
    serde_json::from_slice(&bytes).ok()
}

fn tokens_of(doc: &Value) -> Option<(String, String)> {
    let t = doc.get("tokens")?;
    let access = t.get("access_token")?.as_str()?.to_string();
    let mut account = t.get("account_id").and_then(Value::as_str).unwrap_or_default().to_string();
    if account.is_empty() {
        account = jwt_claims(&access)
            .and_then(|c| c.get("https://api.openai.com/auth")?.get("chatgpt_account_id")?.as_str().map(str::to_string))
            .unwrap_or_default();
    }
    (!access.is_empty()).then_some((access, account))
}

/// The active account reads the live `auth.json` (Codex keeps it refreshed)
/// when it still belongs to that account; others read their snapshot.
/// Err is a usage status: "api_key" or "no_credentials".
pub fn tokens_for(a: &Account) -> Result<Tokens, &'static str> {
    if a.auth_mode == "apikey" {
        return Err("api_key");
    }
    let mut found: Option<(String, String)> = None;
    if a.active {
        if let Some(doc) = util::read_json(&util::codex_home().join("auth.json")) {
            if let Some((access, account)) = tokens_of(&doc) {
                if account == a.account_id {
                    found = Some((access, account));
                }
            }
        }
    }
    if found.is_none() {
        found = util::read_json(&snapshot_path(&a.key)).as_ref().and_then(tokens_of);
    }
    let (access, account_id) = found.ok_or("no_credentials")?;
    let account_id = if account_id.is_empty() { a.account_id.clone() } else { account_id };
    let expires_at = jwt_claims(&access).and_then(|c| c.get("exp")?.as_f64());
    Ok(Tokens { access, account_id, expires_at })
}

/// A switch selector: the cxswap number, an account key, email or alias.
/// None means "let codex-auth match it".
pub fn resolve<'a>(reg: &'a Registry, sel: &str) -> Option<&'a Account> {
    if let Ok(n) = sel.parse::<usize>() {
        return reg.accounts.iter().find(|a| a.number == n);
    }
    let lower = sel.to_lowercase();
    reg.accounts
        .iter()
        .find(|a| a.key == sel)
        .or_else(|| {
            let by_email: Vec<_> = reg.accounts.iter().filter(|a| a.email.to_lowercase() == lower).collect();
            (by_email.len() == 1).then(|| by_email[0])
        })
        .or_else(|| reg.accounts.iter().find(|a| !a.alias.is_empty() && a.alias.to_lowercase() == lower))
}

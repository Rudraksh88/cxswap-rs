//! Switching so running Codex chats follow: codex-auth swaps the files, then
//! the daemon restarts once no chat is mid-turn (a restart cuts a running
//! turn short in every chat). While chats are busy a detached waiter polls
//! the daemon and restarts it when all of them have been idle for two polls
//! in a row; `cxswap restart` does it at once, `cxswap cancel` drops it.

use std::os::unix::process::CommandExt;
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::time::Duration;

use serde_json::{json, Value};

use crate::daemon::{self, Probe};
use crate::registry::{self, Account};
use crate::util::{self, iso_z, now_s};

const POLL: Duration = Duration::from_millis(1500);

fn pending_path() -> PathBuf {
    util::home_scoped("pending")
}

fn last_path() -> PathBuf {
    util::home_scoped("last-restart")
}

fn read_pending_raw() -> Option<Value> {
    util::read_json(&pending_path()).filter(Value::is_object)
}

/// The pending restart, if its waiter is still alive (a dead waiter's note
/// is removed).
pub fn pending() -> Option<Value> {
    let p = read_pending_raw()?;
    let pid = p.get("pid").and_then(Value::as_i64).unwrap_or(0);
    if util::pid_alive(pid) {
        Some(p)
    } else {
        let _ = std::fs::remove_file(pending_path());
        None
    }
}

fn clear_pending() {
    let _ = std::fs::remove_file(pending_path());
}

pub fn last_restart() -> Option<Value> {
    util::read_json(&last_path()).filter(Value::is_object)
}

fn record_restart(outcome: &Result<String, String>, target: Option<&str>) {
    let v = match outcome {
        Ok(s) => json!({"at": iso_z(now_s()), "ok": true, "status": s, "target": target}),
        Err(e) => json!({"at": iso_z(now_s()), "ok": false, "message": e, "target": target}),
    };
    let _ = util::write_json(&last_path(), &v);
}

/// What `list --json` and `status --json` report under "hotswap".
pub fn state_json(probe: &Probe, active: Option<&Account>) -> Value {
    let (daemon, loaded, busy, email, stale) = match probe {
        Probe::Stopped => ("stopped", 0, 0, None, false),
        Probe::Unknown(_) => ("unknown", 0, 0, None, false),
        Probe::Running(s) => {
            // the daemon still serves another account than the active one
            let stale = match (active, &s.account_id, &s.account_email) {
                (Some(a), Some(id), _) if !a.account_id.is_empty() => id != &a.account_id,
                (Some(a), None, Some(e)) => !e.eq_ignore_ascii_case(&a.email),
                _ => false,
            };
            ("running", s.loaded, s.busy, s.account_email.clone(), stale)
        }
    };
    let pending = pending();
    let error = match probe {
        Probe::Unknown(e) => Some(e.clone()),
        _ => None,
    };
    json!({
        "daemon": daemon,
        "daemonError": error,
        "daemonAccountEmail": email,
        "daemonStale": stale && pending.is_none(),
        "loadedThreads": loaded,
        "busyThreads": busy,
        "pending": pending.map(|p| json!({
            "targetEmail": p.get("target_email"),
            "targetKey": p.get("target_key"),
            "since": p.get("since"),
            "busyThreads": p.get("busy"),
        })),
        "lastRestart": last_restart(),
    })
}

fn codex_auth_bin() -> Option<PathBuf> {
    if let Some(p) = std::env::var_os("CXSWAP_CODEX_AUTH").filter(|v| !v.is_empty()) {
        return Some(PathBuf::from(p));
    }
    // the native binary skips the node launcher's ~25 ms
    let native = util::home().join(".bun/install/global/node_modules/@loongphy/codex-auth-linux-x64/bin/codex-auth");
    util::find_program("codex-auth", &[native, util::home().join(".bun/bin/codex-auth")])
}

pub fn codex_auth() -> Result<PathBuf, String> {
    codex_auth_bin().ok_or_else(|| "codex-auth not found; install it with `npm i -g @loongphy/codex-auth`".to_string())
}

/// codex-auth runs `codex login` through a PATH lookup. plasmashell's PATH
/// (and so the widget's sign-in terminal) has no ~/.bun/bin, so put the
/// directory of the `codex` cxswap found in front when PATH has none.
pub fn codex_auth_command(bin: &PathBuf) -> Command {
    let mut cmd = Command::new(bin);
    if util::find_program("codex", &[]).is_none() {
        if let Some(dir) = daemon::codex_bin().as_deref().and_then(|c| c.parent()) {
            let path = std::env::var_os("PATH").unwrap_or_default();
            let dirs = std::iter::once(dir.to_path_buf()).chain(std::env::split_paths(&path));
            if let Ok(joined) = std::env::join_paths(dirs) {
                cmd.env("PATH", joined);
            }
        }
    }
    cmd
}

/// codex-auth 0.4+ restarts the daemon itself on every switch, busy or not;
/// tell it not to, so the restart waits for idle chats.
fn supports_no_restart(bin: &PathBuf) -> bool {
    let out = Command::new(bin).arg("--version").output().ok();
    let text = out.map(|o| String::from_utf8_lossy(&o.stdout).to_string()).unwrap_or_default();
    let ver = text.split_whitespace().nth(1).unwrap_or("0");
    let mut parts = ver.split(|c: char| !c.is_ascii_digit()).filter_map(|p| p.parse::<u32>().ok());
    let (major, minor) = (parts.next().unwrap_or(0), parts.next().unwrap_or(0));
    (major, minor) >= (0, 4)
}

pub struct Outcome {
    pub state: &'static str, // restarted | pending | no_daemon | current | skipped | restart_failed
    pub busy: usize,
    pub message: String,
}

impl Outcome {
    fn json(&self) -> Value {
        json!({"state": self.state, "busyThreads": self.busy, "message": self.message})
    }
}

fn restart_locked(target: Option<&str>) -> Outcome {
    clear_pending();
    let r = daemon::restart();
    record_restart(&r, target);
    match r {
        Ok(_) => Outcome { state: "restarted", busy: 0, message: "Codex restarted; open chats reconnect on their own.".into() },
        Err(e) => Outcome { state: "restart_failed", busy: 0, message: e },
    }
}

/// Make the running daemon serve `target`: restart now when no chat is
/// busy (or `now`), else leave a waiter to do it.
pub fn apply(target: &Account, now: bool) -> Outcome {
    let _guard = util::lock("hotswap.lock");
    match daemon::probe() {
        Probe::Stopped => {
            clear_pending();
            Outcome { state: "no_daemon", busy: 0, message: "No Codex chat is running; the next one starts on this account.".into() }
        }
        Probe::Running(s) if !now && s.account_id.as_deref() == Some(target.account_id.as_str()) && !target.account_id.is_empty() => {
            clear_pending();
            Outcome { state: "current", busy: s.busy, message: "Codex is already on this account.".into() }
        }
        Probe::Running(s) if now || s.busy == 0 => restart_locked(Some(&target.email)),
        probe => {
            let busy = match &probe {
                Probe::Running(s) => s.busy,
                _ => 0,
            };
            match spawn_waiter(target, busy) {
                Ok(()) => Outcome {
                    state: "pending",
                    busy,
                    message: if busy == 0 {
                        "Codex didn't answer; it restarts once it does and no chat is mid-turn.".into()
                    } else {
                        "A Codex chat is mid-turn; Codex restarts when the work finishes.".into()
                    },
                },
                Err(e) => Outcome { state: "restart_failed", busy, message: e },
            }
        }
    }
}

fn spawn_waiter(target: &Account, busy: usize) -> Result<(), String> {
    let id = format!("{:x}{:04x}", (now_s() * 1000.0) as u64, fastrand::u16(..));
    let exe = std::env::current_exe().map_err(|e| e.to_string())?;
    let mut cmd = daemon::scoped_command(&format!("cxswap-wait-{id}"), &exe, &["__wait", &id]);
    cmd.stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null());
    unsafe {
        cmd.pre_exec(|| {
            libc::setsid();
            Ok(())
        });
    }
    // written before the waiter starts, so it finds its own note
    let note = json!({
        "id": id, "pid": 0, "since": iso_z(now_s()), "busy": busy,
        "target_email": target.email, "target_key": target.key, "target_account_id": target.account_id,
    });
    util::write_json(&pending_path(), &note).map_err(|e| e.to_string())?;
    let child = cmd.spawn().map_err(|e| format!("cannot start the waiter: {e}"))?;
    let mut note = note;
    note["pid"] = json!(child.id());
    let _ = util::write_json(&pending_path(), &note);
    util::log(format!("waiter {id} started for {} ({busy} busy)", target.email));
    Ok(())
}

/// The detached waiter (`cxswap __wait <id>`).
pub fn wait(id: &str) -> i32 {
    let mut idle_polls = 0;
    loop {
        std::thread::sleep(POLL);
        let Some(mut note) = read_pending_raw() else { return 0 };
        if note.get("id").and_then(Value::as_str) != Some(id) {
            util::log(format!("waiter {id}: superseded"));
            return 0;
        }
        let me = std::process::id() as i64;
        if note.get("pid").and_then(Value::as_i64) != Some(me) {
            note["pid"] = json!(me);
            let _ = util::write_json(&pending_path(), &note);
        }
        match daemon::probe() {
            Probe::Stopped => {
                util::log(format!("waiter {id}: daemon gone; nothing to restart"));
                clear_pending();
                return 0;
            }
            Probe::Running(s) if s.busy == 0 => {
                idle_polls += 1;
                if idle_polls >= 2 {
                    let _guard = util::lock("hotswap.lock");
                    // a `restart`/`cancel`/newer switch may have raced us
                    if read_pending_raw().and_then(|n| n.get("id").and_then(Value::as_str).map(str::to_string)).as_deref() != Some(id) {
                        return 0;
                    }
                    let target = note.get("target_email").and_then(Value::as_str).map(str::to_string);
                    let o = restart_locked(target.as_deref());
                    util::log(format!("waiter {id}: {} ({})", o.state, o.message));
                    return 0;
                }
            }
            Probe::Running(s) => {
                idle_polls = 0;
                if note.get("busy").and_then(Value::as_u64) != Some(s.busy as u64) {
                    note["busy"] = json!(s.busy);
                    let _ = util::write_json(&pending_path(), &note);
                }
            }
            Probe::Unknown(_) => idle_polls = 0,
        }
    }
}

fn emit(json_mode: bool, doc: Value, text: &str) {
    if json_mode {
        println!("{}", doc);
    } else if !text.is_empty() {
        println!("{text}");
    }
}

fn error(json_mode: bool, kind: &str, message: &str) -> i32 {
    if json_mode {
        println!("{}", json!({"schemaVersion": 1, "error": {"type": kind, "message": message}}));
    } else {
        eprintln!("cxswap: {message}");
    }
    1
}

/// `cxswap switch <selector> [--now] [--no-restart]`
pub fn switch(sel: &str, now: bool, no_restart: bool, json_mode: bool) -> i32 {
    let reg = match registry::load() {
        Ok(r) => r,
        Err(e) => return error(json_mode, "registry", &e),
    };
    let known = registry::resolve(&reg, sel).cloned();
    let already = known.as_ref().is_some_and(|a| a.active);
    let target = if already {
        known.unwrap()
    } else {
        let bin = match codex_auth() {
            Ok(b) => b,
            Err(e) => return error(json_mode, "codex_auth_missing", &e),
        };
        let selector = known.as_ref().map(|a| a.key.clone()).unwrap_or_else(|| sel.to_string());
        let mut cmd = codex_auth_command(&bin);
        cmd.args(["switch", &selector, "--json"]);
        if supports_no_restart(&bin) {
            cmd.arg("--no-restart-daemon");
        }
        let out = match cmd.stdin(Stdio::null()).output() {
            Ok(o) => o,
            Err(e) => return error(json_mode, "codex_auth_failed", &format!("cannot run codex-auth: {e}")),
        };
        let doc: Option<Value> = serde_json::from_slice(&out.stdout).ok();
        if let Some(err) = doc.as_ref().and_then(|d| d.get("error")) {
            let msg = err.get("message").and_then(Value::as_str).unwrap_or("codex-auth could not switch");
            return error(json_mode, err.get("code").and_then(Value::as_str).unwrap_or("switch_failed"), msg);
        }
        if !out.status.success() || doc.is_none() {
            let err = String::from_utf8_lossy(&out.stderr);
            let msg = err.lines().rev().find(|l| !l.trim().is_empty()).unwrap_or("codex-auth could not switch").to_string();
            return error(json_mode, "switch_failed", &msg);
        }
        let key = doc.as_ref().and_then(|d| d.pointer("/switched_to/account_key")).and_then(Value::as_str).map(str::to_string);
        match registry::load().ok().and_then(|r| r.accounts.into_iter().find(|a| Some(&a.key) == key.as_ref() || (key.is_none() && a.active))) {
            Some(a) => a,
            None => return error(json_mode, "switch_failed", "codex-auth switched, but the new account is not in its registry"),
        }
    };
    util::log(format!("switch to {}{}", target.email, if already { " (already active)" } else { "" }));
    let outcome = if no_restart {
        Outcome { state: "skipped", busy: 0, message: "Running Codex chats keep the previous account until Codex restarts.".into() }
    } else {
        apply(&target, now)
    };
    let label = if target.alias.is_empty() { target.email.clone() } else { format!("{} ({})", target.alias, target.email) };
    let text = format!("{} {label}. {}", if already { "Already on" } else { "Switched to" }, outcome.message);
    emit(
        json_mode,
        json!({
            "schemaVersion": 1,
            "switched": !already,
            "account": {"number": target.number, "email": target.email, "accountKey": target.key},
            "hotswap": outcome.json(),
        }),
        &text,
    );
    i32::from(outcome.state == "restart_failed")
}

/// `cxswap restart`: restart now, pending or not (never starts a stopped daemon).
pub fn restart_now(json_mode: bool) -> i32 {
    let _guard = util::lock("hotswap.lock");
    let target = read_pending_raw().and_then(|p| p.get("target_email").and_then(Value::as_str).map(str::to_string));
    let o = match daemon::probe() {
        Probe::Stopped => {
            clear_pending();
            Outcome { state: "no_daemon", busy: 0, message: "No Codex daemon is running.".into() }
        }
        _ => restart_locked(target.as_deref()),
    };
    emit(json_mode, json!({"schemaVersion": 1, "hotswap": o.json()}), &o.message);
    i32::from(o.state == "restart_failed")
}

/// `cxswap cancel`: drop a pending restart.
pub fn cancel(json_mode: bool) -> i32 {
    let had = pending().is_some();
    clear_pending();
    let msg = if had { "Pending restart cancelled; running chats keep the previous account." } else { "No restart was pending." };
    emit(json_mode, json!({"schemaVersion": 1, "cancelled": had, "message": msg}), msg);
    0
}

/// `cxswap status`: the daemon and any pending restart.
pub fn status(json_mode: bool) -> i32 {
    let reg = registry::load().ok();
    let active = reg.as_ref().and_then(|r| r.accounts.iter().find(|a| a.active));
    let probe = daemon::probe();
    let st = state_json(&probe, active);
    if json_mode {
        println!("{}", json!({"schemaVersion": 1, "hotswap": st}));
        return 0;
    }
    println!("{}", crate::out::hotswap_line(&st));
    0
}

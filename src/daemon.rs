//! The Codex app-server daemon that every Codex TUI attaches to.
//!
//! It caches the signed-in account in memory and only re-reads auth.json
//! when the account on disk is the same one ("guarded reload"), so a switch
//! reaches running chats only through `codex app-server daemon restart`;
//! attached TUIs reconnect by themselves and keep their sessions.
//!
//! The control socket speaks JSON-RPC over WebSocket on a Unix socket. We
//! ask it which threads are loaded and whether any is mid-turn, and which
//! account it is using.

use std::io::{Read, Write};
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use serde_json::{json, Value};
use tungstenite::{client::IntoClientRequest, Message, WebSocket};

use crate::util;

pub fn socket_path() -> PathBuf {
    util::codex_home().join("app-server-control").join("app-server-control.sock")
}

#[derive(Debug, Clone)]
pub enum Probe {
    /// No daemon listening: nothing to restart.
    Stopped,
    Running(Status),
    /// It answered oddly or not in time; treat as busy.
    Unknown(String),
}

#[derive(Debug, Clone, Default)]
pub struct Status {
    pub loaded: usize,
    pub busy: usize,
    pub account_email: Option<String>,
    pub account_id: Option<String>,
}

struct Rpc<S: Read + Write> {
    ws: WebSocket<S>,
    next_id: i64,
}

impl<S: Read + Write> Rpc<S> {
    fn send(&mut self, method: &str, params: Value) -> Result<i64, String> {
        let id = self.next_id;
        self.next_id += 1;
        let msg = json!({"jsonrpc": "2.0", "id": id, "method": method, "params": params});
        self.ws.send(Message::text(msg.to_string())).map_err(|e| format!("send {method}: {e}"))?;
        Ok(id)
    }

    fn notify(&mut self, method: &str) -> Result<(), String> {
        let msg = json!({"jsonrpc": "2.0", "method": method});
        self.ws.send(Message::text(msg.to_string())).map_err(|e| format!("send {method}: {e}"))
    }

    /// Reads until every id in `ids` has answered; notifications are skipped.
    fn collect(&mut self, ids: &[i64]) -> Result<Vec<Value>, String> {
        let mut out: Vec<Option<Value>> = vec![None; ids.len()];
        let mut left = ids.len();
        while left > 0 {
            let msg = self.ws.read().map_err(|e| format!("read: {e}"))?;
            let text = match msg {
                Message::Text(t) => t.to_string(),
                Message::Binary(b) => String::from_utf8_lossy(&b).to_string(),
                Message::Close(_) => return Err("daemon closed the connection".into()),
                _ => continue,
            };
            let Ok(v) = serde_json::from_str::<Value>(&text) else { continue };
            let Some(id) = v.get("id").and_then(Value::as_i64) else { continue };
            if v.get("method").is_some() {
                // a request from the server (approval etc.); not for us
                continue;
            }
            if let Some(i) = ids.iter().position(|x| *x == id) {
                if out[i].is_none() {
                    out[i] = Some(v);
                    left -= 1;
                }
            }
        }
        Ok(out.into_iter().map(Option::unwrap_or_default).collect())
    }

    fn call(&mut self, method: &str, params: Value) -> Result<Value, String> {
        let id = self.send(method, params)?;
        let v = self.collect(&[id])?.remove(0);
        if let Some(err) = v.get("error") {
            return Err(format!("{method}: {}", err.get("message").and_then(Value::as_str).unwrap_or("error")));
        }
        Ok(v.get("result").cloned().unwrap_or(Value::Null))
    }
}

fn session(stream: UnixStream) -> Result<Status, String> {
    stream.set_read_timeout(Some(Duration::from_secs(4))).ok();
    stream.set_write_timeout(Some(Duration::from_secs(4))).ok();
    let req = "ws://localhost/".into_client_request().map_err(|e| e.to_string())?;
    let (ws, _) = tungstenite::client::client(req, stream).map_err(|e| format!("handshake: {e}"))?;
    let mut rpc = Rpc { ws, next_id: 0 };
    rpc.call("initialize", json!({"clientInfo": {"name": "cxswap", "title": "cxswap", "version": env!("CARGO_PKG_VERSION")}}))?;
    rpc.notify("initialized")?;

    let mut status = Status::default();
    if let Ok(acct) = rpc.call("account/read", json!({})) {
        status.account_email = acct.get("account").and_then(|a| a.get("email")).and_then(Value::as_str).map(str::to_string);
        status.account_id = acct.get("workspaceRouting").and_then(|w| w.get("chatgptAccountId")).and_then(Value::as_str).map(str::to_string);
    }

    let mut threads: Vec<String> = Vec::new();
    let mut cursor: Option<String> = None;
    for _ in 0..50 {
        let params = match &cursor {
            Some(c) => json!({"cursor": c}),
            None => json!({}),
        };
        let page = rpc.call("thread/loaded/list", params)?;
        if let Some(ids) = page.get("data").and_then(Value::as_array) {
            threads.extend(ids.iter().filter_map(Value::as_str).map(str::to_string));
        }
        cursor = page.get("nextCursor").and_then(Value::as_str).map(str::to_string);
        if cursor.is_none() {
            break;
        }
    }
    status.loaded = threads.len();
    let ids: Vec<i64> = threads.iter().map(|t| rpc.send("thread/read", json!({"threadId": t}))).collect::<Result<_, _>>()?;
    for reply in rpc.collect(&ids)? {
        let kind = reply.get("result").and_then(|r| r.get("thread")).and_then(|t| t.get("status")).and_then(|s| s.get("type")).and_then(Value::as_str);
        // an error (thread unloaded meanwhile) counts as idle
        if kind == Some("active") {
            status.busy += 1;
        }
    }
    let _ = rpc.ws.close(None);
    let _ = rpc.ws.flush();
    Ok(status)
}

pub fn probe() -> Probe {
    // The control socket is a symlink into /tmp/codex-daemon-<uid>/; connect
    // to the target, since a long CODEX_HOME path can exceed sun_path's
    // 108 bytes.
    let target = match std::fs::canonicalize(socket_path()) {
        Ok(t) => t,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Probe::Stopped,
        Err(e) => return Probe::Unknown(e.to_string()),
    };
    match UnixStream::connect(&target) {
        Ok(stream) => match session(stream) {
            Ok(s) => Probe::Running(s),
            Err(e) => {
                util::log(format!("daemon probe failed: {e}"));
                Probe::Unknown(e)
            }
        },
        Err(e) if matches!(e.kind(), std::io::ErrorKind::NotFound | std::io::ErrorKind::ConnectionRefused) => Probe::Stopped,
        Err(e) => {
            util::log(format!("cannot connect to {}: {e}", target.display()));
            Probe::Unknown(e.to_string())
        }
    }
}

/// The daemon's own managed executable first (what `codex` launches), then PATH.
pub fn codex_bin() -> Option<PathBuf> {
    let managed = util::codex_home().join("packages/app-server-daemon/current/bin/codex");
    util::find_program("codex", &[managed, util::home().join(".bun/bin/codex")])
}

fn have_systemd_run() -> bool {
    std::env::var_os("XDG_RUNTIME_DIR").is_some_and(|d| PathBuf::from(d).join("systemd/private").exists()) && util::find_program("systemd-run", &[]).is_some()
}

/// A command run in its own transient systemd scope when a user manager is
/// there. The widget runs inside plasmashell's service, whose cgroup is
/// killed with it; a daemon started from there would die with plasmashell.
pub fn scoped_command(unit: &str, program: &PathBuf, args: &[&str]) -> Command {
    if have_systemd_run() {
        let mut c = Command::new("systemd-run");
        c.args(["--user", "--scope", "--quiet", "--collect"]).arg(format!("--unit={unit}")).arg("--").arg(program).args(args);
        c
    } else {
        let mut c = Command::new(program);
        c.args(args);
        c
    }
}

/// `codex app-server daemon restart`. Ok carries its status word.
pub fn restart() -> Result<String, String> {
    let bin = codex_bin().ok_or("codex not found (looked in CODEX_HOME's daemon package, ~/.bun/bin and PATH)")?;
    let unit = format!("cxswap-codex-daemon-{}-{:04x}", std::process::id(), fastrand::u16(..));
    let started = Instant::now();
    let mut child = scoped_command(&unit, &bin, &["app-server", "daemon", "restart"])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("cannot run {}: {e}", bin.display()))?;
    let deadline = Duration::from_secs(90);
    loop {
        match child.try_wait() {
            Ok(Some(_)) => break,
            Ok(None) if started.elapsed() > deadline => {
                let _ = child.kill();
                let _ = child.wait();
                return Err("codex app-server daemon restart timed out after 90 s".into());
            }
            Ok(None) => std::thread::sleep(Duration::from_millis(50)),
            Err(e) => return Err(e.to_string()),
        }
    }
    let out = child.wait_with_output().map_err(|e| e.to_string())?;
    let stdout = String::from_utf8_lossy(&out.stdout);
    let status = stdout
        .lines()
        .rev()
        .filter_map(|l| serde_json::from_str::<Value>(l).ok())
        .find_map(|v| v.get("status").and_then(Value::as_str).map(str::to_string));
    util::log(format!("daemon restart: exit {:?}, status {:?}, {:.2}s", out.status.code(), status, started.elapsed().as_secs_f64()));
    match status {
        Some(s) if out.status.success() => Ok(s),
        _ => {
            let err = String::from_utf8_lossy(&out.stderr);
            let last = err.lines().rev().find(|l| !l.trim().is_empty() && !l.starts_with("WARNING")).unwrap_or("no output");
            Err(format!("codex app-server daemon restart failed: {last}"))
        }
    }
}

//! Paths, time, logging and atomic file writes.

use std::fs::{self, OpenOptions};
use std::io::{self, Write};
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};

use chrono::{TimeZone, Utc};
use serde_json::Value;

pub fn home() -> PathBuf {
    std::env::var_os("HOME").map(PathBuf::from).unwrap_or_else(|| PathBuf::from("/"))
}

/// `CODEX_HOME`, else `~/.codex` (what Codex and codex-auth use).
pub fn codex_home() -> PathBuf {
    std::env::var_os("CODEX_HOME").filter(|v| !v.is_empty()).map(PathBuf::from).unwrap_or_else(|| home().join(".codex"))
}

fn is_default_codex_home() -> bool {
    codex_home() == home().join(".codex")
}

/// `~/.cache/cxswap` (0700). Holds no credentials: usage readings, the DNS
/// cache, the pending-restart note and the log.
pub fn cache_dir() -> PathBuf {
    let base = std::env::var_os("XDG_CACHE_HOME").map(PathBuf::from).filter(|p| p.is_absolute()).unwrap_or_else(|| home().join(".cache"));
    let dir = base.join("cxswap");
    if !dir.exists() {
        let _ = fs::create_dir_all(&dir);
        let _ = fs::set_permissions(&dir, fs::Permissions::from_mode(0o700));
    }
    dir
}

/// A per-CODEX_HOME file name in the cache: `name.json` for `~/.codex`,
/// `name-<hash>.json` for any other home, so sandboxes never share state.
pub fn home_scoped(name: &str) -> PathBuf {
    if is_default_codex_home() {
        return cache_dir().join(format!("{name}.json"));
    }
    let mut h: u64 = 0xcbf29ce484222325;
    for b in codex_home().to_string_lossy().bytes() {
        h ^= b as u64;
        h = h.wrapping_mul(0x100000001b3);
    }
    cache_dir().join(format!("{name}-{h:016x}.json"))
}

pub fn now_s() -> f64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap_or_default().as_secs_f64()
}

pub fn iso_z(ts: f64) -> String {
    Utc.timestamp_opt(ts as i64, 0).single().unwrap_or_else(Utc::now).format("%Y-%m-%dT%H:%M:%SZ").to_string()
}

pub fn read_json(path: &Path) -> Option<Value> {
    serde_json::from_str(&fs::read_to_string(path).ok()?).ok()
}

/// Temp file beside the target, fsync, rename.
pub fn atomic_write(path: &Path, data: &[u8], mode: u32) -> io::Result<()> {
    let dir = path.parent().map(Path::to_path_buf).unwrap_or_else(|| PathBuf::from("."));
    fs::create_dir_all(&dir)?;
    let name = path.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default();
    let tmp = dir.join(format!(".{name}.{:08x}.tmp", fastrand::u32(..)));
    let result = (|| {
        let mut f = fs::OpenOptions::new().write(true).create_new(true).mode(mode).open(&tmp)?;
        f.write_all(data)?;
        let _ = f.sync_all();
        drop(f);
        fs::rename(&tmp, path)
    })();
    if result.is_err() {
        let _ = fs::remove_file(&tmp);
    }
    result
}

pub fn write_json(path: &Path, v: &Value) -> io::Result<()> {
    atomic_write(path, serde_json::to_string_pretty(v).unwrap_or_default().as_bytes(), 0o600)
}

pub fn debug_enabled() -> bool {
    std::env::var_os("CXSWAP_DEBUG").is_some_and(|v| !v.is_empty() && v != "0")
}

/// One line to `~/.cache/cxswap/cxswap.log` (rotated at 512 KB); also to
/// stderr with CXSWAP_DEBUG=1.
pub fn log(msg: impl AsRef<str>) {
    let msg = msg.as_ref();
    if debug_enabled() {
        eprintln!("cxswap: {msg}");
    }
    let path = cache_dir().join("cxswap.log");
    if fs::metadata(&path).map(|m| m.len() > 512 * 1024).unwrap_or(false) {
        let _ = fs::rename(&path, path.with_extension("log.1"));
    }
    if let Ok(mut f) = OpenOptions::new().create(true).append(true).mode(0o600).open(&path) {
        let _ = writeln!(f, "{} [{}] {msg}", chrono::Local::now().format("%Y-%m-%d %H:%M:%S"), std::process::id());
    }
}

/// Holds an exclusive flock on a file in the cache until dropped.
pub struct FileLock(#[allow(dead_code)] fs::File);

pub fn lock(name: &str) -> Option<FileLock> {
    use std::os::unix::io::AsRawFd;
    let f = OpenOptions::new().create(true).truncate(false).write(true).mode(0o600).open(cache_dir().join(name)).ok()?;
    if unsafe { libc::flock(f.as_raw_fd(), libc::LOCK_EX) } != 0 {
        return None;
    }
    Some(FileLock(f))
}

pub fn pid_alive(pid: i64) -> bool {
    pid > 0 && unsafe { libc::kill(pid as libc::pid_t, 0) } == 0
}

/// First existing path among candidates, else a PATH lookup of `name`.
pub fn find_program(name: &str, candidates: &[PathBuf]) -> Option<PathBuf> {
    for c in candidates {
        if c.is_file() {
            return Some(c.clone());
        }
    }
    let path = std::env::var_os("PATH").unwrap_or_default();
    for dir in std::env::split_paths(&path) {
        let p = dir.join(name);
        if p.is_file() {
            return Some(p);
        }
    }
    None
}

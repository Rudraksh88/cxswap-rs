//! cxswap: a fast companion to codex-auth.
//!
//!   cxswap [list] [--json] [--no-fetch] [--force]   usage for every account
//!   cxswap switch <n|email|alias|key> [--now] [--no-restart] [--json]
//!   cxswap restart [--json]     restart the Codex daemon now
//!   cxswap cancel  [--json]     drop a restart that waits for idle chats
//!   cxswap status  [--json]     the daemon: account, loaded and busy chats
//!   cxswap <anything else>      runs codex-auth with the same arguments
//!
//! codex-auth stays the owner of the account files; cxswap reads them,
//! fetches usage over one HTTP/2 connection, and makes switches reach
//! running Codex chats by restarting the shared app-server daemon once no
//! chat is mid-turn.

mod daemon;
mod dns;
mod hotswap;
mod http;
mod out;
mod registry;
mod usage;
mod util;

use std::os::unix::process::CommandExt;

const HELP: &str = "cxswap: usage for every codex-auth account, and switches that reach running Codex chats

Usage:
  cxswap [list] [--json] [--no-fetch] [--force]
      Accounts with their 5-hour and weekly limits. Readings younger than
      60 s are reused; --no-fetch only reads the cache, --force asks again.
  cxswap switch <number|email|alias|account-key> [--now] [--no-restart] [--json]
      Switch with codex-auth, then restart the Codex daemon so open chats
      follow. If a chat is mid-turn the restart waits until every chat is
      idle; --now restarts at once, --no-restart leaves the daemon alone.
  cxswap restart [--json]   Restart the Codex daemon now (pending or not).
  cxswap cancel [--json]    Drop a restart that is waiting for idle chats.
  cxswap status [--json]    Which account the daemon uses, chats loaded/busy.
  cxswap debug-resolve HOST Time a DNS lookup through cxswap's resolver.

Anything else runs codex-auth with the same arguments (login, remove,
alias, import, export, ...).

Environment: CODEX_HOME (default ~/.codex), CXSWAP_CODEX_AUTH (codex-auth
binary), CXSWAP_DEBUG=1 (log to stderr).";

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    std::process::exit(run(args));
}

fn run(args: Vec<String>) -> i32 {
    let cmd = args.first().map(String::as_str).unwrap_or("list");
    let rest: &[String] = if args.is_empty() { &[] } else { &args[1..] };
    let flag = |f: &str| rest.iter().any(|a| a == f);
    let json = flag("--json");
    let positional: Vec<&String> = rest.iter().filter(|a| !a.starts_with("--")).collect();
    match cmd {
        // codex-auth's own list flags (--live, --active, --api, --skip-api)
        "list" | "ls" if rest.iter().all(|a| ["--json", "--no-fetch", "--force"].contains(&a.as_str())) => out::list(!flag("--no-fetch"), flag("--force"), json),
        "--json" | "--no-fetch" | "--force" => {
            let f = |x: &str| args.iter().any(|a| a == x);
            out::list(!f("--no-fetch"), f("--force"), f("--json"))
        }
        "switch" | "sw" if !positional.is_empty() => hotswap::switch(positional[0], flag("--now"), flag("--no-restart"), json),
        "restart" => hotswap::restart_now(json),
        "cancel" => hotswap::cancel(json),
        "status" => hotswap::status(json),
        "__wait" => match positional.first() {
            Some(id) => hotswap::wait(id),
            None => 2,
        },
        "debug-resolve" => {
            let host = positional.first().map(|s| s.as_str()).unwrap_or("chatgpt.com");
            let t = std::time::Instant::now();
            match dns::resolve(host) {
                Ok(a) => {
                    let ips: Vec<String> = a.iter().map(|s| s.ip().to_string()).collect();
                    println!("{host}: [{}] in {}ms", ips.join(", "), t.elapsed().as_millis());
                    0
                }
                Err(e) => {
                    eprintln!("{host}: {e} after {}ms", t.elapsed().as_millis());
                    1
                }
            }
        }
        "-h" | "--help" | "help" => {
            println!("{HELP}");
            0
        }
        "-V" | "--version" => {
            println!("cxswap {}", env!("CARGO_PKG_VERSION"));
            0
        }
        _ => {
            // interactive `switch` (no selector) and every other command
            let bin = match hotswap::codex_auth() {
                Ok(b) => b,
                Err(e) => {
                    eprintln!("cxswap: {e}");
                    return 127;
                }
            };
            let err = hotswap::codex_auth_command(&bin).args(&args).exec();
            eprintln!("cxswap: cannot run {}: {err}", bin.display());
            127
        }
    }
}

# cxswap

A fast companion to [codex-auth](https://github.com/Loongphy/codex-auth) plus a
Plasma 6 widget, "Codex Accounts" (`com.rudraksh.cxswap`, forked from the
cswap widget in `~/dev/cswap-rs`).

- `cxswap list` shows every account's 5-hour and weekly use. It fetches all
  accounts over one HTTP/2 connection and resolves DNS through the racing
  resolver from cswap-rs. Readings younger than 60 s are reused.
- `cxswap switch <n|email|alias|key>` switches through codex-auth, then makes
  the switch reach Codex chats that are already open.
- Anything else (`login`, `remove`, `alias`, `import`, `list --live`, …) runs
  codex-auth with the same arguments.

codex-auth remains the only writer of `~/.codex/accounts` and `auth.json`.
cxswap reads them and keeps its own state in `~/.cache/cxswap`: usage
readings, the DNS cache, a pending-restart note and a log. That directory holds
no credentials.

## Why a switch needs a restart

Codex 0.177 TUIs are clients of one shared `codex app-server` daemon. The
daemon keeps the account in memory. It re-reads `auth.json` only when the
account on disk is the *same* one: a different account is skipped ("Skipping
auth reload due to account id mismatch"). No app-server request forces a
reload, and `account/logout` revokes the outgoing tokens.

`codex app-server daemon restart` loads the new account. Attached TUIs
reconnect on their own and keep their sessions. This was verified in a
sandbox with fake tokens and a mock backend: same session id, and the next
request carried the new `chatgpt-account-id`.

A restart cuts a running turn short in every chat. So `cxswap switch` asks the
daemon (JSON-RPC over WebSocket on its control socket) which threads are
loaded and whether any is `active`:

- no chat mid-turn: it restarts at once (about 0.3 s);
- otherwise a detached waiter polls every 1.5 s and restarts after two idle
  polls in a row. `cxswap restart` restarts now, and `cxswap cancel` drops
  the wait;
- no daemon running: nothing to do, because the next chat starts on the new
  account.

The restart runs in its own transient systemd scope
(`cxswap-codex-daemon-*.scope`). Otherwise a restart launched from the widget
would put the daemon in plasmashell's service cgroup and it would die with
plasmashell.

`cxswap status` (and the widget) also report when the daemon still serves
another account than codex-auth's active one, for example after a plain
`codex-auth switch` on 0.3.x. `cxswap restart` fixes that.

### Caveats

- While a restart waits for a busy chat, that chat keeps using the old
  account. If the old account's token needs a refresh during that time,
  Codex refuses it because the account on disk changed, and the turn fails
  with "Your access token could not be refreshed because you have since
  logged out or signed in to another account." Use `--now`, or rerun the
  turn after the restart.
- codex-auth 0.4+ restarts the daemon itself on every `codex-auth switch`,
  busy or not. cxswap passes `--no-restart-daemon` to those versions and does
  the restart its own way. The interactive `cxswap switch` (no selector) is
  codex-auth's picker and gets codex-auth's own behaviour.
- Usage requests send each account's access token to
  `chatgpt.com/backend-api/wham/usage`, the same endpoint codex-auth's default
  refresh uses. Tokens are never refreshed here. An expired stored token is
  reported as such, and Codex renews it after you switch to that account.

## Install

```sh
./install.sh            # capped release build, ~/.local/bin/cxswap, plasmoid
./install.sh --remove
```

Then right-click the panel → Add Widgets… → "Codex Accounts", or add it to
the system tray. Plasmoid upgrades restart plasmashell (see install.sh).

## Widget harness

```sh
cd plasmoid
env -u WAYLAND_DISPLAY QT_QPA_PLATFORM=xcb QT_SCALE_FACTOR=2 QML_XHR_ALLOW_FILE_READ=1 \
  xvfb-run -a -s "-screen 0 1400x2000x24" /usr/lib/qt6/bin/qml harness/Harness.qml -- \
  --payload=PAYLOAD.json --wall=WALLPAPER.jpg --out=OUT.png --no-anim
```

The payload is `cxswap list --json` output. Its `hotswap` block drives the
"waits for a busy chat" and "chats still on …" states.

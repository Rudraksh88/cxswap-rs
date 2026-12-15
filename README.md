<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/media/bot-dark.gif">
    <img src="docs/media/bot-light.gif" width="180" alt="The OpenAI Blossom opens like a camera iris into a little bot, looks around, smiles ^^ and closes back up">
  </picture>
</p>

<h1 align="center">cxswap</h1>

<p align="center">
  Every Codex account's 5-hour and weekly use in your Plasma panel.<br>
  One click to switch, and the chats you already have open follow along.
</p>

<p align="center">
  <img src="docs/media/hero.jpg" alt="The Codex Accounts popup open under its panel icon: three accounts with 5-hour and weekly bars, the bot peeking out of the header">
</p>

cxswap is a fast companion to [codex-auth](https://github.com/Loongphy/codex-auth),
plus a Plasma 6 widget, "Codex Accounts" (`com.rudraksh.cxswap`, forked from the
[cswap-rs](https://github.com/Rudraksh88/cswap-rs) widget for Claude Code
accounts).

## Meet the bot

The widget's mark is the OpenAI Blossom. While it fetches, the Blossom opens like
a camera iris and turns into a little bot (its outline is the ChatGPT Dots
silhouette), which looks around while the work runs. How it says goodbye
depends on what came back:

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/media/outcomes-dark.gif">
    <img src="docs/media/outcomes-light.gif" width="560" alt="Three bots side by side: ^^ when the numbers changed, a plain blink when nothing changed, a droopy look down when the fetch failed">
  </picture>
</p>

- **Adaptive** (the default): cached readings and instant fetches don't wake
  the bot, and a run lasts about as long as the fetch.
- **Playful**: the full show on every refresh, cache hits too.

The same mark sits in the panel. It takes a red dot when an account
needs you to sign in again, and an amber one while a switch waits for a busy
chat.

## Switch without losing your chats

<p align="center">
  <img src="docs/media/switch-before.jpg" width="49%" alt="Before: Dot is active, and the menu offers Switch to Gift, 1% used">
  <img src="docs/media/switch-after.jpg" width="49%" alt="After: the header reads Now using Gift · Codex restarted, and the check mark has moved to Gift">
</p>

"Switch to …" names the least-used account, but only when it has more room
than the one you're on. Rows take
aliases, accounts you don't care about can be hidden, and emails can stay off
screen (all in Settings).

## The command line

- `cxswap list` shows every account's 5-hour and weekly use. It fetches all
  accounts over one HTTP/2 connection and resolves DNS through the racing
  resolver from [cswap-rs](https://github.com/Rudraksh88/cswap-rs). Readings younger than 60 s are reused.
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

You need:

- KDE Plasma 6 (`kpackagetool6` installs the widget);
- a Rust toolchain (`cargo`);
- [codex-auth](https://github.com/Loongphy/codex-auth), 0.3 or newer
  (`npm i -g @loongphy/codex-auth`, or the same through bun or pnpm). cxswap
  finds it on PATH or in bun's global install;
- the [Codex CLI](https://github.com/openai/codex); hot-swapping open chats
  needs a version with the shared `codex app-server` daemon (0.177 or newer);
- optionally a systemd user session, so restarts launched from the widget
  outlive plasmashell.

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

The bot GIFs in this README come from `harness/HeroHarness.qml`, which records
real-time PNG frames (named with their timestamps, so a GIF keeps the real
timing):

```sh
cd plasmoid
env -u WAYLAND_DISPLAY QT_QPA_PLATFORM=xcb QT_SCALE_FACTOR=2 \
  xvfb-run -a -s "-screen 0 3000x2000x24" /usr/lib/qt6/bin/qml harness/HeroHarness.qml -- \
  --dir=FRAMES --playful --ms=8600 --bg=#0d1117 --fg=#f0f6fc
```

## Credits

- [codex-auth](https://github.com/Loongphy/codex-auth) by Loongphy does the
  real account work: it stores the accounts, logs in and switches. cxswap
  calls it and reads its files; it never writes them.
- [Codex CLI](https://github.com/openai/codex) by OpenAI, whose app-server
  daemon cxswap restarts so open chats pick up the new account.
- [claude-swap](https://github.com/realiti4/claude-swap) by realiti4, the
  Claude Code account switcher that [cswap-rs](https://github.com/Rudraksh88/cswap-rs)
  ports to Rust. cxswap's DNS racing and HTTP/2 fetching, and the widget,
  come from cswap-rs.

## License

[MIT](LICENSE) for the code in this repository.

OpenAI, ChatGPT, Codex, the OpenAI Blossom logo and the ChatGPT bot mark are
trademarks of OpenAI. The widget's logo animation is drawn from those marks
(`plasmoid/codex-swap.svg`, `plasmoid/tools/src/` and
`plasmoid/com.rudraksh.cxswap/contents/ui/blossom_paths.js`), and they are not
covered by the MIT license. This is an independent project,
not affiliated with or endorsed by OpenAI.

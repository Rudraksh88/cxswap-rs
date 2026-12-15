#!/usr/bin/env bash
# Build and install cxswap and the "Codex Accounts" plasmoid.
#   ./install.sh            build + install both
#   ./install.sh --remove   remove the binary link and the plasmoid
set -euo pipefail
cd "$(dirname "$0")"
bin_dir="$HOME/.local/share/cxswap-rs/bin"
link="$HOME/.local/bin/cxswap"
icon="$HOME/.local/share/icons/hicolor/scalable/apps/codex-swap.svg"
pkg_id=com.rudraksh.cxswap
pkg=plasmoid/$pkg_id

# Upgrade the plasmoid only while plasmashell is down. A running system tray
# answers kpackagetool's packageUpdated D-Bus signal by deleting the applet
# together with its settings, then adds a new one with defaults.
with_plasmashell_down() {
    local running=0
    if pgrep -x plasmashell >/dev/null; then
        running=1
        kquitapp6 plasmashell >/dev/null 2>&1 || true
        for _ in $(seq 1 50); do pgrep -x plasmashell >/dev/null || break; sleep 0.2; done
    fi
    "$@"
    if ((running)); then kstart plasmashell >/dev/null 2>&1; fi
}

if [[ "${1:-}" == "--remove" ]]; then
    rm -f "$link" "$icon"
    if kpackagetool6 -t Plasma/Applet -s $pkg_id >/dev/null 2>&1; then
        with_plasmashell_down kpackagetool6 -t Plasma/Applet -r $pkg_id
    fi
    echo "Removed cxswap and the plasmoid (cache left in ~/.cache/cxswap)."
    exit 0
fi

# Compile under a memory cap sized from what is free right now.
avail=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
cap=$((avail * 6 / 10)); jobs=$((cap / 1536)); ((jobs < 1)) && jobs=1
CARGO_BUILD_JOBS=$jobs systemd-run --user --scope -q -p MemoryMax=${cap}M -p MemorySwapMax=0 \
    cargo build --release

mkdir -p "$bin_dir" "$(dirname "$link")" "$(dirname "$icon")"
install -m755 target/release/cxswap "$bin_dir/cxswap.new"
mv -f "$bin_dir/cxswap.new" "$bin_dir/cxswap"
ln -sfn "$bin_dir/cxswap" "$link"
cp plasmoid/codex-swap.svg "$icon"
echo "cxswap -> $bin_dir/cxswap"

if kpackagetool6 -t Plasma/Applet -s $pkg_id >/dev/null 2>&1; then
    with_plasmashell_down kpackagetool6 -t Plasma/Applet -u "$pkg"
    echo "Plasmoid upgraded; its settings are kept."
else
    kpackagetool6 -t Plasma/Applet -i "$pkg"
    echo "Plasmoid installed: right-click the panel -> Add Widgets... -> \"Codex Accounts\""
fi

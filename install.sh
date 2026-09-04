#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"

# launchd cannot exec from external volumes (TCC denies its bash, exit 126), so
# the runtime lives on the internal disk. From an external checkout, sync to the
# runtime copy and install from there.
RUNTIME="$HOME/.local/share/tuck"
if [[ "$ROOT" == /Volumes/* ]]; then
  mkdir -p "$RUNTIME"
  rsync -a --delete --exclude '.git' --exclude 'app/Tuck.app' "$ROOT/" "$RUNTIME/"
  exec "$RUNTIME/install.sh"
fi

CONFIG_DIR="$HOME/.config/tuck"
CONFIG="$CONFIG_DIR/config.json"
STATE="$HOME/.local/state/tuck"
AGENTS="$HOME/Library/LaunchAgents"
CLI="$HOME/.local/bin/tuck"
APP="$ROOT/app/Tuck.app"
LABEL="com.aneyman.tuck.menubar"

mkdir -p "$CONFIG_DIR" "$STATE" "$HOME/.local/bin" "$AGENTS"
if [[ ! -f "$CONFIG" ]]; then
  cp "$ROOT/config.example.json" "$CONFIG"
  printf 'Wrote default config: %s\n' "$CONFIG"
fi
"$ROOT/app/build.sh"
chmod +x "$ROOT/tuck"
ln -sfn "$ROOT/tuck" "$CLI"

sed -e "s|__APP__|$APP|g" -e "s|__STATE__|$STATE|g" \
  "$ROOT/launchd/menubar.plist.template" > "$AGENTS/$LABEL.plist"
launchctl bootout "gui/$UID/$LABEL" 2>/dev/null || true
pkill -f '/Tuck.app/Contents/MacOS/Tuck' 2>/dev/null || true
launchctl bootstrap "gui/$UID" "$AGENTS/$LABEL.plist"
printf 'Tuck installed from %s\n' "$ROOT"

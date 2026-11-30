#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"

CONFIG_DIR="$HOME/.config/tuck"
CONFIG="$CONFIG_DIR/config.json"
STATE="$HOME/.local/state/tuck"
AGENTS="$HOME/Library/LaunchAgents"
CLI="$HOME/.local/bin/tuck"
APP=/Applications/Tuck.app
BUILD="$ROOT/app/Tuck.app"
LABEL="com.aneyman.tuck.menubar"
AGENT="$AGENTS/$LABEL.plist"
JOB="gui/$UID/$LABEL"

if [[ ! -w /Applications ]]; then
  printf 'Cannot install Tuck: /Applications is not writable.\n' >&2
  exit 1
fi
if [[ -e "$STATE/hidden-bundles.json" ]]; then
  printf 'Cannot install Tuck while the previous version has outstanding menu bar changes.\n' >&2
  exit 1
fi
mkdir -p "$CONFIG_DIR" "$STATE" "$HOME/.local/bin" "$AGENTS"
if [[ ! -f "$CONFIG" ]]; then
  cp "$ROOT/config.example.json" "$CONFIG"
  printf 'Wrote default config: %s\n' "$CONFIG"
fi
"$ROOT/app/build.sh"
codesign --verify --strict "$BUILD"
STAGE=$(mktemp -d /Applications/.tuck-install.XXXXXX)
BACKUP=$(mktemp -d "$STATE/install-backup.XXXXXX")
ditto "$BUILD" "$STAGE/Tuck.app"
sed -e "s|__APP__|$APP|g" -e "s|__STATE__|$STATE|g" \
  "$ROOT/launchd/menubar.plist.template" > "$STAGE/$LABEL.plist"
plutil -lint "$STAGE/$LABEL.plist"

"$BUILD/Contents/MacOS/Tuck" quit
for attempt in {1..30}; do
  pgrep -f '/Tuck\.app/Contents/MacOS/Tuck$' >/dev/null || break
  sleep 0.1
done
if pgrep -f '/Tuck\.app/Contents/MacOS/Tuck$' >/dev/null; then
  printf 'Tuck is still running; did not replace the installed app.\n' >&2
  exit 1
fi

if [[ -e "$APP" || -L "$APP" ]]; then mv "$APP" "$BACKUP/"; fi
if ! mv "$STAGE/Tuck.app" "$APP"; then
  if [[ -e "$BACKUP/Tuck.app" || -L "$BACKUP/Tuck.app" ]]; then mv "$BACKUP/Tuck.app" "$APP"; fi
  exit 1
fi
if [[ -e "$CLI" || -L "$CLI" ]]; then mv "$CLI" "$BACKUP/"; fi
install -m 755 "$ROOT/tuck" "$CLI"
if [[ -f "$AGENT" ]]; then cp -p "$AGENT" "$BACKUP/"; fi
install -m 644 "$STAGE/$LABEL.plist" "$AGENT"
unlink "$STAGE/$LABEL.plist"
rmdir "$STAGE"
launchctl bootout "$JOB" 2>/dev/null || true
launchctl bootstrap "gui/$UID" "$AGENT"
printf 'Tuck installed at %s; previous files saved in %s\n' "$APP" "$BACKUP"

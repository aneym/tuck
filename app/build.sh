#!/bin/bash
# Build Tuck.app from Tuck.swift. Run after editing the source.
set -euo pipefail
cd "$(dirname "$0")"

APP=Tuck.app

# Stable designated requirement so TCC grants (Accessibility for `tuck arrange`)
# survive rebuilds at this fixed path. Never fall back to the implicit CDHash form.
SIGN_REQUIREMENT='=designated => identifier "com.aneyman.tuck.menubar"'

mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/Info.plist"
swiftc -O -target arm64-apple-macos26.0 Tuck.swift MenuBarVisibility.swift -o "$APP/Contents/MacOS/Tuck"
codesign --force --options runtime --requirements "$SIGN_REQUIREMENT" --sign - "$APP"
echo "Built $PWD/$APP"

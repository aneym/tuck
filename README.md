# Tuck

A small macOS menu bar hider with no external dependencies. On macOS 27, Tuck
changes app visibility instead of moving items across the bar. On macOS 26,
Tuck still uses a divider. The screenshots below show the macOS 26 version.

Before:

![Menu bar with seventeen icons](docs/before.png)

After, the default state. Only the Tuck chevron, Control Center, and the clock:

![Menu bar showing only chevron, Control Center, and clock](docs/hidden.png)

Click the chevron and everything comes back for ten seconds:

![Menu bar with all icons revealed and a thin divider before the chevron](docs/shown.png)

## Why

Tuck uses the real menu bar and its real icons, not an overlay or captured
copies. It does not ask for Screen Recording.

## How it works

**macOS 27:** The chevron stays the same width. `hiddenBundleIDs` lists the apps
Tuck may hide, and `pinnedBundleIDs` wins if an app is in both lists. The
default hides nothing until you opt in. The built-in app visibility switches
operate per app: if Raycast owns both a to-do count and another item, pinning
Raycast keeps both. macOS still decides placement and native overflow.

The macOS 27 path needs Full Disk Access for Tuck to read and update the
Control Center preferences. Tuck leaves the bar expanded and reports an error
if it cannot read them. It doesn't turn on apps already disabled by the user.
It records the switches it changed before writing, restores them on reveal or
quit, and also restores them on the next launch after a crash. This uses an
undocumented preferences format; macOS updates can change it.
For the most stable placement across states, hide apps to the left of your
rightmost group of pinned items. macOS may still adjust item spacing.

**macOS 26:** Tuck owns a chevron and a divider. The divider widens to push
icons to its left out of the visible bar. No permission is needed for hide/show.

On first launch, Tuck writes `NSStatusItem Preferred Position` keys for its
two items so AppKit places them at the right end of the third-party section.
Every icon you already had lands in the hidden zone. No dragging needed.

To keep an icon always visible, ⌘-drag it to the right of the divider while
the bar is revealed. ⌘-drag it back to hide it again. macOS remembers the
order.

The clock and Control Center are pinned by macOS and cannot be moved. On
macOS 26, Wi-Fi, Sound, and Now Playing are ordinary draggable items and hide
like everything else.

## Install

Requires macOS 26 and Xcode command line tools.

```sh
git clone https://github.com/aneym/tuck.git
cd tuck
./install.sh
```

The installer builds `Tuck.app` locally with an ad-hoc signature, links
`~/.local/bin/tuck`, and loads the launch agent `com.aneyman.tuck.menubar` so
Tuck starts at login. Run it again after pulling changes.

If the checkout lives on an external volume, the installer first syncs a
runtime copy to `~/.local/share/tuck`. launchd will not exec from external
volumes.

## Config

`~/.config/tuck/config.json`. The installer writes the defaults if the file
is missing.

```json
{
  "autoHideSeconds": 10,
  "revealOnHover": false,
  "startHidden": true
}
```

| Key | What it does |
| --- | --- |
| `autoHideSeconds` | Seconds after a reveal before Tuck hides again. The timer waits while the pointer is in the menu bar. `0` disables auto-hide. |
| `revealOnHover` | Reveal when the pointer enters the menu bar within 300 points left of the chevron. |
| `startHidden` | State at launch. |
| `rightClickMenu` | Intercept right-clicks on menu bar icons to offer Tuck / Untuck. Needs Accessibility. |
| `rightClickNeedsOption` | Only intercept when ⌥ is held, so apps keep their own right-click. |
| `hiddenBundleIDs` | macOS 27: bundle IDs eligible to hide. |
| `pinnedBundleIDs` | macOS 27: bundle IDs Tuck must never hide. |

Config is read at launch. Restart the app after a change:
`tuck quit && open -a ~/.local/share/tuck/app/Tuck.app`.

## CLI

```
tuck show      reveal hidden icons
tuck hide      hide them
tuck toggle
tuck quit
tuck recover   restore Tuck's changed switches with the app stopped
tuck layout    print every menu bar item with x, width, and autosave name
tuck arrange   ⌘-drag stray items to the left of the divider
```

`show`, `hide`, and `toggle` are distributed notifications, so any script or
automation can drive Tuck without touching the app.

On macOS 26, `layout` reads window bounds from the window server. It needs no permission
and is the fastest way to check what is on the bar. Four lines, one of them
the menu bar itself, means everything is hidden.

`arrange` synthesizes ⌘-drags with CGEvent and needs Accessibility for the
terminal that runs it. It exists for the case where an app reinstalls and its
icon reappears to the right of the divider. It has not been needed yet.

## Right-click any icon (macOS 26)

Right-click any menu bar icon and Tuck offers "Tuck this icon" or "Untuck
this icon". Pick one and Tuck ⌘-drags the icon across the divider for you.

![Right-click menu on the Wi-Fi icon offering Untuck](docs/right-click.png)

This is the one feature that needs a permission. Tuck installs a session
event tap for right-clicks in the menu bar, and macOS requires Accessibility
for that. Tuck prompts on first launch; grant it under System Settings,
Privacy & Security, Accessibility. Tuck retries every 30 seconds, so no
restart is needed. Without the grant, right-clicks pass through untouched and
everything else still works.

Right-clicks outside the menu bar, on the clock, on Control Center, and on
Tuck's own chevron are never intercepted. If some app needs right-click on
its own icon, set `rightClickNeedsOption` and hold ⌥ for Tuck's menu instead.

Right-click or control-click the chevron itself: show or hide, a reminder of
the ⌘-drag rule, and quit.

## Things learned on macOS 26.3

- Every third-party status item is hosted inside the Control Center process.
  The window list reports "Control Center" as the owner for all of them. The
  window name carries the item's autosave name, which is how `tuck layout`
  tells them apart.
- The `NSStatusItem VisibleCC WiFi` family of keys in `com.apple.controlcenter`
  does not hide those items on 26.3, even after restarting Control Center. The
  divider handles them instead.
- A 10,000 point status item still works as a hider on 26.3.

## Files

```
app/Tuck.swift        the app, the CLI, and the layout and arrange tools
app/MenuBarVisibility.swift  per-app visibility and recovery on macOS 27
app/build.sh          swiftc + ad-hoc codesign with a stable requirement
install.sh            runtime copy, build, CLI link, launch agent
launchd/              plist template
config.example.json   defaults
docs/                 screenshots
```

# Tuck

Hides macOS menu bar icons behind a divider. Default view: the Tuck chevron,
Control Center, and the clock. Click the chevron to reveal everything for
`autoHideSeconds`, then it tucks away again.

## How it works

Tuck owns two status items: a divider and a chevron toggle. To hide, it sets
the divider's length to 10,000 points, which pushes every item to its left off
the left edge of the bar, where macOS clips them. To show, it sets the length
back to 10 points. Public AppKit only, no permissions.

On first launch Tuck asks AppKit to place both items at the right end of the
third-party section, so every existing icon lands in the hidden zone without
any dragging. Move an icon to the right of the divider with ⌘-drag to keep it
always visible. Move it back to hide it again.

The clock and Control Center are pinned by macOS and cannot be hidden. Wi-Fi,
Sound, and Now Playing are ordinary items on macOS 26 and hide like the rest.
The `NSStatusItem VisibleCC *` keys in `com.apple.controlcenter` do not hide
them on 26.3; the divider is the working path.

## Install

```sh
./install.sh
```

Installs from a runtime copy under `~/.local/share/tuck` (launchd cannot exec
from external volumes), builds `Tuck.app` locally, links `~/.local/bin/tuck`,
and loads `com.aneyman.tuck.menubar` as a launch agent. Loadout runs this on
every sync.

## Config

`~/.config/tuck/config.json` (loadout writes it from the machine profile):

```json
{
  "autoHideSeconds": 10,
  "revealOnHover": false,
  "startHidden": true
}
```

`revealOnHover` reveals when the pointer enters the menu bar within 300 points
left of the chevron. Config is read at launch; restart the app after a change.

## CLI

```
tuck show | hide | toggle | quit
tuck layout    # every menu bar item with x, width, and autosave name
tuck arrange   # ⌘-drag stray items left of the divider (needs Accessibility)
```

`show`, `hide`, and `toggle` are distributed notifications, so any script can
drive Tuck. `arrange` is a fallback for items that appear right of the divider
after an app reinstall; it has not been needed on this machine.

# WindowSnap

Windows-style window snapping for macOS — built natively in Swift with zero external dependencies.

No Hammerspoon. No Karabiner. No Electron. Just a single compiled binary that runs silently in the background.

---

## Features

- **Snap to halves** — left, right, maximize, restore
- **Snap to corners** — all four quarter-screen positions
- **Multi-monitor** — press the same direction twice to throw the window to the next monitor
- **Fullscreen aware** — exits macOS fullscreen before snapping, enters it when already maximized
- **Minimize** — pressing down on a non-fullscreen window minimizes it
- **Menu bar icon** — shows active status and shortcuts cheat sheet, with a Quit option
- **Tap watchdog** — automatically re-enables the keyboard listener if macOS disables it
- **Auto-start** — installs as a LaunchAgent, starts on every login

---

## Shortcuts

On Mac keyboards, `fn` remaps arrow keys at the driver level:
- `fn+left` → `Home`, `fn+right` → `End`, `fn+up` → `Page Up`, `fn+down` → `Page Down`

So `fn+ctrl+arrows` arrives as `ctrl+Home/End/PageUp/PageDown` — no Karabiner required.

| Shortcut | Action |
|---|---|
| `fn+ctrl+←` | Snap to left half — already left? → move to left monitor |
| `fn+ctrl+→` | Snap to right half — already right? → move to right monitor |
| `fn+ctrl+↑` | Maximize (fill screen) — already maximized? → enter macOS fullscreen |
| `fn+ctrl+↓` | In fullscreen? → exit fullscreen. Otherwise → minimize |
| `fn+ctrl+← + ↑` | Snap to top-left corner |
| `fn+ctrl+← + ↓` | Snap to bottom-left corner |
| `fn+ctrl+→ + ↑` | Snap to top-right corner |
| `fn+ctrl+→ + ↓` | Snap to bottom-right corner |

Diagonal combos are detected by pressing both keys within 60ms of each other.

---

## Requirements

- macOS 11 Big Sur or later (uses SF Symbols for the menu bar icon)
- Xcode Command Line Tools (`xcode-select --install`)

---

## Installation

```bash
git clone https://github.com/MaorGabay222/window-snap.git
cd window-snap
bash install.sh
```

The script will:
1. Compile the Swift binary with optimizations
2. Install a LaunchAgent so WindowSnap starts on every login
3. Launch the app immediately

### Grant Accessibility Permission (required)

macOS requires Accessibility permission so WindowSnap can move and resize windows.

After running the install script:

1. Open **System Settings → Privacy & Security → Accessibility**
2. Click **`+`**
3. Press `⌘+Shift+G` in the file picker and paste the path printed by the installer
4. Select the `window-snap` binary and click **Open**
5. Make sure the toggle is **enabled**

Then restart the daemon:

```bash
launchctl unload ~/Library/LaunchAgents/com.windowsnap.plist
launchctl load  ~/Library/LaunchAgents/com.windowsnap.plist
```

> **Note:** If you recompile the binary, macOS will revoke the Accessibility permission. You must remove the old entry and re-add the new binary. The installer runs `codesign --sign -` after compilation to minimize this.

---

## How It Works

### Key Interception
WindowSnap creates a `CGEventTap` at the session level — the lowest level available to user-space processes. It intercepts `ctrl+Home/End/PageUp/PageDown` (which is what the hardware sends for `fn+ctrl+arrows`) before they reach the focused application, preventing text-editor navigation conflicts.

### Window Manipulation
Window frames are read and written via the macOS **Accessibility API** (`AXUIElement`). This works with any standard macOS window without requiring app-specific integration.

### Coordinate System
macOS uses two coordinate systems:
- **AppKit (NSScreen):** origin at bottom-left of main screen, Y increases upward
- **AX/Quartz (AXUIElement):** origin at top-left of main screen, Y increases downward

WindowSnap converts between them correctly for all monitor configurations, including multi-monitor setups with screens of different sizes and vertical offsets.

### Snap Detection
Before executing a snap, WindowSnap checks the window's current position against all known snap positions (left half, right half, all four corners, maximized) using a configurable pixel tolerance (default: 90px). This is how the "second press moves to the next monitor" logic works.

### Combo Detection
For diagonal shortcuts, both keyDown events are buffered for 60ms. If a second direction key arrives within that window, they are treated as a simultaneous combo and mapped to the corresponding corner.

### Watchdog
A `Timer` fires every 5 seconds and checks `CGEvent.tapIsEnabled`. If macOS has silently disabled the tap (which can happen under load), it is immediately re-enabled. This ensures the shortcuts always work without requiring a restart.

### Auto-start
A `launchd` LaunchAgent plist is installed at `~/Library/LaunchAgents/com.windowsnap.plist`. This starts the daemon at login and keeps it alive (`KeepAlive: true`).

---

## File Structure

```
window-snap/
├── main.swift       # Full source — single file, no dependencies
├── install.sh       # Build + LaunchAgent setup
└── README.md
```

The compiled binary is placed alongside the source in the same directory.

---

## Uninstall

```bash
launchctl unload ~/Library/LaunchAgents/com.windowsnap.plist
rm ~/Library/LaunchAgents/com.windowsnap.plist
rm -rf ~/window-snap
```

Then remove `window-snap` from **System Settings → Privacy & Security → Accessibility**.

---

## License

MIT

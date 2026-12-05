# CopyPulse

[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-007AFF?logo=apple&logoColor=white)](#install)
[![Swift](https://img.shields.io/badge/Swift-5-F05138?logo=swift&logoColor=white)](Sources/main.swift)
[![Build](https://github.com/utkarshbhatt12/copy-pulse/actions/workflows/build.yml/badge.svg)](https://github.com/utkarshbhatt12/copy-pulse/actions/workflows/build.yml)
[![Release](https://img.shields.io/github/v/release/utkarshbhatt12/copy-pulse?color=007AFF)](https://github.com/utkarshbhatt12/copy-pulse/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

A tiny, privacy-first macOS menu-bar utility that flashes a subtle **"Copied"** (or **"Cut"**) pill next to your pointer whenever the clipboard changes — written in a single dependency-free Swift file.

<p align="center">
  <img src="docs/screenshots/copied-dark.png" alt="CopyPulse showing a frosted glass Copied pill next to the pointer in Dark Mode" width="760">
</p>

## Why CopyPulse?

- **Never reads your clipboard** — watches `NSPasteboard.general.changeCount` every `0.12 s` and only checks that an item is present. No clipboard contents are ever read, logged, or stored, and macOS never pops a pasteboard privacy prompt.
- **Works everywhere** — triggers for `⌘C`, Edit › Copy, screenshots to clipboard, Copy Path, drag-copy, or any app that writes to the pasteboard.
- **Stays completely out of your way** — click-through non-activating `NSPanel` that appears across all Spaces and over full-screen apps without ever stealing focus.
- **Zero dependencies** — ~700 lines of pure Swift + AppKit (`Sources/main.swift`), compiled directly with `swiftc`. No Electron, no SwiftPM graph, tiny memory footprint.

## Screenshots

| Cut (`⌘X`) in Light Mode | Menu Bar Controls |
| :---: | :---: |
| <img src="docs/screenshots/cut-light.png" alt="CopyPulse showing a Cut pill with scissors icon in Light Mode" width="460"> | <img src="docs/screenshots/menubar-menu.png" alt="CopyPulse menu bar icon and dropdown controls" width="320"> |

## Native Look & Motion

- **Adaptive materials** — uses Apple's native Liquid Glass (`NSGlassEffectView`) on macOS 26+, falling back cleanly to a popover blur (`NSVisualEffectView`) on macOS 13–15.
- **System colours** — uses `labelColor` for text and `controlAccentColor` for the SF Symbol badge, automatically adapting to Light Mode, Dark Mode, and your chosen macOS accent colour.
- **Subtle spring animation** — enters with a quick spring (scale `0.94 → 1` with a `4 pt` rise) and settles away with a gentle sink and fade. Rapid repeated copies pulse the existing pill instead of flickering.
- **Smart positioning** — floats below-right of the pointer and flips left or above near screen edges.
- **Accessibility aware** — skips all spring/sink motion when **Reduce Motion** is enabled, leaving only a clean fade.

## Install

Requires **macOS 13.0+** (Apple Silicon or Intel).

### Option 1: Download Prebuilt App (No Xcode Needed)

1. Download the latest `CopyPulse-v*-universal.zip` from [**Releases**](https://github.com/utkarshbhatt12/copy-pulse/releases/latest).
2. Unzip it and move `CopyPulse.app` to `/Applications` (or `~/Applications`).
3. **First launch:** because CopyPulse is ad-hoc signed (not notarized with a paid Apple Developer ID), macOS Gatekeeper quarantines browser downloads. Clear quarantine once:
   ```sh
   xattr -dr com.apple.quarantine /Applications/CopyPulse.app
   ```
   *(Alternatively, open it once and click **Open Anyway** in System Settings › Privacy & Security.)*

### Option 2: Build from Source + Auto-Start at Login

Requires Xcode Command Line Tools (`xcode-select --install`). Building locally avoids Gatekeeper quarantine completely.

```sh
git clone https://github.com/utkarshbhatt12/copy-pulse.git
cd copy-pulse
./build.sh --install
```

This compiles `CopyPulse.app` for your Mac's architecture, installs it to `~/Applications/CopyPulse.app`, and registers a LaunchAgent (`~/Library/LaunchAgents/com.utkarsh.copypulse.plist`) so it starts automatically at login.

### Other build options

```sh
./build.sh               # Build build/CopyPulse.app without installing
./build.sh --universal   # Build a universal (arm64 + x86_64) app bundle
./build.sh --uninstall   # Stop LaunchAgent and remove the installed app
```

## Menu Bar Controls

Click the `doc.on.doc` icon in the macOS menu bar for:

- **Pause feedback / Resume feedback** — temporarily silence the pill without quitting.
- **Show test feedback** — preview the pill at the current pointer location.
- **Enable “Cut” for ⌘X…** — opt in to `⌘X` cut detection (see below).
- **Quit CopyPulse (`⌘Q`)** — exit the app.

## Cut (`⌘X`) Detection (Opt-In)

Cut writes the exact same pasteboard data as Copy, so `NSPasteboard` alone cannot distinguish them. CopyPulse offers an optional, opt-in keyboard listener that watches for `⌘X` and labels the next clipboard change **"Cut"** with a `scissors` icon.

- Enable it from the menu bar: **Enable “Cut” for ⌘X…**
- macOS will prompt for **Input Monitoring** (*System Settings › Privacy & Security › Input Monitoring*). The event tap is `.listenOnly` — CopyPulse cannot send or modify input — and it inspects only the `X` key with `⌘`, ignoring all other keystrokes.
- If permission is declined or revoked, the feature stays dormant and every clipboard change is labelled **"Copied"** — nothing else breaks.
- **Limitations:** Only the `⌘X` keyboard shortcut is detected (Edit › Cut from a menu bar or context menu shows "Copied"), and non-QWERTY layouts that remap the ANSI `X` keycode (`7`) may not match. Rebuilding the ad-hoc signed app can reset macOS's Input Monitoring grant; toggle it off and back on in System Settings if cut detection stops responding after a rebuild.

## Architecture

Everything lives in [`Sources/main.swift`](Sources/main.swift):

| Component | Responsibility |
| --- | --- |
| `Metrics` | Pill dimensions, padding, typography, and display duration (`0.95 s`). |
| `PillView` | Glass / popover-blur pill with SF Symbol tinting and appearance updates. |
| `HUDPanel` / `HUDController` | Click-through `NSPanel`, edge-aware pointer positioning, spring/pulse/settle animations, and Reduce Motion support. |
| `ClipboardWatcher` | Lightweight `0.12 s` timer polling `NSPasteboard.general.changeCount`. |
| `CutDetector` | Opt-in read-only `CGEvent` tap for `⌘X` shortcut attribution. |
| `AppDelegate` | Status-bar menu, App Nap activity assertion, and lifecycle wiring. |

## Uninstall

```sh
./build.sh --uninstall
```

Or manually:

```sh
launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/com.utkarsh.copypulse.plist
rm -f ~/Library/LaunchAgents/com.utkarsh.copypulse.plist
rm -rf ~/Applications/CopyPulse.app
```

## License

[MIT](LICENSE) © 2026 Utkarsh Bhatt

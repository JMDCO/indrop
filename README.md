# InDrop (Input Dropdown)

A bar widget for [Omarchy](https://omarchy.org) 4.x that puts your pointer devices in a dropdown next to Bluetooth, Wi-Fi and volume. Click the icon, pick a device, and change its pointer speed and the other settings it supports. Changes apply instantly and are saved per device, so they survive Hyprland reloads, Omarchy updates and theme switches.

The bar icon follows the pointer you used last: a mouse, a trackpad, or a generic pointer for everything else (trackpoints, trackballs, keyboard pointing sticks). Until something has been used since the shell started, it follows the same order as the list (trackpad first, then the others).

## What it shows

InDrop lists **pointer devices only**: mice, trackpads, trackpoints (the ThinkPad nub), trackballs, and pointers built into keyboards. Plain keyboards, power buttons and other input nodes are left out.

- A device that shows up as several input nodes (an Apple Magic Trackpad 2, an MMO mouse whose side keys use a keyboard interface) is grouped into **one entry** by its libinput device group.
- A keyboard's "mouse keys" interface (many keyboards expose one for macros) is tucked under a collapsed **keyboard pointer interfaces** row instead of being listed as a mouse.
- USB and Bluetooth pointers are picked up when they connect; the list rescans every few seconds while the dropdown is open. A small helper also stays running so the bar icon can follow the last-used USB pointer.

For each device it shows only the settings that apply:

| Setting | Mice | Trackpads | Trackpoints / trackballs |
|---|---|---|---|
| Pointer speed (first, always) | ✓ | ✓ | ✓ |
| Acceleration: default / adaptive / flat | ✓ | ✓ | ✓ |
| Scroll speed | ✓ | ✓ | ✓ |
| Natural scrolling | ✓ | ✓ | ✓ |
| Left-handed | ✓ | ✓ | ✓ |
| Tap to click, tap and drag, drag lock | | ✓ | |
| Two-finger click for right click (clickpads) | | ✓ | |
| Ignore while typing | | ✓ | |
| Left+right click for middle click (no middle button) | ✓ | ✓ (non-clickpads) | ✓ |
| Hold a button and move to scroll | ✓ (if it has middle/side buttons) | | ✓ |

Each slider is a multiplier in × notation, with ×1.00 marked as the default (at the center of the scale) and Slower / Faster labels at the ends. Pointer speed maps Hyprland's sensitivity (−1 to 1) onto ×0.00–×2.00, so ×1.00 is the default. Scroll speed is relative to your system default (`input:touchpad:scroll_factor` for trackpads, `input:scroll_factor` for mice): ×1.00 keeps that default, and the value Hyprland gets is default × the shown multiplier (range ×0.25–×4.00, logarithmic so ×1.00 sits in the center). The number rolls as you drag, and you can click it to type an exact multiplier (Enter applies, Escape cancels). Dragging close to the default (within about 3% of the track) snaps to exactly ×1.00; typing a value does not snap.

It also shows what the hardware has: vertical and side (horizontal) wheels, hi-res wheels, button count, back/forward buttons, finger count and whether a trackpad is a clickpad.

## Install

```bash
omarchy plugin add <git-url> --enable
omarchy bar put mickjay.indrop --after omarchy.agents   # or wherever you like it
```

The first time you open it, InDrop offers **Enable saving**. That copies `hypr/indrop.lua` to `~/.config/hypr/indrop.lua` and adds one line to `~/.config/hypr/hyprland.lua` (after `require("hypr.input")`, with a timestamped backup of the file first):

```lua
require("default.hypr.require_optional").module("hypr.indrop") -- InDrop per-device pointer settings
```

`require_optional` means Hyprland keeps loading fine if you later remove InDrop. You can run the same step from a terminal: `~/.config/omarchy/plugins/mickjay.indrop/bin/indrop install-hypr`.

## How it works

- `bin/indrop` (Python 3, which Omarchy already depends on) reads udev tags (`ID_INPUT_MOUSE`, `ID_INPUT_TOUCHPAD`, `ID_INPUT_POINTINGSTICK`, `ID_INPUT_TRACKBALL`), sysfs capability bitmaps and `hyprctl devices -j`, and matches each node to its Hyprland device name.
- Changes are applied live with `hyprctl eval 'hl.device({ name = …, key = value })'`, the same mechanism Omarchy's own touchpad toggle uses, and written to `~/.config/hypr/indrop.devices`.
- `indrop.devices` is **plain data** (`device<TAB>key<TAB>value`), not Lua. Device names come from USB/Bluetooth descriptors, so they are never executed or put into a shell command: `indrop.lua` parses the file, whitelists the keys, range-checks the values and passes the names to `hl.device()` as strings.
- Your global settings in `~/.config/hypr/input.lua` keep working. A device InDrop hasn't touched shows the global value; per-device values only override the keys you change.
- "Reset this device to defaults" drops InDrop's overrides for that device and runs `hyprctl reload` (Hyprland can't unset a per-device value at runtime).

Command line:

```bash
bin/indrop list                       # JSON: devices, capabilities, current values
bin/indrop set <device-id> sensitivity 0.3
bin/indrop reset <device-id> [key,key]
bin/indrop status
bin/indrop watch                       # JSON lines when the last-used USB pointer changes
```

IPC (for keybinds): `omarchy-shell mickjay.indrop toggle|open|close`.

## Limitations (v0.1)

- **No button or wheel remapping yet.** Extra buttons and wheels are detected and shown. Hyprland can already bind them (`mouse:275` = back, `mouse:276` = forward). Full remapping (G-keys, a second wheel to volume, …) needs a remapper such as `input-remapper` or `keyd`, or the mouse's own onboard profiles.
- Two identical devices plugged in at once share one set of settings (Hyprland names them by product name).
- Scroll speed is stored as Hyprland's real `scroll_factor` (your system default times the multiplier on the slider). ×1.00 means “leave my default”. Chromium and Electron apps often show less of a change because they rescale Wayland touchpad axis events. Omarchy also gives Kitty, Alacritty, foot and Ghostty their own `scroll_touchpad` window rules, which override InDrop's slider in those windows.
- Gestures (3-finger swipes etc.) are not edited here; they stay in your `input.lua`.
- English only for now. Translations go in `i18n/<lang>.json`.
- The last-used icon is detected from the kernel's world-readable USB `urbnum` counter (no sudo, no `input` group, no opening `/dev/input/event*`). Hyprland's IPC does not report which pointer moved, and evdev nodes for mice and trackpads are not user-readable on Omarchy. This works for dedicated USB pointers (a Magic Trackpad, a standalone USB mouse). It cannot see Bluetooth, i2c or PS/2 pointers, or a USB receiver that is also a keyboard (typing would look like pointer motion). In those cases the icon stays on the last USB pointer that was seen, or on the list-order fallback.
- Planned: optionally ask the system's local AI agent for a friendly name for odd devices (must stay optional and offline-safe).

## License

MIT (see LICENSE).

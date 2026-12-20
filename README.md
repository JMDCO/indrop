# InDrop

**Mouse and trackpad settings, right in the Omarchy bar.** Pick a device, drag a slider, done.

[Launch video](https://www.youtube.com/watch?v=eSXuwxEPlV8) · [InDrop on jmdco.design](https://jmdco.design/#indrop)

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshot-dark.png">
    <img src="docs/screenshot-light.png" alt="The InDrop panel open in the Omarchy bar, showing a Magic Trackpad 2 with pointer speed, acceleration, scroll speed and tap settings" width="460">
  </picture>
</p>

> **Public beta (v0.1.32).** InDrop works well on the devices listed under [Tested devices](#tested-devices), but it hasn't seen much hardware yet. Expect rough edges, and please [open an issue](https://github.com/JMDCO/indrop/issues) with your device name and what went wrong. The output of `~/.config/omarchy/plugins/jmdco.indrop/bin/indrop list` helps a lot.

A bar widget for [Omarchy](https://omarchy.org) 4.x that puts your pointer devices in a dropdown next to Bluetooth, Wi-Fi and volume. Click the icon, pick a device, and change its pointer speed and the other settings it supports. Changes apply instantly and, once saving is enabled, are saved per device, so they survive Hyprland reloads, Omarchy updates and theme switches.

## Install

```bash
omarchy plugin add https://github.com/JMDCO/indrop --enable
omarchy bar move jmdco.indrop --after omarchy.agents   # optional, or wherever you like it
```

The first time you open it, InDrop offers **Enable saving**. That copies `hypr/indrop.lua` to `~/.config/hypr/indrop.lua` and adds one line to `~/.config/hypr/hyprland.lua` (after `require("hypr.input")`, with a timestamped backup of the file first):

```lua
require("default.hypr.require_optional").module("hypr.indrop") -- InDrop per-device pointer settings
```

`require_optional` means Hyprland keeps loading fine if you later remove InDrop. You can run the same step from a terminal: `~/.config/omarchy/plugins/jmdco.indrop/bin/indrop install-hypr`.

To remove it later: `omarchy plugin remove jmdco.indrop`. Your saved per-device settings stay in effect after that, because `~/.config/hypr/indrop.lua` and `indrop.devices` are left behind. To remove them too, delete the `hypr.indrop` line from `hyprland.lua`, delete `~/.config/hypr/indrop.lua` and `~/.config/hypr/indrop.devices`, and run `hyprctl reload`. The panel's own state and error log live in `~/.local/state/indrop` (`state.json`, `indrop.log`) and `~/.cache/indrop`.

## Update

```bash
omarchy plugin update jmdco.indrop
```

`omarchy update` updates Omarchy itself, but it does not update plugins installed from git. Run the command above afterwards to get the latest InDrop. It updates to the latest commit on `main`.

See [CHANGELOG.md](CHANGELOG.md) or [GitHub Releases](https://github.com/JMDCO/indrop/releases) for what changed in each version.

## Why

Omarchy sets one pointer speed for everything in `~/.config/hypr/input.lua`. That's fine with one mouse. With a trackpad, a fast gaming mouse and a Bluetooth travel mouse, one speed is wrong for at least two of them, and per-device settings in Hyprland mean looking up device names and editing Lua by hand. InDrop does that for you from the bar, one device at a time.

## Tested devices

These were tested by hand on Omarchy 4.x during the beta:

| Device | Type | Connection | Notes |
|---|---|---|---|
| Apple Magic Trackpad 2 | Trackpad | USB cable and Bluetooth | Settings are shared between USB and Bluetooth. Battery over Bluetooth. |
| Microsoft Surface Type Cover (Surface Pro 5) | Trackpad | Type Cover connector (shows as USB) | Tested with the linux-surface kernel. Shows as Microsoft Surface Type Cover Mouse; its touchpad and mouse nodes are grouped into one entry. |
| Apple MacBook Pro built-in trackpad (MacBookPro5,5, 2009) | Trackpad | Internal (shows as USB) | Uses the bcm5974 driver and shows as Apple bcm5974. Sliders and settings tested. |
| Logitech G305 | Mouse | Lightspeed receiver | Exact battery percentage with the optional [Solaar](https://github.com/pwr-Solaar/Solaar). |
| Logitech MX Master 3S for Mac | Mouse | Bluetooth | Battery from BlueZ. |
| Logitech MX Anywhere 3 | Mouse | Bluetooth | Battery from BlueZ. Works alongside a second Bluetooth mouse. |
| Logitech G600 | MMO mouse | USB cable | Side keys use a keyboard interface; still shown as a mouse. |
| Razer Orochi V2 | Mouse | 2.4 GHz dongle and Bluetooth | The dongle and Bluetooth use different product ids, so each keeps its own settings. |
| Keychron M5 8K (M5-A24) | Mouse | USB cable, Ultra-Link 8K dongle and Bluetooth | On the dongle the tab shows the receiver's name (Ultra-Link 8K). Battery from BlueZ over Bluetooth. Each connection keeps its own settings. |
| Attack Shark X3 | Mouse | 2.4 GHz dongle and USB cable | Shows the chip maker's name (Xenta Beken). Each connection keeps its own settings. Its Bluetooth mode would not pair with Linux in our test. |
| Keychron C2 Pro 8K | Keyboard | USB cable | Its built-in mouse function (mouse keys) is hidden by default; see below. |

If your device isn't listed, it will probably still work. InDrop reads standard Linux input information, not a device list. Reports of devices that work are welcome too.

## What it shows

InDrop lists **pointer devices only**: mice, trackpads, trackpoints (the ThinkPad nub), trackballs, and pointers built into keyboards. Plain keyboards, power buttons and other input nodes are left out.

- A device that shows up as several input nodes (an Apple Magic Trackpad 2, an MMO mouse whose side keys use a keyboard interface) is grouped into **one entry** by its libinput device group.
- Each device gets its own **tab** with its brand, connection (USB or Bluetooth), battery when the device reports one, and only the settings it supports.
- A keyboard's built-in mouse function (mouse keys) is **hidden by default**. If you've set mouse keys up on your keyboard, use **Show keyboard mouse functions** at the bottom of the panel. The button only appears while such a keyboard is plugged in.
- Cheap 2.4 GHz mice whose dongle also shows up as a keyboard are still listed as mice.
- A device that connects over both USB and Bluetooth with the same hardware id (the Magic Trackpad 2, for example) shares one set of settings.
- **Battery:** Bluetooth devices report through BlueZ. Logitech receiver mice get an exact percentage if [Solaar](https://github.com/pwr-Solaar/Solaar) is installed; InDrop offers to install it once, and you can say no. A receiver mouse that's off or asleep is marked as such.
- **Mouse DPI** is set on the mouse itself (its DPI button or the maker's software), not by InDrop. Pointer speed in InDrop works on top of whatever DPI the mouse is set to.
- USB and Bluetooth pointers are picked up when they connect; the list rescans every few seconds while the dropdown is open. Nothing runs while it's closed.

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

## What it won't do

- Won't set DPI. That stays with the mouse or its maker's software.
- Doesn't remap buttons or wheels yet. That's planned for v2.0 (see [Roadmap](#roadmap)). Until then, use Hyprland binds, a remapper, or the mouse's onboard profiles.
- Won't touch Omarchy's own files. It only adds one optional line to your `hyprland.lua` (with a backup) and keeps its settings in its own files (`~/.config/hypr/indrop.lua` and `indrop.devices`).
- Won't run in the background by default. Nothing runs while the dropdown is closed unless you explicitly opt in to **Adaptive tuning** on a trackpad (which starts a lightweight user systemd unit and stops/removes it when turned back off).
- Won't phone home. No telemetry. The only network use is the optional Solaar install, which goes through Omarchy's package installer and happens only if you say yes. Bug reports are opened in your browser for you to review, and never sent automatically (see [Reporting bugs](#reporting-bugs)).

## How it works

- `bin/indrop` (Python 3, which Omarchy already depends on) reads udev tags (`ID_INPUT_MOUSE`, `ID_INPUT_TOUCHPAD`, `ID_INPUT_POINTINGSTICK`, `ID_INPUT_TRACKBALL`), sysfs capability bitmaps and `hyprctl devices -j`, and matches each node to its Hyprland device name.
- Changes are applied live with `hyprctl eval 'hl.device({ name = …, key = value })'`, the same mechanism Omarchy's own touchpad toggle uses, and written to `~/.config/hypr/indrop.devices`.
- `indrop.devices` is **plain data** (`device<TAB>key<TAB>value`), not Lua. Device names come from USB/Bluetooth descriptors, so they are never executed or put into a shell command: `indrop.lua` parses the file, whitelists the keys, range-checks the values and passes the names to `hl.device()` as strings.
- Your global settings in `~/.config/hypr/input.lua` keep working. A device InDrop hasn't touched shows the global value; per-device values only override the keys you change.
- "Reset this device to defaults" drops InDrop's overrides for that device and runs `hyprctl reload` (Hyprland can't unset a per-device value at runtime).

Command line:

```bash
~/.config/omarchy/plugins/jmdco.indrop/bin/indrop list                       # JSON: devices, capabilities, current values
~/.config/omarchy/plugins/jmdco.indrop/bin/indrop set <device-id> sensitivity 0.3
~/.config/omarchy/plugins/jmdco.indrop/bin/indrop reset <device-id> [key,key]
~/.config/omarchy/plugins/jmdco.indrop/bin/indrop status
~/.config/omarchy/plugins/jmdco.indrop/bin/indrop keyboard-pointers show|hide
~/.config/omarchy/plugins/jmdco.indrop/bin/indrop report [--url]             # versions, anonymized devices and settings, recent log
~/.config/omarchy/plugins/jmdco.indrop/bin/indrop autotune status|enable|disable|auto-on|auto-off
```

## Adaptive trackpad tuning (opt-in)

Trackpads include an optional **Adaptive tuning** section (off by default, inspired by [Trackpad Pulse](https://github.com/nixfred/trackpad.pulse)) that watches how your hand uses the pad and tunes settings one step at a time:

- **What it watches:** Strictly `ID_INPUT_TOUCHPAD=1` evdev nodes (never keyboards), computing physical millimeter movement to count overshoot corrections (long move followed immediately by a short reverse move), re-strokes (consecutive long moves in the same direction), scroll reversals, and repeated scrolls. If touchpad read permission is missing, the panel offers a one-click `pkexec` udev `uaccess` rule scoped solely to touchpads (with a matching `indrop autotune revoke-access`).
- **One change per pass, judged by the next:** Each pass proposes at most one bounded nudge (`sensitivity` by ±0.08, `scroll_factor` by ×0.92 / ×1.10, or `flat -> adaptive` when overshoots and re-strokes both run high on flat acceleration). After enough fresh movement, the next pass keeps the change only if the target rate actually improved without triggering the opposite signal; otherwise it proposes (or applies in auto mode) an undo with a plain-English logged reason. Manual slider edits always win.
- **Two opt-in levels:** Turn on **Adaptive tuning** to observe and review suggestions with Apply/Undo buttons, or also switch on **Auto-update settings** to apply confident passes automatically with a one-click Undo banner. Turning Adaptive tuning off stops and removes `indrop-autotune.service`.

To open the panel from a keyboard shortcut, bind `omarchy-shell jmdco.indrop toggle` (also `open` and `close`).

## Reporting bugs

Open the panel and click **Report an issue** at the bottom. It opens a pre-filled bug report on GitHub in your browser. Nothing is sent automatically: you read the form, add what happened, and press **Submit new issue** yourself (you need a GitHub account).

The *System info* box is filled in for you with the InDrop, Omarchy, Hyprland and kernel versions, whether Solaar is installed, your pointer devices and any settings you've changed in InDrop, and the last few lines of InDrop's log. Device names are left out on purpose, because Bluetooth names can include a person's name. Each device appears only as a brand, a generic type (mouse, touchpad, …), how it connects and its vendor:product id, for example `Apple touchpad (USB, 05AC:0265)`.

InDrop writes errors to `~/.local/state/indrop/indrop.log` (capped at about 256 KB, with device names and addresses scrubbed). From a terminal, `~/.config/omarchy/plugins/jmdco.indrop/bin/indrop report` prints everything above as JSON, and `~/.config/omarchy/plugins/jmdco.indrop/bin/indrop report --url` prints just the link, so you can look before you open anything.

## Limitations

- **Button and wheel remapping** isn't in InDrop yet (planned for v2.0). Extra buttons and wheels are detected and shown, and Hyprland can already bind some of them (`mouse:275` = back, `mouse:276` = forward). Fuller remapping (G-keys, a second wheel to volume, …) needs a remapper such as `input-remapper` or `keyd`, or the mouse's own onboard profiles.
- Two identical devices plugged in at once share one set of settings (Hyprland names them by product name).
- Devices that use a different product id or name on each connection (many 2.4 GHz plus Bluetooth or cable mice) keep separate settings per connection.
- A Bluetooth trackpad or mouse may show a slightly different name than over USB (Apple's trackpad is "Magic Trackpad" over Bluetooth and "Magic Trackpad 2" over USB). That's the name the device reports.
- Scroll speed is stored as Hyprland's real `scroll_factor` (your system default times the multiplier on the slider). ×1.00 means “leave my default”. Chromium and Electron apps often show less of a change because they rescale Wayland touchpad axis events. Omarchy also gives Kitty, Alacritty, foot and Ghostty their own `scroll_touchpad` window rules, which override InDrop's slider in those windows.
- Gestures (3-finger swipes etc.) are not edited here; they stay in your `input.lua`.
- English only for now. Translations go in `i18n/<lang>.json`.

## Roadmap

- **v1.0** ships after the public beta, once outside testers have tried it on more hardware and the bugs they find are fixed. [Testing reports](https://github.com/JMDCO/indrop/issues) help get it there sooner.
- **v2.0** is planned to add button and wheel remapping: binding extra buttons, a second wheel or other mouse functions to keys and actions, right from the panel. How it does that, and whether any part needs to run in the background, will be decided then, and [What it won't do](#what-it-wont-do) will be updated to match.
- **Later idea:** optionally ask the system's local AI agent for a friendly name for odd devices. It would stay optional and work offline.

Plans can change, and nothing here has a date yet.

## Credits

Built by [JMDCO](https://jmdco.design) with Hephaestus (Grok Bot).

## License

MIT (see LICENSE).

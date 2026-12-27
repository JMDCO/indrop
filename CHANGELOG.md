# Changelog

All notable changes to InDrop are documented here and on the [GitHub Releases](https://github.com/JMDCO/indrop/releases) page.

## [v1.0-RC](https://github.com/JMDCO/indrop/releases/tag/v1.0-RC) — 2026-12-27

- **Optional quarter-step snapping:** per-device, per-slider **Snap** checkboxes snap dragging and scrolling to 0.25 increments. Typed values remain exact, and slider marks show 0.25 steps to scale.
- **Add-ons:** manage **InDrop Add-ons** and **Companion Apps** from the puzzle button in the header.
- **Adaptive Trackpad Tuning:** the first InDrop add-on, originally contributed by @nixfred in #7. It offers suggest-only and optional automatic tuning.
- **Companion apps:** install, open, and uninstall tools such as Solaar for Logitech devices, with recommendations for connected devices.
- **Verified installer cache:** add-ons download on install and are checked with SHA-256. Cached archives allow quick reinstalls, and **Clear Installer Cache** removes them.
- **Add-on authoring guide:** see [docs/ADDONS.md](https://github.com/JMDCO/indrop/blob/v1.0-RC/docs/ADDONS.md).

## [v0.1.32-beta](https://github.com/JMDCO/indrop/releases/tag/v0.1.32-beta) — 2026-12-17

- **Grouped section boxes inside the dropdown:** organized each device's controls into subtle inset boxes (**Device header**, **Pointer**, **Scrolling**, and **Tapping & buttons**) that match every Omarchy theme and automatically hide when a device has no settings in that group.

## [v0.1.31-beta](https://github.com/JMDCO/indrop/releases/tag/v0.1.31-beta) — 2026-12-17

- **Clearer toggle switches across all themes:** active switches now render as a solid filled pill using your theme's accent color with a contrasting knob, while inactive switches stay hollow and muted so "on" vs. "off" is unmistakable even on monochrome or muted Omarchy themes.
- **Stronger "Enable saving" button outline:** outlined the **Enable saving** button so it stands out more clearly on first run.
- **Docs and tested devices:** added the MacBook Pro (2009, `Apple bcm5974`) trackpad to tested devices, documented `omarchy plugin update jmdco.indrop`, fixed the bar placement command (`omarchy bar move`), linked the launch video and [jmdco.design/#indrop](https://jmdco.design/#indrop), and added a Credits section.

## [v0.1.30-beta](https://github.com/JMDCO/indrop/releases/tag/v0.1.30-beta) — 2026-12-13

- **Tooltips stay inside the panel:** tooltips on buttons near the panel edges wrap and stay inside the dropdown while keeping Omarchy's tooltip styling.
- **Reset asks first:** clicking **Reset this device to defaults** shows an inline **Reset this device?** confirmation (**Yes** / **Cancel**) with a 5-second timeout.
- **Report an issue & local logging (0.1.29):** added the **Report an issue** button (pre-filled GitHub issue form with anonymized system info, never sent automatically), `bin/indrop report [--url]`, and scrubbed local error logging at `~/.local/state/indrop/indrop.log`.
- **Device tabs & controls (0.1.8–0.1.12):** one tab per device with wrapping tabs, default-mark slider snap, hold-to-scroll shown only on wheel-less devices, and keyboard mouse functions marked and hidden by default with a toggle.
- **Battery, brands & Bluetooth (0.1.13–0.1.28):** battery icons and levels (BlueZ for Bluetooth, optional Solaar prompt for exact Logitech percentages, sleeping/off receiver markers), tidier brand and device names, separate settings for multiple Bluetooth mice, shared USB/Bluetooth settings by hardware id, and recovery from stale device lists after swaps.

## [v0.1.7-beta](https://github.com/JMDCO/indrop/releases/tag/v0.1.7-beta) — 2026-12-06

- Initial public beta of InDrop for Omarchy 4.x: bar dropdown for per-device pointer settings (mice, trackpads, trackpoints, trackballs, and keyboard pointers) applied live via `hyprctl` and saved per device.

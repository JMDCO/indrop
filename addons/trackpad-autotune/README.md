# Adaptive Trackpad Tuning (InDrop Add-on)

Opt-in behavior-driven adaptive trackpad tuning for InDrop, originally authored by `nixfred` (PR #7), inspired by Trackpad Pulse.

- Watches touchpad evdev kinematics (`ID_INPUT_TOUCHPAD=1` only; never reads keyboards).
- Proposes at most one bounded tweak per pass (`sensitivity`, `scroll_factor`, or `flat` -> `adaptive`), waits for fresh evidence, and judges once whether to keep or undo.
- Supports suggest-only mode and opt-in auto-apply with one-click **Undo**, plus **Grant touchpad access** and **Revoke access** controls in the trackpad card.
- Managed through InDrop's **Add-ons** panel (install, enable/disable, uninstall).

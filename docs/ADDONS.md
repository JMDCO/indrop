# InDrop Add-ons: API and Authoring Guide

This guide describes the add-on system in InDrop v1.0-RC. The reference implementation is [addons/trackpad-autotune](../addons/trackpad-autotune/), originally authored by [@nixfred](https://github.com/nixfred).

## Overview

The catalog field **`type`** distinguishes the two kinds.

| | InDrop Add-ons | Companion Apps |
|---|---|---|
| Catalog value | `"type": "addon"` (default) | `"type": "companion"` |
| What it is | A package installed and managed by InDrop | An external desktop application installed as a system package |
| UI | Enable/disable checkbox, optional QML section in matching device cards, Uninstall | Open and Uninstall; no enable checkbox or card section |
| Example | Adaptive Trackpad Tuning (`trackpad-autotune`) | Solaar for Logitech devices |

Both **Installed** and **Available** lists group **InDrop Add-ons** first and **Companion Apps** second. Companion apps already installed on the system are detected automatically. When a connected device matches a `vendorIds` entry, the catalog item is marked **Recommended for your device**.

Nothing is downloaded until the user clicks **Install**.

## Filesystem and state

| Path | Purpose |
|---|---|
| `<InDrop plugin>/addons/catalog.json` | Catalog shipped with InDrop |
| `~/.local/share/indrop/addons/<id>/` | Installed, unpacked InDrop add-on |
| `~/.config/indrop/addons.json` | Enabled state: `{"enabled": {"trackpad-autotune": true}}` |
| `~/.cache/indrop/addons/<id>-<version>.tar.gz` | Cached installer archive |
| `~/.local/state/indrop/` | InDrop state and the recommended location for add-on status and data |

These locations respect `XDG_DATA_HOME`, `XDG_CONFIG_HOME`, `XDG_CACHE_HOME`, and `XDG_STATE_HOME`. The default InDrop plugin directory is `~/.config/omarchy/plugins/jmdco.indrop`.

A newly installed add-on is **disabled** until the user enables it. Uninstalling removes the installed directory and its enabled-state entry but keeps the cached archive. **Clear Installer Cache** deletes cached `.tar.gz` files without removing installed add-ons.

## Catalog: `addons/catalog.json`

The file is an object with an `addons` array. Give every entry a unique `id`.

```json
{
  "addons": [
    {
      "id": "trackpad-autotune",
      "type": "addon",
      "name": "Adaptive Trackpad Tuning",
      "version": "0.1.0",
      "author": "nixfred",
      "description": "Learns from touchpad gestures to gently tune pointer speed and scroll factor.",
      "url": "https://github.com/JMDCO/indrop/pull/7",
      "deviceKinds": ["touchpad"],
      "source": "addons/trackpad-autotune",
      "archiveUrl": "https://github.com/JMDCO/indrop/releases/download/v1.0-RC/trackpad-autotune-0.1.0.tar.gz",
      "sha256": "<64 hexadecimal characters>"
    },
    {
      "id": "solaar",
      "type": "companion",
      "name": "Solaar",
      "version": "",
      "author": "Solaar Project",
      "description": "Device manager for Logitech Unifying, Bolt, Lightspeed, and Nano receivers.",
      "url": "https://pwr-solaar.github.io/Solaar/",
      "binary": "solaar",
      "package": "solaar",
      "vendorIds": ["046d"]
    }
  ]
}
```

The parser itself requires only a valid `id` and silently skips entries whose `id` is invalid. The table below lists what an entry needs to be useful or installable.

| Field | Type | Applies to | Requirement and meaning |
|---|---|---|---|
| `id` | string | Both | **Required.** Matches `^[a-z0-9][a-z0-9-]{0,63}$`. Must match the installed `addon.json` `id`. |
| `type` | string | Both | Optional; `"addon"` or `"companion"`. Defaults to `"addon"`. Always set it explicitly. |
| `name` | string | Both | Optional display name; defaults to `id`. |
| `version` | string | Both | Optional display version. For InDrop add-ons it names the cache file; if empty, `0.0.0` is used. An installable version must match `^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$`. Companion apps may leave it empty. |
| `author` | string | Both | Optional author credit. |
| `description` | string | Both | Optional short description. |
| `url` | string | Both | Optional **Learn More** page. Only HTTPS URLs are opened. This is not the download URL. |
| `deviceKinds` | array of strings | InDrop add-ons | Optional catalog metadata. The installed manifest's `deviceKinds` controls which cards load the add-on. Values: `touchpad`, `mouse`, `trackpoint`, `trackball`. |
| `source` | string | InDrop add-ons | Optional path relative to the InDrop plugin directory, containing a local `addon.json`. Used to pack a local archive when there is no cached archive and no `archiveUrl`. |
| `archiveUrl` | string | InDrop add-ons | HTTPS download URL for the `.tar.gz`. Required for a downloadable release unless `source` is provided. |
| `sha256` | string | InDrop add-ons | 64 hexadecimal characters, the SHA-256 of the exact archive bytes. The code treats an empty value as no verification, but every published downloadable add-on must include it. |
| `binary` | string | Companion apps | **Required for detection and Open.** Executable name looked up on `PATH`. |
| `package` | string | Companion apps | **Required for Install and Uninstall.** Arch/pacman package name, matching `^[a-z0-9][a-z0-9@._+-]{0,63}$`. |
| `vendorIds` | array of strings | Both | Optional hexadecimal USB/Bluetooth vendor IDs, such as `"046d"` for Logitech. Matching ignores case and leading zeros. |

InDrop release archives use this URL format:

```text
https://github.com/JMDCO/indrop/releases/download/<release-tag>/<id>-<version>.tar.gz
```

Third-party authors can host their own archives at any HTTPS URL.

### Install order and verification

1. If the add-on is already installed, Install returns without changing it.
2. If a cached archive exists for that `id` and version, InDrop verifies it and reuses it.
3. Otherwise, if `archiveUrl` is set, InDrop downloads it over HTTPS (30-second timeout, maximum 50 MiB) and verifies its SHA-256 before saving it to the cache.
4. Otherwise, InDrop packs the local `source` directory into the cache and verifies that archive.

A checksum mismatch stops the installation. If an old cached archive no longer matches the catalog, run `indrop addons clear-cache` and install again. Publish changed contents under a new add-on version.

Companion app installation and removal open a terminal for the system package manager. Solaar uses InDrop's existing Solaar installer; other companion apps use Omarchy's package installer when available, with a `pacman` fallback.

## Add-on package and `addon.json`

```text
my-addon/
├── addon.json
├── CardSection.qml      # optional
├── bin/
│   └── my-addon         # optional Python backend
└── README.md
```

Put `addon.json` at the root of the `tar.gz`. InDrop also accepts a single top-level directory containing `addon.json`. Archives may contain regular files and directories; prefer those over links. Absolute paths, `..` traversal, device files, and links escaping the extraction directory are rejected.

| Manifest field | Type | Requirement and meaning |
|---|---|---|
| `id` | string | **Required.** Same format as the catalog `id`, and must equal the installation directory name. |
| `name`, `version`, `author`, `description`, `url` | string | Optional metadata shown for the installed add-on. Keep these consistent with the catalog. |
| `deviceKinds` | array of strings | Optional. Device kinds whose cards show this add-on. Empty or omitted means every device kind. |
| `cardQml` | string | Optional relative path to the QML card component. |
| `backend` | string | Optional relative path to a Python backend. Required if the add-on uses lifecycle hooks or `addons run`. |
| `statusFile` | string | Optional path **relative to `XDG_STATE_HOME`** (default `~/.local/state`), for example `indrop/autotune-status.json`. It must contain a JSON object. |
| `lifecycle` | object | Optional object with `enable`, `disable`, and `uninstall` keys. Each value is an array of argument strings passed to the backend. |

All manifest paths must be relative and stay inside their base directory.

### Backend and environment

InDrop runs the backend as `python3 <backend> <arguments…>`, without a shell, with a 120-second timeout. It inherits InDrop's environment and sets **`INDROP_BIN`** to the absolute path of InDrop's `bin/indrop`. Use that variable to call `list`, `set`, or `reset`.

Print a JSON object to standard output. Non-JSON output is returned as `{"ok": true, "stdout": "…"}`. A nonzero exit code is an error; InDrop uses the JSON `error` field, stderr, or stdout as the message. Exit nonzero when an operation fails.

If the add-on creates a systemd service, save `INDROP_BIN` into that service's environment, as `trackpad-autotune` does.

InDrop reads `statusFile` directly when listing devices; it does not start the backend just to read status. Write status atomically so the UI never reads a partial file.

### Lifecycle

- **Install:** unpacks the archive and records the add-on as disabled. No lifecycle hook runs.
- **Enable:** marks the add-on enabled and runs `lifecycle.enable`. If the hook fails, the add-on is marked disabled again.
- **Disable:** runs `lifecycle.disable`, then marks the add-on disabled. If the hook fails, the saved state is not changed.
- **Uninstall:** runs `lifecycle.uninstall` whether or not the add-on is enabled, then removes the add-on. If this hook fails, InDrop logs the error and still removes the add-on, so make the hook reliable and idempotent. There is no automatic fallback from `uninstall` to `disable`; define both.

## CLI bridge

Run these through the plugin's `bin/indrop`. Every command prints JSON.

```bash
INDROP=~/.config/omarchy/plugins/jmdco.indrop/bin/indrop

"$INDROP" addons list
"$INDROP" addons install <id>
"$INDROP" addons enable <id>
"$INDROP" addons disable <id>
"$INDROP" addons uninstall <id>
"$INDROP" addons run <id> <arguments…>
"$INDROP" addons open <id>          # companion apps only
"$INDROP" addons clear-cache
```

`addons run` requires at least one argument and does not itself check whether the add-on is enabled. Its result is nested under `result`. `indrop list` also includes the same add-on information in its `addons` field.

## QML card slot

InDrop creates a QML `Loader` in each device card for every enabled InDrop add-on whose manifest `deviceKinds` matches the device, or is empty. Disabling or uninstalling the add-on removes the card section.

Declare all four properties on the root item. InDrop assigns them when the component loads:

```qml
import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BorderSurface {
  id: cardRoot

  property var dev: ({})
  property var addon: ({})
  property var addonStatus: ({})
  property var runAction: null

  width: parent ? parent.width : 0
  implicitHeight: content.implicitHeight + 20
  radius: Style.cornerRadius
  color: Util.alpha(Commons.Color.foreground, 0.04)
  borderSpec: Border.flat(Util.alpha(Commons.Color.foreground, 0.14), 1)

  Column {
    id: content
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: parent.top
    anchors.margins: 10
    Text {
      width: parent.width
      textFormat: Text.PlainText
      text: cardRoot.addon.name || ""
      color: Commons.Color.popups.text
      font.family: Style.font.family
      font.pixelSize: Style.font.body
    }
  }
}
```

| Property | Value supplied by InDrop |
|---|---|
| `dev` | The current device object from `indrop list`, including `id`, `name`, `kind`, `vendor`, `settings`, `values`, and `defaults`. |
| `addon` | The installed add-on object: `id`, `type`, `name`, `version`, `author`, `description`, `url`, `deviceKinds`, `enabled`, `recommended`, `cardQmlPath`, `backendPath`, and `status`. |
| `addonStatus` | The JSON object read from `statusFile`, or `{}` if unavailable. |
| `runAction` | A function taking an array of arguments. `runAction(["status"])` queues `indrop addons run <id> status`. It is asynchronous and does not return the backend result; expose results through `statusFile`. |

InDrop passes no theme object and connects no custom signals from the card. Set the root item's `width` and `implicitHeight` yourself, and use Omarchy's theme tokens directly: `Commons.Color.foreground`, `Commons.Color.background`, `Commons.Color.accent`, `Commons.Color.popups.text`, `Style.font.*`, `Style.space()`, and `Style.cornerRadius`.

Local components declared inside InDrop's `BarWidget.qml`, such as its `Label` and `ClampedToolTip`, are not available to add-on files. Define your own or import public Omarchy components.

## Packaging and local testing

Build a deterministic archive from Git-tracked files. The repository script writes files at the archive root, sorts them, and normalizes timestamps and ownership. Track new add-on files with `git add` before building:

```bash
mkdir -p /tmp/indrop-addon-build
python3 scripts/build-addon.py addons/trackpad-autotune /tmp/indrop-addon-build/trackpad-autotune-0.1.0.tar.gz
sha256sum /tmp/indrop-addon-build/trackpad-autotune-0.1.0.tar.gz
```

Put the resulting hash in the catalog's `sha256`. Use the same byte-for-byte archive for publishing.

To test without downloading, copy the archive into a separate cache directory. The commands below isolate InDrop's add-on files, but **backend hooks still run as your user** and can affect real systemd services or devices. Use a test add-on, or mock its hooks, if you do not want to change your desktop.

```bash
INDROP="$PWD/bin/indrop"
TEST_HOME=$(mktemp -d /tmp/indrop-addon-test.XXXXXX)
export XDG_DATA_HOME="$TEST_HOME/data"
export XDG_CONFIG_HOME="$TEST_HOME/config"
export XDG_STATE_HOME="$TEST_HOME/state"
export XDG_CACHE_HOME="$TEST_HOME/cache"

mkdir -p "$XDG_CACHE_HOME/indrop/addons"
cp /tmp/indrop-addon-build/trackpad-autotune-0.1.0.tar.gz "$XDG_CACHE_HOME/indrop/addons/"

"$INDROP" addons list
"$INDROP" addons install trackpad-autotune    # fromCache: true; installed disabled
"$INDROP" addons enable trackpad-autotune
"$INDROP" addons disable trackpad-autotune
"$INDROP" addons uninstall trackpad-autotune  # cached archive remains
"$INDROP" addons install trackpad-autotune    # reinstalls from cache
"$INDROP" addons clear-cache                 # installed add-on remains
"$INDROP" addons uninstall trackpad-autotune
```

Run that sequence in a separate shell so the exported variables do not affect your normal session. For local development before publishing an archive, omit `archiveUrl` and `sha256` and set `source` to the add-on's directory inside the plugin.

To see the card in the live UI, install and enable the add-on in your normal InDrop installation, then reopen the panel. Restart the shell with `omarchy-restart-shell` if QML changes do not appear.

Run the repository checks from the repository root:

```bash
python3 -m py_compile bin/indrop
luac -p hypr/indrop.lua
/usr/lib/qt6/bin/qmllint BarWidget.qml addons/trackpad-autotune/CardSection.qml
python3 -m unittest discover -s tests -v
```

## Safety and privacy

- Add-ons are **not sandboxed**. Backends run with the user's permissions, and QML cards run inside the Omarchy shell. Install only add-ons you trust. A SHA-256 checksum verifies that the download matches the catalog; it does not by itself prove the code is safe.
- Keep add-ons opt-in. Clearly disclose any background service, device access, or network use before enabling it.
- Request privileged changes, such as udev rules, only after an explicit user action, and grant the narrowest access needed.
- Collect the minimum data required, keep it local by default, and never read keyboards or unrelated input devices.
- On disable and uninstall, stop and remove background services and other files created outside the add-on directory. Document any data or permissions intentionally retained, and provide a way to remove them. For example, Adaptive Trackpad Tuning retains its local history and touchpad permission for reinstalling, and offers **Revoke access**.
- Use `Path.home()`, XDG environment variables, and paths relative to the add-on itself. Do not hardcode user names or home directories.
- Never commit secrets, tokens, passwords, or personal data.
- Pass device names and other untrusted values as argument lists, not through a shell.

## Submitting a pull request

1. Fork [JMDCO/indrop](https://github.com/JMDCO/indrop) and create a branch.
2. For an InDrop add-on, add its source under `addons/<id>/` or host it in your own repository, publish a release archive, and add a catalog entry with `archiveUrl` and `sha256`. For a companion app, add a `"type": "companion"` catalog entry with `binary`, `package`, and `vendorIds`.
3. Include a README describing what the add-on does, its permissions, and what uninstalling removes. Add or update tests.
4. Run the checks above and test the lifecycle in InDrop.
5. Open a pull request against the `main` branch of `JMDCO/indrop`. Describe the change, list any permissions or background services, and include screenshots for UI changes.

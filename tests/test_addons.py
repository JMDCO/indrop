#!/usr/bin/env python3
"""Tests for InDrop's optional Add-on system and trackpad-autotune add-on."""
import importlib.machinery
import importlib.util
import json
import os
import re
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
INDROP_BIN = os.path.join(REPO_ROOT, "bin", "indrop")
QML_WIDGET = os.path.join(REPO_ROOT, "BarWidget.qml")
I18N_EN = os.path.join(REPO_ROOT, "i18n", "en.json")
CATALOG_PATH = os.path.join(REPO_ROOT, "addons", "catalog.json")
AUTOTUNE_DIR = os.path.join(REPO_ROOT, "addons", "trackpad-autotune")
AUTOTUNE_BIN = os.path.join(AUTOTUNE_DIR, "bin", "indrop-autotune")
AUTOTUNE_QML = os.path.join(AUTOTUNE_DIR, "CardSection.qml")


def load_indrop(env_overrides=None):
    loader = importlib.machinery.SourceFileLoader("indrop_addons_mod", INDROP_BIN)
    spec = importlib.util.spec_from_loader("indrop_addons_mod", loader)
    mod = importlib.util.module_from_spec(spec)
    with mock.patch.dict(os.environ, env_overrides or {}, clear=False):
        loader.exec_module(mod)
    return mod


class TestAddonsSystem(unittest.TestCase):
    def _make_mock_addon(self, root, addon_id="demo-addon"):
        src = Path(root) / "addons" / addon_id
        (src / "bin").mkdir(parents=True, exist_ok=True)
        backend = src / "bin" / "demo-backend"
        backend.write_text(
            "#!/usr/bin/env python3\n"
            "import json, os, sys\n"
            "state_dir = os.path.join(os.environ['XDG_STATE_HOME'], 'indrop')\n"
            "os.makedirs(state_dir, exist_ok=True)\n"
            "log_file = os.path.join(state_dir, 'demo-calls.log')\n"
            "with open(log_file, 'a', encoding='utf-8') as f:\n"
            "    f.write(' '.join(sys.argv[1:]) + '|' + os.environ.get('INDROP_BIN', '') + '\\n')\n"
            "status_file = os.path.join(state_dir, 'demo-status.json')\n"
            "with open(status_file, 'w', encoding='utf-8') as f:\n"
            "    json.dump({'lastCmd': sys.argv[1:], 'ready': True}, f)\n"
            "print(json.dumps({'ok': True, 'args': sys.argv[1:]}))\n",
            encoding="utf-8",
        )
        backend.chmod(0o755)
        (src / "CardSection.qml").write_text("import QtQuick\nItem {}\n", encoding="utf-8")
        manifest = {
            "id": addon_id,
            "name": "Demo Add-on",
            "version": "1.0.0",
            "author": "tester",
            "description": "A mock add-on for unit tests.",
            "url": "https://github.com/JMDCO/indrop",
            "deviceKinds": ["touchpad", "mouse"],
            "cardQml": "CardSection.qml",
            "backend": "bin/demo-backend",
            "statusFile": "indrop/demo-status.json",
            "lifecycle": {
                "enable": ["enable"],
                "disable": ["disable"],
                "uninstall": ["disable"],
            },
        }
        (src / "addon.json").write_text(json.dumps(manifest), encoding="utf-8")
        catalog = {
            "addons": [
                {
                    "id": addon_id,
                    "name": "Demo Add-on",
                    "version": "1.0.0",
                    "author": "tester",
                    "description": "A mock add-on for unit tests.",
                    "url": "https://github.com/JMDCO/indrop",
                    "deviceKinds": ["touchpad", "mouse"],
                    "source": f"addons/{addon_id}",
                }
            ]
        }
        (Path(root) / "addons" / "catalog.json").write_text(json.dumps(catalog), encoding="utf-8")

    def test_catalog_loads_and_excludes_installed(self):
        with tempfile.TemporaryDirectory() as td:
            env = {
                "XDG_DATA_HOME": os.path.join(td, "data"),
                "XDG_CONFIG_HOME": os.path.join(td, "config"),
                "XDG_STATE_HOME": os.path.join(td, "state"),
            }
            mod = load_indrop(env)
            payload = mod.build_addons_payload()
            self.assertEqual(payload["installed"], [])
            avail_ids = [a["id"] for a in payload["available"]]
            self.assertIn("trackpad-autotune", avail_ids)

            res = mod.cmd_addons_install("trackpad-autotune")
            self.assertTrue(res["ok"])
            inst_ids = [a["id"] for a in res["addons"]["installed"]]
            avail_ids = [a["id"] for a in res["addons"]["available"]]
            self.assertEqual(inst_ids, ["trackpad-autotune"])
            self.assertNotIn("trackpad-autotune", avail_ids)
            inst = res["addons"]["installed"][0]
            self.assertFalse(inst["enabled"])
            self.assertTrue(os.path.isfile(inst["cardQmlPath"]))
            self.assertTrue(os.path.isfile(inst["backendPath"]))
            mode = stat.S_IMODE(os.stat(inst["backendPath"]).st_mode)
            self.assertTrue(mode & stat.S_IXUSR)

            with mock.patch.object(mod, "_run_addon_backend", return_value={"ok": True}):
                res_un = mod.cmd_addons_uninstall("trackpad-autotune")
            self.assertTrue(res_un["ok"])
            self.assertEqual(res_un["addons"]["installed"], [])
            self.assertIn("trackpad-autotune", [a["id"] for a in res_un["addons"]["available"]])

    def test_full_lifecycle_and_zero_subprocess_cached_status(self):
        with tempfile.TemporaryDirectory() as td:
            fake_plugin = os.path.join(td, "plugin")
            self._make_mock_addon(fake_plugin, "demo-addon")
            env = {
                "XDG_DATA_HOME": os.path.join(td, "data"),
                "XDG_CONFIG_HOME": os.path.join(td, "config"),
                "XDG_STATE_HOME": os.path.join(td, "state"),
            }
            mod = load_indrop(env)
            mod.PLUGIN_DIR = fake_plugin
            mod.ADDONS_CATALOG = os.path.join(fake_plugin, "addons", "catalog.json")

            with mock.patch.dict(os.environ, env, clear=False):
                # Install (disabled by default)
                r_inst = mod.cmd_addons_install("demo-addon")
                self.assertTrue(r_inst["ok"])
                self.assertFalse(r_inst["addons"]["installed"][0]["enabled"])

                # Enable runs lifecycle.enable and passes INDROP_BIN
                r_en = mod.cmd_addons_enable("demo-addon")
                self.assertTrue(r_en["ok"])
                self.assertTrue(r_en["enabled"])
                self.assertTrue(r_en["addons"]["installed"][0]["enabled"])
                self.assertEqual(r_en["addons"]["installed"][0]["status"]["lastCmd"], ["enable"])

                # Run custom command
                r_run = mod.cmd_addons_run("demo-addon", ["ping", "42"])
                self.assertTrue(r_run["ok"])
                self.assertEqual(r_run["result"]["args"], ["ping", "42"])

                # Reading installed add-ons / cached status spawns ZERO subprocesses
                with mock.patch.object(mod.subprocess, "run", side_effect=AssertionError("must not spawn")):
                    payload = mod.build_addons_payload()
                self.assertEqual(payload["installed"][0]["status"]["lastCmd"], ["ping", "42"])

                # Disable runs lifecycle.disable
                r_dis = mod.cmd_addons_disable("demo-addon")
                self.assertTrue(r_dis["ok"])
                self.assertFalse(r_dis["enabled"])
                self.assertFalse(r_dis["addons"]["installed"][0]["enabled"])

                # Uninstall runs lifecycle.uninstall and removes addon dir (leaves state intact)
                r_un = mod.cmd_addons_uninstall("demo-addon")
                self.assertTrue(r_un["ok"])
                self.assertEqual(r_un["addons"]["installed"], [])
                self.assertFalse(os.path.exists(os.path.join(env["XDG_DATA_HOME"], "indrop", "addons", "demo-addon")))

                # Verify INDROP_BIN was passed to backend calls
                calls = Path(env["XDG_STATE_HOME"], "indrop", "demo-calls.log").read_text(encoding="utf-8").splitlines()
                self.assertEqual(len(calls), 4)  # enable, ping 42, disable, uninstall->disable
                for line in calls:
                    self.assertTrue(line.endswith(os.path.realpath(INDROP_BIN)), line)

    def test_path_traversal_and_bad_ids_rejected(self):
        with tempfile.TemporaryDirectory() as td:
            env = {
                "XDG_DATA_HOME": os.path.join(td, "data"),
                "XDG_CONFIG_HOME": os.path.join(td, "config"),
                "XDG_STATE_HOME": os.path.join(td, "state"),
            }
            mod = load_indrop(env)
            for bad in ("", "..", "../etc", "a/b", "Trackpad", "-leading", ".hidden", "a" * 65, "bad id"):
                with self.assertRaises(ValueError, msg=f"should reject {bad!r}"):
                    mod.validate_addon_id(bad)
            for bad_rel in ("", "/etc/passwd", "../secret", "a/../b", "foo\x00bar"):
                with self.assertRaises(ValueError, msg=f"should reject {bad_rel!r}"):
                    mod.safe_relpath(td, bad_rel)

    def test_trackpad_autotune_manifest_indrop_bin_and_qml(self):
        with open(os.path.join(AUTOTUNE_DIR, "addon.json"), encoding="utf-8") as f:
            manifest = json.load(f)
        self.assertEqual(manifest["id"], "trackpad-autotune")
        self.assertEqual(manifest["deviceKinds"], ["touchpad"])
        self.assertEqual(manifest["cardQml"], "CardSection.qml")
        self.assertEqual(manifest["backend"], "bin/indrop-autotune")

        # Verify INDROP_BIN env var is honored and written into systemd unit text
        loader = importlib.machinery.SourceFileLoader("autotune_addon_mod", AUTOTUNE_BIN)
        spec = importlib.util.spec_from_loader("autotune_addon_mod", loader)
        at_mod = importlib.util.module_from_spec(spec)
        with mock.patch.dict(os.environ, {"INDROP_BIN": "/custom/path/to/bin/indrop"}, clear=False):
            loader.exec_module(at_mod)
        self.assertEqual(str(at_mod.INDROP_BIN), "/custom/path/to/bin/indrop")
        unit = at_mod.unit_text(Path("/tmp/fake/bin/indrop-autotune"))
        self.assertIn('Environment="INDROP_BIN=/custom/path/to/bin/indrop"', unit)

        # CardSection.qml must have zero relative imports and include Revoke access
        qml = Path(AUTOTUNE_QML).read_text(encoding="utf-8")
        self.assertNotRegex(qml, r'import\s+"\.\.?/')
        self.assertIn("Revoke access", qml)
        self.assertIn("Grant touchpad access", qml)
        self.assertIn("Auto-update settings", qml)
        self.assertIn("component Label:", qml)

    def test_barwidget_addons_i18n_keys_present(self):
        qml = Path(QML_WIDGET).read_text(encoding="utf-8")
        i18n = json.loads(Path(I18N_EN).read_text(encoding="utf-8"))
        keys = set(re.findall(r'strings\.t\(\s*"(addons\.[^"]+)"', qml))
        self.assertGreaterEqual(len(keys), 8)
        for key in keys:
            self.assertIn(key, i18n, f"missing i18n key: {key}")

    def test_cli_addons_list_and_invalid_id_returns_json_error(self):
        with tempfile.TemporaryDirectory() as td:
            env = dict(
                os.environ,
                XDG_DATA_HOME=os.path.join(td, "data"),
                XDG_CONFIG_HOME=os.path.join(td, "config"),
                XDG_STATE_HOME=os.path.join(td, "state"),
            )
            p = subprocess.run([INDROP_BIN, "addons", "list"], env=env, capture_output=True, text=True)
            self.assertEqual(p.returncode, 0)
            data = json.loads(p.stdout)
            self.assertTrue(data["ok"])
            self.assertEqual(data["addons"]["installed"], [])
            self.assertIn("trackpad-autotune", [a["id"] for a in data["addons"]["available"]])

            p_bad = subprocess.run([INDROP_BIN, "addons", "install", "../evil"], env=env, capture_output=True, text=True)
            self.assertNotEqual(p_bad.returncode, 0)
            err = json.loads(p_bad.stdout)
            self.assertFalse(err["ok"])


if __name__ == "__main__":
    unittest.main()

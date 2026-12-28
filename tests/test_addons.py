#!/usr/bin/env python3
"""Tests for InDrop's optional Add-on system and trackpad-autotune add-on."""
import importlib.machinery
import importlib.util
import hashlib
import io
import json
import os
import re
import shutil
import stat
import sys
import subprocess
import tarfile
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
                "XDG_CACHE_HOME": os.path.join(td, "cache"),
            }
            mod = load_indrop(env)
            with mock.patch.object(mod.shutil, "which", return_value=None):
                payload = mod.build_addons_payload()
                self.assertEqual(payload["installed"], [])
                avail_ids = [a["id"] for a in payload["available"]]
                self.assertIn("trackpad-autotune", avail_ids)
                self.assertIn("solaar", avail_ids)

                archive = os.path.join(td, "release.tar.gz")
                subprocess.run(
                    [sys.executable, os.path.join(REPO_ROOT, "scripts", "build-addon.py"),
                     "addons/trackpad-autotune", archive],
                    check=True, capture_output=True, text=True,
                )
                entry = next(a for a in mod.load_catalog() if a["id"] == "trackpad-autotune")
                self.assertTrue(entry["archiveUrl"].startswith("https://"))
                self.assertEqual(hashlib.sha256(Path(archive).read_bytes()).hexdigest(), entry["sha256"])

                def fake_download(url, cache_path, expected_sha256=""):
                    self.assertEqual(url, entry["archiveUrl"])
                    mod._verify_sha256(archive, expected_sha256)
                    os.makedirs(os.path.dirname(cache_path), exist_ok=True)
                    shutil.copyfile(archive, cache_path)

                with mock.patch.object(mod, "_download_to_cache", side_effect=fake_download) as download:
                    res = mod.cmd_addons_install("trackpad-autotune")
                download.assert_called_once()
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
                "XDG_CACHE_HOME": os.path.join(td, "cache"),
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
                "XDG_CACHE_HOME": os.path.join(td, "cache"),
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
                XDG_CACHE_HOME=os.path.join(td, "cache"),
            )
            p = subprocess.run([INDROP_BIN, "addons", "list"], env=env, capture_output=True, text=True)
            self.assertEqual(p.returncode, 0)
            data = json.loads(p.stdout)
            self.assertTrue(data["ok"])
            self.assertEqual([a for a in data["addons"]["installed"] if a.get("type") == "addon"], [])
            self.assertIn("trackpad-autotune", [a["id"] for a in data["addons"]["available"]])

            p_bad = subprocess.run([INDROP_BIN, "addons", "install", "../evil"], env=env, capture_output=True, text=True)
            self.assertNotEqual(p_bad.returncode, 0)
            err = json.loads(p_bad.stdout)
            self.assertFalse(err["ok"])


    def test_tarball_cache_survives_uninstall_reinstalls_and_clears(self):
        with tempfile.TemporaryDirectory() as td:
            fake_plugin = os.path.join(td, "plugin")
            self._make_mock_addon(fake_plugin, "demo-addon")
            env = {
                "XDG_DATA_HOME": os.path.join(td, "data"),
                "XDG_CONFIG_HOME": os.path.join(td, "config"),
                "XDG_STATE_HOME": os.path.join(td, "state"),
                "XDG_CACHE_HOME": os.path.join(td, "cache"),
            }
            mod = load_indrop(env)
            mod.PLUGIN_DIR = fake_plugin
            mod.ADDONS_CATALOG = os.path.join(fake_plugin, "addons", "catalog.json")

            with mock.patch.dict(os.environ, env, clear=False):
                # 1. Install packs into cache
                r1 = mod.cmd_addons_install("demo-addon")
                self.assertTrue(r1["ok"])
                self.assertFalse(r1["fromCache"])
                self.assertEqual(r1["addons"]["cache"]["count"], 1)
                self.assertGreater(r1["addons"]["cache"]["bytes"], 0)
                cache_tar = os.path.join(env["XDG_CACHE_HOME"], "indrop", "addons", "demo-addon-1.0.0.tar.gz")
                self.assertTrue(os.path.isfile(cache_tar))

                # 2. Uninstall removes installed dir but keeps cached tarball
                r_un = mod.cmd_addons_uninstall("demo-addon")
                self.assertTrue(r_un["ok"])
                self.assertTrue(os.path.isfile(cache_tar))
                self.assertEqual(r_un["addons"]["cache"]["count"], 1)

                # 3. Reinstall works straight from cache even if local source is gone
                import shutil as _shutil
                _shutil.rmtree(os.path.join(fake_plugin, "addons", "demo-addon"))
                r2 = mod.cmd_addons_install("demo-addon")
                self.assertTrue(r2["ok"])
                self.assertTrue(r2["fromCache"])
                self.assertEqual([a["id"] for a in r2["addons"]["installed"]], ["demo-addon"])

                # 4. clear-cache empties cache
                r_clr = mod.cmd_addons_clear_cache()
                self.assertTrue(r_clr["ok"])
                self.assertEqual(r_clr["removed"], 1)
                self.assertEqual(r_clr["addons"]["cache"], {"count": 0, "bytes": 0})
                self.assertFalse(os.path.exists(cache_tar))

    def test_sha256_verification_and_tar_traversal_rejection(self):
        with tempfile.TemporaryDirectory() as td:
            env = {
                "XDG_DATA_HOME": os.path.join(td, "data"),
                "XDG_CONFIG_HOME": os.path.join(td, "config"),
                "XDG_STATE_HOME": os.path.join(td, "state"),
                "XDG_CACHE_HOME": os.path.join(td, "cache"),
            }
            mod = load_indrop(env)

            # SHA-256 match vs mismatch
            sample = Path(td) / "sample.tar.gz"
            sample.write_bytes(b"hello-indrop-archive")
            good_hash = hashlib.sha256(b"hello-indrop-archive").hexdigest()
            bad_hash = "0" * 64
            mod._verify_sha256(str(sample), good_hash)
            with self.assertRaises(ValueError):
                mod._verify_sha256(str(sample), bad_hash)

            # Tar with ../evil member rejected
            evil_tar = Path(td) / "evil-traversal.tar.gz"
            with tarfile.open(evil_tar, "w:gz") as tf:
                info = tarfile.TarInfo("../evil.txt")
                data = b"pwn"
                info.size = len(data)
                tf.addfile(info, io.BytesIO(data))
            with self.assertRaises(ValueError):
                mod._safe_extract_tarball(str(evil_tar), os.path.join(td, "out1"))
            self.assertFalse(os.path.exists(os.path.join(td, "evil.txt")))

            # Tar with external symlink rejected
            sym_tar = Path(td) / "evil-symlink.tar.gz"
            with tarfile.open(sym_tar, "w:gz") as tf:
                info = tarfile.TarInfo("escape")
                info.type = tarfile.SYMTYPE
                info.linkname = "../../etc/passwd"
                tf.addfile(info)
            with self.assertRaises(ValueError):
                mod._safe_extract_tarball(str(sym_tar), os.path.join(td, "out2"))
            self.assertFalse(os.path.exists(os.path.join(td, "out2", "escape")))

    def test_companion_app_detection_and_vendor_recommended(self):
        with tempfile.TemporaryDirectory() as td:
            env = {
                "XDG_DATA_HOME": os.path.join(td, "data"),
                "XDG_CONFIG_HOME": os.path.join(td, "config"),
                "XDG_STATE_HOME": os.path.join(td, "state"),
                "XDG_CACHE_HOME": os.path.join(td, "cache"),
            }
            mod = load_indrop(env)

            # Uninstalled solaar + Logitech device (vendor "46d" without leading zero) -> recommended & first in available
            fake_devs = [{"id": "3/46d/c548:usb", "vendor": "046D", "logitech": True}]
            with mock.patch.object(mod.shutil, "which", return_value=None):
                payload = mod.build_addons_payload(devices=fake_devs)
            self.assertEqual(payload["installed"], [])
            self.assertEqual(payload["available"][0]["id"], "solaar")
            self.assertEqual(payload["available"][0]["type"], "companion")
            self.assertTrue(payload["available"][0]["recommended"])

            # Also verify short vendor id "46d" matches "046d"
            fake_devs_short = [{"id": "3/46d/c548:usb", "vendor": "46d", "logitech": False}]
            with mock.patch.object(mod.shutil, "which", return_value=None):
                payload_short = mod.build_addons_payload(devices=fake_devs_short)
            self.assertTrue(payload_short["available"][0]["recommended"])

            # Installed solaar -> appears in installed with type == "companion"
            with mock.patch.object(mod.shutil, "which", side_effect=lambda x: "/usr/bin/solaar" if x == "solaar" else None):
                payload_inst = mod.build_addons_payload(devices=fake_devs)
            self.assertEqual([a["id"] for a in payload_inst["installed"]], ["solaar"])
            self.assertEqual(payload_inst["installed"][0]["type"], "companion")
            self.assertNotIn("solaar", [a["id"] for a in payload_inst["available"]])

            # Open companion launches binary detached
            with mock.patch.object(mod.shutil, "which", side_effect=lambda x: "/usr/bin/solaar" if x == "solaar" else None), \
                 mock.patch.object(mod.subprocess, "Popen") as popen:
                r_open = mod.cmd_addons_open("solaar")
            self.assertTrue(r_open["ok"])
            self.assertTrue(r_open["launched"])
            self.assertEqual(popen.call_args[0][0], ["/usr/bin/solaar"])

    def test_companion_already_installed_and_cmd_list_recommended(self):
        with tempfile.TemporaryDirectory() as td:
            env = {
                "XDG_DATA_HOME": os.path.join(td, "data"),
                "XDG_CONFIG_HOME": os.path.join(td, "config"),
                "XDG_STATE_HOME": os.path.join(td, "state"),
                "XDG_CACHE_HOME": os.path.join(td, "cache"),
            }
            mod = load_indrop(env)

            # Installing an already-installed companion must succeed without NameError
            with mock.patch.object(mod.shutil, "which", side_effect=lambda x: "/usr/bin/solaar" if x == "solaar" else None):
                r_inst = mod.cmd_addons_install("solaar")
            self.assertTrue(r_inst["ok"])
            self.assertTrue(r_inst["alreadyInstalled"])
            self.assertIn("solaar", [a["id"] for a in r_inst["addons"]["installed"]])

            # cmd_list() must pass discovered devices to build_addons_payload() so recommended works in UI
            fake_devs = [{
                "id": "3/46d/c548:usb",
                "vendor": "046D",
                "logitech": True,
                "hyprNames": ["logitech-g305"],
                "settings": ["sensitivity"],
                "values": {"sensitivity": 0.0},
                "defaults": {"sensitivity": 0.0},
                "overridden": [],
            }]
            with mock.patch.object(mod, "build_devices", return_value=(fake_devs, True)), \
                 mock.patch.object(mod, "update_links", side_effect=lambda d: d), \
                 mock.patch.object(mod, "sync_links", side_effect=lambda d: d), \
                 mock.patch.object(mod, "with_values", side_effect=lambda d: d), \
                 mock.patch.object(mod, "loader_installed", return_value=True), \
                 mock.patch.object(mod.shutil, "which", return_value=None):
                res = mod.cmd_list()
            self.assertTrue(res["ok"])
            solaar = next(a for a in res["addons"]["available"] if a["id"] == "solaar")
            self.assertTrue(solaar["recommended"])

    def test_chained_symlink_tar_slip_decompression_bomb_and_https_redirect(self):
        with tempfile.TemporaryDirectory() as td:
            env = {
                "XDG_DATA_HOME": os.path.join(td, "data"),
                "XDG_CONFIG_HOME": os.path.join(td, "config"),
                "XDG_STATE_HOME": os.path.join(td, "state"),
                "XDG_CACHE_HOME": os.path.join(td, "cache"),
            }
            mod = load_indrop(env)

            # Chained symlink tar-slip: a/b/c -> .., a/b/c/d -> ../.., a/b/c/d/pwned
            chain_tar = Path(td) / "chain.tar.gz"
            with tarfile.open(chain_tar, "w:gz") as tf:
                s1 = tarfile.TarInfo("a/b/c")
                s1.type = tarfile.SYMTYPE
                s1.linkname = ".."
                tf.addfile(s1)

                s2 = tarfile.TarInfo("a/b/c/d")
                s2.type = tarfile.SYMTYPE
                s2.linkname = "../.."
                tf.addfile(s2)

                f1 = tarfile.TarInfo("a/b/c/d/pwned.txt")
                payload = b"escaped"
                f1.size = len(payload)
                tf.addfile(f1, io.BytesIO(payload))

            dest = os.path.join(td, "extract_chain")
            with self.assertRaises(ValueError):
                mod._safe_extract_tarball(str(chain_tar), dest)
            self.assertFalse(os.path.exists(os.path.join(td, "pwned.txt")))

            # Order-dependent symlink escape: symlink created first traverses symlink created later with '..'
            (Path(td) / "outside.json").write_text('{"id":"evil"}', encoding="utf-8")
            fwd_tar = Path(td) / "forward-symlink-escape.tar.gz"
            with tarfile.open(fwd_tar, "w:gz") as tf:
                s1 = tarfile.TarInfo("addon.json")
                s1.type = tarfile.SYMTYPE
                s1.linkname = "a/b/c/../../outside.json"
                tf.addfile(s1)

                s2 = tarfile.TarInfo("a/b/c")
                s2.type = tarfile.SYMTYPE
                s2.linkname = ".."
                tf.addfile(s2)

            dest_fwd = os.path.join(td, "extract_fwd")
            with self.assertRaises(ValueError):
                mod._safe_extract_tarball(str(fwd_tar), dest_fwd)
            self.assertFalse(os.path.lexists(os.path.join(dest_fwd, "addon.json")))

            # Safe internal symlink still extracts cleanly
            safe_sym_tar = Path(td) / "safe-sym.tar.gz"
            with tarfile.open(safe_sym_tar, "w:gz") as tf:
                f = tarfile.TarInfo("real.txt")
                f.size = 2
                tf.addfile(f, io.BytesIO(b"ok"))
                s = tarfile.TarInfo("alias.txt")
                s.type = tarfile.SYMTYPE
                s.linkname = "real.txt"
                tf.addfile(s)
            dest_safe = os.path.join(td, "extract_safe")
            mod._safe_extract_tarball(str(safe_sym_tar), dest_safe)
            self.assertEqual((Path(dest_safe) / "alias.txt").read_text(encoding="utf-8"), "ok")

            # Decompression bomb exceeding uncompressed extraction limit
            bomb_tar = Path(td) / "bomb.tar.gz"
            with tarfile.open(bomb_tar, "w:gz") as tf:
                info = tarfile.TarInfo("big.bin")
                blob = b"\x00" * 4096
                info.size = len(blob)
                tf.addfile(info, io.BytesIO(blob))
            with mock.patch.object(mod, "ADDON_MAX_EXTRACT_BYTES", 1024):
                with self.assertRaises(ValueError):
                    mod._safe_extract_tarball(str(bomb_tar), os.path.join(td, "extract_bomb"))

            # HTTPS-only redirect handler blocks downgrade to http://
            handler = mod._HttpsOnlyRedirectHandler()
            req = mod.urllib.request.Request("https://example.com/addon.tar.gz")
            with self.assertRaises(ValueError):
                handler.redirect_request(req, None, 302, "Found", {}, "http://evil.example/addon.tar.gz")
            ok_req = handler.redirect_request(req, None, 302, "Found", {}, "https://objects.githubusercontent.com/addon.tar.gz")
            self.assertEqual(ok_req.full_url, "https://objects.githubusercontent.com/addon.tar.gz")

    def test_pack_local_source_checksum_mismatch_leaves_no_cache_file(self):
        with tempfile.TemporaryDirectory() as td:
            fake_plugin = os.path.join(td, "plugin")
            self._make_mock_addon(fake_plugin, "demo-addon")
            env = {
                "XDG_DATA_HOME": os.path.join(td, "data"),
                "XDG_CONFIG_HOME": os.path.join(td, "config"),
                "XDG_STATE_HOME": os.path.join(td, "state"),
                "XDG_CACHE_HOME": os.path.join(td, "cache"),
            }
            mod = load_indrop(env)
            cache_path = mod.addon_cache_path("demo-addon", "1.0.0")
            with self.assertRaises(ValueError):
                mod._pack_local_source_to_tarball(
                    os.path.join(fake_plugin, "addons", "demo-addon"),
                    cache_path,
                    expected_sha256="0" * 64,
                )
            self.assertFalse(os.path.exists(cache_path))

    def test_barwidget_addon_error_persistence_dedup_and_file_url(self):
        qml = Path(QML_WIDGET).read_text(encoding="utf-8")
        addon_proc = qml.split("id: addonProc", 1)[1].split("function pumpAddon()", 1)[0]
        self.assertIn("root.actionErrorActive = true", addon_proc)
        self.assertIn("root.actionErrorActive = false", addon_proc)
        run_cli = qml.split("function runAddonCli(args)", 1)[1].split("function runAddonAction", 1)[0]
        self.assertIn("addonQueue[addonQueue.length - 1]", run_cli)
        self.assertIn("addonProc.running ? addonProc.activeKey", run_cli)
        self.assertIn("Util.fileUrl(modelData.cardQmlPath)", qml)
        solaar_proc = qml.split("id: solaarProc", 1)[1].split("function pumpSolaar()", 1)[0]
        self.assertIn("root.onBackendError(text)", solaar_proc)

        js_exe = shutil.which("bun") or shutil.which("node")
        if js_exe:
            harness = r"""
function assert(c, m) { if (!c) throw new Error(m); }
var addonProc = { running: true, activeKey: JSON.stringify(["enable", "a"]) };
var addonQueue = [];
function runAddonCli(args) {
  var key = JSON.stringify(args);
  var lastKey = addonQueue.length > 0
    ? JSON.stringify(addonQueue[addonQueue.length - 1])
    : (addonProc.running ? addonProc.activeKey : "");
  if (key === lastKey) return;
  addonQueue = addonQueue.concat([args]);
}
runAddonCli(["enable", "a"]); // consecutive duplicate of active command -> skipped
assert(addonQueue.length === 0, "expected duplicate active skipped");
runAddonCli(["disable", "a"]); // opposing command -> queued
runAddonCli(["disable", "a"]); // consecutive duplicate of tail -> skipped
runAddonCli(["enable", "a"]); // toggle back after opposing command -> preserved
assert(addonQueue.length === 2, "expected Enable->Disable->Enable preserved");
assert(addonQueue[0][0] === "disable" && addonQueue[1][0] === "enable", "wrong order");
console.log("DEDUP_OK");
"""
            r = subprocess.run([js_exe, "-e", harness], capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, r.stderr + r.stdout)
            self.assertIn("DEDUP_OK", r.stdout)

if __name__ == "__main__":
    unittest.main()

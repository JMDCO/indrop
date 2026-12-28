#!/usr/bin/env python3
"""Tests for non-persisting multi-device reset, Solaar timeout backoff, -0.0 coercion, and report details."""
import importlib.machinery
import importlib.util
import json
import os
import subprocess
import tempfile
import unittest
from unittest import mock

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
INDROP_BIN = os.path.join(REPO_ROOT, "bin", "indrop")


def load_indrop():
    loader = importlib.machinery.SourceFileLoader("indrop_reset_report_mod", INDROP_BIN)
    spec = importlib.util.spec_from_loader("indrop_reset_report_mod", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


class TestResetSolaarAndReport(unittest.TestCase):
    def test_full_reset_reapplies_other_active_devices_when_not_persisting(self):
        mod = load_indrop()
        with tempfile.TemporaryDirectory() as td:
            mod.HYPR_DIR = td
            mod.DATA_FILE = os.path.join(td, "indrop.devices")
            mod.HYPRLAND_LUA = os.path.join(td, "hyprland.lua")
            mod.LOADER_DEST = os.path.join(td, "indrop.lua")
            with open(mod.DATA_FILE, "w", encoding="utf-8") as f:
                f.write(
                    "mouse-a\tsensitivity\t0.5\n"
                    "pad-b\tsensitivity\t-0.2\n"
                    "unplugged-c\tsensitivity\t0.8\n"
                )

            dev_a = {"id": "a", "hyprNames": ["mouse-a"], "linkedNames": [], "settings": ["sensitivity"]}
            reapplied = []
            with mock.patch.object(mod, "find_device", return_value=dev_a), \
                 mock.patch.object(mod, "run", return_value=(0, "", "")), \
                 mock.patch.object(mod, "hypr_devices", return_value={"mice": [{"name": "mouse-a"}, {"name": "pad-b"}]}), \
                 mock.patch.object(mod, "apply_live", side_effect=lambda n, k, v: reapplied.append((n, k, v))):
                res = mod.cmd_reset("a")

            self.assertTrue(res["ok"])
            self.assertEqual(reapplied, [("pad-b", "sensitivity", -0.2)])

    def test_solaar_refresh_timeout_writes_backoff_cache_when_missing(self):
        mod = load_indrop()
        with tempfile.TemporaryDirectory() as td:
            mod.CACHE_DIR = td
            mod.SOLAAR_CACHE = os.path.join(td, "solaar.json")
            mod.SOLAAR_LOCK = os.path.join(td, "solaar.lock")

            with mock.patch("subprocess.run", side_effect=subprocess.TimeoutExpired(["solaar", "show"], 25)):
                res = mod.cmd_solaar_refresh()

            self.assertFalse(res["ok"])
            self.assertTrue(os.path.isfile(mod.SOLAAR_CACHE))
            with open(mod.SOLAAR_CACHE, encoding="utf-8") as f:
                self.assertEqual(json.load(f), {})

    def test_coerce_normalizes_negative_zero(self):
        mod = load_indrop()
        v = mod.coerce("sensitivity", "-0.0001")
        self.assertEqual(v, 0.0)
        self.assertEqual(mod.to_text(v), "0.0")

    def test_report_includes_loader_outdated_and_installed_addons(self):
        mod = load_indrop()
        fake_addons = [
            {"id": "trackpad-autotune", "version": "0.1.0", "enabled": True, "cardQmlPath": "/secret/home/path"},
            {"id": "other-addon", "version": "0.2.0", "enabled": False},
        ]
        with mock.patch.object(mod, "build_devices", return_value=([], True)), \
             mock.patch.object(mod, "with_values", side_effect=lambda d: d), \
             mock.patch.object(mod, "loader_installed", return_value=True), \
             mock.patch.object(mod, "loader_outdated", return_value=True), \
             mock.patch.object(mod, "load_installed_addons", return_value=fake_addons), \
             mock.patch.object(mod, "log_tail", return_value=[]):
            info = mod.cmd_report()

        self.assertTrue(info["loaderOutdated"])
        self.assertEqual(
            info["addons"],
            [
                {"id": "trackpad-autotune", "version": "0.1.0", "enabled": True},
                {"id": "other-addon", "version": "0.2.0", "enabled": False},
            ],
        )
        self.assertIn("Saving enabled: yes (loader outdated)", info["systemInfo"])
        self.assertIn("Add-ons: trackpad-autotune 0.1.0 (enabled), other-addon 0.2.0 (disabled)", info["systemInfo"])
        self.assertNotIn("/secret/home/path", info["systemInfo"])


if __name__ == "__main__":
    unittest.main()

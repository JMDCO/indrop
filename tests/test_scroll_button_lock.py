#!/usr/bin/env python3
"""Tests for scroll_button_lock UI exposure and reset behavior."""
import importlib.machinery
import importlib.util
import json
import os
import tempfile
import unittest
from unittest import mock

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
INDROP_BIN = os.path.join(REPO_ROOT, "bin", "indrop")
QML_WIDGET = os.path.join(REPO_ROOT, "BarWidget.qml")
I18N_EN = os.path.join(REPO_ROOT, "i18n", "en.json")


def load_indrop():
    loader = importlib.machinery.SourceFileLoader("indrop_scroll_lock_mod", INDROP_BIN)
    spec = importlib.util.spec_from_loader("indrop_scroll_lock_mod", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


class TestScrollButtonLock(unittest.TestCase):
    def test_qml_and_i18n_expose_scroll_button_lock(self):
        with open(QML_WIDGET, encoding="utf-8") as f:
            qml = f.read()
        with open(I18N_EN, encoding="utf-8") as f:
            i18n = json.load(f)
        self.assertIn("setting.scroll_button_lock", i18n)
        self.assertIn('card.has("scroll_button_lock")', qml)
        self.assertIn('strings.t("setting.scroll_button_lock")', qml)
        self.assertIn('root.setValue(card.dev.id, "scroll_button_lock", !card.v.scroll_button_lock)', qml)
        self.assertIn('root.resetKeys(devId, "scroll_method,scroll_button,scroll_button_lock")', qml)

    def test_backend_sets_and_resets_scroll_button_lock(self):
        mod = load_indrop()
        with tempfile.TemporaryDirectory() as td:
            mod.HYPR_DIR = td
            mod.DATA_FILE = os.path.join(td, "indrop.devices")
            mod.HYPRLAND_LUA = os.path.join(td, "hyprland.lua")
            mod.LOADER_DEST = os.path.join(td, "indrop.lua")
            dev = {
                "id": "trackball-1",
                "hyprNames": ["kensington-slimblade"],
                "linkedNames": [],
                "settings": ["sensitivity", "scroll_method", "scroll_button", "scroll_button_lock"],
            }
            applied = []
            with mock.patch.object(mod, "find_device", return_value=dev), \
                 mock.patch.object(mod, "apply_live", side_effect=lambda n, k, v: applied.append((n, k, v))), \
                 mock.patch.object(mod, "run", return_value=(0, "", "")):
                self.assertTrue(mod.cmd_set("trackball-1", "scroll_method", "on_button_down")["ok"])
                self.assertTrue(mod.cmd_set("trackball-1", "scroll_button", "274")["ok"])
                self.assertTrue(mod.cmd_set("trackball-1", "scroll_button_lock", "true")["ok"])
                self.assertEqual(applied[-1], ("kensington-slimblade", "scroll_button_lock", True))

                data_before = mod.load_data()
                self.assertEqual(data_before["kensington-slimblade"]["scroll_button_lock"], "true")

                res = mod.cmd_reset("trackball-1", "scroll_method,scroll_button,scroll_button_lock")
                self.assertTrue(res["ok"])
                self.assertEqual(mod.load_data(), {})


if __name__ == "__main__":
    unittest.main()

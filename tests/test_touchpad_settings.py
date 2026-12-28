#!/usr/bin/env python3
"""Tests for touchpad tap_button_map and drag_3fg settings across Python, Lua, QML, and i18n."""
import importlib.machinery
import importlib.util
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from unittest import mock

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
INDROP_BIN = os.path.join(REPO_ROOT, "bin", "indrop")
LUA_LOADER = os.path.join(REPO_ROOT, "hypr", "indrop.lua")
QML_WIDGET = os.path.join(REPO_ROOT, "BarWidget.qml")
I18N_EN = os.path.join(REPO_ROOT, "i18n", "en.json")


def load_indrop():
    loader = importlib.machinery.SourceFileLoader("indrop_touchpad_settings_mod", INDROP_BIN)
    spec = importlib.util.spec_from_loader("indrop_touchpad_settings_mod", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


class TestTouchpadTapMapAndDrag3fg(unittest.TestCase):
    def test_keys_coercion_and_global_option_mapping(self):
        mod = load_indrop()
        self.assertEqual(mod.coerce("tap_button_map", "lrm"), "lrm")
        self.assertEqual(mod.coerce("tap_button_map", "lmr"), "lmr")
        with self.assertRaises(ValueError):
            mod.coerce("tap_button_map", "rlm")

        for v in (0, 1, 2):
            self.assertEqual(mod.coerce("drag_3fg", str(v)), v)
        for bad in ("-1", "3", "1.5"):
            with self.assertRaises(ValueError):
                mod.coerce("drag_3fg", bad)

        self.assertEqual(mod.global_option("tap_button_map", "touchpad"), "input:touchpad:tap_button_map")
        self.assertEqual(mod.global_option("drag_3fg", "touchpad"), "input:touchpad:drag_3fg")

    def test_build_devices_exposes_settings_by_kind_and_finger_count(self):
        mod = load_indrop()
        nodes = [
            {
                "event": "event1",
                "real": "/sys/devices/pci0000:00/0018:04F3:3352.0001/input/input1",
                "name": "Multitouch Pad",
                "internal": "multitouch-pad",
                "props": {"ID_INPUT_TOUCHPAD": "1", "ID_BUS": "i2c"},
                "rel": set(),
                "keys": {0x110, 0x148},  # 5-finger
                "buttonpad": True,
                "iface": 0,
                "group": "pad-5fg",
            },
            {
                "event": "event2",
                "real": "/sys/devices/pci0000:00/0018:04F3:3353.0002/input/input2",
                "name": "Legacy 2fg Pad",
                "internal": "legacy-2fg-pad",
                "props": {"ID_INPUT_TOUCHPAD": "1", "ID_BUS": "i2c"},
                "rel": set(),
                "keys": {0x110, 0x14d},  # 2-finger only
                "buttonpad": False,
                "iface": 0,
                "group": "pad-2fg",
            },
            {
                "event": "event3",
                "real": "/sys/devices/pci0000:00/0003:046D:C001.0003/input/input3",
                "name": "Regular Mouse",
                "internal": "regular-mouse",
                "props": {"ID_INPUT_MOUSE": "1", "ID_BUS": "usb"},
                "rel": {0, 1, 8},
                "keys": {0x110, 0x111, 0x112},
                "buttonpad": False,
                "iface": 0,
                "group": "mouse-1",
            },
        ]
        hypr = {"mice": [{"name": "multitouch-pad"}, {"name": "legacy-2fg-pad"}, {"name": "regular-mouse"}]}
        with mock.patch.object(mod, "scan_evdev", return_value=nodes), \
             mock.patch.object(mod, "hypr_devices", return_value=hypr), \
             mock.patch.object(mod, "power_supplies", return_value=[]), \
             mock.patch.object(mod, "solaar_batteries", return_value={}):
            devs, _ = mod.build_devices()

        by_id = {d["id"]: d for d in devs}
        self.assertIn("tap_button_map", by_id["pad-5fg"]["settings"])
        self.assertIn("drag_3fg", by_id["pad-5fg"]["settings"])
        self.assertIn("tap_button_map", by_id["pad-2fg"]["settings"])
        self.assertNotIn("drag_3fg", by_id["pad-2fg"]["settings"])
        self.assertNotIn("tap_button_map", by_id["mouse-1"]["settings"])
        self.assertNotIn("drag_3fg", by_id["mouse-1"]["settings"])

    def test_lua_loader_accepts_valid_and_rejects_invalid_touchpad_keys(self):
        lua_exe = shutil.which("lua") or shutil.which("luajit")
        if not lua_exe:
            self.skipTest("lua/luajit not installed on PATH")
        with tempfile.TemporaryDirectory() as td:
            hypr_dir = os.path.join(td, "hypr")
            os.makedirs(hypr_dir)
            with open(os.path.join(hypr_dir, "indrop.devices"), "w", encoding="utf-8") as f:
                f.write(
                    "good-pad\ttap_button_map\tlmr\n"
                    "good-pad\tdrag_3fg\t1\n"
                    "bad-pad\ttap_button_map\tinvalid\n"
                    "bad-pad\tdrag_3fg\t3\n"
                    "bad-pad\tdrag_3fg\t1.5\n"
                )
            script = (
                "local seen = {}; "
                "hl = { device = function(t) seen[t.name] = t end }; "
                f"dofile({LUA_LOADER!r}); "
                "assert(seen['good-pad'] and seen['good-pad'].tap_button_map == 'lmr', 'tap_button_map missing'); "
                "assert(seen['good-pad'].drag_3fg == 1, 'drag_3fg missing'); "
                "assert(seen['bad-pad'] == nil, 'invalid touchpad values should be ignored'); "
                "print('LUA_TOUCHPAD_OK')"
            )
            env = dict(os.environ, XDG_CONFIG_HOME=td)
            r = subprocess.run([lua_exe, "-e", script], env=env, capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, r.stderr + r.stdout)
            self.assertIn("LUA_TOUCHPAD_OK", r.stdout)

    def test_qml_and_i18n_wiring(self):
        with open(QML_WIDGET, encoding="utf-8") as f:
            qml = f.read()
        with open(I18N_EN, encoding="utf-8") as f:
            i18n = json.load(f)
        for key in (
            "setting.tap_button_map", "tapMap.default", "tapMap.lrm", "tapMap.lmr",
            "setting.drag_3fg", "drag3fg.off", "drag3fg.three", "drag3fg.four",
        ):
            self.assertIn(key, i18n, f"missing i18n key: {key}")
            self.assertIn(f'strings.t("{key}")', qml)


if __name__ == "__main__":
    unittest.main()

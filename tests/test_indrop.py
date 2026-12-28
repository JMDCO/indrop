#!/usr/bin/env python3
"""Automated regression tests for bin/indrop, hypr/indrop.lua, and BarWidget.qml."""
import importlib.machinery
import importlib.util
import json
import os
import re
import shutil
import stat
import subprocess
import tempfile
import threading
import unittest
from unittest import mock

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
INDROP_BIN = os.path.join(REPO_ROOT, "bin", "indrop")
LUA_LOADER = os.path.join(REPO_ROOT, "hypr", "indrop.lua")
QML_WIDGET = os.path.join(REPO_ROOT, "BarWidget.qml")
I18N_EN = os.path.join(REPO_ROOT, "i18n", "en.json")


def load_indrop():
    loader = importlib.machinery.SourceFileLoader("indrop_test_mod", INDROP_BIN)
    spec = importlib.util.spec_from_loader("indrop_test_mod", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


def write_text(path, text):
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


def read_text(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


class TestDeviceDiscoveryAndNaming(unittest.TestCase):
    def setUp(self):
        self.mod = load_indrop()

    def test_virtual_uinput_filtered_while_uhid_bluetooth_kept(self):
        nodes = [
            {
                "event": "event257",
                "real": "/sys/devices/virtual/input/input260",
                "name": "solaar-keyboard",
                "internal": "solaar-keyboard",
                "props": {"ID_INPUT_KEYBOARD": "1", "ID_INPUT_MOUSE": "1"},
                "rel": {0, 1, 8},
                "keys": {0x110, 0x111, 0x112},
                "buttonpad": False,
                "iface": 0,
                "group": "3/1/1:py-evdev-uinput",
            },
            {
                "event": "event50",
                "real": "/sys/devices/virtual/misc/uhid/0005:004C:0265.0001/input/input50",
                "name": "Magic Trackpad",
                "internal": "magic-trackpad",
                "props": {"ID_INPUT_TOUCHPAD": "1", "ID_BUS": "bluetooth"},
                "rel": set(),
                "keys": {0x110, 0x148},
                "buttonpad": True,
                "iface": 0,
                "group": "5/4c/265:bt/aa:bb:cc:dd:ee:ff",
            },
        ]
        hypr = {"mice": [{"name": "solaar-keyboard-1"}, {"name": "magic-trackpad"}]}
        with mock.patch.object(self.mod, "scan_evdev", return_value=nodes), \
             mock.patch.object(self.mod, "hypr_devices", return_value=hypr), \
             mock.patch.object(self.mod, "power_supplies", return_value=[]), \
             mock.patch.object(self.mod, "bluez_info", return_value=(("004C", "0265"), 88)), \
             mock.patch.object(self.mod, "solaar_batteries", return_value={}):
            devs, ok = self.mod.build_devices()

        self.assertTrue(ok)
        self.assertEqual(len(devs), 1)
        self.assertEqual(devs[0]["kind"], "touchpad")
        self.assertEqual(devs[0]["vendor"], "05AC")
        self.assertEqual(devs[0]["name"], "Apple Magic Trackpad")
        self.assertEqual(devs[0]["hwKey"], "05AC:0265")

    def test_bluetooth_keyboard_mouse_keys_classified_as_keyboard_pointer(self):
        nodes = [
            {
                "event": "event30",
                "real": "/sys/devices/virtual/misc/uhid/0005:3434:0230.0002/input/input30",
                "name": "Keychron K3 Keyboard Mouse",
                "internal": "keychron-k3-keyboard-mouse",
                "props": {"ID_INPUT_MOUSE": "1", "ID_BUS": "bluetooth"},
                "rel": {0, 1, 8},
                "keys": {0x110, 0x111, 0x112},
                "buttonpad": False,
                "iface": 0,
                "group": "5/3434/230:aa:bb:cc/11:22:33:44:55:66",
            },
            {
                "event": "event31",
                "real": "/sys/devices/virtual/misc/uhid/0005:3434:0230.0002/input/input31",
                "name": "Keychron K3 Keyboard",
                "internal": "keychron-k3-keyboard",
                "props": {"ID_INPUT_KEYBOARD": "1", "ID_BUS": "bluetooth"},
                "rel": set(),
                "keys": set(),
                "buttonpad": False,
                "iface": 0,
                "group": "5/3434/230:aa:bb:cc/11:22:33:44:55:66",
            },
        ]
        hypr = {"mice": [{"name": "keychron-k3-keyboard-mouse"}]}
        with mock.patch.object(self.mod, "scan_evdev", return_value=nodes), \
             mock.patch.object(self.mod, "hypr_devices", return_value=hypr), \
             mock.patch.object(self.mod, "power_supplies", return_value=[]), \
             mock.patch.object(self.mod, "bluez_info", return_value=(None, None)), \
             mock.patch.object(self.mod, "solaar_batteries", return_value={}):
            devs, _ = self.mod.build_devices()

        self.assertEqual(len(devs), 1)
        self.assertEqual(devs[0]["role"], "keyboard-pointer")

    def test_bluetooth_macro_mouse_stays_pointer_and_usb_keyboard_mouse_keys_stay_keyboard_pointer(self):
        bt_mouse = [
            {
                "event": "event23",
                "real": "/sys/devices/virtual/misc/uhid/0005:3434:D048.0008/input/input23",
                "name": "Keychron M5 8K Mouse",
                "internal": "keychron-m5-8k-mouse",
                "props": {"ID_INPUT_MOUSE": "1", "ID_BUS": "bluetooth"},
                "rel": {0, 1, 8},
                "keys": {0x110, 0x111, 0x112},
                "buttonpad": False,
                "iface": 0,
                "group": "5/3434/d048:bt/84:9e:56:9c:8a:52",
            },
            {
                "event": "event24",
                "real": "/sys/devices/virtual/misc/uhid/0005:3434:D048.0008/input/input24",
                "name": "Keychron M5 8K Keyboard",
                "internal": "keychron-m5-8k-keyboard",
                "props": {"ID_INPUT_KEYBOARD": "1", "ID_BUS": "bluetooth"},
                "rel": set(),
                "keys": set(),
                "buttonpad": False,
                "iface": 0,
                "group": "5/3434/d048:bt/84:9e:56:9c:8a:52",
            },
        ]
        usb_keyboard = [
            {
                "event": "event3",
                "real": "/sys/devices/pci0000:00/0000:00:08.3/0000:c8:00.0/usb3/3-4/3-4:1.0/0003:3434:0522.0001/input/input3",
                "name": "Keychron Keychron C2 Pro 8K",
                "internal": "keychron-keychron-c2-pro-8k",
                "props": {"ID_INPUT_KEYBOARD": "1", "ID_BUS": "usb"},
                "rel": set(),
                "keys": set(),
                "buttonpad": False,
                "iface": 0,
                "group": "3/3434/522:usb-0000:c8:00.0-4",
            },
            {
                "event": "event5",
                "real": "/sys/devices/pci0000:00/0000:00:08.3/0000:c8:00.0/usb3/3-4/3-4:1.2/0003:3434:0522.0005/input/input7",
                "name": "Keychron Keychron C2 Pro 8K Mouse",
                "internal": "keychron-keychron-c2-pro-8k-mouse",
                "props": {"ID_INPUT_MOUSE": "1", "ID_BUS": "usb"},
                "rel": {0, 1, 8},
                "keys": {0x110, 0x111, 0x112},
                "buttonpad": False,
                "iface": 2,
                "group": "3/3434/522:usb-0000:c8:00.0-4",
            },
            {
                "event": "event9",
                "real": "/sys/devices/pci0000:00/0000:00:08.3/0000:c8:00.0/usb3/3-4/3-4:1.2/0003:3434:0522.0005/input/input10",
                "name": "Keychron Keychron C2 Pro 8K Keyboard",
                "internal": "keychron-keychron-c2-pro-8k-keyboard",
                "props": {"ID_INPUT_KEYBOARD": "1", "ID_BUS": "usb"},
                "rel": set(),
                "keys": set(),
                "buttonpad": False,
                "iface": 2,
                "group": "3/3434/522:usb-0000:c8:00.0-4",
            },
        ]
        hypr = {"mice": [
            {"name": "keychron-m5-8k-mouse"},
            {"name": "keychron-keychron-c2-pro-8k-mouse"},
        ]}
        with mock.patch.object(self.mod, "scan_evdev", return_value=bt_mouse + usb_keyboard),              mock.patch.object(self.mod, "hypr_devices", return_value=hypr),              mock.patch.object(self.mod, "power_supplies", return_value=[]),              mock.patch.object(self.mod, "bluez_info", return_value=(None, None)),              mock.patch.object(self.mod, "solaar_batteries", return_value={}):
            devs, _ = self.mod.build_devices()

        by_name = {d["name"]: d for d in devs}
        self.assertEqual(by_name["Keychron M5 8K"]["role"], "pointer")
        c2 = [d for d in devs if "C2 Pro 8K" in d["name"]]
        self.assertEqual(len(c2), 1)
        self.assertEqual(c2[0]["role"], "keyboard-pointer")

    def test_base_name_prefers_touchpad_and_ignores_generic_control_nodes(self):
        nodes = [
            {
                "event": "event20",
                "real": "/sys/devices/pci0000:00/0018:04F3:3352.0001/input/input20",
                "name": "ELAN030D:00 04F3:3352 Mouse",
                "internal": "elan030d:00-04f3:3352-mouse",
                "props": {"ID_INPUT_MOUSE": "1", "ID_BUS": "i2c"},
                "rel": {0, 1},
                "keys": {0x110, 0x111},
                "buttonpad": False,
                "iface": 0,
                "group": "18/4f3/3352:i2c-ELAN030D:00",
            },
            {
                "event": "event21",
                "real": "/sys/devices/pci0000:00/0018:04F3:3352.0001/input/input21",
                "name": "ELAN030D:00 04F3:3352 Touchpad",
                "internal": "elan030d:00-04f3:3352-touchpad",
                "props": {"ID_INPUT_TOUCHPAD": "1", "ID_BUS": "i2c"},
                "rel": set(),
                "keys": {0x110, 0x111, 0x148},
                "buttonpad": True,
                "iface": 0,
                "group": "18/4f3/3352:i2c-ELAN030D:00",
            },
            {
                "event": "event40",
                "real": "/sys/devices/pci0000:00/0003:046D:C24A.0001/input/input40",
                "name": "Logitech Gaming Mouse G600",
                "internal": "logitech-gaming-mouse-g600",
                "props": {"ID_INPUT_MOUSE": "1", "ID_BUS": "usb", "ID_VENDOR_ID": "046d", "ID_MODEL_ID": "c24a"},
                "rel": {0, 1, 8},
                "keys": {0x110, 0x111, 0x112},
                "buttonpad": False,
                "iface": 0,
                "group": "3/46d/c24a:usb-0000:00:14.0-1",
            },
            {
                "event": "event41",
                "real": "/sys/devices/pci0000:00/0003:046D:C24A.0002/input/input41",
                "name": "Consumer Control",
                "internal": "consumer-control",
                "props": {"ID_INPUT_KEYBOARD": "1", "ID_BUS": "usb"},
                "rel": set(),
                "keys": set(),
                "buttonpad": False,
                "iface": 1,
                "group": "3/46d/c24a:usb-0000:00:14.0-1",
            },
        ]
        hypr = {
            "mice": [
                {"name": "elan030d:00-04f3:3352-mouse"},
                {"name": "elan030d:00-04f3:3352-touchpad"},
                {"name": "logitech-gaming-mouse-g600"},
            ]
        }
        self.mod._vendor_cache["04F3"] = "Elan Microelectronics"
        with mock.patch.object(self.mod, "scan_evdev", return_value=nodes), \
             mock.patch.object(self.mod, "hypr_devices", return_value=hypr), \
             mock.patch.object(self.mod, "power_supplies", return_value=[]), \
             mock.patch.object(self.mod, "solaar_batteries", return_value={}):
            devs, _ = self.mod.build_devices()

        by_id = {d["id"]: d for d in devs}
        self.assertEqual(by_id["18/4f3/3352:i2c-ELAN030D:00"]["name"], "ELAN030D:00 04F3:3352 Touchpad")
        self.assertEqual(by_id["3/46d/c24a:usb-0000:00:14.0-1"]["name"], "Logitech Gaming Mouse G600")
        self.assertEqual(by_id["3/46d/c24a:usb-0000:00:14.0-1"]["role"], "pointer")

    def test_multiword_brand_not_duplicated_in_display_name(self):
        self.mod._vendor_cache["04F3"] = "Elan Microelectronics"
        self.assertEqual(self.mod.display_name("Elan Touchpad", "04F3", False), "Elan Touchpad")
        self.assertEqual(self.mod.vendor_brand("004c"), "Apple")

    def test_scan_evdev_physless_devices_do_not_merge(self):
        with tempfile.TemporaryDirectory() as td:
            for ev, name in (("event1", "Mouse A"), ("event2", "Mouse B")):
                dev_dir = os.path.join(td, ev, "device")
                os.makedirs(os.path.join(dev_dir, "capabilities"))
                write_text(os.path.join(dev_dir, "name"), name + "\n")
                write_text(os.path.join(dev_dir, "phys"), "\n")
                write_text(os.path.join(dev_dir, "uniq"), "\n")
                write_text(os.path.join(dev_dir, "properties"), "0\n")
                write_text(os.path.join(dev_dir, "capabilities", "rel"), "0\n")
                write_text(os.path.join(dev_dir, "capabilities", "key"), "0\n")

            orig_join = os.path.join
            with mock.patch("os.listdir", return_value=["event1", "event2"]), \
                 mock.patch("os.path.join", side_effect=lambda *a: orig_join(*a).replace("/sys/class/input", td)), \
                 mock.patch.object(self.mod, "udev_props", return_value={"ID_INPUT_MOUSE": "1"}):
                nodes = self.mod.scan_evdev()

            self.assertEqual(len(nodes), 2)
            self.assertNotEqual(nodes[0]["group"], nodes[1]["group"])
            self.assertEqual({n["group"] for n in nodes}, {"ev:event1", "ev:event2"})


class TestBatteryAndSolaar(unittest.TestCase):
    def setUp(self):
        self.mod = load_indrop()

    def test_parse_solaar_charging_states(self):
        cases = [
            ("Battery: 85%, slow recharge.", True),
            ("Battery: 85%,charging.", True),
            ("Battery: 85%, status=charging.", True),
            ("Battery: 85% 4100mV , recharging.", True),
            ("Battery: 85%, discharging.", False),
            ("Battery: 85%, not charging.", False),
            ("Battery: 100%, full.", False),
        ]
        for line, expected in cases:
            text = f"Receiver\n  1: G305\n     WPID         : 4074\n     {line}\n"
            parsed = self.mod.parse_solaar(text)
            self.assertEqual(parsed["4074"]["charging"], expected, f"failed for {line!r}")

    def test_solaar_refresh_preserves_cache_on_error(self):
        with tempfile.TemporaryDirectory() as td:
            self.mod.CACHE_DIR = td
            self.mod.SOLAAR_CACHE = os.path.join(td, "solaar.json")
            self.mod.SOLAAR_LOCK = os.path.join(td, "solaar.lock")
            existing = {"4074": {"percent": 77, "charging": False}}
            write_text(self.mod.SOLAAR_CACHE, json.dumps(existing))

            failed = subprocess.CompletedProcess(["solaar", "show"], 1, "", "device busy")
            with mock.patch("subprocess.run", return_value=failed):
                res = self.mod.cmd_solaar_refresh()

            self.assertFalse(res["ok"])
            self.assertEqual(json.loads(read_text(self.mod.SOLAAR_CACHE)), existing)

    def test_solaar_install_bash_precedence(self):
        with mock.patch.object(self.mod.shutil, "which", side_effect=lambda x: None if x == "solaar" else "/usr/bin/" + x), \
             mock.patch("subprocess.Popen") as popen:
            self.mod.cmd_solaar_install()
            launched_cmd = popen.call_args[0][0]
            script = launched_cmd[1]

        failing = script.replace("/usr/bin/omarchy-pkg-add solaar", "false")
        r_fail = subprocess.run(["bash", "-c", failing], capture_output=True, text=True)
        self.assertNotEqual(r_fail.returncode, 0)
        self.assertEqual(r_fail.stdout.strip(), "")

        succeeding = script.replace("/usr/bin/omarchy-pkg-add solaar", "true")
        r_ok = subprocess.run(["bash", "-c", succeeding], capture_output=True, text=True)
        self.assertEqual(r_ok.returncode, 0)
        self.assertIn("unplug it", r_ok.stdout)

    def test_power_supplies_skips_offline_and_clamps_capacity(self):
        with tempfile.TemporaryDirectory() as td:
            d1 = os.path.join(td, "hidpp_battery_0")
            os.makedirs(d1)
            write_text(os.path.join(d1, "scope"), "Device\n")
            write_text(os.path.join(d1, "online"), "0\n")
            write_text(os.path.join(d1, "capacity_level"), "Unknown\n")

            d2 = os.path.join(td, "hidpp_battery_1")
            os.makedirs(d2)
            write_text(os.path.join(d2, "scope"), "Device\n")
            write_text(os.path.join(d2, "capacity_level"), "Unknown\n")
            write_text(os.path.join(d2, "status"), "Unknown\n")

            d3 = os.path.join(td, "hidpp_battery_2")
            os.makedirs(d3)
            write_text(os.path.join(d3, "scope"), "Device\n")
            write_text(os.path.join(d3, "online"), "1\n")
            write_text(os.path.join(d3, "capacity"), "105\n")
            write_text(os.path.join(d3, "status"), "Charging\n")

            d4 = os.path.join(td, "hidpp_battery_3")
            os.makedirs(d4)
            write_text(os.path.join(d4, "scope"), "Device\n")
            write_text(os.path.join(d4, "capacity"), "²\n")
            write_text(os.path.join(d4, "capacity_level"), "High\n")

            orig_join = os.path.join
            with mock.patch("os.listdir", return_value=["hidpp_battery_0", "hidpp_battery_1", "hidpp_battery_2", "hidpp_battery_3"]), \
                 mock.patch("os.path.join", side_effect=lambda *a: orig_join(*a).replace("/sys/class/power_supply", td)):
                out = self.mod.power_supplies()

            self.assertEqual(len(out), 2)
            percents = sorted([x["percent"] for x in out if x["percent"] is not None])
            self.assertEqual(percents, [100])


class TestPersistenceConcurrencyAndCli(unittest.TestCase):
    def setUp(self):
        self.mod = load_indrop()

    def test_concurrent_save_state_no_tmp_race(self):
        with tempfile.TemporaryDirectory() as td:
            self.mod.STATE_FILE = os.path.join(td, "state.json")
            errors = []

            def worker(idx):
                for j in range(40):
                    try:
                        with self.mod.file_lock(self.mod.STATE_FILE):
                            self.mod.save_state({"worker": idx, "iter": j})
                    except Exception as e:
                        errors.append(repr(e))

            threads = [threading.Thread(target=worker, args=(i,)) for i in range(4)]
            for t in threads:
                t.start()
            for t in threads:
                t.join()

            self.assertEqual(errors, [])
            self.assertIn("worker", json.loads(read_text(self.mod.STATE_FILE)))

    def test_loader_installed_ignores_comments_and_install_handles_single_quotes(self):
        with tempfile.TemporaryDirectory() as td:
            self.mod.HYPR_DIR = td
            self.mod.LOADER_DEST = os.path.join(td, "indrop.lua")
            self.mod.HYPRLAND_LUA = os.path.join(td, "hyprland.lua")
            write_text(self.mod.LOADER_DEST, "-- loader\n")
            write_text(
                self.mod.HYPRLAND_LUA,
                "-- require('default.hypr.require_optional').module('hypr.indrop')\n"
                "require('hypr.input')\n"
                "require('hypr.bindings')\n",
            )

            self.assertFalse(self.mod.loader_installed())

            with mock.patch.object(self.mod, "run", return_value=(0, "", "")):
                res = self.mod.cmd_install_hypr()

            self.assertTrue(res["ok"])
            self.assertTrue(self.mod.loader_installed())
            text = read_text(self.mod.HYPRLAND_LUA)
            self.assertTrue(text.endswith("\n"))
            lines = text.splitlines()
            self.assertEqual(lines[1], "require('hypr.input')")
            self.assertIn("hypr.indrop", lines[2])
            self.assertEqual(lines[3], "require('hypr.bindings')")

    def test_install_hypr_and_reset_fail_when_reload_fails(self):
        with tempfile.TemporaryDirectory() as td:
            self.mod.HYPR_DIR = td
            self.mod.LOADER_DEST = os.path.join(td, "indrop.lua")
            self.mod.HYPRLAND_LUA = os.path.join(td, "hyprland.lua")
            self.mod.DATA_FILE = os.path.join(td, "indrop.devices")
            write_text(self.mod.HYPRLAND_LUA, "require('hypr.input')\n")

            with mock.patch.object(self.mod, "run", return_value=(1, "", "socket closed")):
                with self.assertRaises(RuntimeError):
                    self.mod.cmd_install_hypr()

            dev = {"id": "d1", "hyprNames": ["m1"], "linkedNames": [], "settings": ["sensitivity"]}
            with mock.patch.object(self.mod, "find_device", return_value=dev), \
                 mock.patch.object(self.mod, "run", return_value=(1, "", "reload failed")):
                with self.assertRaises(RuntimeError):
                    self.mod.cmd_reset("d1")

    def test_partial_reset_reapplies_remaining_when_not_persisting(self):
        with tempfile.TemporaryDirectory() as td:
            self.mod.HYPR_DIR = td
            self.mod.DATA_FILE = os.path.join(td, "indrop.devices")
            self.mod.HYPRLAND_LUA = os.path.join(td, "hyprland.lua")
            self.mod.LOADER_DEST = os.path.join(td, "indrop.lua")
            write_text(self.mod.DATA_FILE, "m1\taccel_profile\tflat\nm1\tsensitivity\t0.5\n")

            dev = {"id": "d1", "hyprNames": ["m1"], "linkedNames": [], "settings": ["sensitivity", "accel_profile"]}
            reapplied = []
            with mock.patch.object(self.mod, "find_device", return_value=dev), \
                 mock.patch.object(self.mod, "run", return_value=(0, "", "")), \
                 mock.patch.object(self.mod, "apply_live", side_effect=lambda n, k, v: reapplied.append((n, k, v))):
                res = self.mod.cmd_reset("d1", "accel_profile")

            self.assertTrue(res["ok"])
            self.assertEqual(reapplied, [("m1", "sensitivity", 0.5)])

    def test_cmd_set_applies_live_to_connected_linked_peer(self):
        with tempfile.TemporaryDirectory() as td:
            self.mod.HYPR_DIR = td
            self.mod.DATA_FILE = os.path.join(td, "indrop.devices")
            self.mod.HYPRLAND_LUA = os.path.join(td, "hyprland.lua")
            self.mod.LOADER_DEST = os.path.join(td, "indrop.lua")
            dev = {"id": "d1", "hyprNames": ["usb-pad"], "linkedNames": ["bt-pad", "offline-pad"], "settings": ["sensitivity"]}
            applied = []
            with mock.patch.object(self.mod, "find_device", return_value=dev), \
                 mock.patch.object(self.mod, "hypr_devices", return_value={"mice": [{"name": "usb-pad"}, {"name": "bt-pad"}]}), \
                 mock.patch.object(self.mod, "apply_live", side_effect=lambda n, k, v: applied.append((n, k, v))):
                res = self.mod.cmd_set("d1", "sensitivity", "0.25")
            self.assertTrue(res["ok"])
            self.assertEqual(applied, [("usb-pad", "sensitivity", 0.25), ("bt-pad", "sensitivity", 0.25)])

    def test_reset_rejects_unknown_key(self):
        dev = {"id": "d1", "hyprNames": ["m1"], "linkedNames": [], "settings": ["sensitivity"]}
        with mock.patch.object(self.mod, "find_device", return_value=dev):
            with self.assertRaises(ValueError):
                self.mod.cmd_reset("d1", "not_a_real_key")

    def test_with_values_and_sync_links_fallback_on_corrupt_entry(self):
        with tempfile.TemporaryDirectory() as td:
            self.mod.HYPR_DIR = td
            self.mod.DATA_FILE = os.path.join(td, "indrop.devices")
            write_text(self.mod.DATA_FILE, "dev-a\tsensitivity\t999\ndev-b\tsensitivity\t0.5\n")
            with mock.patch.object(self.mod, "hypr_option", return_value=0.0):
                devs = [{"kind": "mouse", "settings": ["sensitivity", "middle_button_emulation"], "hyprNames": ["dev-a", "dev-b"]}]
                self.mod.with_values(devs)
            self.assertEqual(devs[0]["values"]["sensitivity"], 0.5)
            self.assertIs(devs[0]["defaults"]["middle_button_emulation"], False)

            write_text(self.mod.DATA_FILE, "ln1\tsensitivity\t999\nln2\tsensitivity\t0.4\n")
            applied = []
            with mock.patch.object(self.mod, "apply_live", side_effect=lambda n, k, v: applied.append((n, k, v))):
                self.mod.sync_links([{"kind": "mouse", "settings": ["sensitivity"], "hyprNames": ["own1"], "linkedNames": ["ln1", "ln2"]}])
            self.assertEqual(applied, [("own1", "sensitivity", 0.4)])

    def test_global_option_middle_button_emulation_mouse_returns_none(self):
        self.assertIsNone(self.mod.global_option("middle_button_emulation", "mouse"))
        self.assertEqual(self.mod.global_option("middle_button_emulation", "touchpad"), "input:touchpad:middle_button_emulation")

    def test_cli_keyboard_pointers_missing_arg_returns_usage_exit_2(self):
        p = subprocess.run([INDROP_BIN, "keyboard-pointers"], capture_output=True, text=True)
        self.assertEqual(p.returncode, 2)
        self.assertIn("Commands", p.stdout)


class TestLuaLoader(unittest.TestCase):
    def test_crlf_and_validation(self):
        lua_exe = shutil.which("lua") or shutil.which("luajit")
        if not lua_exe:
            self.skipTest("lua/luajit not installed on PATH")
        with tempfile.TemporaryDirectory() as td:
            hypr_dir = os.path.join(td, "hypr")
            os.makedirs(hypr_dir)
            with open(os.path.join(hypr_dir, "indrop.devices"), "wb") as f:
                f.write(
                    b"my-mouse\tnatural_scroll\ttrue\r\n"
                    b"my-mouse\taccel_profile\tflat\r\n"
                    b"my-mouse\tsensitivity\t0.5\r\n"
                    b"my-mouse\tscroll_factor\tnan\r\n"
                    b"bad\x01name\tsensitivity\t0.2\r\n"
                )
            script = (
                "local seen = {}; "
                "hl = { device = function(t) seen[t.name] = t end }; "
                f"dofile({LUA_LOADER!r}); "
                "local m = seen['my-mouse']; "
                "assert(m ~= nil, 'missing my-mouse'); "
                "assert(m.natural_scroll == true, 'natural_scroll dropped'); "
                "assert(m.accel_profile == 'flat', 'accel_profile dropped'); "
                "assert(m.sensitivity == 0.5, 'sensitivity wrong'); "
                "assert(m.scroll_factor == nil, 'nan was not rejected'); "
                "assert(seen['bad\\1name'] == nil, 'control char device was not rejected'); "
                "print('LUA_OK')"
            )
            env = dict(os.environ, XDG_CONFIG_HOME=td)
            r = subprocess.run([lua_exe, "-e", script], env=env, capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, r.stderr + r.stdout)
            self.assertIn("LUA_OK", r.stdout)


def strip_js_comments_and_strings(src):
    out = []
    i, n = 0, len(src)
    prev_sig = ""
    while i < n:
        c = src[i]
        if c == "/" and i + 1 < n and src[i + 1] == "/":
            while i < n and src[i] != "\n":
                i += 1
            continue
        if c == "/" and i + 1 < n and src[i + 1] == "*":
            i += 2
            while i + 1 < n and not (src[i] == "*" and src[i + 1] == "/"):
                i += 1
            i += 2
            continue
        if c in ('"', "'"):
            q = c
            i += 1
            while i < n and src[i] != q:
                i += 2 if src[i] == "\\" else 1
            i += 1
            prev_sig = q
            continue
        if c == "/" and prev_sig in ("", "(", "[", "{", ",", "=", ":", ";", "!", "?", "&", "|", "\n"):
            i += 1
            in_cls = False
            while i < n and (src[i] != "/" or in_cls):
                if src[i] == "\\":
                    i += 2
                else:
                    if src[i] == "[":
                        in_cls = True
                    elif src[i] == "]":
                        in_cls = False
                    i += 1
            i += 1
            while i < n and src[i].isalpha():
                i += 1
            prev_sig = "R"
            continue
        out.append(c)
        if not c.isspace():
            prev_sig = c
        i += 1
    return "".join(out)


class TestQmlWidgetLogic(unittest.TestCase):
    def test_qml_braces_balanced_and_i18n_keys_valid(self):
        qml = read_text(QML_WIDGET)
        i18n = json.loads(read_text(I18N_EN))
        tokens = strip_js_comments_and_strings(qml)
        self.assertEqual(tokens.count("{"), tokens.count("}"))
        self.assertEqual(tokens.count("("), tokens.count(")"))
        self.assertEqual(tokens.count("["), tokens.count("]"))

        static_keys = set(re.findall(r'strings\.tn?\(\s*"([^"]+)"', qml))
        for k in static_keys:
            if k.endswith("."):
                continue
            self.assertIn(k, i18n, f"missing i18n key: {k}")

    def test_qml_js_helpers_wheel_null_locale_and_queue(self):
        js_exe = shutil.which("bun") or shutil.which("node")
        if not js_exe:
            self.skipTest("node/bun not installed on PATH")
        qml = read_text(QML_WIDGET)
        self.assertNotIn("Repeater {\n          model: root.currentDevice", qml)
        # Verified BarWidget: local DragSlider, pointer snap on drag/release,
        # apply only on release, dedicated WheelHandler, KeyboardPanel popup.
        self.assertIn("component DragSlider: Item {", qml)
        self.assertIn("preventStealing: true", qml)
        self.assertIn("WheelHandler {", qml)
        self.assertIn("KeyboardPanel {", qml)
        self.assertNotIn("slider.dragging ? sr.snapDrag(v) : sr.snap(sr.fromSlider(v))", qml)
        self.assertIn("var shown = sr.snapDrag(v)", qml)
        self.assertIn("The value is applied once, on release.", qml)
        self.assertRegex(qml, r"onReleased: function\(v\) \{\n\s*var shown = sr\.snapDrag\(v\)")
        self.assertIn('job.op === "install-hypr"', qml)
        self.assertIn("function pumpSolaar()", qml)

        js_harness = r"""
function assert(cond, msg) { if (!cond) throw new Error(msg); }

function tabLabel(d) {
  var n = String(d.name || "").trim()
  var m = n.match(/^\S+\s+(Inc\.?|Corp\.?|Ltd\.?|Co\.?)\s+(.+)$/)
  if (m) return m[2]
  var w = n.split(/\s+/)
  while (w.length > 2 && w[0].toLowerCase() === w[1].toLowerCase()) w.shift()
  var multiBrands = [["cooler", "master"], ["elan", "microelectronics"], ["pixart", "imaging"]]
  var strippedMulti = false
  for (var i = 0; i < multiBrands.length; i++) {
    var mb = multiBrands[i]
    if (w.length > mb.length && w[0].toLowerCase() === mb[0] && w[1].toLowerCase() === mb[1]) {
      w.splice(0, mb.length); strippedMulti = true; break
    }
  }
  var brands = ["logitech", "apple", "keychron", "razer", "microsoft", "corsair", "steelseries", "kensington",
                "elecom", "hp", "dell", "lenovo", "asus", "glorious", "zowie", "pulsar", "lamzu", "ploopy",
                "synaptics", "elan", "wacom", "8bitdo", "hyperx", "roccat", "redragon", "nulea"]
  if (!strippedMulti && w.length > 1 && brands.indexOf(w[0].toLowerCase()) >= 0) w.shift()
  if (w.length > 2 && /^mouse$/i.test(w[w.length - 1])) w.pop()
  return w.join(" ")
}

assert(tabLabel({ name: "Cooler Master MM711" }) === "MM711", "Cooler Master failed")
assert(tabLabel({ name: "Elan Microelectronics ELAN030D:00 04F3:3352 Touchpad" }) === "ELAN030D:00 04F3:3352 Touchpad", "Elan failed")
assert(tabLabel({ name: "Logitech MX Master 3S M Mouse" }) === "MX Master 3S M", "Logitech BT failed")

function scrollDefault(d) {
  var n = Number(d && d.defaults && d.defaults.scroll_factor)
  return (isFinite(n) && n > 0) ? n : 1
}
function scrollShown(d) {
  var def = scrollDefault(d)
  var raw = d && d.values ? d.values.scroll_factor : null
  var cur = (raw === null || raw === undefined) ? NaN : Number(raw)
  if (!isFinite(cur) || cur <= 0) cur = def
  return cur / def
}
function scrollMin(d) {
  var def = scrollDefault(d)
  return Math.min(1, Math.max(0.25, Math.ceil((0.05 / def) * 100) / 100))
}
function scrollMax(d) {
  var def = scrollDefault(d)
  return Math.max(1, Math.min(4, Math.floor((5 / def) * 100) / 100))
}

assert(scrollShown({ defaults: { scroll_factor: 1 }, values: { scroll_factor: null } }) === 1, "scrollShown(null) != 1")
assert(scrollMax({ defaults: { scroll_factor: 2 } }) === 2.5, "scrollMax(def=2) != 2.5")
assert(scrollMin({ defaults: { scroll_factor: 0.1 } }) === 0.5, "scrollMin(def=0.1) != 0.5")

function parseValue(s, decimal, zeroDigit) {
  var t = String(s).trim()
  t = t.replace(/^[×xX+]/, "")
  t = t.replace(/[×xX]$/, "")
  if (zeroDigit && zeroDigit !== "0") {
    var z = zeroDigit.charCodeAt(0)
    var out = ""
    for (var i = 0; i < t.length; i++) {
      var code = t.charCodeAt(i)
      out += (code >= z && code <= z + 9) ? String(code - z) : t.charAt(i)
    }
    t = out
  }
  if (decimal && decimal !== ".") t = t.split(decimal).join(".")
  t = t.replace(",", ".")
  if (t === "") return NaN
  var n = Number(t)
  return isFinite(n) ? n : NaN
}

assert(parseValue("×۱٫۵۰", "٫", "۰") === 1.5, "Persian parseValue failed")
assert(parseValue("×১.৫০", ".", "০") === 1.5, "Bengali parseValue failed")
assert(parseValue("×1,25", ",", "0") === 1.25, "Comma parseValue failed")

// Verify pendingOrder moves newer sets after a queued reset and reset purges stale sets.
var pending = {}
var pendingOrder = []
function setVal(devId, key, val) {
  var tag = devId + "|" + key
  pending[tag] = { op: "set", id: devId, key: key, value: String(val) }
  pendingOrder = pendingOrder.filter(function(t) { return t !== tag }).concat([tag])
}
function resetKeys(devId, keys) {
  var keyList = keys ? String(keys).split(",") : null
  pendingOrder = pendingOrder.filter(function(t) {
    var job = pending[t]
    if (!job || job.op !== "set" || job.id !== devId) return true
    if (!keyList || keyList.indexOf(job.key) >= 0) { delete pending[t]; return false }
    return true
  })
  var tag = devId + "|reset|" + keys
  pending[tag] = { op: "reset", id: devId, key: keys }
  pendingOrder = pendingOrder.filter(function(t) { return t !== tag }).concat([tag])
}
setVal("d1", "sensitivity", 0.2)
resetKeys("d1", "")
setVal("d1", "sensitivity", 0.8)
assert(pendingOrder.length === 2 && pendingOrder[0] === "d1|reset|" && pendingOrder[1] === "d1|sensitivity", "queue ordering broken: " + JSON.stringify(pendingOrder))

console.log("QML_JS_OK")
"""
        r = subprocess.run([js_exe, "-e", js_harness], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr + r.stdout)
        self.assertIn("QML_JS_OK", r.stdout)



class TestAtomicWrite(unittest.TestCase):
    def test_atomic_write_follows_symlink_and_preserves_mode(self):
        mod = load_indrop()
        with tempfile.TemporaryDirectory() as d:
            target = os.path.join(d, "hyprland.lua")
            link = os.path.join(d, "linked-hyprland.lua")
            write_text(target, "old\n")
            os.chmod(target, 0o644)
            os.symlink(target, link)

            mod.atomic_write(link, "new\n")

            self.assertTrue(os.path.islink(link), "symlink was replaced by a regular file")
            self.assertEqual(os.path.realpath(link), os.path.realpath(target))
            self.assertEqual(read_text(target), "new\n")
            self.assertEqual(stat.S_IMODE(os.stat(target).st_mode), 0o644)

            fresh = os.path.join(d, "fresh.conf")
            mod.atomic_write(fresh, "created\n")
            self.assertEqual(read_text(fresh), "created\n")
            self.assertEqual(stat.S_IMODE(os.stat(fresh).st_mode), 0o644)

            private = os.path.join(d, "state.json")
            write_text(private, "{}\n")
            os.chmod(private, 0o600)
            mod.atomic_write(private, '{"a": 1}\n')
            self.assertEqual(read_text(private), '{"a": 1}\n')
            self.assertEqual(stat.S_IMODE(os.stat(private).st_mode), 0o600)


class TestSliderSnapping(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.mod = load_indrop()
        self.mod.STATE_FILE = os.path.join(self.tmp.name, "state.json")

    def cli(self, *args):
        import contextlib
        import io
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = self.mod.main(list(args))
        return code, out.getvalue()

    def listing(self):
        m = self.mod
        with mock.patch.object(m, "build_devices", return_value=([], True)), \
             mock.patch.object(m, "update_links", side_effect=lambda d: d), \
             mock.patch.object(m, "sync_links", side_effect=lambda d: d), \
             mock.patch.object(m, "loader_installed", return_value=True), \
             mock.patch.object(m, "with_values", side_effect=lambda d: d), \
             mock.patch.object(m, "build_addons_payload", return_value={}), \
             mock.patch.object(m.shutil, "which", return_value=None), \
             mock.patch.object(m.subprocess, "run", side_effect=AssertionError("unexpected subprocess")):
            return m.cmd_list()

    def test_snap_preferences_persist_per_device_and_slider(self):
        m = self.mod
        self.assertEqual(self.listing()["snapSliders"], {})
        m.save_state({"showKeyboardPointers": True, "links": {"a": ["b"]}})
        pointer = "3/5ac/265:usb-0000:c8:00.4-1:sensitivity"
        scroll = "3/5ac/265:usb-0000:c8:00.4-1:scroll_factor"
        other = "other-device:sensitivity"

        self.assertEqual(self.cli("snap-set", pointer, "1")[0], 0)
        self.assertEqual(self.cli("snap-set", scroll, "1")[0], 0)
        self.assertEqual(self.cli("snap-set", other, "1")[0], 0)
        self.assertEqual(self.cli("snap-set", pointer, "0")[0], 0)

        saved = json.loads(read_text(m.STATE_FILE))
        self.assertEqual(saved["snapSliders"], {scroll: True, other: True})
        self.assertTrue(saved["showKeyboardPointers"])
        self.assertEqual(saved["links"], {"a": ["b"]})
        self.assertEqual(self.listing()["snapSliders"], {scroll: True, other: True})

        m.cmd_keyboard_pointers("hide")
        self.assertEqual(self.listing()["snapSliders"], {scroll: True, other: True})

    def test_snap_cli_rejects_invalid_input_and_ignores_bad_state(self):
        m = self.mod
        m.save_state({"snapSliders": {"d:sensitivity": True}})
        before = read_text(m.STATE_FILE)
        with mock.patch.object(m, "log"):
            for args in [("d:sensitivity", "yes"), ("sensitivity", "1"),
                         (":sensitivity", "1"), ("d:unknown", "1"),
                         ("d\n:sensitivity", "1")]:
                code, out = self.cli("snap-set", *args)
                self.assertEqual(code, 1)
                self.assertFalse(json.loads(out)["ok"])
            self.assertEqual(self.cli("snap-set", "d:sensitivity")[0], 2)
        self.assertEqual(read_text(m.STATE_FILE), before)
        m.save_state({"snapSliders": ["bad"]})
        self.assertEqual(self.listing()["snapSliders"], {})
        m.save_state({"snapSliders": {"a:sensitivity": True, "b:sensitivity": False, "c:sensitivity": "yes"}})
        self.assertEqual(self.listing()["snapSliders"], {"a:sensitivity": True})

    def test_snap_qml_structure_and_translations(self):
        qml = read_text(QML_WIDGET)
        stack = []
        pairs = {"}": "{", ")": "(", "]": "["}
        for c in strip_js_comments_and_strings(qml):
            if c in "{([":
                stack.append(c)
            elif c in pairs:
                self.assertTrue(stack, "unexpected closing delimiter")
                self.assertEqual(stack.pop(), pairs[c])
        self.assertEqual(stack, [])
        i18n = json.loads(read_text(I18N_EN))
        self.assertEqual(i18n["slider.snap"], "Snap")
        self.assertIn("0.25", i18n["slider.snapTooltip"])
        for key in ("slider.snap", "slider.snapTooltip"):
            self.assertIn('strings.t("' + key + '")', qml)
        self.assertEqual(re.findall(r'snapKey: "([^"]+)"', qml), ["sensitivity", "scroll_factor"])
        toggle = qml.split("id: snapToggle", 1)[1].split("id: valueBox", 1)[0]
        self.assertIn("ClampedToolTip", toggle)
        self.assertIn("host: snapMouse", toggle)
        self.assertIn("shown = sr.quarterWheel(sr.displayNum, steps)", qml)

    def test_quarter_snap_math_from_qml(self):
        js_exe = shutil.which("bun") or shutil.which("node")
        if not js_exe:
            self.skipTest("node/bun not installed on PATH")
        qml = read_text(QML_WIDGET)

        def extract(name, start=0):
            match = re.search(r"function " + name + r"\([^\n]*\) \{", qml[start:])
            self.assertIsNotNone(match, name)
            begin = start + match.start()
            pos = start + match.end()
            depth = 1
            while depth:
                if qml[pos] == "{":
                    depth += 1
                elif qml[pos] == "}":
                    depth -= 1
                pos += 1
            return qml[begin:pos]

        slider_start = qml.index("component SliderRow: Column {")
        names = ["toSlider", "fromSlider", "sliderFrac", "quarterSnap",
                 "quarterWheel", "snapDrag", "snap", "parseValue", "commitTyped"]
        slider_js = "\n".join(extract(n, slider_start) for n in names)
        root_js = "\n".join(extract(n) for n in [
            "scrollDefault", "sensitivityShown", "shownToSensitivity",
            "scrollShown", "scrollMin", "scrollMax", "shownToScroll"])
        harness = """
function assert(cond, msg) { if (!cond) throw new Error(msg); }
function eq(a, b, msg) { assert(Math.abs(a-b) < 1e-9, msg + ': got ' + a + ', expected ' + b); }
var root = {};
""" + root_js + """
root.scrollDefault = scrollDefault;
var Commons = {I18n:{decimal:'.', zeroDigit:'0'}};
var editField = {text:""}; function endEdit() { sr.editing = false; }
""" + slider_js + """
var sr = {minimum:0, maximum:2, logarithmic:false, snapEnabled:false,
          origin:1, originInRange:true, originFrac:0.5, snapZone:0.03, editing:false};
""" + "\n".join("sr." + n + " = " + n + ";" for n in names) + """
sr.endEdit = function() { sr.editing = false; };
var applied = [];
sr.released = function(v) { applied.push(v); };

// Existing fine-grained behavior remains when snapping is off.
eq(sr.snapDrag(1.37), 1.37, 'fine drag');
eq(sr.snapDrag(1.02), 1, 'default drag attraction');

sr.snapEnabled = true;
[0, 0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2].forEach(function(v) {
  [-0.10, 0, 0.10].forEach(function(delta) {
    var input = Math.max(0, Math.min(2, v + delta));
    eq(sr.snapDrag(sr.toSlider(input)), v, 'pointer drag');
  });
  var raw = shownToSensitivity(sr.quarterSnap(v));
  eq(raw, v - 1, 'pointer backend mapping');
  eq(sensitivityShown(raw), v, 'pointer round trip');
});
eq(sr.snapDrag(-2), 0, 'pointer minimum');
eq(sr.snapDrag(3), 2, 'pointer maximum');
eq(sr.quarterWheel(0.75, 1), 1, 'pointer wheel to default');
eq(sr.quarterWheel(1, 1), 1.25, 'pointer wheel past default');
eq(sr.quarterWheel(1, -1), 0.75, 'pointer wheel below default');
eq(sr.quarterWheel(1.37, 1), 1.5, 'off-grid wheel up');
eq(sr.quarterWheel(1.37, -1), 1.25, 'off-grid wheel down');
eq(sr.quarterWheel(1.37, 3), 2, 'multiple wheel steps');
eq(sr.quarterWheel(1.75, -3), 1, 'multiple wheel steps down');
eq(sr.quarterWheel(0, -1), 0, 'wheel minimum');
eq(sr.quarterWheel(2, 1), 2, 'wheel maximum');

[1, 0.4, 2, 2.4, 0.1].forEach(function(def) {
  var d = {defaults:{scroll_factor:def}, values:{}};
  sr.logarithmic = true;
  sr.minimum = scrollMin(d);
  sr.maximum = scrollMax(d);
  for (var i = 0; i <= 100; i++) {
    var v = sr.minimum + (sr.maximum - sr.minimum) * i / 100;
    var got = sr.snapDrag(sr.toSlider(v));
    assert(got >= sr.minimum && got <= sr.maximum, 'scroll bounds');
    assert(Math.abs(got * 4 - Math.round(got * 4)) < 1e-9 ||
           got === sr.minimum || got === sr.maximum, 'scroll quarter step: ' + got);
  }
  [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2].forEach(function(v) {
    if (v < sr.minimum || v > sr.maximum) return;
    var got = sr.snapDrag(sr.toSlider(v + 0.08));
    if (v + 0.08 <= sr.maximum) eq(got, v, 'scroll drag ' + def);
    d.values.scroll_factor = shownToScroll(v, d);
    assert(Math.abs(scrollShown(d) - v) <= 0.001 / def, 'scroll round trip');
  });
  eq(sr.snapDrag(sr.toSlider(0.001)), sr.minimum, 'scroll minimum');
  eq(sr.snapDrag(sr.toSlider(100)), sr.maximum, 'scroll maximum');
  eq(sr.quarterWheel(0.75, 1), 1, 'scroll wheel to default');
  eq(sr.quarterWheel(1, 1), 1.25, 'scroll wheel past default');
  eq(sr.quarterWheel(1, -1), 0.75, 'scroll wheel below default');
  eq(sr.quarterWheel(sr.maximum, 4), sr.maximum, 'scroll wheel maximum');
  eq(sr.quarterWheel(sr.minimum, -4), sr.minimum, 'scroll wheel minimum');
});

// Typing keeps the exact value even while snapping is enabled.
sr.logarithmic = false; sr.minimum = 0; sr.maximum = 2;
sr.editing = true; editField.text = '1.37'; sr.commitTyped();
eq(applied[applied.length - 1], 1.37, 'typed exact value');
sr.snapEnabled = false;
eq(sr.snapDrag(1.63), 1.63, 'disabling restores fine drag');
console.log('SNAP_JS_OK');
"""
        r = subprocess.run([js_exe, "-e", harness], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr + r.stdout)
        self.assertIn("SNAP_JS_OK", r.stdout)


class TestSliderEditDismissal(unittest.TestCase):
    def test_editing_ends_on_outside_press_drag_and_wheel(self):
        qml = read_text(QML_WIDGET)
        overlay = qml.split("id: editDismissOverlay", 1)[1].split("id: column", 1)[0]
        self.assertIn("PointHandler {", overlay)
        self.assertIn("editor.containsEditorPoint(editDismissOverlay", overlay)
        self.assertIn("editor.finishEdit(!onSlider)", overlay)
        drag = qml.split("onDraggingChanged: {", 1)[1].split("onMoved:", 1)[0]
        self.assertIn("if (dragging) root.finishEditing(false)", drag)
        wheel = qml.split("id: wheelLayer", 1)[1]
        self.assertIn("root.finishEditing(false)", wheel.split("var px =", 1)[0])
        field = qml.split("id: editField", 1)[1].split("id: sliderBox", 1)[0]
        self.assertIn("onAccepted: sr.commitTyped()", field)
        self.assertIn("sr.cancelTyped()", field)
        self.assertIn("if (sr.editing && editField.activeFocus) editField.selectAll()", field)
        end = qml.split("function endEdit() {", 1)[1].split("function containsEditorPoint", 1)[0]
        self.assertIn("editField.deselect()", end)
        self.assertIn("editField.focus = false", end)


class TestSliderTicks(unittest.TestCase):
    def test_quarter_ticks_follow_slider_scale(self):
        js_exe = shutil.which("bun") or shutil.which("node")
        if not js_exe:
            self.skipTest("node/bun not installed on PATH")
        qml = read_text(QML_WIDGET)
        slider_row = qml.split("component SliderRow: Column {", 1)[1]
        match = re.search(r"readonly property var quarterTicks: (\{.*?\n    \})", slider_row, re.S)
        self.assertIsNotNone(match)
        functions = []
        for name in ("toSlider", "fromSlider", "quarterSnap"):
            f = re.search(r"function " + name + r"\([^\n]*\) \{.*?\n    \}", slider_row, re.S)
            self.assertIsNotNone(f, name)
            functions.append(f.group(0))
        self.assertIn("ticks: sr.quarterTicks", slider_row)
        self.assertIn("x: root.trackX(modelData.fraction) - width / 2", qml)
        harness = "\n".join(functions) + """
var sr={minimum:0,maximum:2,logarithmic:false};
var slider={}; sr.toSlider=toSlider;
function ticks() {
 slider.minimum=toSlider(sr.minimum);
 slider.maximum=toSlider(sr.maximum);
 slider.range=Math.max(0.0001,slider.maximum-slider.minimum);
""" + match.group(1)[1:-1] + """
}
"""
        harness += """
function assert(c,m){if(!c)throw new Error(m);}
[
 [false,0,2,[0,.25,.5,.75,1,1.25,1.5,1.75,2]],
 [true,.25,4,[.25,.5,.75,1,1.25,1.5,1.75,2,2.25,2.5,2.75,3,3.25,3.5,3.75,4]],
 [true,.34,2.08,[.5,.75,1,1.25,1.5,1.75,2]],
 [true,.25,2.5,[.25,.5,.75,1,1.25,1.5,1.75,2,2.25,2.5]]
].forEach(function(c,idx){
 sr.logarithmic=c[0];sr.minimum=c[1];sr.maximum=c[2];
 var ts=ticks();
 assert(JSON.stringify(ts.map(function(t){return t.value}))===JSON.stringify(c[3]),"tick values "+JSON.stringify(ts));
 ts.forEach(function(t){
   var f=sr.logarithmic ? Math.log(t.value/sr.minimum)/Math.log(sr.maximum/sr.minimum)
                        : (t.value-sr.minimum)/(sr.maximum-sr.minimum);
   assert(Math.abs(t.fraction-f)<1e-9,"position "+t.value);
   assert(quarterSnap(t.value)===t.value,"snap "+t.value);
   assert(t.major===(t.value%1===0),"major "+t.value);
   if(idx<2 && t.value===1) assert(Math.abs(t.fraction-.5)<1e-9,"center");
 });
});
console.log("TICKS_OK");
"""
        r = subprocess.run([js_exe, "-e", harness], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr + r.stdout)
        self.assertIn("TICKS_OK", r.stdout)


class TestWheelFlushIpcAndEscape(unittest.TestCase):
    def test_wheel_flush_targets_scrolled_device_on_tab_switch(self):
        qml = read_text(QML_WIDGET)
        self.assertIn("property string wheelDeviceId:", qml)
        self.assertIn("var targetId = sr.wheelDeviceId || sr.deviceKey", qml)
        self.assertIn("if (!sr.wheelPending) sr.wheelDeviceId = sr.deviceKey", qml)
        self.assertIn("var dev = (devId && root.deviceById(devId)) || card.dev", qml)
        self.assertIn("wheelLayer.accum = 0", qml.split("onDeviceKeyChanged:", 1)[1].split("onValueChanged:", 1)[0])

    def test_multimonitor_ipc_panel_contract_and_escape(self):
        qml = read_text(QML_WIDGET)
        self.assertIn("readonly property bool opened: popupOpen", qml)
        self.assertIn("function open() { popupOpen = true }", qml)
        self.assertIn("function close() { popupOpen = false }", qml)
        self.assertIn("root.bar.findPanelWidget(root.moduleName)", qml)
        self.assertIn('root.broadcast("close")', qml)
        ipc = qml.split("IpcHandler {", 1)[1].split("\n  }", 1)[0]
        self.assertIn("root.ipcOpen()", ipc)
        self.assertIn("root.ipcClose()", ipc)
        self.assertIn("root.ipcToggle()", ipc)

        flick = qml.split("id: panelFlick", 1)[1].split("id: editDismissOverlay", 1)[0]
        self.assertIn("Keys.onEscapePressed:", flick)
        self.assertIn("root.cancelResetConfirm()", flick)
        self.assertIn("root.addonsView = false", flick)
        self.assertIn("root.close()", flick)

        js_exe = shutil.which("bun") or shutil.which("node")
        if not js_exe:
            self.skipTest("node/bun not installed on PATH")
        # Simulate multi-monitor IPC routing behavior directly in JS
        harness = r"""
function assert(c, m) { if (!c) throw new Error(m); }
function makeWidget(name, bar) {
  var w = {
    name: name, moduleName: "jmdco.indrop", bar: bar, popupOpen: false,
    get opened() { return this.popupOpen },
    open: function() { this.popupOpen = true },
    close: function() { this.popupOpen = false },
    broadcast: function(m) {
      var list = bar.moduleWidgets(this.moduleName);
      for (var i = 0; i < list.length; i++) list[i][m]();
    },
    ipcTarget: function() {
      var found = this.bar.findPanelWidget(this.moduleName);
      return found || this;
    },
    ipcOpen: function() { this.ipcTarget().open(); },
    ipcClose: function() { this.broadcast("close"); },
    ipcToggle: function() {
      var items = this.bar.moduleWidgets(this.moduleName);
      for (var i = 0; i < items.length; i++) {
        if (items[i].opened === true) { this.ipcClose(); return; }
      }
      this.ipcOpen();
    }
  };
  return w;
}
var focused = "DP-2";
var widgets = [];
var bar = {
  moduleWidgets: function() { return widgets; },
  findPanelWidget: function() {
    for (var i = 0; i < widgets.length; i++) if (widgets[i].name === focused) return widgets[i];
    return widgets[0];
  }
};
var w1 = makeWidget("DP-1", bar);
var w2 = makeWidget("DP-2", bar);
widgets.push(w1, w2);
// IPC always arrives on first monitor's widget (w1), but focused monitor is DP-2 (w2)
w1.ipcToggle();
assert(!w1.opened && w2.opened, "toggle must open focused monitor DP-2");
// Focus switches to DP-1; toggle must close DP-2 rather than opening a second popup on DP-1
focused = "DP-1";
w1.ipcToggle();
assert(!w1.opened && !w2.opened, "toggle while open on DP-2 must close DP-2");
w1.ipcOpen();
assert(w1.opened && !w2.opened, "open must target focused monitor DP-1");
w1.ipcClose();
assert(!w1.opened && !w2.opened, "close must broadcast to all monitors");
console.log("IPC_JS_OK");
"""
        r = subprocess.run([js_exe, "-e", harness], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr + r.stdout)
        self.assertIn("IPC_JS_OK", r.stdout)


if __name__ == "__main__":
    unittest.main()

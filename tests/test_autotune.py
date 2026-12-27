#!/usr/bin/env python3
"""Regression and behavior tests for InDrop's opt-in adaptive trackpad tuner."""
import importlib.machinery
import importlib.util
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
AUTOTUNE_BIN = os.path.join(REPO_ROOT, "addons", "trackpad-autotune", "bin", "indrop-autotune")
AUTOTUNE_QML = os.path.join(REPO_ROOT, "addons", "trackpad-autotune", "CardSection.qml")
INDROP_BIN = os.path.join(REPO_ROOT, "bin", "indrop")
QML_WIDGET = os.path.join(REPO_ROOT, "BarWidget.qml")
I18N_EN = os.path.join(REPO_ROOT, "i18n", "en.json")


def load_module(name, path):
    loader = importlib.machinery.SourceFileLoader(name, path)
    spec = importlib.util.spec_from_loader(name, loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


def make_move(ts, dist=12.0, flag="", dx=12.0, dy=0.0):
    return {
        "ts": ts, "kind": "move", "fingers": 1, "duration": 0.2,
        "dist": dist, "peak": 60.0, "dx": dx, "dy": dy, "flag": flag, "device": "pad1",
    }


def make_scroll(ts, dist=15.0, flag="", dy=15.0):
    return {
        "ts": ts, "kind": "scroll", "fingers": 2, "duration": 0.25,
        "dist": dist, "peak": 50.0, "dx": 0.0, "dy": dy, "flag": flag, "device": "pad1",
    }


def feed_stroke(pad, t0, points, fingers=1, step_dt=0.02):
    """Feed a synthetic multi-touch contact sequence into Pad."""
    t = t0
    for idx, (x, y) in enumerate(points):
        for slot in range(fingers):
            pad.feed(pad_mod.EV_ABS, pad_mod.ABS_MT_SLOT, slot, t)
            if idx == 0:
                pad.feed(pad_mod.EV_ABS, pad_mod.ABS_MT_TRACKING_ID, 100 + slot, t)
            pad.feed(pad_mod.EV_ABS, pad_mod.ABS_MT_POSITION_X, int(x + slot * 200), t)
            pad.feed(pad_mod.EV_ABS, pad_mod.ABS_MT_POSITION_Y, int(y), t)
        pad.feed(pad_mod.EV_SYN, pad_mod.SYN_REPORT, 0, t)
        t += step_dt
    for slot in range(fingers):
        pad.feed(pad_mod.EV_ABS, pad_mod.ABS_MT_SLOT, slot, t)
        pad.feed(pad_mod.EV_ABS, pad_mod.ABS_MT_TRACKING_ID, -1, t)
    pad.feed(pad_mod.EV_SYN, pad_mod.SYN_REPORT, 0, t)
    return t


pad_mod = load_module("indrop_autotune_shared", AUTOTUNE_BIN)


class TestEvdevKinematics(unittest.TestCase):
    def setUp(self):
        self.mod = load_module("indrop_autotune_kin", AUTOTUNE_BIN)
        self.pad = self.mod.Pad(
            {"device": "pad1", "multitouch": True, "sizeMm": (100.0, 60.0)},
            {"x": {"min": 0, "max": 1000, "res": 10}, "y": {"min": 0, "max": 600, "res": 10}},
            0.0,
        )

    def test_overshoot_correction_and_restroke_detection(self):
        # Long right move (20 mm), followed 0.15 s later by short 3.5 mm reverse move -> correction
        t = feed_stroke(self.pad, 1.0, [(100, 300), (200, 300), (300, 300)], fingers=1)
        t = feed_stroke(self.pad, t + 0.15, [(300, 300), (282, 300), (265, 300)], fingers=1)
        # Wait 1.0 s, then two long right moves 0.2 s apart -> restroke
        t = feed_stroke(self.pad, t + 1.0, [(100, 300), (200, 300), (250, 300)], fingers=1)
        t = feed_stroke(self.pad, t + 0.20, [(100, 300), (200, 300), (250, 300)], fingers=1)

        sessions, moving = self.pad.take_sessions()
        self.assertGreater(moving, 0.0)
        self.assertEqual(len(sessions), 4)
        self.assertEqual([s["kind"] for s in sessions], ["move", "move", "move", "move"])
        self.assertEqual(sessions[1]["flag"], "correction")
        self.assertEqual(sessions[3]["flag"], "restroke")

    def test_scroll_reversal_and_scroll_restroke_detection(self):
        # Two-finger scroll down 20 mm, followed 0.2 s later by 5 mm scroll up -> scrollCorrection
        t = feed_stroke(self.pad, 1.0, [(200, 100), (200, 200), (200, 300)], fingers=2)
        t = feed_stroke(self.pad, t + 0.20, [(200, 300), (200, 250)], fingers=2)
        # Wait 1.0 s, then two long 15 mm scrolls in same direction -> scrollRestroke
        t = feed_stroke(self.pad, t + 1.0, [(200, 100), (200, 200), (200, 250)], fingers=2)
        t = feed_stroke(self.pad, t + 0.20, [(200, 100), (200, 200), (200, 250)], fingers=2)

        sessions, _ = self.pad.take_sessions()
        self.assertEqual([s["kind"] for s in sessions], ["scroll", "scroll", "scroll", "scroll"])
        self.assertEqual(sessions[1]["flag"], "scrollCorrection")
        self.assertEqual(sessions[3]["flag"], "scrollRestroke")


class TestTuningLoopPrinciples(unittest.TestCase):
    def setUp(self):
        self.mod = load_module("indrop_autotune_opt", AUTOTUNE_BIN)
        self.base_cur = {
            "device": "pad1",
            "sensitivity": 0.0,
            "scroll_factor": 0.4,
            "scroll_default": 0.4,
            "accel_profile": "adaptive",
        }

    def test_high_overshoots_nudge_sensitivity_down_and_queue_scroll(self):
        # 220 long moves with 30% overshoots + 50 scrolls with 40% reversals
        sessions = [make_move(100 + i, flag="correction" if i < 66 else "") for i in range(220)]
        sessions += [make_scroll(500 + i, flag="scrollCorrection" if i < 20 else "") for i in range(50)]
        p = self.mod.propose(self.base_cur, sessions, moving_seconds=400.0, log=[], now=1000.0)

        self.assertEqual(p["verdict"], "nudge")
        self.assertEqual(p["confidence"], "medium")
        # Strictly ONE change per pass: sensitivity first, scroll_factor queued!
        self.assertEqual(len(p["changes"]), 1)
        self.assertEqual(p["changes"][0]["key"], "sensitivity")
        self.assertEqual(p["changes"][0]["to"], -0.08)
        self.assertEqual(len(p["queued"]), 1)
        self.assertEqual(p["queued"][0]["key"], "scroll_factor")

    def test_high_restrokes_nudge_sensitivity_up(self):
        sessions = [make_move(100 + i, flag="restroke" if i < 44 else "") for i in range(220)]
        p = self.mod.propose(self.base_cur, sessions, moving_seconds=400.0, log=[], now=1000.0)
        self.assertEqual(p["verdict"], "nudge")
        self.assertEqual(p["changes"][0]["key"], "sensitivity")
        self.assertEqual(p["changes"][0]["to"], 0.08)

    def test_both_overshoot_and_restroke_cancel_on_adaptive_but_suggest_adaptive_on_flat(self):
        sessions = [
            make_move(100 + i, flag="correction" if i < 60 else ("restroke" if i < 100 else ""))
            for i in range(220)
        ]
        p_adapt = self.mod.propose(self.base_cur, sessions, moving_seconds=400.0, log=[], now=1000.0)
        self.assertEqual(p_adapt["changes"], [])
        self.assertTrue(any("cancel" in n for n in p_adapt["notes"]))

        flat_cur = dict(self.base_cur, accel_profile="flat")
        p_flat = self.mod.propose(flat_cur, sessions, moving_seconds=400.0, log=[], now=1000.0)
        self.assertEqual(p_flat["verdict"], "nudge")
        self.assertEqual(p_flat["changes"][0]["key"], "accel_profile")
        self.assertEqual(p_flat["changes"][0]["to"], "adaptive")

    def test_judge_watches_then_keeps_or_undoes_and_holds(self):
        # Applied sensitivity 0.0 -> -0.08 at ts=1000 when correctionRate was 0.30
        applied_entry = {
            "ts": 1000.0,
            "applied": True,
            "device": "pad1",
            "changes": [{
                "key": "sensitivity",
                "label": "Pointer speed",
                "from": 0.0,
                "to": -0.08,
                "direction": "down",
                "watch": self.mod.watch_for("sensitivity", "down"),
            }],
            "evidence": {"moves": 220, "longMoves": 220, "correctionRate": 0.30, "restrokeRate": 0.05},
            "watch": self.mod.watch_for("sensitivity", "down"),
        }
        cur_after = dict(self.base_cur, sensitivity=-0.08)

        # Too few moves since ts=1000 -> watching, nothing new proposed
        short_sessions = [make_move(1010 + i, flag="correction" if i < 20 else "") for i in range(50)]
        p_watch = self.mod.propose(cur_after, short_sessions, moving_seconds=60.0, log=[applied_entry], now=1200.0)
        self.assertEqual(p_watch["verdict"], "watching")
        self.assertEqual(p_watch["changes"], [])

        # Enough moves, correctionRate dropped 30% -> 15% -> kept!
        good_sessions = [make_move(1010 + i, flag="correction" if i < 25 else "") for i in range(170)]
        p_kept = self.mod.propose(cur_after, good_sessions, moving_seconds=220.0, log=[applied_entry], now=1500.0)
        self.assertEqual(p_kept["previous"]["judgement"], "kept")
        self.assertNotEqual(p_kept["verdict"], "undo")

        # Enough moves, correctionRate stayed 30% -> undo proposed with logged reason!
        bad_sessions = [make_move(1010 + i, flag="correction" if i < 51 else "") for i in range(170)]
        p_undo = self.mod.propose(cur_after, bad_sessions, moving_seconds=220.0, log=[applied_entry], now=1500.0)
        self.assertEqual(p_undo["verdict"], "undo")
        self.assertEqual(p_undo["previous"]["judgement"], "undo")
        self.assertEqual(p_undo["changes"][0]["to"], 0.0)
        self.assertIn("did not improve", p_undo["changes"][0]["reason"].lower())

        # Manual override: user moved slider to 0.25 -> overridden, no undo!
        manual_cur = dict(self.base_cur, sensitivity=0.25)
        p_over = self.mod.propose(manual_cur, bad_sessions, moving_seconds=220.0, log=[applied_entry], now=1500.0)
        self.assertEqual(p_over["previous"]["judgement"], "overridden")
        self.assertNotEqual(p_over["verdict"], "undo")

        # Hold after undo: suppresses same nudge until 220 moves ask for it again
        undo_entry = {
            "ts": 1600.0,
            "applied": True,
            "undo": True,
            "device": "pad1",
            "changes": [{"key": "sensitivity", "label": "Pointer speed", "from": -0.08, "to": 0.0, "direction": "undo", "undo": True}],
            "hold": {"key": "sensitivity", "direction": "down", "moves": 250, "scrolls": 0},
        }
        re_sessions = [make_move(1610 + i, flag="correction" if i < 70 else "") for i in range(210)]
        p_held = self.mod.propose(self.base_cur, re_sessions, moving_seconds=400.0, log=[applied_entry, undo_entry], now=2000.0)
        self.assertEqual(p_held["changes"], [])
        self.assertTrue(any("waiting for" in n for n in p_held["notes"]))

    def test_auto_apply_end_to_end_and_undo(self):
        with tempfile.TemporaryDirectory() as td:
            self.mod.STATE_DIR = self.mod.Path(td)
            self.mod.DB_PATH = self.mod.STATE_DIR / "autotune.db"
            self.mod.STATE_FILE = self.mod.STATE_DIR / "autotune-state.json"
            self.mod.LOG_FILE = self.mod.STATE_DIR / "autotune-log.json"
            self.mod.STATUS_FILE = self.mod.STATE_DIR / "autotune-status.json"
            self.mod.save_state({"enabled": True, "autoApply": True, "seenAuto": {}})

            db = self.mod.db_open()
            try:
                # Seed 220 high-overshoot moves + 400s motion
                batch = [
                    {
                        "wall": 1000.0 + i, "kind": "move", "fingers": 1, "duration": 0.2,
                        "dist": 12.0, "peak": 60.0, "dx": 12.0, "dy": 0.0,
                        "flag": "correction" if i < 70 else "", "device": "pad1",
                    }
                    for i in range(220)
                ]
                self.mod.record_batch(db, batch, {"pad1": 400.0}, now=1300.0)

                dev = {
                    "id": "pad1", "kind": "touchpad",
                    "values": {"sensitivity": 0.0, "scroll_factor": 0.4, "accel_profile": "adaptive"},
                    "defaults": {"sensitivity": 0.0, "scroll_factor": 0.4, "accel_profile": ""},
                }
                applied_calls = []
                with mock.patch.object(self.mod, "apply_via_indrop", side_effect=lambda d, ch: (applied_calls.append((d, ch)) or (True, ""))), \
                     mock.patch.object(self.mod, "notify"):
                    p = self.mod.evaluate_device(db, dev, allow_auto=True, now=1400.0)

                self.assertEqual(p["verdict"], "applied")
                self.assertIsNotNone(p["autoNote"])
                self.assertEqual(len(applied_calls), 1)
                self.assertEqual(applied_calls[0][1][0]["key"], "sensitivity")
                self.assertEqual(applied_calls[0][1][0]["to"], -0.08)

                # Undo reverts back to 0.0 via indrop
                dev_after = dict(dev, values={"sensitivity": -0.08, "scroll_factor": 0.4, "accel_profile": "adaptive"})
                with mock.patch.object(self.mod, "indrop_list_devices", return_value=[dev_after]), \
                     mock.patch.object(self.mod, "apply_via_indrop", side_effect=lambda d, ch: (applied_calls.append((d, ch)) or (True, ""))), \
                     mock.patch.object(self.mod, "probe_touchpad_access", return_value=("ok", 1, ["pad1"], [])), \
                     mock.patch.object(self.mod, "service_status", return_value="active"):
                    res = self.mod.cmd_undo("pad1")

                self.assertTrue(res["ok"])
                self.assertTrue(res["undone"])
                self.assertEqual(applied_calls[-1][1][0]["to"], 0.0)
            finally:
                db.close()

    def test_udev_rule_is_touchpad_only(self):
        p = subprocess.run([AUTOTUNE_BIN, "udev-rule"], capture_output=True, text=True)
        self.assertEqual(p.returncode, 0)
        self.assertIn('ENV{ID_INPUT_TOUCHPAD}=="1"', p.stdout)
        self.assertIn('TAG+="uaccess"', p.stdout)
        self.assertNotIn("ID_INPUT_KEYBOARD", p.stdout)


class TestQmlAndIndropWiring(unittest.TestCase):
    def test_addon_card_qml_and_manifest_exist(self):
        with open(AUTOTUNE_QML, encoding="utf-8") as f:
            qml = f.read()
        self.assertIn("Adaptive trackpad tuning", qml)
        self.assertIn("Grant touchpad access", qml)
        self.assertIn("Revoke access", qml)

    def test_indrop_addons_run_and_zero_overhead_default(self):
        with tempfile.TemporaryDirectory() as td:
            env = dict(
                os.environ,
                XDG_DATA_HOME=os.path.join(td, "data"),
                XDG_STATE_HOME=os.path.join(td, "state"),
                XDG_CONFIG_HOME=os.path.join(td, "config"),
                XDG_CACHE_HOME=os.path.join(td, "cache"),
            )
            repo = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
            with open(os.path.join(repo, "addons", "catalog.json"), encoding="utf-8") as f:
                entry = next(a for a in json.load(f)["addons"] if a["id"] == "trackpad-autotune")
            cached = os.path.join(env["XDG_CACHE_HOME"], "indrop", "addons",
                                  f"{entry['id']}-{entry['version']}.tar.gz")
            subprocess.run(
                [sys.executable, os.path.join(repo, "scripts", "build-addon.py"),
                 "addons/trackpad-autotune", cached],
                check=True, capture_output=True, text=True,
            )
            p_inst = subprocess.run([INDROP_BIN, "addons", "install", "trackpad-autotune"], env=env, capture_output=True, text=True)
            self.assertEqual(p_inst.returncode, 0, p_inst.stdout + p_inst.stderr)
            p = subprocess.run([INDROP_BIN, "addons", "run", "trackpad-autotune", "udev-rule"], env=env, capture_output=True, text=True)
            self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
            res = json.loads(p.stdout)
            self.assertTrue(res["ok"])
            self.assertIn("ID_INPUT_TOUCHPAD", res["result"]["stdout"])
            self.assertEqual(res["addons"]["installed"][0]["status"], {})


if __name__ == "__main__":
    unittest.main()

#!/usr/bin/env python3
"""Tests for keyboard navigation in BarWidget.qml."""
import os
import re
import shutil
import subprocess
import unittest

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
QML_WIDGET = os.path.join(REPO_ROOT, "BarWidget.qml")


class TestKeyboardNavigation(unittest.TestCase):
    def test_controls_are_focusable_and_handle_keys(self):
        with open(QML_WIDGET, encoding="utf-8") as f:
            qml = f.read()

        # ChoiceRow enables Omarchy ButtonGroup native Tab / h,l / Left,Right / Enter,Space navigation
        choice_row = qml.split("component ChoiceRow: Column {", 1)[1].split("component SectionBox:", 1)[0]
        self.assertIn("focusable: true", choice_row)
        self.assertNotIn("focusable: false", choice_row)

        # SwitchRow supports Tab focus, focus border, and Space/Enter toggle
        switch_row = qml.split("component SwitchRow: Item {", 1)[1].split("component DragSlider:", 1)[0]
        self.assertIn("activeFocusOnTab: visible", switch_row)
        self.assertIn("Keys.onSpacePressed:", switch_row)
        self.assertIn("Keys.onReturnPressed:", switch_row)
        self.assertIn('sw.activeFocus ? "focus" : "hover-cursor"', switch_row)

        # Slider supports Tab focus, Left/Right/h/l, Home/End, 0/Backspace reset, Enter/Space inline edit
        slider_block = qml.split("id: slider", 1)[1].split("id: wheelLayer", 1)[0]
        self.assertIn("activeFocusOnTab: sr.visible", slider_block)
        self.assertIn("Qt.Key_Left", slider_block)
        self.assertIn("Qt.Key_Right", slider_block)
        self.assertIn("Qt.Key_H", slider_block)
        self.assertIn("Qt.Key_L", slider_block)
        self.assertIn("Qt.Key_Home", slider_block)
        self.assertIn("Qt.Key_End", slider_block)
        self.assertIn("sr.beginEdit()", slider_block)

        # Panel auto-scrolls focused controls into view
        self.assertIn("function ensureVisible(item)", qml)

        # Every Button inside BarWidget.qml has focusable: true
        for m in re.finditer(r"\bButton\s*\{", qml):
            # Walk matching braces for this Button block
            pos = m.end()
            depth = 1
            while pos < len(qml) and depth:
                if qml[pos] == "{":
                    depth += 1
                elif qml[pos] == "}":
                    depth -= 1
                pos += 1
            block = qml[m.start():pos]
            self.assertIn("focusable: true", block, f"Button missing focusable: true:\n{block[:160]}")

    def test_slider_step_by_key_math(self):
        js_exe = shutil.which("bun") or shutil.which("node")
        if not js_exe:
            self.skipTest("node/bun not installed on PATH")
        with open(QML_WIDGET, encoding="utf-8") as f:
            qml = f.read()

        def extract(name, start):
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
        funcs = "\n".join(extract(n, slider_start) for n in (
            "toSlider", "fromSlider", "quarterWheel", "snap", "stepByKey", "applyKeyValue"
        ))
        harness = funcs + r"""
function assert(c, m) { if (!c) throw new Error(m); }
function eq(a, b, m) { assert(Math.abs(a - b) < 1e-9, m + ": got " + a + ", expected " + b); }
var slider = { minimum: 0, maximum: 2, step: 0.05, liveValue: 1 };
var wheelApply = { restarts: 0, restart: function() { this.restarts++; } };
var sr = {
  minimum: 0, maximum: 2, logarithmic: false, snapEnabled: false,
  displayNum: 1.0, deviceKey: "dev-1", wheelPending: false, wheelDeviceId: "",
  animateDisplay: true
};
sr.toSlider = toSlider; sr.fromSlider = fromSlider; sr.quarterWheel = quarterWheel; sr.snap = snap;

stepByKey(1, false);
eq(sr.displayNum, 1.05, "normal step right");
assert(sr.wheelDeviceId === "dev-1" && sr.wheelPending && wheelApply.restarts === 1, "debounce armed");

stepByKey(-1, true);
eq(sr.displayNum, 1.04, "shift fine step left");

sr.snapEnabled = true;
stepByKey(1, false);
eq(sr.displayNum, 1.25, "quarter snap step right");

stepByKey(1, true);
eq(sr.displayNum, 1.26, "shift overrides quarter snap for fine adjustment");
console.log("KB_SLIDER_OK");
"""
        r = subprocess.run([js_exe, "-e", harness], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr + r.stdout)
        self.assertIn("KB_SLIDER_OK", r.stdout)


if __name__ == "__main__":
    unittest.main()

#!/usr/bin/env python3
"""Tests for atomic Hyprland loader installation and stale loader drift detection."""
import contextlib
import importlib.machinery
import importlib.util
import io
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
    loader = importlib.machinery.SourceFileLoader("indrop_loader_sync_mod", INDROP_BIN)
    spec = importlib.util.spec_from_loader("indrop_loader_sync_mod", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


class TestLoaderSync(unittest.TestCase):
    def test_loader_outdated_detects_drift_and_install_writes_atomically(self):
        mod = load_indrop()
        with tempfile.TemporaryDirectory() as td:
            mod.HYPR_DIR = td
            real_dest = os.path.join(td, "real-indrop.lua")
            mod.LOADER_DEST = os.path.join(td, "indrop.lua")
            mod.HYPRLAND_LUA = os.path.join(td, "hyprland.lua")

            with open(mod.HYPRLAND_LUA, "w", encoding="utf-8") as f:
                f.write('require("default.hypr.require_optional").module("hypr.indrop")\n')

            # Missing loader is not installed and not outdated
            self.assertFalse(mod.loader_installed())
            self.assertFalse(mod.loader_outdated())

            # Stale symlinked loader reports outdated
            with open(real_dest, "w", encoding="utf-8") as f:
                f.write("-- old indrop loader\n")
            os.symlink(real_dest, mod.LOADER_DEST)

            self.assertTrue(mod.loader_installed())
            self.assertTrue(mod.loader_outdated())

            out = io.StringIO()
            with contextlib.redirect_stdout(out):
                code = mod.main(["status"])
            self.assertEqual(code, 0)
            status = json.loads(out.getvalue())
            self.assertTrue(status["persisting"])
            self.assertTrue(status["loaderOutdated"])

            # cmd_list includes loaderOutdated
            with mock.patch.object(mod, "build_devices", return_value=([], True)), \
                 mock.patch.object(mod, "update_links", side_effect=lambda d: d), \
                 mock.patch.object(mod, "sync_links", side_effect=lambda d: d), \
                 mock.patch.object(mod, "with_values", side_effect=lambda d: d), \
                 mock.patch.object(mod, "build_addons_payload", return_value={}):
                listed = mod.cmd_list()
            self.assertTrue(listed["loaderOutdated"])

            # Re-running install-hypr backs up, preserves symlink via atomic_write, and clears drift
            with mock.patch.object(mod, "run", return_value=(0, "", "")):
                res = mod.cmd_install_hypr()
            self.assertTrue(res["ok"])
            self.assertEqual(len(res["backups"]), 1)
            self.assertTrue(os.path.islink(mod.LOADER_DEST), "install-hypr replaced symlink with regular file")
            self.assertFalse(mod.loader_outdated())
            with open(mod.LOADER_SRC, encoding="utf-8") as src, open(real_dest, encoding="utf-8") as dst:
                self.assertEqual(src.read(), dst.read())

    def test_barwidget_loader_outdated_banner_and_i18n(self):
        with open(QML_WIDGET, encoding="utf-8") as f:
            qml = f.read()
        with open(I18N_EN, encoding="utf-8") as f:
            i18n = json.load(f)
        self.assertIn("persist.outdated", i18n)
        self.assertIn("persist.update", i18n)
        self.assertIn("property bool loaderOutdated: false", qml)
        self.assertIn("root.loaderOutdated = !!r.loaderOutdated", qml)
        self.assertIn('strings.t("persist.outdated")', qml)
        self.assertIn('strings.t("persist.update")', qml)


if __name__ == "__main__":
    unittest.main()

#!/usr/bin/env python3
"""The keys the panel declares in plugin.toml must be exactly the keys its onKey handles.

The Luau suites call onKey() directly, so they cannot notice a chord that the host would never
deliver: handled in code but missing from capture_keys, declared but never handled, or spelled
in a form the host does not produce (Shift+Tab arrives as shift+iso_left_tab, not shift+tab).
"""
import os
import re
import tomllib
import unittest
from pathlib import Path

PLUGIN = Path(os.environ.get("PLUGIN_DIR") or Path(__file__).resolve().parent.parent / "drift")

# Spellings checked against the host's own chord parser and matcher (lib/core/input/key_chord.cpp,
# compiled and run by tests/host-checks). Anything outside this list needs checking again there.
VERIFIED = {
    "up", "down", "left", "right", "tab", "shift+iso_left_tab", "ctrl+tab", "ctrl+shift+iso_left_tab",
    "page_up", "page_down", "home", "end", "return", "kp_enter", "del",
}
# Look plausible, but the host rejects them or never delivers them for the real key press.
KNOWN_BAD = {"pageup", "page-up", "shift+tab", "enter", "delete"}


def declared():
    with (PLUGIN / "plugin.toml").open("rb") as f:
        panels = tomllib.load(f).get("panel", [])
    keys = []
    for panel in panels:
        keys += panel.get("capture_keys", [])
    return keys


def handled():
    src = (PLUGIN / "panel.luau").read_text()
    actions = re.search(r"^local KEY_ACTIONS = \{\n(.*?)^\}", src, re.S | re.M)
    if actions is None:
        raise AssertionError("KEY_ACTIONS table not found in panel.luau")
    chords = re.findall(r'^  (?:\["([^"]+)"\]|(\w+)) = "[^"]+",$', actions.group(1), re.M)
    return {quoted or bare for quoted, bare in chords}


class CaptureKeys(unittest.TestCase):
    def test_every_declared_chord_is_handled_and_every_handled_chord_is_declared(self):
        d, h = set(declared()), handled()
        self.assertEqual(d - h, set(), "declared in plugin.toml but onKey ignores them")
        self.assertEqual(h - d, set(), "handled by onKey but never declared, so the host will not deliver them")

    def test_no_chord_is_declared_twice(self):
        keys = declared()
        self.assertEqual(len(keys), len(set(keys)))

    def test_declared_chords_use_spellings_verified_against_the_host(self):
        d = set(declared())
        self.assertEqual(d & KNOWN_BAD, set(), "spellings the host rejects or never matches")
        self.assertEqual(d - VERIFIED, set(), "not yet checked with tests/host-checks")

    def test_onKey_treats_pressed_as_the_boolean_the_host_passes(self):
        src = (PLUGIN / "panel.luau").read_text()
        self.assertRegex(src, r"pressed\s*==\s*true", "onKey must accept the boolean the host passes")


if __name__ == "__main__":
    unittest.main(verbosity=2)

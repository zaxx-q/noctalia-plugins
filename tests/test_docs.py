#!/usr/bin/env python3
"""The README and the niri keybinds must describe the commands the service really has.

A bind that spawns a mistyped command fails silently when pressed, and a README that lists a
command that no longer exists (or misses one that does) misleads. Both are checked against the
COMMANDS table in service.luau, in both directions.
"""
import os
import re
import tomllib
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PLUGIN = Path(os.environ.get("PLUGIN_DIR") or ROOT / "drift")
KEYBINDS = ROOT / "contrib" / "niri-drift-binds.kdl"


def service_commands():
    src = (PLUGIN / "service.luau").read_text()
    table = re.search(r"^local COMMANDS = \{\n(.*?)^\}", src, re.S | re.M).group(1)
    names = set()
    for line in table.splitlines():
        m = re.match(r'^  (?:\["([a-z-]+)"\]|([a-z]+)) = ', line)  # two-space indent: top-level entries only
        if m:
            names.add(m.group(1) or m.group(2))
    return names


def readme_commands():
    """Command names in the first column of the README's Commands table."""
    readme = (PLUGIN / "README.md").read_text()
    section = readme[readme.index("### Commands"):readme.index("### Keybinds")]
    names = set()
    for row in re.findall(r"^\| (.+?) \|", section, re.M):
        if row.strip() in ("Command", "---"):
            continue
        names |= set(re.findall(r"`([a-z-]+)`", row))
    return names


def plugin_id():
    with (PLUGIN / "plugin.toml").open("rb") as f:
        return tomllib.load(f)["id"]


class Docs(unittest.TestCase):
    def test_the_command_table_was_found(self):
        self.assertGreaterEqual(len(service_commands()), 15)

    def test_readme_lists_every_command_and_only_real_ones(self):
        real, documented = service_commands(), readme_commands()
        self.assertEqual(real - documented, set(), "commands the README does not mention")
        self.assertEqual(documented - real, set(), "README lists commands the service does not have")

    def test_every_keybind_runs_a_real_command_on_this_plugin(self):
        text = KEYBINDS.read_text()
        real, pid = service_commands(), plugin_id()
        service_calls = re.findall(r'"msg" "plugin" "([^"]+)" "all" "([^"]+)"', text)
        self.assertTrue(service_calls, "no service binds found")
        for target, command in service_calls:
            self.assertEqual(target, pid + ":service", f"bind for {command!r} targets the wrong plugin")
            self.assertIn(command, real, f"bind runs {command!r}, which the service does not have")

    def test_the_browser_bind_targets_the_panel_the_manifest_declares(self):
        with (PLUGIN / "plugin.toml").open("rb") as f:
            panels = [p["id"] for p in tomllib.load(f)["panel"]]
        calls = re.findall(r'"panel-toggle" "([^"]+)"', KEYBINDS.read_text())
        self.assertEqual(calls, [f"{plugin_id()}:{p}" for p in panels])

    def test_no_chord_is_bound_twice_in_the_keybinds_file(self):
        chords = re.findall(r"^(?://)?\s*((?:[A-Za-z]+\+)*[A-Za-z]+)\s+hotkey-overlay-title", KEYBINDS.read_text(), re.M)
        norm = ["+".join(sorted(c.lower().split("+")[:-1]) + [c.lower().split("+")[-1]]) for c in chords]
        self.assertEqual(len(norm), len(set(norm)), "a chord appears twice")


if __name__ == "__main__":
    unittest.main(verbosity=2)

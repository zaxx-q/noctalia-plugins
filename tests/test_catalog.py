#!/usr/bin/env python3
"""Tests for scripts/update-catalog.py, run against throwaway copies of the repo layout."""
import shutil
import subprocess
import sys
import tempfile
import tomllib
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "scripts" / "update-catalog.py"

MANIFEST = '''id = "tester/{name}"
name = "{name}"
version = "{version}"
plugin_api = 43
author = "tester"
license = "MIT"
icon = "photo"
description = "A plugin used by the tests."
tags = ["a", "b"]
'''


class CatalogTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp())
        (self.root / "scripts").mkdir()
        shutil.copy(SCRIPT, self.root / "scripts" / "update-catalog.py")
        self.addCleanup(shutil.rmtree, self.root, ignore_errors=True)

    def plugin(self, name="alpha", version="1.0.0", dirname=None):
        d = self.root / (dirname or name)
        d.mkdir(exist_ok=True)
        (d / "plugin.toml").write_text(MANIFEST.format(name=name, version=version))

    def run_script(self, *args):
        return subprocess.run([sys.executable, str(self.root / "scripts" / "update-catalog.py"), *args], capture_output=True, text=True)

    def catalog(self):
        with (self.root / "catalog.toml").open("rb") as f:
            return tomllib.load(f)["plugin"]

    def test_generates_one_row_per_plugin_with_every_field(self):
        self.plugin("alpha")
        self.plugin("beta", "2.1.0")
        self.assertEqual(self.run_script().returncode, 0)
        rows = self.catalog()
        self.assertEqual([r["id"] for r in rows], ["tester/alpha", "tester/beta"])
        self.assertEqual(rows[1]["version"], "2.1.0")
        self.assertEqual(rows[0]["tags"], ["a", "b"])
        for key in ("updated_at", "added_at", "plugin_api", "license", "icon", "description", "author"):
            self.assertIn(key, rows[0])

    def test_check_detects_drift_and_regeneration_fixes_it(self):
        self.plugin("alpha")
        self.run_script()
        self.assertEqual(self.run_script("--check").returncode, 0)
        self.plugin("alpha", version="1.1.0")
        result = self.run_script("--check")
        self.assertEqual(result.returncode, 1)
        self.assertIn("tester/alpha", result.stderr)
        self.run_script()
        self.assertEqual(self.run_script("--check").returncode, 0)
        self.assertEqual(self.catalog()[0]["version"], "1.1.0")

    def test_check_flags_a_plugin_missing_from_the_catalog(self):
        self.plugin("alpha")
        self.run_script()
        self.plugin("beta")
        self.assertEqual(self.run_script("--check").returncode, 1)

    def test_timestamps_survive_regeneration_without_git(self):
        self.plugin("alpha")
        self.run_script()
        text = (self.root / "catalog.toml").read_text().replace("updated_at = ", "updated_at = 1")
        (self.root / "catalog.toml").write_text(text)
        stamped = self.catalog()[0]["updated_at"]
        self.run_script()
        self.assertEqual(self.catalog()[0]["updated_at"], stamped)

    def test_timestamps_come_from_git_history(self):
        self.plugin("alpha")
        env = ["-c", "user.name=t", "-c", "user.email=t@example.invalid", "-c", "commit.gpgsign=false"]
        subprocess.run(["git", "init", "-q", str(self.root)], check=True)
        subprocess.run(["git", "-C", str(self.root), "add", "."], check=True)
        stamp = "2020-01-01T00:00:00Z"
        subprocess.run(["git", "-C", str(self.root), *env, "commit", "-q", "-m", "one", f"--date={stamp}"], check=True,
                       env={"GIT_COMMITTER_DATE": stamp, "PATH": "/usr/bin:/bin"})
        self.run_script()
        row = self.catalog()[0]
        self.assertEqual(row["added_at"], 1577836800)
        self.assertEqual(row["updated_at"], 1577836800)

    def test_directory_must_match_the_id_suffix(self):
        self.plugin("alpha", dirname="wrong")
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("directory must be named", result.stderr)

    def test_a_manifest_missing_fields_is_rejected(self):
        d = self.root / "alpha"
        d.mkdir()
        (d / "plugin.toml").write_text('id = "tester/alpha"\nname = "Alpha"\n')
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("missing", result.stderr)

    def test_the_real_catalog_is_in_sync(self):
        real = Path(__file__).resolve().parent.parent
        result = subprocess.run([sys.executable, str(real / "scripts" / "update-catalog.py"), "--check"], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)

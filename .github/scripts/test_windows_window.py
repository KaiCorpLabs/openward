#!/usr/bin/env python3
"""python3 .github/scripts/test_windows_window.py

What can be tried without Windows: that the script is well formed, and that
it opens nothing out of a runner. The rest, the app's job does.
"""

import os
import pathlib
import shutil
import subprocess
import unittest

SCRIPT = pathlib.Path(__file__).parent / "windows-window.ps1"


@unittest.skipUnless(shutil.which("pwsh"), "no PowerShell here")
class WindowsWindow(unittest.TestCase):
    def test_it_parses(self):
        check = (
            "$e = $null; $t = $null;"
            "[void][System.Management.Automation.Language.Parser]::ParseFile("
            "$env:SCRIPT, [ref]$t, [ref]$e);"
            "$e | ForEach-Object { $_.ToString() }; exit $e.Count"
        )
        done = subprocess.run(
            ["pwsh", "-NoProfile", "-Command", check],
            env={**os.environ, "SCRIPT": str(SCRIPT.resolve())},
            capture_output=True,
            text=True,
        )
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)

    def test_it_refuses_out_of_a_runner(self):
        env = {k: v for k, v in os.environ.items() if k != "GITHUB_ACTIONS"}
        done = subprocess.run(
            ["pwsh", "-NoProfile", "-File", str(SCRIPT)], env=env, capture_output=True, text=True
        )
        self.assertNotEqual(done.returncode, 0)
        self.assertIn("Only for a Windows runner", done.stdout + done.stderr)


if __name__ == "__main__":
    unittest.main()

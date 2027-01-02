#!/usr/bin/env python3
"""python3 .github/scripts/test_count_skipped.py"""

import os
import pathlib
import subprocess
import tempfile
import unittest

SCRIPT = pathlib.Path(__file__).parent / "count-skipped.sh"


class CountSkipped(unittest.TestCase):
    def run_with(self, shell):
        with tempfile.TemporaryDirectory() as tmp:
            summary = pathlib.Path(tmp) / "summary.md"
            env = {**os.environ, "GITHUB_STEP_SUMMARY": str(summary), "RUNNER_OS": "Windows"}
            done = subprocess.run(
                [SCRIPT, "bash", "-c", shell], env=env, capture_output=True, text=True
            )
            return done, summary.read_text(encoding="utf-8")

    def test_counts_them_by_reason(self):
        done, summary = self.run_with(
            "echo 'skipped test: one: no servers' >&2;"
            # In the middle of a line of the harness's.
            "echo 'test a::b ... skipped test: a::two: no disk: none';"
            "echo 'skipped test: three: no servers' >&2;"
            "echo 'test result: ok. 3 passed'"
        )
        self.assertEqual(done.returncode, 0)
        self.assertEqual(
            summary,
            "- Rust tests (Windows): 3 skipped\n  - 1: no disk: none\n  - 2: no servers\n",
        )
        self.assertIn("test result: ok. 3 passed", done.stdout)

    def test_none(self):
        done, summary = self.run_with("echo 'test result: ok. 3 passed'")
        self.assertEqual(done.returncode, 0)
        self.assertEqual(summary, "- Rust tests (Windows): none skipped\n")

    def test_a_failure_keeps_its_exit_code_and_its_count(self):
        done, summary = self.run_with("echo 'skipped test: one: no servers'; exit 101")
        self.assertEqual(done.returncode, 101)
        self.assertIn("1 skipped", summary)


if __name__ == "__main__":
    unittest.main()

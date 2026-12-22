#!/usr/bin/env python3
"""python3 .github/scripts/test_run_itest.py

The reports in testdata/ are Flutter's own (3.47.6), of a file with one
`testWidgets` in a loop of eight: all pass; the app exits in the fifth; the
fifth fails; the fifth is skipped.
"""

import contextlib
import io
import os
import pathlib
import stat
import tempfile
import unittest

import run_itest

DATA = pathlib.Path(__file__).parent / "testdata"


def report(name):
    return (DATA / f"itest-{name}.json").read_text(encoding="utf-8")


class Judge(unittest.TestCase):
    def test_all_pass(self):
        problems, counts = run_itest.judge(report("pass"), 0)
        self.assertEqual(problems, [])
        self.assertEqual((counts["passed"], counts["declared"]), (8, 8))

    def test_a_skip_is_not_a_failure_but_is_counted_apart(self):
        problems, counts = run_itest.judge(report("skip"), 0)
        self.assertEqual(problems, [])
        self.assertEqual((counts["passed"], counts["skipped"]), (7, ["screen 4"]))

    def test_a_failure(self):
        problems, _ = run_itest.judge(report("fail"), 1)
        self.assertIn("error: screen 4", problems)
        self.assertIn("7 of 8 tests passed or skipped", problems)

    def test_the_app_dies_halfway(self):
        problems, counts = run_itest.judge(report("crash"), 1)
        self.assertEqual(counts["passed"], 4)
        for n in (4, 5, 6, 7):
            self.assertIn(f"error: screen {n}", problems)
        self.assertIn("4 of 8 tests passed or skipped", problems)
        # Even if flutter said it went well.
        self.assertIn("4 of 8 tests passed or skipped", run_itest.judge(report("crash"), 0)[0])

    def test_the_runner_dies_halfway(self):
        lines = report("pass").splitlines()
        # Between two tests: none is left open, and the count tells.
        cut = next(i for i, l in enumerate(lines) if '"testID":7' in l.replace(" ", ""))
        problems, _ = run_itest.judge("\n".join(lines[: cut + 1]), 0)
        self.assertIn("4 of 8 tests passed or skipped", problems)
        self.assertIn("the run did not end", problems)
        # In the middle of a test, and of a line.
        problems, _ = run_itest.judge("\n".join(lines[:cut]) + "\n" + lines[cut][:20], 0)
        self.assertIn("the report is cut short", problems)
        self.assertIn("never ended: screen 3", problems)

    def test_nothing_ran(self):
        self.assertIn("the file declared no tests", run_itest.judge("", 0)[0])

    def test_a_good_report_does_not_excuse_a_bad_exit(self):
        self.assertEqual(run_itest.judge(report("pass"), 79)[0], ["flutter test exited with 79"])


class Main(unittest.TestCase):
    """The retry, with a `flutter` that copies the reports it is told."""

    def run_with(self, *reports):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            for i, name in enumerate(reports, 1):
                (tmp / f"{i}.json").write_text(report(name), encoding="utf-8")
                (tmp / f"{i}.code").write_text("0" if name in ("pass", "skip") else "1")
            fake = tmp / "flutter"
            fake.write_text(
                "#!/usr/bin/env bash\n"
                f'cd "{tmp}"; n=$(($(cat n 2>/dev/null || echo 0) + 1)); echo $n > n\n'
                'for a in "$@"; do case "$a" in --file-reporter=json:*) cp $n.json "${a#*json:}";; esac; done\n'
                "exit $(cat $n.code)\n"
            )
            fake.chmod(fake.stat().st_mode | stat.S_IXUSR)
            os.environ["GITHUB_STEP_SUMMARY"] = str(tmp / "summary.md")
            out = io.StringIO()
            try:
                with contextlib.redirect_stdout(out):
                    code = run_itest.main(["some_test.dart", "-d", "linux"], str(fake))
            finally:
                del os.environ["GITHUB_STEP_SUMMARY"]
            runs = int((tmp / "n").read_text())
            return code, runs, out.getvalue(), (tmp / "summary.md").read_text(encoding="utf-8")

    def test_good_at_first(self):
        code, runs, _, summary = self.run_with("pass")
        self.assertEqual((code, runs), (0, 1))
        self.assertIn("✅ some_test.dart: 8 passed, 0 skipped, 8 declared", summary)

    def test_a_flake_passes_and_is_written_down(self):
        code, runs, out, summary = self.run_with("crash", "pass")
        self.assertEqual((code, runs), (0, 2))
        self.assertIn("::warning", out)
        self.assertIn("(attempt 1 of 2)", summary)
        self.assertIn("(attempt 2)", summary)

    def test_what_kills_the_app_fails_both_times(self):
        code, runs, out, summary = self.run_with("crash", "crash")
        self.assertEqual((code, runs), (1, 2))
        self.assertIn("::error", out)
        self.assertIn("4 of 8 tests passed or skipped", summary)


if __name__ == "__main__":
    unittest.main()

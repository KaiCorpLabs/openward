#!/usr/bin/env python3
"""Runs one Flutter integration test file and believes only its report.

    cd app
    ../.github/scripts/run_itest.py integration_test/ui_test.dart -d linux [flutter args]

`flutter test` prints a ✅ for every test that was left when the app died
halfway, though none of them ran, so the text it prints says nothing. This
reads the JSON report instead: a run is good when Flutter exits with 0 and
every test the file declared ended, passed or skipped.

The app at times vanishes at start on a headless Linux: a run that fails goes
once more, and both are written down in the run's summary. A test that kills
the app, or fails, does it both times.
"""

import json
import os
import subprocess
import sys
import tempfile

ATTEMPTS = 2


def judge(report, exit_code):
    """What is wrong with a run, and its counts, from its JSON report."""
    problems = []
    names, ended = {}, {}
    declared = passed = 0
    skipped = []
    success = None
    for line in report.splitlines():
        if not line.strip():
            continue
        try:
            event = json.loads(line)
        except ValueError:
            problems.append("the report is cut short")
            break
        kind = event.get("type")
        if kind == "group" and event["group"]["parentID"] is None:
            # The suite's own count, given before its first test runs.
            declared += event["group"]["testCount"]
        elif kind == "testStart":
            names[event["test"]["id"]] = event["test"]["name"]
        elif kind == "testDone":
            ended[event["testID"]] = event
        elif kind == "done":
            success = event.get("success")
    for test, name in names.items():
        event = ended.get(test)
        if event is None:
            problems.append(f"never ended: {name}")
        elif event["result"] != "success":
            problems.append(f"{event['result']}: {name}")
        elif event["hidden"]:
            continue  # Loading, setUpAll and tearDownAll.
        elif event["skipped"]:
            skipped.append(name)
        else:
            passed += 1
    good = passed + len(skipped)
    if declared == 0:
        problems.append("the file declared no tests")
    elif good != declared:
        problems.append(f"{good} of {declared} tests passed or skipped")
    if success is not True:
        problems.append("the run did not end well" if success is False else "the run did not end")
    if exit_code != 0:
        problems.append(f"flutter test exited with {exit_code}")
    return problems, {"declared": declared, "passed": passed, "skipped": skipped}


def summary(text):
    path = os.environ.get("GITHUB_STEP_SUMMARY")
    if path:
        with open(path, "a", encoding="utf-8") as out:
            out.write(text + "\n")


def attempt(args, flutter):
    with tempfile.TemporaryDirectory() as tmp:
        path = os.path.join(tmp, "report.json")
        code = subprocess.call([flutter, "test", *args, f"--file-reporter=json:{path}"])
        try:
            with open(path, encoding="utf-8") as report:
                return judge(report.read(), code)
        except FileNotFoundError:
            return judge("", code)


def main(args, flutter="flutter"):
    if not args:
        print(__doc__, file=sys.stderr)
        return 2
    test = args[0]
    for n in range(1, ATTEMPTS + 1):
        problems, counts = attempt(args, flutter)
        line = f"{test}: {counts['passed']} passed, {len(counts['skipped'])} skipped, {counts['declared']} declared"
        print(line, flush=True)
        for name in counts["skipped"]:
            print(f"  skipped: {name}", flush=True)
        if not problems:
            summary(f"- ✅ {line}" + (f" (attempt {n})" if n > 1 else ""))
            return 0
        for problem in problems:
            print(f"  {problem}", flush=True)
        shown = "".join(f"\n  - {p}" for p in problems[:20])
        summary(f"- ❌ {line} (attempt {n} of {ATTEMPTS}){shown}")
        if n < ATTEMPTS:
            print(f"::warning title=Flaky integration test::{test} failed; retrying once", flush=True)
    print(f"::error title=Integration test::{test}: {problems[0]}", flush=True)
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

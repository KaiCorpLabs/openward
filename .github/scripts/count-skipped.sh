#!/usr/bin/env bash
# Runs the core's tests and writes in the run's summary how many of them did
# nothing, and why: to cargo, a test that skips itself has passed. Each says so
# in a line, `skipped test: <name>: <why>` (`skipped` in the tests/servers.rs).
#
#   .github/scripts/count-skipped.sh cargo test --locked --workspace
#
# Ends with the command's own exit code.
set -uo pipefail

log="$(mktemp)"
trap 'rm -f "$log"' EXIT

"$@" 2>&1 | tee "$log"
status="${PIPESTATUS[0]}"

# Not at the start of a line: the harness may have begun one of its own.
whys="$(grep -aoE 'skipped test: [^ ]+: .*' "$log" | sed -E 's/^skipped test: [^ ]+: //' | tr -d '\r')"
if [[ -z "$whys" ]]; then
  line="- Rust tests (${RUNNER_OS:-here}): none skipped"
else
  line="- Rust tests (${RUNNER_OS:-here}): $(wc -l <<< "$whys" | tr -d ' ') skipped"
  line+=$'\n'"$(sort <<< "$whys" | uniq -c | sed -E 's/^ *([0-9]+) (.*)$/  - \1: \2/')"
fi
echo "$line"
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  echo "$line" >> "$GITHUB_STEP_SUMMARY"
fi
exit "$status"

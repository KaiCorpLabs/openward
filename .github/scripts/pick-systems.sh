#!/usr/bin/env bash
# Where the matrix of ci.yml runs, as a JSON list in the step's output `os`.
# Reads EVENT (github.event_name), REF (github.ref), ASKED (the choice of
# «Run workflow»), PRIVATE (whether the repository is) and DOCS_ONLY
# (whether a PR only touches documents).
set -euo pipefail

all='["ubuntu-latest","macos-latest","windows-latest"]'
some='["ubuntu-latest","windows-latest"]'
linux='["ubuntu-latest"]'

event="$EVENT"
[[ "${PRIVATE:-}" == false && "$EVENT" != workflow_dispatch ]] && event=public
case "$event:${ASKED:-}" in
  # Documents only: Linux still runs, so that the checks main asks for
  # report, but no Mac is taken.
  public:*) if [[ "${DOCS_ONLY:-}" == true ]]; then os="$linux"; else os="$all"; fi ;;
  schedule:* | workflow_dispatch:all | workflow_dispatch:) os="$all" ;;
  workflow_dispatch:linux-windows) os="$some" ;;
  push:*) if [[ "$REF" == refs/tags/v* ]]; then os="$some"; else os="$linux"; fi ;;
  *) os="$linux" ;;
esac
echo "os=$os" | tee -a "${GITHUB_OUTPUT:-/dev/null}"

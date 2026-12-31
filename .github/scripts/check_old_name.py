#!/usr/bin/env python3
"""Vaelik was OpenWard until 0.4. This fails if the old name comes back, from
the root of the repository: in the path or in the text of a tracked file.

What may still say it is listed here, and a line of the list that no longer
allows anything fails too, so the list only gets shorter.
"""

import re
import subprocess
import sys

OLD = re.compile(r"openward", re.I)

# Documents that tell what happened, as it was written.
HISTORY = (
    "docs/adr/",
    "docs/evidence/",
    "docs/notas/",
    "docs/plan/",
    "docs/spikes/",
)

# Files that are about the old name: this check, and the makers of vaults of
# past versions, which run in the tree of their tag.
FILES = (
    ".github/scripts/check_old_name.py",
    ".github/scripts/test_check_old_name.py",
    "core/crates/vaelik-app/tests/fixtures/gen-protected-0.4.0.rs",
    "core/crates/vaelik-app/tests/fixtures/make.sh",
    "core/crates/vaelik-vault/tests/fixtures/D5-README.md",
    "core/crates/vaelik-vault/tests/fixtures/D7-README.md",
    "core/crates/vaelik-vault/tests/fixtures/gen-0.3.0.rs",
    "core/crates/vaelik-vault/tests/fixtures/gen-0.3.1.rs",
    "core/crates/vaelik-vault/tests/fixtures/gen-0.3.4.rs",
    "core/crates/vaelik-vault/tests/fixtures/gen-0.4.0-device.rs",
    "core/crates/vaelik-vault/tests/fixtures/gen-0.4.0.rs",
    "core/crates/vaelik-vault/tests/fixtures/gen-d5-recovery.rs",
    "core/crates/vaelik-vault/tests/fixtures/gen-d7-backup.rs",
    "core/crates/vaelik-vault/tests/fixtures/items-0.3.4.rs",
    "core/crates/vaelik-vault/tests/fixtures/make.sh",
)

# Labels inside the data, which change on their own, with the formats: until
# then what 0.4 wrote has to open. Gone from here when they do.
FORMATS = tuple(
    re.compile(p)
    for p in (
        r"openward vault backup v[12]\b",
        r"openward envelope v1 (signature|revision)\b",
        r"openward device certificate v1\b",
        r"openward vault generation v1\b",
        r"openward private metadata v1\b",
        r"openward protected local data v1\b",
        r"openward local blob v1\b",
        r"openward local key box v[12]\b",
        r"openward calibration probe\b",
        r"openward remote account package v[12]\b",
        r"openward local recovery cache (identity )?v1\b",
        r"openward alternate local unlock v[12]\b",
        r"openward recovery kit (checksum|fingerprint) v1\b",
        r"openward Hello local KEK v1\b",
        r"dev\.openward\.(ssh\.secure-enclave|local-unlock|device-only)\.v1\b",
        r"(?<![\w/-])openward-vault(?![\w/-])",
    )
)


def check(files, history=HISTORY, exempt=FILES, formats=FORMATS):
    """The problems in `files`, pairs of a path and its text (None: binary)."""
    problems, used = [], set()
    for path, text in files:
        if path.startswith(history):
            continue
        if path in exempt:
            if OLD.search(path + (text or "")):
                used.add(path)
            continue
        if OLD.search(path):
            problems.append(f"{path}: the old name in the path")
        for number, line in enumerate((text or "").splitlines(), 1):
            for allowed in formats:
                line, times = allowed.subn("", line)
                if times:
                    used.add(allowed)
            if OLD.search(line):
                problems.append(f"{path}:{number}: {line.strip()[:120]}")
    problems += [f"{p}: allowed here, and no longer needs it" for p in exempt if p not in used]
    problems += [f"{p.pattern}: allowed here, and no longer in use" for p in formats if p not in used]
    return problems


def tracked():
    names = subprocess.run(["git", "ls-files", "-z"], capture_output=True, check=True).stdout
    for name in names.decode().split("\0"):
        if not name:
            continue
        try:
            with open(name, encoding="utf-8") as f:
                yield name, f.read()
        except UnicodeDecodeError:
            yield name, None
        except (FileNotFoundError, IsADirectoryError):
            yield name, None  # a link to nowhere, or a submodule


def main():
    problems = check(tracked())
    for p in problems:
        print(p, file=sys.stderr)
    if problems:
        sys.exit(f"{len(problems)} places with the old name (.github/scripts/check_old_name.py)")


if __name__ == "__main__":
    main()

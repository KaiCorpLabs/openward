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

# What tells what happened, as it was written, drawn or measured.
HISTORY = (
    "assets/brand/umbral/",
    "docs/adr/",
    "docs/evidence/",
    "docs/notas/",
    "docs/plan/",
    "docs/spikes/",
    "spikes/s1-terminal/corpus/casts/",
    "spikes/s1-terminal/results/",
)

# Files that are about the old name: this check, and the makers of what past
# versions wrote, which run in the tree of their tag.
FILES = (
    ".github/scripts/check_old_name.py",
    ".github/scripts/test_check_old_name.py",
    "core/crates/vaelik-app/tests/fixtures/gen-protected-0.4.0.rs",
    "core/crates/vaelik-app/tests/fixtures/make.sh",
    "core/crates/vaelik-crypto/tests/vectors/new-names.py",
    "core/crates/vaelik-vault/tests/fixtures/D7-README.md",
    "core/crates/vaelik-vault/tests/fixtures/gen-0.3.0.rs",
    "core/crates/vaelik-vault/tests/fixtures/gen-0.3.1.rs",
    "core/crates/vaelik-vault/tests/fixtures/gen-0.3.4.rs",
    "core/crates/vaelik-vault/tests/fixtures/gen-0.4.0-device.rs",
    "core/crates/vaelik-vault/tests/fixtures/gen-0.4.0.rs",
    "core/crates/vaelik-vault/tests/fixtures/gen-d5-recovery.rs",
    "core/crates/vaelik-vault/tests/fixtures/gen-d7.rs",
    "core/crates/vaelik-vault/tests/fixtures/items-0.3.4.rs",
    "core/crates/vaelik-vault/tests/fixtures/make.sh",
    "core/crates/vaelik-vault/tests/fixtures/new-formats.sh",
)

# What the app says of data that 0.4 encrypted, and of its name in the news.
OF_0_4 = (
    r"OpenWard, (el nombre de Vaelik hasta la 0\.4|Vaelik(\\)?'s name until 0\.4)|(con|with) OpenWard"
    r"|OpenWard (ahora se llama Vaelik|is now called Vaelik|sigue instalado|stays installed)"
)
L10N = (
    "app_en.arb",
    "app_es.arb",
    "app_localizations.dart",
    "app_localizations_en.dart",
    "app_localizations_es.dart",
)

# The rest that has a reason, only in its place.
PLACES = tuple(
    (path, re.compile(p))
    for path, p in (
        # The name of what is published.
        ("README.md", r"se llamaba OpenWard hasta la 0\.4\.0-beta\.10"),
        ("SECURITY.md", r"se llamaba OpenWard hasta la 0\.4\.0-beta\.10"),
        ("docs/dev/avisos-de-vulnerabilidades.md", r"OpenWard hasta la 0\.4\.0-beta\.10"),
        ("docs/dev/avisos-de-vulnerabilidades.md", r"`openward-v…` hasta la 0\.4\.0-beta\.10"),
        # The formats of 0.4: what they were, the copy in JSON that is read
        # for one version, 0.5, and what is said of the rest.
        ("spec/README.md", r"OpenWard|`openward(-vault| vault backup v1)`|`dev\.openward\.….v1`"),
        ("core/crates/vaelik-vault/src/backup.rs", r"\"openward(-vault\")?"),
        ("core/crates/vaelik-vault/src/lib.rs", r"OpenWard, Vaelik's name until 0\.4"),
        ("core/crates/vaelik-vault/tests/backup_portability.rs", r"As 0\.4 wrote it, when the app was OpenWard"),
        ("core/crates/vaelik-vault/tests/fixtures/vault-d7-0.4.json", r"\"format\": \"openward-vault\""),
        *((f"app/lib/l10n/{name}", OF_0_4) for name in L10N),
        # What an installation of 0.4 that was cut short left beside the vault.
        ("core/crates/vaelik-vault/src/migration.rs", r"\.openward-encrypted-"),
        ("core/crates/vaelik-vault/src/migration/tests.rs", r"\.openward-encrypted-"),
        # The passphrase and the comment inside the test keys.
        ("core/crates/vaelik-app/src/keychain.rs", r"openward-test\b"),
        ("core/crates/vaelik-app/src/programs.rs", r"openward-test\b"),
        ("core/crates/vaelik-app/src/vault_keys.rs", r"openward-test\b"),
        ("core/crates/vaelik-app/tests/servers.rs", r"openward-test\b"),
        ("core/crates/vaelik-ssh/src/keyfile.rs", r"openward-test(-p256-short)?\b"),
        ("core/crates/vaelik-ssh/tests/fixtures/ecdsa-p256-short.pub", r"openward-test-p256-short\b"),
        ("core/crates/vaelik-ssh/tests/fixtures/formats/ed25519.pub", r"openward-test\b"),
    )
)


def check(files, history=HISTORY, exempt=FILES, places=PLACES):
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
        here = [p for at, p in places if at == path]
        for number, line in enumerate((text or "").splitlines(), 1):
            for allowed in here:
                line, times = allowed.subn("", line)
                if times:
                    used.add((path, allowed))
            if OLD.search(line):
                problems.append(f"{path}:{number}: {line.strip()[:120]}")
    problems += [f"{p}: allowed here, and no longer needs it" for p in exempt if p not in used]
    problems += [f"{at}: allows {p.pattern}, and no longer has it" for at, p in places if (at, p) not in used]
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

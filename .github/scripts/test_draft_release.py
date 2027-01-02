import hashlib
import os
import pathlib
import re
import subprocess
import tempfile
import unittest

HERE = pathlib.Path(__file__).resolve().parent
PUBSPEC = (HERE.parents[1] / "app" / "pubspec.yaml").read_text(encoding="utf-8")
VERSION = re.search(r"^version: *([^+\s]+)", PUBSPEC, re.M)[1]
# As the jobs of a tag leave them, a folder per artifact.
BUILT = {
    "Vaelik-macOS": ["macos.dmg", "macos.dmg.commit"],
    "Vaelik-Windows": ["windows-x64.zip"],
    "Vaelik-Linux": ["linux-x64.tar.gz"],
    "Vaelik-container-Linux-x86_64": ["linux-x86_64.tar.gz"],
    "Vaelik-container-Linux-aarch64": ["linux-aarch64.tar.gz"],
}
SENT = ["linux-aarch64.tar.gz", "linux-x86_64.tar.gz", "macos.dmg", "windows-x64.zip"]


# What `gh release view` answers; of the rest, only what it was asked.
GH = """#!/bin/sh
if [ "$2" = view ]; then
  [ -z "$OUT" ] || echo "$OUT"
  [ -z "$ERR" ] || echo "$ERR" >&2
  exit "$CODE"
fi
echo "asked: $2 $3"
"""


def draft(tag, version=VERSION, without=(), github=None):
    """`github` is the answer about the release that there is: its output, its
    error and its exit code. Without it, nothing is asked."""
    with tempfile.TemporaryDirectory() as tmp:
        for folder, names in BUILT.items():
            for name in names:
                if name in without:
                    continue
                path = pathlib.Path(tmp, folder, f"Vaelik-{version}-{name}")
                path.parent.mkdir(exist_ok=True)
                path.write_text(name)
        command = ["bash", HERE / "draft-release.sh", tag, tmp]
        env = dict(os.environ)
        if github is None:
            command.append("--dry-run")
        else:
            gh = pathlib.Path(tmp, "bin", "gh")
            gh.parent.mkdir()
            gh.write_text(GH)
            gh.chmod(0o755)
            env |= dict(zip(("OUT", "ERR", "CODE"), github), PATH=f"{gh.parent}:{env['PATH']}")
        return subprocess.run(command, capture_output=True, text=True, env=env)


class DraftRelease(unittest.TestCase):
    def test_the_three_systems_and_their_sums(self):
        run = draft(f"v{VERSION}")
        self.assertEqual(run.returncode, 0, run.stderr)
        sums = dict(reversed(line.split()) for line in run.stdout.splitlines() if re.match(r"[0-9a-f]{64} ", line))
        self.assertEqual(sorted(sums), [f"Vaelik-{VERSION}-{n}" for n in SENT])
        for name in SENT:
            self.assertEqual(sums[f"Vaelik-{VERSION}-{name}"], hashlib.sha256(name.encode()).hexdigest())
        command = run.stdout.splitlines()[-1]
        self.assertIn("SHA256SUMS", command)
        self.assertIn("--draft", command)
        self.assertEqual("--prerelease" in command, "-" in VERSION)

    def test_one_missing_stops_it(self):
        for name in SENT:
            with self.subTest(name=name):
                run = draft(f"v{VERSION}", without=[name])
                self.assertEqual(run.returncode, 1)
                self.assertIn(name, run.stderr)

    def test_not_built_from_the_tag(self):
        self.assertEqual(draft(f"v{VERSION}", version=f"{VERSION}+abc1234").returncode, 1)

    def test_a_tag_of_another_version(self):
        for tag in ("v99.0.0", "nightly", "vault"):
            with self.subTest(tag=tag):
                self.assertEqual(draft(tag).returncode, 1)

    def test_what_there_is_in_github(self):
        tag = f"v{VERSION}"
        for github, asked in (
            (("", "release not found", "1"), f"asked: create {tag}"),
            (("true", "", "0"), f"asked: upload {tag}"),
            (("false", "", "0"), None),
            # An answer that fails is not one that says there is none.
            (("", "HTTP 502: Bad Gateway", "1"), None),
            (("", "", "0"), None),
        ):
            with self.subTest(github=github):
                run = draft(tag, github=github)
                self.assertEqual(re.findall("^asked: .*", run.stdout, re.M), [asked] if asked else [])
                self.assertEqual(run.returncode, 0 if asked else 1, run.stderr)


if __name__ == "__main__":
    unittest.main()

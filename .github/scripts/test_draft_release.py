import hashlib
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
    "OpenWard-macOS": ["macos.dmg", "macos.dmg.commit"],
    "OpenWard-Windows": ["windows-x64.zip"],
    "OpenWard-Linux": ["linux-x64.tar.gz"],
    "OpenWard-container-Linux-x86_64": ["linux-x86_64.tar.gz"],
    "OpenWard-container-Linux-aarch64": ["linux-aarch64.tar.gz"],
}
SENT = ["linux-aarch64.tar.gz", "linux-x86_64.tar.gz", "macos.dmg", "windows-x64.zip"]


def draft(tag, version=VERSION, without=()):
    with tempfile.TemporaryDirectory() as tmp:
        for folder, names in BUILT.items():
            for name in names:
                if name in without:
                    continue
                path = pathlib.Path(tmp, folder, f"OpenWard-{version}-{name}")
                path.parent.mkdir(exist_ok=True)
                path.write_text(name)
        return subprocess.run(
            ["bash", HERE / "draft-release.sh", tag, tmp, "--dry-run"], capture_output=True, text=True
        )


class DraftRelease(unittest.TestCase):
    def test_the_three_systems_and_their_sums(self):
        run = draft(f"v{VERSION}")
        self.assertEqual(run.returncode, 0, run.stderr)
        sums = dict(reversed(line.split()) for line in run.stdout.splitlines() if re.match(r"[0-9a-f]{64} ", line))
        self.assertEqual(sorted(sums), [f"OpenWard-{VERSION}-{n}" for n in SENT])
        for name in SENT:
            self.assertEqual(sums[f"OpenWard-{VERSION}-{name}"], hashlib.sha256(name.encode()).hexdigest())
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


if __name__ == "__main__":
    unittest.main()

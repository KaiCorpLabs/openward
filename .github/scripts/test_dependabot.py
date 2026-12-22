import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]


class Dependabot(unittest.TestCase):
    def test_what_is_pinned_only_gets_patches(self):
        """A crate pinned with "=" and not in dependabot.yml gets, every week,
        a pull request to a version it was pinned to stay out of (#94)."""
        config = (ROOT / ".github/dependabot.yml").read_text(encoding="utf-8")
        ignored = set(re.findall(r"- dependency-name: (\S+)\n\s+update-types: \[.*semver-major.*semver-minor", config))
        pinned = {}
        for manifest in sorted((ROOT / "core/crates").glob("*/Cargo.toml")):
            for line in manifest.read_text(encoding="utf-8").splitlines():
                found = re.match(r'([\w-]+) = (?:\{ *version = )?"=', line)
                # Dependabot does not look at the crates of vendor/.
                if found and "path =" not in line:
                    pinned.setdefault(found[1], manifest.parent.name)
        self.assertGreater(len(pinned), 10)
        self.assertEqual({k: v for k, v in pinned.items() if k not in ignored}, {})


if __name__ == "__main__":
    unittest.main()

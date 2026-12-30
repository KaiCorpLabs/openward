import contextlib
import io
import json
import os
import pathlib
import tarfile
import tempfile
import unittest
import zipfile
from unittest import mock

import check_size as c


def compare(size, budget):
    _, errors, warnings = c.compare("Linux", {"package": size}, budget)
    return len(errors), len(warnings)


class Compare(unittest.TestCase):
    def test_limits(self):
        for size, want in [
            (1000, (0, 0)),
            (1050, (0, 0)),
            (1051, (1, 0)),
            (950, (0, 0)),
            (949, (0, 1)),
        ]:
            with self.subTest(size=size):
                self.assertEqual(compare(size, {"Linux": {"package": 1000}}), want)

    def test_it_says_how_to_raise_it(self):
        _, errors, _ = c.compare("Linux", {"core": 1051}, {"Linux": {"core": 1000}})
        self.assertIn("set «core» of «Linux» in .github/size-budget.json to 1051 in this same pull request", errors[0])

    def test_null_is_reported_and_not_enforced(self):
        table, errors, warnings = c.compare("Linux", {"core": 1234}, {"Linux": {"core": None}})
        self.assertIn("1,234", table[-1])
        self.assertEqual(errors, [])
        self.assertIn("not enforced yet", warnings[0])

    def test_a_missing_or_wrong_baseline_fails(self):
        for budget in [{}, {"Linux": {}}, {"Linux": {"package": "1000"}}, {"Linux": {"package": 0}}]:
            with self.subTest(budget=budget):
                self.assertEqual(compare(1000, budget), (1, 0))

    def test_the_real_file_has_every_platform(self):
        budget = json.loads((c.ROOT / c.BUDGET).read_text(encoding="utf-8"))
        self.assertEqual(set(budget), set(c.PLATFORMS))
        for platform, entry in budget.items():
            with self.subTest(platform=platform):
                self.assertEqual(set(entry), {"why", "package", "core"})
                self.assertTrue(entry["why"])
                sizes = {name: entry[name] or 1 for name in ("package", "core")}
                self.assertEqual(c.compare(platform, sizes, budget)[1], [])


class Packages(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = pathlib.Path(temp.name)
        self.summary = self.root / "summary.md"
        environ = mock.patch.dict(os.environ, {"GITHUB_STEP_SUMMARY": str(self.summary)})
        environ.start()
        self.addCleanup(environ.stop)

    def file(self, path, size=0):
        path = self.root / path
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(bytes(size))
        return path

    def package(self, platform, core=1000, name=None):
        """One with a core of `core` bytes, the way the workflow leaves it."""
        pattern, inner = c.PLATFORMS[platform]
        path = self.file(pattern.replace("*", "0.4.0"))
        name = name or inner
        if path.suffix == ".dmg":
            self.file(name, core)
        elif path.suffix == ".gz":
            with tarfile.open(path, "w:gz") as archive:
                info = tarfile.TarInfo(name)
                info.size = core
                archive.addfile(info, io.BytesIO(bytes(core)))
        else:
            with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as archive:
                archive.writestr(name, bytes(core))
        return path

    def run_main(self, *args, **baseline):
        budget = {args[0]: {"package": None, "core": 1000} | baseline}
        self.file(c.BUDGET).write_text(json.dumps(budget), encoding="utf-8")
        with contextlib.redirect_stdout(io.StringIO()) as out:
            code = c.main(list(args), self.root)
        return code, out.getvalue()

    def test_the_core_of_each_platform(self):
        for platform in c.PLATFORMS:
            with self.subTest(platform=platform):
                package = self.package(platform, core=1000)
                self.assertEqual(
                    c.measure(self.root, platform),
                    {"package": package.stat().st_size, "core": 1000},
                )

    def test_over_the_limit(self):
        self.package("Windows", core=1051)
        code, out = self.run_main("Windows")
        self.assertEqual(code, 1)
        self.assertIn("::error", out)
        self.assertIn("| core | 1,051 | 1,000 | +5.1% | 1,050 |", self.summary.read_text(encoding="utf-8"))

    def test_what_is_missing_fails(self):
        self.assertEqual(self.run_main("Linux")[0], 1)
        self.package("Linux", name="bundle/lib/other.so")
        code, out = self.run_main("Linux")
        self.assertEqual(code, 1)
        self.assertIn("libopenward_ffi.so in OpenWard-0.4.0-linux-x64.tar.gz: 0 found", out)

    def test_two_packages_fail(self):
        self.package("Linux")
        self.assertEqual(self.run_main("Linux")[0], 0)
        self.file("app/build/OpenWard-0.3.0-linux-x64.tar.gz")
        code, out = self.run_main("Linux")
        self.assertEqual(code, 1)
        self.assertIn("2 found", out)

    def test_warn_never_fails(self):
        platform = "container-Linux-x86_64"
        for prepare in [
            lambda: None,
            lambda: self.package(platform, core=2000),
            lambda: self.file("app/build/OpenWard-0.4.0-linux-x86_64.tar.gz", 10),
        ]:
            prepare()
            code, out = self.run_main(platform, "--warn")
            self.assertEqual(code, 0)
            self.assertIn("::warning", out)
            self.assertNotIn("::error", out)


if __name__ == "__main__":
    unittest.main()

import datetime
import pathlib
import tempfile
import unittest

import check_advisories as c

DENY = pathlib.Path(__file__).resolve().parents[2] / "core" / "deny.toml"


def advisory(name, patched, unaffected=(), withdrawn=False):
    lines = ["```toml", "[advisory]", f'id = "{name}"']
    if withdrawn:
        lines.append('withdrawn = "2026-01-01"')
    lines += ["[versions]", f"patched = {list(patched)}", f"unaffected = {list(unaffected)}", "```", "", "# Title"]
    return "\n".join(lines).replace("'", '"')


class Stale(unittest.TestCase):
    def test_the_real_file_is_read_whole(self):
        deny = DENY.read_text(encoding="utf-8")
        self.assertEqual(c.stale(deny, datetime.date(2026, 12, 22)), [])
        # Every exception, and not only the first, gets old.
        late = c.stale(deny, datetime.date(2027, 6, 1))
        self.assertEqual(len(late), deny.count("{ id = "))

    def test_ninety_days(self):
        deny = 'ignore = [\n    # Why. Reviewed\n    # 2026-10-01: nothing yet.\n    { id = "A", reason = "x" },\n]\n'
        self.assertEqual(c.stale(deny, datetime.date(2026, 12, 30)), [])
        self.assertEqual(len(c.stale(deny, datetime.date(2026, 12, 31))), 1)

    def test_no_date(self):
        self.assertIn("no «reviewed", c.stale('ignore = [\n    { id = "A", reason = "x" },\n]\n', datetime.date.today())[0])


class LockAge(unittest.TestCase):
    TODAY = datetime.date(2027, 3, 1)

    def test_the_real_file_has_a_day(self):
        deny = DENY.read_text(encoding="utf-8")
        # Long before the first: if it reads the day, it is in the future.
        found = c.lock_age(deny, datetime.date(2026, 1, 1))
        self.assertEqual(len(found), 1)
        self.assertIn("in the future", found[0])

    def test_days(self):
        for day, want in [
            ("2027-03-01", None),
            ("2027-01-15", None),
            ("2027-01-14", "over 45 days"),
            ("2027-03-02", "in the future"),
            ("2027-02-30", "not a date"),
            ("20270215", "not a date"),
            ("soon", "not a date"),
        ]:
            with self.subTest(day=day):
                found = c.lock_age(f"# lock refreshed {day}\n[graph]\n", self.TODAY)
                if want is None:
                    self.assertEqual(found, [])
                else:
                    self.assertEqual(len(found), 1)
                    self.assertIn(want, found[0])

    def test_none_or_two(self):
        for deny in ("[graph]\n", "# lock refreshed\n[graph]\n", "# lock refreshed 2027-02-20\n" * 2):
            with self.subTest(deny=deny):
                self.assertIn("expected", c.lock_age(deny, self.TODAY)[0])


class Versions(unittest.TestCase):
    def test_requirements(self):
        for version, requirement, want in [
            ("0.64.1", ">= 0.65.0", False),
            ("0.65.0", ">= 0.65.0", True),
            ("0.65.0-rc.1", ">= 0.65.0", False),
            ("0.64.1", "< 0.50.0-beta.12", False),
            ("0.50.0-beta.8", "< 0.50.0-beta.12", True),
            ("0.44.3", ">= 0.44.1, < 0.45", True),
            ("0.64.3", "^0.64.2", True),
            ("0.65.0", "^0.64.2", False),
            ("1.9.0", "^1.2", True),
            ("2.0.0", "1.2", False),
            ("1.2.3", "= 1.2.3", True),
        ]:
            with self.subTest(version=version, requirement=requirement):
                self.assertEqual(c.matches(version, requirement), want)

    def test_a_vendored_crate(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            (root / "vendor" / "x-1").mkdir(parents=True)
            (root / "vendor" / "x-1" / "Cargo.toml").write_text('[package]\nname = "x"\nversion = "1.0.0"\n')
            (root / "crates" / "x").mkdir(parents=True)
            for name, text in {
                "open": advisory("OPEN", [">= 1.0.1"]),
                "fixed": advisory("FIXED", [">= 0.9.0"]),
                "never": advisory("NEVER", [], ["< 2.0.0"]),
                "gone": advisory("GONE", [], withdrawn=True),
            }.items():
                (root / "crates" / "x" / f"{name}.md").write_text(text)
            self.assertEqual(c.vendored(root, root, set()), ["x 1.0.0: OPEN, not in deny.toml"])
            self.assertEqual(c.vendored(root, root, {"OPEN"}), [])


if __name__ == "__main__":
    unittest.main()

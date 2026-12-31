import re
import unittest

import check_old_name as c


def found(files, exempt=(), formats=(), places=()):
    return c.check(files, exempt=exempt, formats=formats, places=places)


class OldName(unittest.TestCase):
    def test_text_and_path(self):
        self.assertEqual(found([("a.rs", "use vaelik_vault;\n")]), [])
        self.assertEqual(found([("a.rs", "one\nOPENWARD_DATA\n")]), ["a.rs:2: OPENWARD_DATA"])
        self.assertEqual(len(found([("app/OpenWard.png", None)])), 1)

    def test_history_is_left_alone(self):
        self.assertEqual(found([("docs/notas/v0.4.md", "OpenWard")]), [])
        self.assertEqual(len(found([("docs/README.md", "OpenWard")])), 1)

    def test_a_format_is_allowed_and_the_rest_of_its_line_is_not(self):
        label = (re.compile(r"openward vault backup v[12]\b"),)
        self.assertEqual(found([("a.rs", 'b"openward vault backup v2\\0"')], formats=label), [])
        both = 'b"openward vault backup v2\\0" // openward'
        self.assertEqual(len(found([("a.rs", both)], formats=label)), 1)
        self.assertEqual(len(found([("a.rs", 'b"openward vault backup v3\\0"')], formats=label)), 2)

    def test_the_format_of_a_copy_is_not_the_crate(self):
        label = tuple(p for p in c.FORMATS if "openward-vault" in p.pattern)
        good = '{"format": "openward-vault"}\nb"{\\"format\\":\\"openward-vault\\""\nformat `openward-vault`, version'
        self.assertEqual(found([("a.rs", good)], formats=label), [])
        for crate in (
            "crates/openward-vault/src",
            "cargo test -p openward-vault",
            "openward-vault.workspace = true",
            'name = "openward-vault"',
            "an example of `openward-vault`",
        ):
            self.assertEqual(len(found([("a.rs", good + "\n" + crate)], formats=label)), 1, crate)

    def test_a_place_is_only_that_place(self):
        place = (("a.rs", re.compile(r"openward-test\b")),)
        self.assertEqual(found([("a.rs", '"openward-test"')], places=place), [])
        self.assertEqual(len(found([("a.rs", '"openward-test"'), ("b.rs", '"openward-test"')], places=place)), 1)
        self.assertEqual(len(found([("a.rs", "nothing")], places=place)), 1)

    def test_what_is_no_longer_needed_is_said(self):
        self.assertEqual(len(found([("make.sh", "vaelik")], exempt=("make.sh",))), 1)
        self.assertEqual(len(found([], exempt=("gone.sh",))), 1)
        self.assertEqual(len(found([], formats=(re.compile("x"),))), 1)


if __name__ == "__main__":
    unittest.main()

import re
import unittest

import check_old_name as c


def found(files, exempt=(), places=()):
    return c.check(files, exempt=exempt, places=places)


class OldName(unittest.TestCase):
    def test_text_and_path(self):
        self.assertEqual(found([("a.rs", "use vaelik_vault;\n")]), [])
        self.assertEqual(found([("a.rs", "one\nOPENWARD_DATA\n")]), ["a.rs:2: OPENWARD_DATA"])
        self.assertEqual(len(found([("app/OpenWard.png", None)])), 1)

    def test_history_is_left_alone(self):
        self.assertEqual(found([("docs/notas/v0.4.md", "OpenWard")]), [])
        self.assertEqual(len(found([("docs/README.md", "OpenWard")])), 1)

    def test_the_rest_of_the_line_of_a_place_is_not_allowed(self):
        place = (("a.rs", re.compile(r"\"openward-vault\"")),)
        good = 'const JSON_FORMAT_0_4: &str = "openward-vault";'
        self.assertEqual(found([("a.rs", good)], places=place), [])
        self.assertEqual(len(found([("a.rs", good + " // openward")], places=place)), 1)
        self.assertEqual(len(found([("a.rs", good + "\nopenward-vault")], places=place)), 1)

    def test_a_label_of_0_4_does_not_come_back(self):
        for label in ('b"openward vault backup v2\\0"', "dev.openward.local-unlock.v1"):
            self.assertEqual(len(c.check([("core/crates/vaelik-crypto/src/backup.rs", label)], exempt=(), places=())), 1)

    def test_a_place_is_only_that_place(self):
        place = (("a.rs", re.compile(r"openward-test\b")),)
        self.assertEqual(found([("a.rs", '"openward-test"')], places=place), [])
        self.assertEqual(len(found([("a.rs", '"openward-test"'), ("b.rs", '"openward-test"')], places=place)), 1)
        self.assertEqual(len(found([("a.rs", "nothing")], places=place)), 1)

    def test_what_is_no_longer_needed_is_said(self):
        self.assertEqual(len(found([("make.sh", "vaelik")], exempt=("make.sh",))), 1)
        self.assertEqual(len(found([], exempt=("gone.sh",))), 1)
        self.assertEqual(len(found([], places=(("a.rs", re.compile("x")),))), 1)


if __name__ == "__main__":
    unittest.main()

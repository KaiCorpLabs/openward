import unittest

import check_links as c

INDEX = {"docs/README.md": "", "spec/README.md": ""}


def found(docs, files=()):
    """What is wrong in `docs`, with the two indexes there and empty."""
    docs = INDEX | docs
    return c.check(docs, [*docs, *files])[0]


class Links(unittest.TestCase):
    def test_a_file_that_is_not_there(self):
        self.assertEqual(found({"a.md": "one\n[b](b.md)"}), ["a.md:2: no file b.md"])
        self.assertEqual(found({"a.md": "[b](b.md)", "b.md": ""}), [])

    def test_from_the_folder_of_the_document(self):
        text = "[c](../core/a.rs) [d](../core/) [e](<../core/a.rs> \"title\")"
        self.assertEqual(found({"app/a.md": text}, ["core/a.rs"]), [])
        self.assertEqual(len(found({"a.md": text}, ["core/a.rs"])), 3)

    def test_an_image_and_a_link_over_two_lines(self):
        self.assertEqual(found({"a.md": "![x](x.png)"}), ["a.md:1: no file x.png"])
        self.assertEqual(len(found({"a.md": "[two\nlines](b.md)"})), 1)

    def test_escapes_and_parentheses(self):
        self.assertEqual(found({"a.md": "[x](a%20b.txt) [y](c(1).txt)"}, ["a b.txt", "c(1).txt"]), [])

    def test_every_way_of_writing_one(self):
        for text in (
            "[a](b.md 'title')",
            "[a](<b.md>)",
            '<img alt="x" src="b.md">',
            "<a class='x' href='b.md'>a</a>",
            "[a][b]\n\n[b]: b.md",
            "[a][b]\n\n[b]: <b.md> \"title\"",
        ):
            with self.subTest(text=text):
                self.assertEqual(len(found({"a.md": text})), 1)
                self.assertEqual(found({"a.md": text, "b.md": ""}), [])
        self.assertEqual(found({"a.md": "[a](<not here.md>)"}), ["a.md:1: no file not here.md"])
        self.assertEqual(found({"a.md": "[a](<it is.md>)", "it is.md": ""}), [])

    def test_the_network_is_left_alone(self):
        self.assertEqual(found({"a.md": "[x](https://example.com/b.md#c) [y](mailto:a@example.com)"}), [])

    def test_code_has_no_links(self):
        self.assertEqual(found({"a.md": "```\n[b](b.md)\n```\nand `[b](b.md)`"}), [])
        # But what follows the code does, on its line.
        self.assertEqual(found({"a.md": "```\ncode\n```\n`x` [b](b.md)"}), ["a.md:4: no file b.md"])

    def test_a_loose_backtick_hides_nothing(self):
        self.assertEqual(len(found({"a.md": "a ` alone\n\n[b](b.md)\n\nand ` again"})), 1)

    def test_what_is_not_ours(self):
        self.assertEqual(found({"vendor/x/README.md": "[b](b.md)", "app/rust_builder/README.md": "[b](b.md)"}), [])


class Anchors(unittest.TestCase):
    def one(self, anchor, text):
        return len(found({"a.md": f"[x](b.md#{anchor})", "b.md": text}))

    def test_a_heading_that_is_not_there(self):
        self.assertEqual(found({"a.md": "[x](#two)\n\n## One"}), ["a.md:1: no heading #two"])
        self.assertEqual(self.one("one", "## One"), 0)
        self.assertEqual(self.one("one", "One"), 1)

    def test_accents_marks_and_code(self):
        self.assertEqual(self.one("32-crates-del-núcleo-corecrates", "### 3.2 Crates del núcleo (`core/crates/`)"), 0)
        self.assertEqual(self.one("32-crates-del-n%C3%BAcleo", "### 3.2 Crates del núcleo"), 0)
        self.assertEqual(self.one("32-crates-del-nucleo", "### 3.2 Crates del núcleo"), 1)
        self.assertEqual(self.one("q7--pruebas", "## Q7 · [Pruebas](https://example.com)"), 0)
        self.assertEqual(self.one("render_harness", "# render_harness"), 0)

    def test_the_same_heading_twice(self):
        twice = "## One\n\n## One"
        self.assertEqual(self.one("one-1", twice), 0)
        self.assertEqual(self.one("one-2", twice), 1)

    def test_a_comment_in_code_is_no_heading(self):
        self.assertEqual(self.one("one", "```bash\n# One\n```"), 1)

    def test_an_id_in_html(self):
        self.assertEqual(self.one("sg-106", '<a id="sg-106"></a>'), 0)


class Paths(unittest.TestCase):
    FILES = ("core/crates/vaelik-app/src/lib.rs",)

    def test_from_the_root_the_crates_or_the_document(self):
        for path in ("core/crates/vaelik-app/src/lib.rs", "vaelik-app/src/lib.rs:12-14", "vaelik-app/src/"):
            self.assertEqual(found({"SECURITY.md": f"`{path}`"}, self.FILES), [], path)
        self.assertEqual(found({"core/crates/vaelik-app/README.md": "`src/lib.rs`"}, self.FILES), [])

    def test_one_that_is_not_there(self):
        self.assertEqual(found({"SECURITY.md": "`vaelik-app/lib.rs`"}, self.FILES), ["SECURITY.md:1: no path vaelik-app/lib.rs"])
        self.assertEqual(len(found({"SECURITY.md": "`vaelik-app/api` `src/lib.rs`"}, self.FILES)), 2)

    def test_what_is_not_a_path_of_the_repository(self):
        self.assertEqual(found({"SECURITY.md": "`~/.ssh/config` `LISTEN/NOTIFY` `core/*.rs` `make a/b.rs`"}, self.FILES), [])

    def test_a_plan_is_of_its_date(self):
        docs = {"docs/README.md": "[p](plan/p.md)", "docs/plan/p.md": "`core/gone.rs`"}
        self.assertEqual(found(docs, self.FILES), [])


class Indexes(unittest.TestCase):
    def test_a_document_without_index(self):
        self.assertEqual(found({"spec/a.md": ""}), ["spec/README.md: does not list spec/a.md"])
        self.assertEqual(found({"spec/README.md": "[a](a.md)", "spec/a.md": ""}), [])
        self.assertEqual(len(found({"docs/plan/a.md": ""})), 1)

    def test_a_folder_listed_whole(self):
        docs = {"docs/adr/a.md": "", "docs/README.md": "[adr](adr/)"}
        self.assertEqual(found(docs), [])
        # Its own folder is not a list.
        self.assertEqual(len(found({"docs/README.md": "[here](.)", "docs/a.md": ""})), 1)

    def test_a_document_announced_and_not_written(self):
        self.assertEqual(found({"spec/README.md": "`sync.md`"}), ["spec/README.md:1: no path sync.md"])


class Floor(unittest.TestCase):
    def test_nothing_found_is_not_good(self):
        _, counts = c.check({}, [])
        self.assertEqual(len(c.few(counts)), len(c.LEAST))
        self.assertEqual(c.few(c.LEAST), [])

    def test_each_thing_is_counted(self):
        text = "## One\n\n[x](#one) [y](SECURITY.md) `docs/README.md`"
        _, counts = c.check(INDEX | {"SECURITY.md": text}, [*INDEX, "SECURITY.md"])
        self.assertEqual(counts, {"documents": 3, "links": 2, "anchors": 1, "paths": 1})


if __name__ == "__main__":
    unittest.main()

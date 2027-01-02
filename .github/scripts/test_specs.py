"""The names in spec/ are the ones in the code, and the other way round.

A name is what goes inside the data or keeps it apart: the text of a cipher or
of a signature, the service of a key in the system's keyring, the header of a
record and a key of the vault's `meta`. This does not check that the order of
the fields told there is the real one: the vectors of vaelik-crypto do. Nor the
version that the specs put after a header, as in VKLU2.

    python3 -m unittest discover -s .github/scripts -p test_specs.py
"""

import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]

KEYSTORE = "app/android/app/src/main/kotlin/com/hesperialabs/vaelik/VaultKeystore.kt"

# The least there has to be of each, so that an expression that stopped
# finding them does not pass for having nothing to compare.
NAMES = {
    # Whole, with its final \0 or without it: one is not the other.
    "text": (re.compile(r"vaelik (?:[A-Za-z0-9-]+ )+v\d+(?:(?: [a-z]+)*\\0)?"), 18),
    "service": (re.compile(r"com\.hesperialabs\.vaelik(?:\.[a-z-]+)+\.v\d+"), 3),
    # The specs write VKLU1 for version 1 of VKLU; in VKRK1 the digit is text.
    "header": (re.compile(r"\bVKRK\d|\bVK[A-Z]{2}(?![A-Z])"), 13),
    "meta key": (re.compile(r"\b[a-z]+(?:_[a-z]+)+_v\d+\b"), 8),
}

# What has no name of those and would leave data that does not open if it
# changed: where it is in the code, as it is written there, and the spec that
# tells it, with the same words or with the ones given.
LOOSE = [
    ("core/crates/vaelik-app/src/security/native.rs", r"\0local encryption only\0", "vault-session-v1.md", None),
    (KEYSTORE, '"vaelik." + (if (biometric) "unlock." else "device.") + id', "vault-session-v1.md",
     ["`vaelik.unlock.<identifier>`", "`vaelik.device.<identifier>`"]),
]

# A comment is found to be passed over: what it quotes is not in the code.
RUST = re.compile(
    r"""//[^\n]*|/\*.*?\*/|'(?:\\[^']+|[^'\\])'|r(#*)"(?P<raw>.*?)"\1|"(?P<text>(?:\\.|[^"\\])*)\"""",
    re.S,
)
TEST_MODULE = re.compile(r"^#\[cfg\(test\)\]\n(?:#\[[^\n]*\n)*mod \w+ \{\n.*?^\}$", re.M | re.S)
# It quotes the names of before on purpose.
OLD_NAMES = re.compile(r"^## Los nombres de la 0\.4\n.*?(?=^## |\Z)", re.M | re.S)


def names(text):
    return {(kind, found) for kind, (pattern, _) in NAMES.items() for found in pattern.findall(text)}


def in_spec(text):
    """A name may be cut by the end of a line."""
    return names(re.sub(r"\s+", " ", OLD_NAMES.sub("", text)))


def strings(text):
    """The ones of a file of Rust, without those of its tests."""
    return [m["text"] or m["raw"] or "" for m in RUST.finditer(TEST_MODULE.sub("", text))]


def in_code(text):
    return set().union(*map(names, strings(text)))


def unnamed(text):
    """What keeps apart a cipher or a signature without being a name: without
    its version, for instance, it would be in no spec and nobody would know."""
    whole = NAMES["text"][0]
    return [s for s in strings(text) if re.match(r"vaelik .*\\0$", s) and not whole.fullmatch(s)]


def specs():
    return {p.name: p.read_text(encoding="utf-8") for p in sorted((ROOT / "spec").glob("*.md"))}


def sources():
    for path in sorted((ROOT / "core/crates").glob("*/src/**/*.rs")):
        if "tests" not in path.parts and path.name not in ("tests.rs", "frb_generated.rs"):
            yield path.read_text(encoding="utf-8")


class Specs(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.specs = specs()
        cls.spec = set().union(*map(in_spec, cls.specs.values()))
        cls.code = set().union(*map(in_code, sources()))

    def test_what_the_specs_name_is_in_the_code(self):
        self.assertEqual(sorted(self.spec - self.code), [])

    def test_what_the_code_names_is_in_the_specs(self):
        self.assertEqual(sorted(self.code - self.spec), [])

    def test_every_text_of_a_cipher_is_a_name(self):
        self.assertEqual([s for text in sources() for s in unnamed(text)], [])

    def test_what_has_no_name(self):
        for path, code, spec, told in LOOSE:
            with self.subTest(code=code):
                self.assertIn(code, (ROOT / path).read_text(encoding="utf-8"))
                for words in told or [code]:
                    self.assertIn(words, self.specs[spec])

    def test_there_is_something_to_compare(self):
        for where, found in (("spec", self.spec), ("code", self.code)):
            for kind, (_, least) in NAMES.items():
                with self.subTest(where=where, kind=kind):
                    self.assertGreaterEqual(len([n for k, n in found if k == kind]), least)

    def test_the_envelope_has_its_spec(self):
        found = in_spec(self.specs.get("envelope-v1.md", ""))
        for name in (r"vaelik envelope v1 signature\0", r"vaelik envelope v1 revision\0"):
            self.assertIn(("text", name), found)

    def test_every_format_of_the_vault_has_its_row(self):
        store = (ROOT / "core/crates/vaelik-vault/src/store.rs").read_text(encoding="utf-8")
        accepted = set(re.findall(r"\((\d+)\.\.=(\d+)\)\.contains\(&format\)", store))
        self.assertEqual(len(accepted), 1, accepted)
        first, last = map(int, accepted.pop())
        rows = re.findall(r"^\| (\d+) \|", self.specs["vault-sqlite-v2.md"], re.M)
        self.assertEqual(rows, [str(n) for n in range(first, last + 1)])


class Names(unittest.TestCase):
    CODE = r'const A: &[u8] = b"vaelik a box v1\0"; // "vaelik not this v1\0"'

    def test_the_same(self):
        self.assertEqual(in_spec(r"under `vaelik a box v1\0`, as AAD"), in_code(self.CODE))

    def test_one_that_is_cut_by_the_line(self):
        self.assertEqual(in_spec("under `vaelik a\n  box v1\\0`, as AAD"), in_code(self.CODE))

    def test_one_that_differs(self):
        for spec in ("`vaelik a box v1`", r"`vaelik a box v2\0`", r"`vaelik the box v1\0`", r"`v1\0`"):
            with self.subTest(spec=spec):
                self.assertNotEqual(in_spec(spec), in_code(self.CODE))

    def test_what_comes_after_the_version(self):
        self.assertEqual(in_spec(r'sign("vaelik a v1 seal\0" || U)'), {("text", r"vaelik a v1 seal\0")})
        self.assertNotEqual(in_spec("`vaelik a v1 seal`"), in_spec(r"`vaelik a v1 seal\0`"))

    def test_one_with_numbers_or_hyphens(self):
        self.assertEqual(in_spec(r"`vaelik sha256 re-key v1\0`"), {("text", r"vaelik sha256 re-key v1\0")})

    def test_one_that_is_no_name(self):
        code = r'(b"vaelik a box\0", b"vaelik a box v1\0", b"vaelik A_b v1\0", "vaelik is open")'
        self.assertEqual(unnamed(code), [r"vaelik a box\0", r"vaelik A_b v1\0"])

    def test_the_other_kinds(self):
        want = {
            ("service", "com.hesperialabs.vaelik.a-b.v1"),
            ("header", "VKLU"),
            ("header", "VKRK1"),
            ("meta key", "local_native_v1"),
        }
        self.assertEqual(in_spec("`com.hesperialabs.vaelik.a-b.v1/<id>`, VKLU2, `VKRK1` and `local_native_v1`"), want)
        code = r'("com.hesperialabs.vaelik.a-b.v1", b"VKLU\x02", "VKRK1", r#"local_native_v1"#)'
        self.assertEqual(in_code(code), want)

    def test_a_string_of_a_test_is_not_in_the_code(self):
        test = '#[cfg(test)]\nmod tests {\n    const B: &str = "VKZZ";\n}\n'
        self.assertEqual(in_code(f'{test}const A: &str = "VKAA";\n'), {("header", "VKAA")})

    def test_a_quote_in_a_char_or_a_comment_opens_no_string(self):
        self.assertEqual(in_code("let q = '\"'; /* \" */ let a = \"VKAA\"; // \"\nlet b = \"VKBB\";"),
                         {("header", "VKAA"), ("header", "VKBB")})

    def test_the_section_of_the_old_names_is_passed_over(self):
        text = "VKAA\n## Los nombres de la 0.4\n\nVKBB\n### More\nVKCC\n## Next\nVKDD\n"
        self.assertEqual(in_spec(text), {("header", "VKAA"), ("header", "VKDD")})


if __name__ == "__main__":
    unittest.main()

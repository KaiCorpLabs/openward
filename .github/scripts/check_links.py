#!/usr/bin/env python3
"""The documents point at things that exist. Without network, this fails for:

- a relative link to a file or a heading that is not there, in any document;
- a path between backticks that is not there, in the documents that tell how
  things are today: a plan or an ADR names what there was on its date. In an
  index, the name of a document too;
- a document of docs/ or spec/ that its index does not list.

    python3 .github/scripts/check_links.py
"""

import pathlib
import posixpath
import re
import subprocess
import sys
import urllib.parse

ROOT = pathlib.Path(__file__).resolve().parents[2]

# Not ours, or the output of a program.
SKIP = re.compile(r"^vendor/|(^|/)rust_builder/|^spikes/[^/]+/results/")
ALIVE = re.compile(
    r"^[^/]+\.md$|^docs/(ARCHITECTURE|THREAT_MODEL|README)\.md$|^docs/dev/|^spec/"
    r"|^core/crates/[^/]+/README\.md$"
)
INDEXES = ("docs/README.md", "spec/README.md")

# The least there has to be of each, so that an expression that stopped
# finding them does not pass for having nothing wrong.
LEAST = {"documents": 50, "links": 1000, "anchors": 400, "paths": 30}

FENCE = re.compile(r"^ {0,3}(?:> ?)*\s*(`{3,}|~{3,})[^\n]*\n.*?(?:^[ >]*\1[`~]*[ \t]*$|\Z)", re.M | re.S)
# Inside one paragraph: a loose backtick does not take the rest of the text.
CODE = re.compile(r"(?<!`)(`+)(?!`)((?:(?!\n[ \t]*\n).)+?)(?<!`)\1(?!`)", re.S)
LINKS = [
    # [text](path "title"), with or without <> and with either quotes.
    re.compile(
        r"""\]\(\s*(?:<([^<>\n]*)>|([^\s()<>]*(?:\([^\s()]*\)[^\s()<>]*)*))(?:\s+(?:"[^"]*"|'[^']*'))?\s*\)"""
    ),
    # [name]: path
    re.compile(r"^ {0,3}\[[^\]^\n]+\]:[ \t]*(?:<([^<>\n]*)>|(\S+))", re.M),
    re.compile(r"""<(?:img|a)\s[^>]*?\b(?:src|href)=(?:"([^"]*)"|'([^']*)')"""),
]
HEADING = re.compile(r"^ {0,3}#{1,6}[ \t]+(.+?)[ \t#]*$", re.M)
ID = re.compile(r"<a\s+(?:id|name)=\"([^\"]+)\"")
# With a folder, and maybe with its lines behind.
PATH = re.compile(r"((?:[\w.@-]+/)+[\w.@-]*)(?::\d[\d,:-]*)?")
NAME = re.compile(r"[\w.-]+\.md")


def slug(heading):
    """The anchor that GitHub gives to a heading."""
    text = re.sub(r"!?\[([^\]]*)\]\([^)]*\)", r"\1", heading)
    return re.sub(r"[^\w\- ]", "", text.lower()).replace(" ", "-")


def anchors(text):
    text = FENCE.sub("", text)
    found = set(ID.findall(text))
    for heading in HEADING.findall(text):
        name = base = slug(heading)
        again = 0
        while name in found:
            again += 1
            name = f"{base}-{again}"
        found.add(name)
    return found


def check(docs, files):
    """The problems in `docs`, the text of each document by its path, in a
    repository with `files`; and how many things were looked at."""
    there = set(files)
    for path in files:
        there.update(str(p) for p in pathlib.PurePosixPath(path).parents)
    names = {posixpath.basename(path) for path in files}
    # What a path of the repository starts with: a folder of the root or a crate.
    starts = {path.split("/")[0] for path in files if "/" in path}
    starts |= {path.split("/")[2] for path in files if re.match(r"core/crates/[^/]+/", path)}
    heads = {path: anchors(text) for path, text in docs.items()}
    problems, linked = [], {}
    counts = dict.fromkeys(LEAST, 0)
    for path, text in docs.items():
        if SKIP.search(path):
            continue
        counts["documents"] += 1
        here = posixpath.dirname(path)
        prose = FENCE.sub(lambda m: "\n" * m[0].count("\n"), text)

        def problem(match, what):
            problems.append(f"{path}:{prose.count(chr(10), 0, match.start()) + 1}: {what}")

        # As long as it was, so that what follows stays on its line.
        plain = CODE.sub(lambda m: re.sub(r"[^\n]", "x", m[0]), prose)
        for m in (m for link in LINKS for m in link.finditer(plain)):
            written = m[1] or m[2] or ""
            target, _, anchor = urllib.parse.unquote(written).partition("#")
            if re.match(r"[a-z][a-z0-9+.-]*:|//", target, re.I):
                continue
            counts["links"] += 1
            to = posixpath.normpath(posixpath.join(here, target)) if target else path
            linked.setdefault(path, set()).add(to)
            if to not in there:
                problem(m, f"no file {written}")
            elif anchor and to in heads:
                counts["anchors"] += 1
                if anchor not in heads[to]:
                    problem(m, f"no heading {written}")
        if not ALIVE.search(path):
            continue
        for m in CODE.finditer(prose):
            code = m[2].strip()
            if path in INDEXES and NAME.fullmatch(code):
                found = code in names
            elif (named := PATH.fullmatch(code)) and (
                named[1].split("/")[0] in starts or re.search(r"\.[a-z]{1,5}$", named[1])
            ):
                # From the document, the root or the folder of the crates.
                bases = (here, "", "core/crates")
                found = any(posixpath.normpath(posixpath.join(b, named[1])) in there for b in bases)
            else:
                continue
            counts["paths"] += 1
            if not found:
                problem(m, f"no path {code}")
    for index in INDEXES:
        home = posixpath.dirname(index)
        listed = linked.get(index, set())
        for path in docs:
            folder = posixpath.dirname(path)
            if path == index or not path.startswith(home + "/") or path in listed:
                continue
            # A folder may be listed whole.
            if folder == home or folder not in listed:
                problems.append(f"{index}: does not list {path}")
    return problems, counts


def few(counts):
    return [f"only {counts[what]} {what}, of at least {least}" for what, least in LEAST.items() if counts[what] < least]


def main():
    # Also what is not committed yet, but not what git ignores: that is only here.
    command = ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"]
    listed = subprocess.run(command, cwd=ROOT, capture_output=True, check=True).stdout.decode()
    files = sorted({name for name in listed.split("\0") if name and (ROOT / name).exists()})
    docs = {name: (ROOT / name).read_text(encoding="utf-8") for name in files if name.endswith(".md")}
    problems, counts = check(docs, files)
    problems += few(counts)
    for p in problems:
        print(p, file=sys.stderr)
    if problems:
        sys.exit(f"{len(problems)} problems in the documents (.github/scripts/check_links.py)")
    print(", ".join(f"{n} {what}" for what, n in counts.items()))


if __name__ == "__main__":
    main()

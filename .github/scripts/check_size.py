#!/usr/bin/env python3
"""Compares what a package weighs with .github/size-budget.json:

    .github/scripts/check_size.py <Linux|macOS|Windows|Android-arm64|…> [--warn]

Two sizes: the package as it is downloaded, and the Rust core inside it,
uncompressed. The limit is the committed baseline plus 5 %, and not the run
before: slow growth adds up and is seen too. A baseline of null is measured
and reported, and not enforced yet. With --warn nothing fails.
"""

import json
import os
import pathlib
import sys
import tarfile
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
BUDGET = ".github/size-budget.json"
MARGIN = 5  # %

# The package, and the core: its name inside the package or, on macOS, where
# it is linked into the executable, the file the .dmg is made from.
PLATFORMS = {
    "Linux": ("app/build/OpenWard-*-linux-x64.tar.gz", "bundle/lib/libopenward_ffi.so"),
    "macOS": (
        "app/build/OpenWard-*-macos.dmg",
        "app/build/macos/Build/Products/Release/OpenWard.app/Contents/MacOS/OpenWard",
    ),
    "Windows": ("app/build/OpenWard-*-windows-x64.zip", "Release/openward_ffi.dll"),
    "Android-arm64": (
        "app/build/app/outputs/flutter-apk/app-release.apk",
        "lib/arm64-v8a/libopenward_ffi.so",
    ),
    # Another toolchain and an older glibc than the runner's: other sizes.
    "container-Linux-x86_64": ("app/build/OpenWard-*-linux-x86_64.tar.gz", "OpenWard/lib/libopenward_ffi.so"),
    "container-Linux-aarch64": ("app/build/OpenWard-*-linux-aarch64.tar.gz", "OpenWard/lib/libopenward_ffi.so"),
}


def only(found, what):
    if len(found) != 1:
        raise ValueError(f"{what}: {len(found)} found, and it has to be one")
    return found[0]


def measure(root, platform):
    """The bytes of the package and of the core."""
    pattern, core = PLATFORMS[platform]
    package = only(sorted(root.glob(pattern)), pattern)
    if package.suffix == ".dmg":
        size = only(list(root.glob(core)), core).stat().st_size
    elif package.suffix == ".gz":
        with tarfile.open(package) as archive:
            size = only([m.size for m in archive if m.name == core], f"{core} in {package.name}")
    else:
        with zipfile.ZipFile(package) as archive:
            size = only([m.file_size for m in archive.infolist() if m.filename == core], f"{core} in {package.name}")
    return {"package": package.stat().st_size, "core": size}


def compare(platform, sizes, budget):
    """The table, what is over the limit and what is only worth a warning."""
    table = [f"| {platform} | Bytes | Baseline | Change | Limit |", "|---|--:|--:|--:|--:|"]
    errors, warnings = [], []
    for name, size in sizes.items():
        where = f"«{name}» of «{platform}» in {BUDGET}"
        if name not in budget.get(platform, {}):
            errors.append(f"there is no {where}; it measures {size}")
            continue
        base = budget[platform][name]
        if base is None:
            table.append(f"| {name} | {size:,} | - | - | - |")
            warnings.append(f"{platform}, {name}: not enforced yet. Set {where} to {size}")
            continue
        if type(base) is not int or base <= 0:
            errors.append(f"{where} is {base!r}, and not a number of bytes")
            continue
        limit = base * (100 + MARGIN) // 100
        change = f"{(size - base) / base:+.1%}"
        table.append(f"| {name} | {size:,} | {base:,} | {change} | {limit:,} |")
        if size > limit:
            errors.append(
                f"{platform}, {name}: {size:,} bytes, {change} over the baseline, and the limit is +{MARGIN} %. "
                f"If it has to grow, set {where} to {size} in this same pull request, with the reason in its «why»"
            )
        elif size * 100 < base * (100 - MARGIN):
            warnings.append(f"{platform}, {name}: {change}. Lower {where} to {size}, so that the limit follows it")
    return table, errors, warnings


def main(args, root=ROOT):
    platform = args[0]
    table, warnings = [], []
    try:
        budget = json.loads((root / BUDGET).read_text(encoding="utf-8"))
        table, errors, warnings = compare(platform, measure(root, platform), budget)
    except (OSError, EOFError, ValueError, tarfile.TarError, zipfile.BadZipFile) as error:
        # On one line: GitHub cuts an annotation at the first newline.
        errors = [f"{platform}: {' '.join(str(error).split())}"]
    if "--warn" in args[1:]:
        errors, warnings = [], errors + warnings
    print("\n".join(table))
    for level, messages in [("error", errors), ("warning", warnings)]:
        for message in messages:
            print(f"::{level} title=Size::{message}")
    if summary := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(summary, "a", encoding="utf-8") as out:
            out.write("\n".join([*table, "", *(f"- {m}" for m in errors + warnings), "", ""]))
    return 1 if errors else 0


if __name__ == "__main__":
    # On Windows, a pipe's encoding is not UTF-8.
    sys.stdout.reconfigure(encoding="utf-8")
    if len(sys.argv) < 2 or sys.argv[1] not in PLATFORMS or sys.argv[2:] not in ([], ["--warn"]):
        sys.exit(f"usage: check_size.py <{'|'.join(PLATFORMS)}> [--warn]")
    sys.exit(main(sys.argv[1:]))

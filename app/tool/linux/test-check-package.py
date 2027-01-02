#!/usr/bin/env python3
"""What check-package.sh reads of a package's binaries, with an objdump and a
container runtime that are made up."""
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile
import unittest

SCRIPT = Path(__file__).with_name('check-package.sh')

# As GNU objdump writes it; `objdump -p` and then `objdump -T`.
NEEDS = """
Version References:
  required from libstdc++.so.6:
    0x0297f861 0x00 07 CXXABI_1.3.9
    0x0297f871 0x00 04 {glibcxx}
  required from libc.so.6:
    0x069691b4 0x00 03 GLIBC_2.34
    0x09691a75 0x00 02 {glibc}
"""
SYMBOLS = """
DYNAMIC SYMBOL TABLE:
0000000000000000      DF *UND*\t0000000000000000 (GLIBC_2.34) __libc_start_main
0000000000000000  w   DF *UND*\t0000000000000000 ({glibc}) too_new
"""


class CheckPackageTests(unittest.TestCase):
    def check(self, glibc='GLIBC_2.9', glibcxx='GLIBCXX_3.4.9', needs=NEEDS):
        with tempfile.TemporaryDirectory(prefix='vaelik check ') as tmp:
            root = Path(tmp)
            tools = root / 'bin'
            tools.mkdir()
            for name, body in {
                'objdump': 'if [ "$1" = -p ]; then cat "$TEST_ROOT/needs"; else cat "$TEST_ROOT/symbols"; fi',
                'runtime': 'printf "%s\\n" "$@" > "$TEST_ROOT/trace"',
            }.items():
                (tools / name).write_text(f'#!/bin/sh\n{body}\n')
                (tools / name).chmod(0o755)
            (root / 'needs').write_text(needs.format(glibc=glibc, glibcxx=glibcxx))
            (root / 'symbols').write_text(SYMBOLS.format(glibc=glibc))
            package = root / 'Vaelik-1.0.0+abc1234-linux-x86_64.tar.gz'
            with tarfile.open(package, 'w:gz') as archive:
                archive.add(root / 'needs', 'Vaelik/vaelik')
                archive.add(root / 'needs', 'Vaelik/lib/libvaelik_ffi.so')
            result = subprocess.run(
                [SCRIPT, package], capture_output=True, text=True,
                env={'PATH': f'{tools}:{os.environ["PATH"]}', 'RUNTIME': str(tools / 'runtime'), 'TEST_ROOT': tmp})
            opened = (root / 'trace').exists()
            return result.returncode, opened, result.stdout, result.stderr

    def test_says_what_it_needs_and_then_opens_it(self):
        code, opened, out, error = self.check()
        self.assertEqual((code, opened), (0, True), error)
        self.assertRegex(out, r'lib/libvaelik_ffi\.so +2\.34 +3\.4\.9 +1\.3\.9\n')
        self.assertIn('needs glibc 2.34 and GLIBCXX 3.4.9;', out)

    def test_names_the_file_and_the_symbol_of_a_newer_glibc(self):
        code, opened, out, error = self.check(glibc='GLIBC_2.100')
        self.assertEqual((code, opened), (1, False))
        self.assertIn('needs glibc 2.100 ', out)
        self.assertIn('lib/libvaelik_ffi.so asks for GLIBC_2.100: too_new\n', error)
        self.assertIn('vaelik asks for GLIBC_2.100: too_new\n', error)

    def test_a_newer_libstdcxx_counts_too(self):
        code, opened, _, error = self.check(glibcxx='GLIBCXX_3.4.100')
        self.assertEqual((code, opened), (1, False))
        self.assertIn('asks for GLIBCXX_3.4.100', error)

    def test_jammy_boundary_and_build_image(self):
        build = SCRIPT.with_name('Containerfile').read_text()
        image = next(row.split('=', 1)[1] for row in SCRIPT.read_text().splitlines()
                     if row.startswith('MIN_IMAGE='))
        self.assertTrue(image.startswith('docker.io/library/ubuntu:22.04@sha256:'))
        self.assertIn('FROM ' + image, build.splitlines())
        code, opened, _, error = self.check('GLIBC_2.35', 'GLIBCXX_3.4.30')
        self.assertEqual((code, opened), (0, True), error)
        for args in [('GLIBC_2.36', 'GLIBCXX_3.4.30'), ('GLIBC_2.35', 'GLIBCXX_3.4.31')]:
            with self.subTest(args=args):
                self.assertEqual(self.check(*args)[:2], (1, False))

    def test_packed_relocations_ask_for_glibc_2_36(self):
        code, opened, out, _ = self.check(glibc='GLIBC_ABI_DT_RELR')
        self.assertEqual((code, opened), (1, False))
        self.assertIn('needs glibc 2.36 ', out)

    def test_reading_nothing_is_not_passing(self):
        code, opened, _, error = self.check(needs='')
        self.assertEqual((code, opened), (1, False))
        self.assertIn('no binary of the package', error)


if __name__ == '__main__':
    unittest.main()

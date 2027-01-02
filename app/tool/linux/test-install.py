#!/usr/bin/env python3
"""Installs and uninstalls a made-up package, in a home folder of its own."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
ID = 'com.hesperialabs.vaelik'


def tree(folder):
    """What there is in a folder, with its contents."""
    return {
        p.relative_to(folder).as_posix(): os.readlink(p) if p.is_symlink() else p.read_bytes()
        for p in folder.rglob('*') if p.is_symlink() or p.is_file()
    }


class InstallTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix='vaelik install ')
        self.addCleanup(tmp.cleanup)
        self.root = Path(os.path.realpath(tmp.name))
        self.home = self.root / 'a home'
        self.home.mkdir()
        self.app = self.home / '.local/lib/vaelik'
        self.link = self.home / '.local/bin/vaelik'
        self.share = self.home / '.local/share'
        self.entry = self.share / 'applications' / f'{ID}.desktop'
        # As somebody who has opened it already.
        self.data = self.share / ID
        self.data.mkdir(parents=True)
        (self.data / 'vault.db').write_bytes(b'the vault')
        self.package = self.pack('1')

    def pack(self, version):
        package = self.root / f'package {version}' / 'Vaelik'
        (package / 'lib').mkdir(parents=True)
        (package / 'data').mkdir()
        (package / 'vaelik').write_text(f'#!/bin/sh\necho "version {version}"\n')
        (package / 'vaelik').chmod(0o755)
        (package / 'lib' / f'only-in-{version}.so').write_text(version)
        (package / 'data' / 'icudtl.dat').write_text(version)
        subprocess.run([HERE / 'add-installer.sh', package], check=True)
        return package

    def run_script(self, package, *args, home=None, umask=0o022, **env):
        environment = {'PATH': os.environ['PATH'], 'HOME': str(home or self.home), **env}
        return subprocess.run(
            [package / 'install.sh', *args], env=environment, capture_output=True, text=True,
            preexec_fn=lambda: os.umask(umask))

    def good(self, *args, **options):
        result = self.run_script(*args, **options)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout

    def refused(self, why, *args, **options):
        """It says why, and leaves everything as it was."""
        before = tree(self.root)
        result = self.run_script(*args, **options)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn(why, result.stderr)
        self.assertEqual(tree(self.root), before)

    def test_installs_what_the_menu_needs(self):
        self.good(self.package)
        self.assertEqual(tree(self.app), tree(self.package))
        self.assertIn(f'Exec="{self.app}/vaelik"\n', self.entry.read_text())
        self.assertEqual(subprocess.check_output([self.link], text=True), 'version 1\n')
        icons = self.share / 'icons/hicolor'
        self.assertEqual(set(tree(icons)), {f'{s}x{s}/apps/{ID}.png' for s in (48, 128, 256, 512)})
        self.assertEqual(list((self.home / '.local/lib').iterdir()), [self.app])

    def test_it_is_not_where_the_app_would_keep_its_data(self):
        """path_provider takes ~/.local/share/vaelik as the data's folder."""
        self.good(self.package)
        self.assertFalse((self.share / 'vaelik').exists())

    def test_uninstalling_leaves_only_the_data(self):
        for package in [self.package, self.app]:
            with self.subTest(package=package.name):
                self.good(self.package)
                self.good(package, '--uninstall')
                self.assertEqual(tree(self.home), {f'.local/share/{ID}/vault.db': b'the vault'})
                self.assertFalse(self.app.exists())
        self.good(self.package, '--uninstall')

    def test_updating_replaces_it_all_but_the_data(self):
        self.good(self.package)
        newer = self.pack('2')
        self.good(newer)
        self.assertEqual(tree(self.app), tree(newer))
        self.assertEqual(tree(self.data), {'vault.db': b'the vault'})
        # And from the installed copy itself.
        self.good(self.app)
        self.assertEqual(tree(self.app), tree(newer))

    def test_folders_that_the_app_accepts(self):
        """It refuses data under folders that others can write to."""
        shutil.rmtree(self.home / '.local')
        self.good(self.package, umask=0o002)
        for folder in [self.home / '.local', self.share, self.app]:
            self.assertEqual(folder.stat().st_mode & 0o022, 0, folder)

    def test_somebody_s_files_in_its_place(self):
        self.good(self.package)
        (self.app / 'my data').mkdir()
        (self.app / 'my data/vault.db').write_bytes(b'another vault')
        self.refused('my data/vault.db', self.pack('2'))
        self.refused('my data/vault.db', self.package, '--uninstall')
        shutil.rmtree(self.app)
        self.app.mkdir()
        (self.app / 'vaelik').write_text('something else')
        self.refused('not an installation', self.package)
        self.refused('not an installation', self.package, '--uninstall')
        shutil.rmtree(self.app)
        self.app.symlink_to(self.data)
        self.refused('not an installation', self.package)
        self.refused('not an installation', self.package, '--uninstall')

    def test_data_kept_in_the_unpacked_package(self):
        """VAELIK_DATA may be in it: it is neither copied nor moved."""
        (self.package / 'data/vault.db').write_bytes(b'another vault')
        before = tree(self.package)
        self.good(self.package)
        self.assertFalse((self.app / 'data/vault.db').exists())
        self.good(self.package, '--uninstall')
        self.assertEqual(tree(self.package), before)

    def test_an_incomplete_package_changes_nothing(self):
        self.good(self.package)
        newer = self.pack('2')
        (newer / 'data/icudtl.dat').unlink()
        self.refused('not complete', newer)

    def test_another_command_with_its_name_stays(self):
        self.link.parent.mkdir(parents=True)
        self.link.write_text('mine')
        self.assertIn('was there already', self.good(self.package))
        self.good(self.package, '--uninstall')
        self.assertEqual(self.link.read_text(), 'mine')

    def test_homes_where_it_cannot_be(self):
        self.refused('XDG_DATA_HOME', self.package, XDG_DATA_HOME=str(self.home / '.local/lib'))
        odd = self.root / '100% $mine'
        odd.mkdir()
        self.refused('characters', self.package, home=odd)


if __name__ == '__main__':
    unittest.main()

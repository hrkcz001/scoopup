"""Unit tests for lifecycle archive composition; no Scoop commands are executed."""
import contextlib
import importlib.util
import io
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock
import zipfile


spec = importlib.util.spec_from_file_location(
    'package_fixture', Path(__file__).with_name('package-fixture.py'))
assert spec is not None and spec.loader is not None
package_fixture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(package_fixture)


class PackageFixtureTests(unittest.TestCase):
    def test_published_install_upgrades_with_current_build_contents(self):
        with tempfile.TemporaryDirectory(prefix='sup-archive-unit-') as temporary:
            root = Path(temporary)
            core = root / 'fake-scoop-core'
            core.mkdir()
            (core / 'core.ps1').write_text('# Fake core; never executed.\n')
            published = root / 'scoopup-1.0.0.zip'
            with zipfile.ZipFile(published, 'w') as archive:
                archive.writestr('ScoopUP.psd1', "ModuleVersion = '1.0.0'\n")
                archive.writestr('ScoopUP.psm1', b'old published module')

            def run_fixture(shell, script, *arguments, env):
                self.assertEqual(shell, 'pwsh')
                if script.name == 'build.ps1':
                    output = Path(arguments[arguments.index('-OutputDirectory') + 1])
                    output.mkdir()
                    with zipfile.ZipFile(output / 'scoopup-2.0.0.zip', 'w') as archive:
                        archive.writestr('ScoopUP.psd1', "ModuleVersion = '2.0.0'\n")
                        archive.writestr('ScoopUP.psm1', b'current checkout module')
                else:
                    self.assertEqual(script.name, 'package-lifecycle.Integration.ps1')
                    initial = Path(arguments[arguments.index('-ArchivePath') + 1])
                    upgrade = Path(arguments[arguments.index('-UpgradeArchive') + 1])
                    self.assertEqual(initial, published)
                    with zipfile.ZipFile(initial) as archive:
                        self.assertEqual(archive.read('ScoopUP.psm1'), b'old published module')
                    with zipfile.ZipFile(upgrade) as archive:
                        self.assertEqual(archive.read('ScoopUP.psm1'), b'current checkout module')
                        self.assertEqual(archive.read('ScoopUP.psd1'), b"ModuleVersion = '99.0.0'\n")

            argv = ['package-fixture.py', '--scoop-root', str(core),
                    '--published-archive', str(published), '--shell', 'pwsh']
            with mock.patch.object(sys, 'argv', argv), \
                    mock.patch.object(package_fixture, 'run', side_effect=run_fixture) as run, \
                    contextlib.redirect_stdout(io.StringIO()):
                package_fixture.main()
            self.assertEqual(run.call_count, 2)


if __name__ == '__main__':
    unittest.main()

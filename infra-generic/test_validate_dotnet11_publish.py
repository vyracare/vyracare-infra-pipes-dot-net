import json
import os
import stat
import tempfile
import unittest
from unittest.mock import patch
from pathlib import Path

import validate_dotnet11_publish as subject

ELF = (b'\x7fELF\x02\x01\x01' + b'\x00' * 9 + b'\x03\x00\x3e\x00'
       + b'\x01\x00\x00\x00' + b'\x00' * 28 + b'\x40\x00' + b'\x00' * 10)
CONFIG = {'runtimeOptions': {'tfm': 'net11.0', 'includedFrameworks': [
    {'name': 'Microsoft.NETCore.App', 'version': '11.0.1'},
    {'name': 'Microsoft.AspNetCore.App', 'version': '11.0.1'}]}}


class PublishValidationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        for name in ('bootstrap', *subject.ICU, *subject.RUNTIME):
            item = self.root / name
            item.parent.mkdir(parents=True, exist_ok=True)
            item.write_bytes(ELF)
        (self.root / 'bootstrap').chmod(stat.S_IRUSR | stat.S_IWUSR | stat.S_IXUSR)
        (self.root / 'App.dll').write_bytes(b'fixture')
        (self.root / 'App.deps.json').write_text('{}')
        (self.root / 'App.runtimeconfig.json').write_text(json.dumps(CONFIG))

    def test_valid_fixture(self):
        subject.validate(self.root, 'App')

    def test_missing_application_file_and_invalid_assembly_are_rejected(self):
        (self.root / 'App.dll').unlink()
        with self.assertRaisesRegex(ValueError, 'Missing required file'):
            subject.validate(self.root, 'App')
        with self.assertRaisesRegex(ValueError, 'Invalid assembly'):
            subject.validate(self.root, '../App')

    def test_wrong_runtime_and_wrong_architecture_are_rejected(self):
        (self.root / 'App.runtimeconfig.json').write_text('{"runtimeOptions":{"tfm":"net10.0"}}')
        with self.assertRaisesRegex(ValueError, 'self-contained'):
            subject.validate(self.root, 'App')
        (self.root / 'App.runtimeconfig.json').write_text(json.dumps(CONFIG))
        (self.root / 'bootstrap').write_bytes(b'bad')
        with self.assertRaisesRegex(ValueError, 'ELF'):
            subject.validate(self.root, 'App')

    def test_truncated_or_invalid_elf_headers_are_rejected(self):
        for payload in (ELF[:20], ELF[:16] + b'\x01\x00' + ELF[18:],
                        ELF[:20] + b'\x00' * 4 + ELF[24:],
                        ELF[:52] + b'\x00\x00' + ELF[54:]):
            with self.subTest(payload=payload):
                (self.root / 'libcoreclr.so').write_bytes(payload)
                with self.assertRaisesRegex(ValueError, 'ELF'):
                    subject.validate(self.root, 'App')

    def test_oversized_publish_directory_is_rejected(self):
        with patch.object(subject, 'MAX_BYTES', 1):
            with self.assertRaisesRegex(ValueError, 'size limit'):
                subject.validate(self.root, 'App')

    def test_symlink_anywhere_in_publish_directory_is_rejected(self):
        try:
            (self.root / 'unexpected-link').symlink_to(self.root / 'App.dll')
        except OSError as error:
            if getattr(error, 'winerror', None) == 1314:
                self.skipTest('Creating a symlink requires Windows developer mode or permission')
            raise
        with self.assertRaisesRegex(ValueError, 'Symlink'):
            subject.validate(self.root, 'App')

    def test_rejects_unpatched_frameworks(self):
        for name in ('Microsoft.NETCore.App', 'Microsoft.AspNetCore.App'):
            config = json.loads(json.dumps(CONFIG))
            for framework in config['runtimeOptions']['includedFrameworks']:
                if framework['name'] == name:
                    framework['version'] = '11.0.0'
            (self.root / 'App.runtimeconfig.json').write_text(json.dumps(config), encoding='utf-8')
            with self.assertRaisesRegex(ValueError, 'security baseline'):
                subject.validate(self.root, 'App')

    @unittest.skipUnless(hasattr(os, 'mkfifo'), 'Named pipes are validated on supported Unix systems')
    def test_special_file_is_rejected(self):
        os.mkfifo(self.root / 'unexpected-pipe')
        with self.assertRaisesRegex(ValueError, 'Special file'):
            subject.validate(self.root, 'App')

    @unittest.skipIf(__import__('sys').platform == 'win32', 'Unix executable permissions are validated on Linux')
    def test_non_executable_bootstrap_is_rejected(self):
        (self.root / 'bootstrap').chmod(stat.S_IRUSR | stat.S_IWUSR)
        with self.assertRaisesRegex(ValueError, 'executable'):
            subject.validate(self.root, 'App')


if __name__ == '__main__':
    unittest.main()

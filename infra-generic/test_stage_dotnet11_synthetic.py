import json
import tempfile
import unittest
from pathlib import Path

import stage_dotnet11_synthetic as subject

ELF = (b'\x7fELF\x02\x01\x01' + b'\x00' * 9 + b'\x03\x00\x3e\x00'
       + b'\x01\x00\x00\x00' + b'\x00' * 28 + b'\x40\x00' + b'\x00' * 10)
CONFIG = {'runtimeOptions': {'tfm': 'net11.0', 'includedFrameworks': [
    {'name': 'Microsoft.NETCore.App', 'version': '11.0.1'},
    {'name': 'Microsoft.AspNetCore.App', 'version': '11.0.1'}]}}


class SyntheticStageTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        root = Path(self.temp.name)
        self.publish, self.icu, self.output = root / 'publish', root / 'icu', root / 'stage'
        self.publish.mkdir()
        self.icu.mkdir()
        for name in ('App', 'libcoreclr.so', 'libhostfxr.so', 'libhostpolicy.so'):
            (self.publish / name).write_bytes(ELF)
        (self.publish / 'App.dll').write_bytes(b'fixture')
        (self.publish / 'App.deps.json').write_text('{}')
        (self.publish / 'App.runtimeconfig.json').write_text(json.dumps(CONFIG))
        (self.publish / 'appsettings.json').write_text('{"do-not-copy":"synthetic-marker"}')
        (self.publish / 'appsettings.Production.json').write_text('{"do-not-copy":"synthetic-marker"}')
        for library in subject.ICU:
            (self.icu / Path(library).name).write_bytes(ELF)

    def test_stages_synthetic_configuration_and_runtime(self):
        subject.stage(self.publish, self.icu, self.output, 'App')
        self.assertEqual((self.output / 'appsettings.json').read_text(), subject.SYNTHETIC_CONFIG)
        self.assertFalse((self.output / 'appsettings.Production.json').exists())
        self.assertEqual((self.output / 'bootstrap').read_bytes(), ELF)

    def test_rejects_output_overlap_and_existing_directory(self):
        with self.assertRaisesRegex(ValueError, 'separate'):
            subject.stage(self.publish, self.icu, self.publish / 'stage', 'App')
        self.output.mkdir()
        with self.assertRaisesRegex(ValueError, 'new directory'):
            subject.stage(self.publish, self.icu, self.output, 'App')

    def test_rejects_invalid_assembly_and_missing_icu(self):
        with self.assertRaisesRegex(ValueError, 'assembly'):
            subject.stage(self.publish, self.icu, self.output, '../App')
        (self.icu / Path(subject.ICU[0]).name).unlink()
        with self.assertRaisesRegex(ValueError, 'ICU'):
            subject.stage(self.publish, self.icu, self.output, 'App')
        self.assertFalse(self.output.exists())

    def test_rejects_reserved_bootstrap_before_overwrite(self):
        (self.publish / 'bootstrap').write_text('do-not-overwrite')
        with self.assertRaisesRegex(ValueError, 'must not contain bootstrap'):
            subject.stage(self.publish, self.icu, self.output, 'App')
        self.assertEqual((self.publish / 'bootstrap').read_text(), 'do-not-overwrite')


if __name__ == '__main__':
    unittest.main()

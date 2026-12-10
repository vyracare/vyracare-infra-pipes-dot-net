import json
from pathlib import Path
import tempfile
import unittest

import validate_managed_dotnet10 as subject

class ManagedRuntimeValidationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.path = self.root / 'App.runtimeconfig.json'
        self.options = {'tfm': 'net10.0', 'frameworks': [
            {'name': 'Microsoft.NETCore.App', 'version': '10.0.0'},
            {'name': 'Microsoft.AspNetCore.App', 'version': '10.0.0'}]}

    def write(self):
        self.path.write_text(json.dumps({'runtimeOptions': self.options}), encoding='utf-8')

    def test_accepts_framework_dependent_dotnet10(self):
        self.write()
        subject.validate(self.root)

    def test_rejects_dotnet11_and_self_contained(self):
        for change in ({'tfm':'net11.0'}, {'includedFrameworks': []}):
            with self.subTest(change=change):
                original = self.options.copy()
                self.options.update(change); self.write()
                with self.assertRaises(ValueError): subject.validate(self.root)
                self.options = original

    def test_rejects_missing_duplicate_or_wrong_framework(self):
        for frameworks in ([], self.options['frameworks'] * 2,
                           [{'name':'Microsoft.NETCore.App','version':'11.0.0'},
                            {'name':'Microsoft.AspNetCore.App','version':'10.0.0'}]):
            self.options['frameworks'] = frameworks; self.write()
            with self.assertRaises(ValueError): subject.validate(self.root)

    def test_rejects_absent_multiple_and_invalid_configs(self):
        with self.assertRaises(ValueError): subject.validate(self.root)
        self.write(); (self.root / 'Other.runtimeconfig.json').write_text('{}')
        with self.assertRaises(ValueError): subject.validate(self.root)
        (self.root / 'Other.runtimeconfig.json').unlink()
        self.path.write_text('{')
        with self.assertRaises(json.JSONDecodeError): subject.validate(self.root)

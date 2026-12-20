import json
import tempfile
import unittest
from pathlib import Path

import stage_dotnet11_lambda as subject

ELF = (b"\x7fELF\x02\x01\x01" + b"\x00" * 9 + b"\x03\x00\x3e\x00"
       + b"\x01\x00\x00\x00" + b"\x00" * 28 + b"\x40\x00" + b"\x00" * 10)
RUNTIME_CONFIG = {"runtimeOptions": {"tfm": "net11.0", "includedFrameworks": [
    {"name": "Microsoft.NETCore.App", "version": "11.0.1"},
    {"name": "Microsoft.AspNetCore.App", "version": "11.0.1"},
]}}


class StageDotnet11LambdaTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.publish = self.root / "publish"
        self.icu = self.root / "icu"
        self.output = self.root / "stage"
        self.publish.mkdir()
        self.icu.mkdir()
        for name in ("Vyracare.Api.Finance", "Vyracare.Api.Finance.dll", "Vyracare.Api.Finance.deps.json",
                     "libcoreclr.so", "libhostfxr.so", "libhostpolicy.so"):
            (self.publish / name).write_bytes(ELF if name.endswith(".so") or name == "Vyracare.Api.Finance" else b"{}")
        (self.publish / "Vyracare.Api.Finance.runtimeconfig.json").write_text(json.dumps(RUNTIME_CONFIG))
        (self.publish / "appsettings.json").write_text('{"JWT_KEY":"synthetic-secret-marker"}')
        (self.publish / "appsettings.Production.json").write_text('{"Mongo":"synthetic-secret-marker"}')
        for name in ("libicudata.so.67", "libicui18n.so.67", "libicuuc.so.67"):
            (self.icu / name).write_bytes(ELF)

    def tearDown(self):
        self.temp.cleanup()

    def test_stage_creates_executable_bootstrap_and_excludes_appsettings(self):
        subject.stage(self.publish, self.icu, self.output, "Vyracare.Api.Finance")
        bootstrap = self.output / "bootstrap"
        self.assertTrue(bootstrap.is_file())
        self.assertTrue(bootstrap.stat().st_mode & 0o111)
        self.assertFalse((self.output / "appsettings.json").exists())
        self.assertFalse((self.output / "appsettings.Production.json").exists())
        self.assertTrue((self.output / "lib/libicudata.so.67").is_file())

    def test_stage_rejects_preexisting_bootstrap(self):
        (self.publish / "bootstrap").write_text("unsafe")
        with self.assertRaisesRegex(ValueError, "must not contain bootstrap"):
            subject.stage(self.publish, self.icu, self.output, "Vyracare.Api.Finance")


if __name__ == "__main__":
    unittest.main()

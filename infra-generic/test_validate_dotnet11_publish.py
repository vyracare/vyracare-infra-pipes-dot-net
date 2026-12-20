import json
import stat
import tempfile
import unittest
from pathlib import Path

import validate_dotnet11_publish as subject

ELF = (b"\x7fELF\x02\x01\x01" + b"\x00" * 9 + b"\x03\x00\x3e\x00"
       + b"\x01\x00\x00\x00" + b"\x00" * 28 + b"\x40\x00" + b"\x00" * 10)
CONFIG = {"runtimeOptions": {"tfm": "net11.0", "includedFrameworks": [
    {"name": "Microsoft.NETCore.App", "version": "11.0.1"},
    {"name": "Microsoft.AspNetCore.App", "version": "11.0.1"},
]}}


class ValidateDotnet11PublishTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        for name in ("bootstrap", *subject.ICU, *subject.RUNTIME):
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(ELF)
        (self.root / "bootstrap").chmod(stat.S_IRUSR | stat.S_IWUSR | stat.S_IXUSR)
        (self.root / "App.dll").write_bytes(b"fixture")
        (self.root / "App.deps.json").write_text("{}")
        (self.root / "App.runtimeconfig.json").write_text(json.dumps(CONFIG))

    def tearDown(self):
        self.temp.cleanup()

    def test_valid_fixture(self):
        subject.validate(self.root, "App")

    def test_rejects_runtime_mismatch_and_unsafe_elf(self):
        (self.root / "App.runtimeconfig.json").write_text('{"runtimeOptions":{"tfm":"net10.0"}}')
        with self.assertRaisesRegex(ValueError, "self-contained"):
            subject.validate(self.root, "App")
        (self.root / "App.runtimeconfig.json").write_text(json.dumps(CONFIG))
        (self.root / "bootstrap").write_bytes(b"not an ELF")
        with self.assertRaisesRegex(ValueError, "ELF"):
            subject.validate(self.root, "App")

    def test_rejects_runtime_below_patch_floor(self):
        config = json.loads(json.dumps(CONFIG))
        config["runtimeOptions"]["includedFrameworks"][0]["version"] = "11.0.0"
        (self.root / "App.runtimeconfig.json").write_text(json.dumps(config))
        with self.assertRaisesRegex(ValueError, "security baseline"):
            subject.validate(self.root, "App")


if __name__ == "__main__":
    unittest.main()

import hashlib
import json
from pathlib import Path
import stat
import tempfile
import unittest
from unittest.mock import patch
from zipfile import ZipFile, ZIP_STORED, ZipInfo

import validate_lambda_zip_preflight as subject


class LambdaZipPreflightTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.package = self.root / "candidate.zip"
        self.manifest_path = self.root / "manifest.json"
        self.write_package(self.package)

    def write_package(self, path, tfm="net11.0", major="11", payload=b"candidate"):
        runtime = {
            "tfm": tfm,
            "includedFrameworks": [
                {"name": name, "version": f"{major}.0.1"}
                for name in subject.REQUIRED_FRAMEWORKS
            ],
        }
        bootstrap_info = ZipInfo("bootstrap")
        bootstrap_info.create_system = 3
        bootstrap_info.external_attr = ((stat.S_IFREG | 0o755) & 0xFFFF) << 16
        with ZipFile(path, "w", compression=ZIP_STORED) as archive:
            archive.writestr(bootstrap_info, b"\x7fELFsynthetic")
            archive.writestr("App.runtimeconfig.json", json.dumps({"runtimeOptions": runtime}))
            archive.writestr("payload.bin", payload)
        return path

    def write_managed_dotnet10_package(self, path):
        runtime = {
            "tfm": "net10.0",
            "frameworks": [
                {"name": name, "version": "10.0.0"}
                for name in subject.REQUIRED_FRAMEWORKS
            ],
        }
        with ZipFile(path, "w", compression=ZIP_STORED) as archive:
            archive.writestr("App.runtimeconfig.json", json.dumps({"runtimeOptions": runtime}))
            archive.writestr("App.dll", b"synthetic managed assembly")
        return path

    def write_layer(self, path, payload=b"layer"):
        with ZipFile(path, "w", compression=ZIP_STORED) as archive:
            archive.writestr("lib/layer.bin", payload)
        return path

    def digest(self, path):
        return hashlib.sha256(path.read_bytes()).hexdigest()

    def manifest(self, method="direct", package=None, layers=None):
        package = package or self.package
        document = {
            "schemaVersion": 1,
            "upload": {
                "method": method,
                "functionRegion": "us-east-1",
                "bucketRegion": "us-east-1" if method == "s3" else None,
            },
            "target": {
                "functionName": "synthetic-tenancy-dev",
                "expectedCurrentRuntime": "dotnet10",
                "observedCurrentRuntime": "dotnet10",
            },
            "candidate": {
                "runtime": "provided.al2023",
                "zip": package.name,
                "sha256": self.digest(package),
            },
            "layers": [],
        }
        for layer_path in layers or []:
            document["layers"].append({
                "name": layer_path.stem,
                "zip": layer_path.name,
                "sha256": self.digest(layer_path),
            })
        self.manifest_path.write_text(json.dumps(document), encoding="utf-8")
        return document

    def test_accepts_direct_package_and_sums_layer_expansion(self):
        layer = self.write_layer(self.root / "layer.zip")
        self.manifest(layers=[layer])
        result = subject.validate_manifest(self.manifest_path)
        self.assertEqual("pass", result["result"])
        self.assertEqual(1, len(result["layers"]))
        self.assertEqual(
            result["candidate"]["expandedBytes"] + result["layers"][0]["expandedBytes"],
            result["totalExpandedBytesIncludingLayers"],
        )
        self.assertEqual("provided.al2023", result["target"]["candidateRuntime"])
        self.assertEqual("net11.0", result["target"]["candidateFramework"])

    def test_direct_limit_fails_but_s3_mode_accepts_larger_zip_in_same_region(self):
        package_size = self.package.stat().st_size
        self.manifest(method="direct")
        with patch.object(subject, "DIRECT_ZIP_LIMIT_BYTES", package_size - 1):
            with self.assertRaisesRegex(subject.PreflightError, "use S3"):
                subject.validate_manifest(self.manifest_path)
            self.manifest(method="s3")
            result = subject.validate_manifest(self.manifest_path)
            self.assertTrue(result["upload"]["s3BypassesDirectZipLimit"])

    def test_direct_limit_applies_to_each_layer_archive(self):
        layer = self.write_layer(self.root / "large-layer.zip", payload=b"x" * 1000)
        self.manifest(layers=[layer])
        limit = (self.package.stat().st_size + layer.stat().st_size) // 2
        self.assertLess(self.package.stat().st_size, limit)
        self.assertGreater(layer.stat().st_size, limit)
        with patch.object(subject, "DIRECT_ZIP_LIMIT_BYTES", limit):
            with self.assertRaisesRegex(subject.PreflightError, "use S3"):
                subject.validate_manifest(self.manifest_path)

    def test_s3_region_must_match_function_region(self):
        document = self.manifest(method="s3")
        document["upload"]["bucketRegion"] = "us-west-2"
        self.manifest_path.write_text(json.dumps(document), encoding="utf-8")
        with self.assertRaisesRegex(subject.PreflightError, "same AWS Region"):
            subject.validate_manifest(self.manifest_path)

    def test_expanded_size_sums_candidate_and_all_layers(self):
        layer = self.write_layer(self.root / "layer.zip", payload=b"x" * 100)
        self.manifest(layers=[layer])
        package_size = subject._archive_details(self.package)["expandedBytes"]
        layer_size = subject._archive_details(layer)["expandedBytes"]
        with patch.object(subject, "TOTAL_UNZIPPED_LIMIT_BYTES", package_size + layer_size - 1):
            with self.assertRaisesRegex(subject.PreflightError, "function plus layers"):
                subject.validate_manifest(self.manifest_path)

    def test_rejects_manifest_without_explicit_final_layer_list(self):
        document = self.manifest()
        del document["layers"]
        self.manifest_path.write_text(json.dumps(document), encoding="utf-8")
        with self.assertRaisesRegex(subject.PreflightError, "every layer archive"):
            subject.validate_manifest(self.manifest_path)

    def test_rejects_runtime_drift_from_read_only_target_observation(self):
        document = self.manifest()
        document["target"]["observedCurrentRuntime"] = "provided.al2023"
        self.manifest_path.write_text(json.dumps(document), encoding="utf-8")
        with self.assertRaisesRegex(subject.PreflightError, "differs from the expected"):
            subject.validate_manifest(self.manifest_path)

    def test_rejects_candidate_runtimeconfig_mismatch(self):
        managed_package = self.root / "net10.zip"
        self.write_managed_dotnet10_package(managed_package)
        self.manifest(package=managed_package)
        with self.assertRaisesRegex(subject.PreflightError, "requires TFM net11.0"):
            subject.validate_manifest(self.manifest_path)

    def test_accepts_managed_dotnet10_candidate_for_rollback_preflight(self):
        managed_package = self.root / "net10.zip"
        self.write_managed_dotnet10_package(managed_package)
        document = self.manifest(package=managed_package)
        document["candidate"]["runtime"] = "dotnet10"
        self.manifest_path.write_text(json.dumps(document), encoding="utf-8")
        result = subject.validate_manifest(self.manifest_path)
        self.assertEqual("dotnet10", result["target"]["candidateRuntime"])
        self.assertEqual("net10.0", result["target"]["candidateFramework"])

    def test_rejects_digest_mismatch(self):
        document = self.manifest()
        document["candidate"]["sha256"] = "0" * 64
        self.manifest_path.write_text(json.dumps(document), encoding="utf-8")
        with self.assertRaisesRegex(subject.PreflightError, "SHA-256 mismatch"):
            subject.validate_manifest(self.manifest_path)

    def test_rejects_unsafe_zip_paths(self):
        unsafe = self.root / "unsafe.zip"
        with ZipFile(unsafe, "w") as archive:
            archive.writestr("../escape.txt", b"unsafe")
        self.manifest(package=unsafe)
        with self.assertRaisesRegex(subject.PreflightError, "path traversal"):
            subject.validate_manifest(self.manifest_path)


if __name__ == "__main__":
    unittest.main()

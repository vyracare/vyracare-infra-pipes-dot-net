import tempfile
import unittest
import zipfile
from pathlib import Path

import dotnet11_release_gate as subject


class ReleaseSelectionTests(unittest.TestCase):
    def test_managed_runtime_preserves_existing_branch_mapping(self):
        self.assertEqual(subject.resolve_release("main", subject.MANAGED_MODE, "vyracare-api-finance"), {
            "env_suffix": "prod",
            "function_name": "vyracare-api-finance",
            "runtime": "dotnet10",
            "sdk_version": "10.0.405",
            "self_contained": False,
            "runtime_mode": subject.MANAGED_MODE,
        })
        self.assertEqual(subject.resolve_release("release/2026.1", subject.MANAGED_MODE, "vyracare-api-finance")["env_suffix"], "hml")

    def test_custom_runtime_is_dev_only(self):
        result = subject.resolve_release("develop", subject.CUSTOM_MODE, "vyracare-api-finance")
        self.assertEqual(result["runtime"], "provided.al2023")
        self.assertEqual(result["function_name"], "vyracare-api-finance-dev")
        self.assertEqual(result["sdk_version"], "11.0.101")
        self.assertTrue(result["self_contained"])
        for branch in ("release/2026.1", "main", "feature/test"):
            with self.subTest(branch=branch), self.assertRaisesRegex(ValueError, "restricted to a Dev"):
                subject.resolve_release(branch, subject.CUSTOM_MODE, "vyracare-api-finance")


class GitHubEnvironmentTests(unittest.TestCase):
    def test_writes_lowercase_terraform_environment_keys(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "github-env"
            subject.write_github_env(path, {
                "TF_VAR_env_suffix": "dev",
                "TF_VAR_lambda_runtime_mode": subject.MANAGED_MODE,
            })
            self.assertEqual(
                path.read_text(encoding="utf-8"),
                "TF_VAR_env_suffix=dev\nTF_VAR_lambda_runtime_mode=managed-dotnet10\n",
            )

    def test_rejects_newlines_and_invalid_variable_names(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "github-env"
            for values in (
                {"VALID_NAME": "unsafe\nvalue"},
                {"INVALID-NAME": "value"},
            ):
                with self.subTest(values=values), self.assertRaisesRegex(ValueError, "Unsafe"):
                    subject.write_github_env(path, values)

    def test_package_size_selects_s3_only_above_direct_limit(self):
        self.assertEqual(subject.source_mode_for_size(subject.DIRECT_UPLOAD_LIMIT), "filename")
        self.assertEqual(subject.source_mode_for_size(subject.DIRECT_UPLOAD_LIMIT + 1), "s3")
        with self.assertRaisesRegex(ValueError, "negative"):
            subject.source_mode_for_size(-1)

    def test_package_expanded_size_and_paths_are_validated(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "oversized.zip"
            with zipfile.ZipFile(path, "w", compression=zipfile.ZIP_STORED) as archive:
                info = zipfile.ZipInfo("bootstrap")
                info.external_attr = 0o100755 << 16
                archive.writestr(info, b"x" * (subject.UNCOMPRESSED_LIMIT + 1))
            with self.assertRaisesRegex(ValueError, "250 MiB"):
                subject.inspect_package(path, Path(temp))

            with zipfile.ZipFile(path, "w") as archive:
                info = zipfile.ZipInfo("../bootstrap")
                info.external_attr = 0o100755 << 16
                archive.writestr(info, b"x")
            with self.assertRaisesRegex(ValueError, "unsafe path"):
                subject.inspect_package(path, Path(temp))

    def test_package_symlink_is_rejected_before_resolution(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            target = root / 'actual.zip'
            with zipfile.ZipFile(target, 'w') as archive:
                info = zipfile.ZipInfo('bootstrap')
                info.external_attr = 0o100755 << 16
                archive.writestr(info, b'fixture')
            link = root / 'linked.zip'
            try:
                link.symlink_to(target)
            except OSError as error:
                if getattr(error, 'winerror', None) == 1314:
                    self.skipTest('Creating symlinks requires Windows developer mode or permission')
                raise
            with self.assertRaisesRegex(ValueError, 'regular file'):
                subject.inspect_package(link, root)

    def test_parent_symlink_cannot_escape_workspace(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            workspace = root / 'workspace'
            outside = root / 'outside'
            workspace.mkdir()
            outside.mkdir()
            target = outside / 'actual.zip'
            with zipfile.ZipFile(target, 'w') as archive:
                info = zipfile.ZipInfo('bootstrap')
                info.external_attr = 0o100755 << 16
                archive.writestr(info, b'fixture')
            link = workspace / 'linked-dir'
            try:
                link.symlink_to(outside, target_is_directory=True)
            except OSError as error:
                if getattr(error, 'winerror', None) == 1314:
                    self.skipTest('Creating symlinks requires Windows developer mode or permission')
                raise
            with self.assertRaisesRegex(ValueError, 'inside the workspace'):
                subject.inspect_package(link / target.name, workspace)
            internal = workspace / 'internal'
            internal.mkdir()
            internal_target = internal / 'actual.zip'
            internal_target.write_bytes(target.read_bytes())
            internal_link = workspace / 'internal-link'
            internal_link.symlink_to(internal, target_is_directory=True)
            result = subject.inspect_package(internal_link / internal_target.name, workspace)
            self.assertGreater(result['archive_bytes'], 0)

    def test_s3_bucket_and_key_are_bound_to_dev_target_and_digest(self):
        bucket = subject.artifact_bucket_name("123456789012", "us-east-1", "vyracare-api-finance-dev")
        self.assertLessEqual(len(bucket), 63)
        digest = "a" * 64
        key = subject.artifact_key("vyracare/vyracare-api-finance", "b" * 40, digest)
        self.assertEqual(key, f"dotnet11/dev/vyracare-api-finance/{'b' * 40}/{digest}.zip")


if __name__ == "__main__":
    unittest.main()

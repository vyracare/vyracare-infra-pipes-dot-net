#!/usr/bin/env python3
"""Validate the .NET Lambda release mode and artifact before any AWS update."""

from __future__ import annotations

import argparse
import base64
import hashlib
import json
import re
import stat
import zipfile
from pathlib import Path

DIRECT_UPLOAD_LIMIT = 50 * 1024 * 1024
UNCOMPRESSED_LIMIT = 250 * 1024 * 1024
CUSTOM_MODE = "dotnet11-custom-al2023"
MANAGED_MODE = "managed-dotnet10"


def _safe_segment(value: str, label: str) -> str:
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,62}", value or "") or ".." in value:
        raise ValueError(f"Invalid {label}")
    return value


def resolve_release(branch: str, runtime_mode: str, function_name: str) -> dict[str, str | bool]:
    if runtime_mode not in {MANAGED_MODE, CUSTOM_MODE}:
        raise ValueError("Unsupported Lambda runtime mode")
    if not branch:
        raise ValueError("Branch name is required")

    if branch == "main":
        env_suffix, resource_suffix = "prod", ""
    elif branch == "release" or branch.startswith("release/"):
        env_suffix, resource_suffix = "hml", "-hml"
    else:
        env_suffix, resource_suffix = "dev", "-dev"

    full_function_name = _safe_segment(function_name + resource_suffix, "Lambda function name")
    if runtime_mode == CUSTOM_MODE:
        if branch != "develop" or env_suffix != "dev" or not full_function_name.endswith("-dev"):
            raise ValueError("The .NET 11 custom runtime is restricted to a Dev function on the develop branch")

    return {
        "env_suffix": env_suffix,
        "function_name": full_function_name,
        "runtime": "provided.al2023" if runtime_mode == CUSTOM_MODE else "dotnet10",
        "sdk_version": "11.0.101" if runtime_mode == CUSTOM_MODE else "10.0.405",
        "self_contained": runtime_mode == CUSTOM_MODE,
        "runtime_mode": runtime_mode,
    }


def artifact_bucket_name(account_id: str, region: str, function_name: str) -> str:
    if not re.fullmatch(r"\d{12}", account_id or ""):
        raise ValueError("AWS account ID must contain 12 digits")
    if not re.fullmatch(r"[a-z0-9-]{3,20}", region or ""):
        raise ValueError("Invalid AWS region")
    function_name = _safe_segment(function_name, "Lambda function name")
    suffix = hashlib.sha256(function_name.encode("utf-8")).hexdigest()[:8]
    return f"vyracare-lambda-artifacts-{account_id}-{region}-{suffix}"


def source_mode_for_size(archive_bytes: int) -> str:
    if archive_bytes < 0:
        raise ValueError("Archive size cannot be negative")
    return "s3" if archive_bytes > DIRECT_UPLOAD_LIMIT else "filename"


def inspect_package(package: Path, workspace: Path) -> dict[str, int | str]:
    if package.is_symlink():
        raise ValueError("Lambda ZIP must be a regular file")
    workspace = workspace.resolve(strict=True)
    if not workspace.is_dir():
        raise ValueError("Workspace must be a directory")
    package = package.resolve(strict=True)
    if not package.is_relative_to(workspace):
        raise ValueError("Lambda ZIP must remain inside the workspace")
    if not package.is_file():
        raise ValueError("Lambda ZIP must be a regular file")
    archive_bytes = package.stat().st_size
    if archive_bytes <= 0:
        raise ValueError("Lambda ZIP is empty")

    try:
        with zipfile.ZipFile(package) as archive:
            infos = archive.infolist()
            names = [item.filename for item in infos]
            if len(names) != len(set(names)):
                raise ValueError("Lambda ZIP contains duplicate paths")
            for item in infos:
                path = Path(item.filename)
                if path.is_absolute() or ".." in path.parts or "\\" in item.filename:
                    raise ValueError("Lambda ZIP contains an unsafe path")
                mode = item.external_attr >> 16
                if stat.S_ISLNK(mode):
                    raise ValueError("Lambda ZIP contains a symbolic link")
            bootstrap = next((item for item in infos if item.filename == "bootstrap"), None)
            if bootstrap is None or not (bootstrap.external_attr >> 16) & 0o111:
                raise ValueError("Lambda ZIP must contain an executable bootstrap at its root")
            expanded_bytes = sum(item.file_size for item in infos)
    except zipfile.BadZipFile as error:
        raise ValueError("Lambda package is not a valid ZIP file") from error

    if expanded_bytes > UNCOMPRESSED_LIMIT:
        raise ValueError("Expanded Lambda package exceeds 250 MiB")

    digest = hashlib.sha256(package.read_bytes()).digest()
    return {
        "archive_bytes": archive_bytes,
        "expanded_bytes": expanded_bytes,
        "source_mode": source_mode_for_size(archive_bytes),
        "sha256_hex": digest.hex(),
        "sha256_base64": base64.b64encode(digest).decode("ascii"),
    }


def artifact_key(repository: str, commit: str, package_sha256_hex: str) -> str:
    match = re.fullmatch(r"vyracare/([A-Za-z0-9_.-]+)", repository or "")
    if not match or ".." in repository:
        raise ValueError("Backend repository must be a Vyracare repository")
    if not re.fullmatch(r"[a-f0-9]{40}", commit or ""):
        raise ValueError("Commit must be a full Git SHA")
    if not re.fullmatch(r"[a-f0-9]{64}", package_sha256_hex or ""):
        raise ValueError("Package SHA-256 must be a full lowercase hex digest")
    return f"dotnet11/dev/{match.group(1)}/{commit}/{package_sha256_hex}.zip"


def write_github_env(path: Path, values: dict[str, str | int | bool]) -> None:
    with path.open("a", encoding="utf-8", newline="\n") as stream:
        for key, value in values.items():
            if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", key) or "\n" in str(value) or "\r" in str(value):
                raise ValueError("Unsafe GitHub Actions environment value")
            stream.write(f"{key}={str(value).lower() if isinstance(value, bool) else value}\n")


def main() -> None:
    parser = argparse.ArgumentParser()
    subparsers = parser.add_subparsers(dest="command", required=True)

    resolve = subparsers.add_parser("resolve")
    resolve.add_argument("--branch", required=True)
    resolve.add_argument("--runtime-mode", required=True)
    resolve.add_argument("--function-name", required=True)
    resolve.add_argument("--github-env", type=Path, required=True)

    package = subparsers.add_parser("package")
    package.add_argument("--zip", type=Path, required=True)
    package.add_argument("--workspace", type=Path, required=True)
    package.add_argument("--repository", required=True)
    package.add_argument("--commit", required=True)
    package.add_argument("--account-id", required=True)
    package.add_argument("--region", required=True)
    package.add_argument("--function-name", required=True)
    package.add_argument("--github-env", type=Path, required=True)

    args = parser.parse_args()
    if args.command == "resolve":
        result = resolve_release(args.branch, args.runtime_mode, args.function_name)
        write_github_env(args.github_env, {
            "TF_VAR_env_suffix": result["env_suffix"],
            "RESOURCE_SUFFIX": "" if result["env_suffix"] == "prod" else f"-{result['env_suffix']}",
            "LAMBDA_FUNCTION_FULL_NAME": result["function_name"],
            "TF_VAR_lambda_runtime_mode": result["runtime_mode"],
            "DOTNET_SDK_VERSION": result["sdk_version"],
            "DOTNET_PUBLISH_SELF_CONTAINED": result["self_contained"],
            "LAMBDA_RUNTIME_IDENTIFIER": result["runtime"],
        })
        print(json.dumps(result, sort_keys=True))
    else:
        result = inspect_package(args.zip, args.workspace)
        values: dict[str, str | int | bool] = {
            "LAMBDA_PACKAGE_SOURCE_MODE": result["source_mode"],
            "LAMBDA_PACKAGE_ARCHIVE_BYTES": result["archive_bytes"],
            "LAMBDA_PACKAGE_EXPANDED_BYTES": result["expanded_bytes"],
            "LAMBDA_PACKAGE_SHA256_HEX": result["sha256_hex"],
            "TF_VAR_lambda_package_sha256": result["sha256_base64"],
            "TF_VAR_lambda_package_zip": str(args.zip.resolve()),
        }
        if result["source_mode"] == "s3":
            values["TF_VAR_lambda_s3_key"] = artifact_key(args.repository, args.commit, result["sha256_hex"])
            values["TF_VAR_lambda_artifact_bucket_name"] = artifact_bucket_name(
                args.account_id, args.region, args.function_name
            )
        write_github_env(args.github_env, values)
        print(json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    main()

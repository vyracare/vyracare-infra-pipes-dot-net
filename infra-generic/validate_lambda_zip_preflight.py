"""Fail-closed preflight for .NET Lambda ZIP deployment candidates.

The gate is local-only: it reads a manifest and ZIP files and makes no AWS calls.
AWS limits modeled here: approximately 50 MB for direct ZIP upload; use S3 for
larger ZIPs, with the bucket in the function Region; 250 MiB expanded total
for the function package plus all layers. No separate Lambda S3 ZIP-size cap
is modeled because AWS documents the direct-upload cap and expanded quota.
"""
import argparse
import hashlib
import hmac
import json
from pathlib import Path, PurePosixPath
import re
import stat
import sys
from zipfile import BadZipFile, ZipFile

# AWS direct ZIP uploads are documented as approximately 50 MB; use a conservative decimal-byte cap.
DIRECT_ZIP_LIMIT_BYTES = 50_000_000
# Lambda expanded quota covers the function package and all layers together.
TOTAL_UNZIPPED_LIMIT_BYTES = 250 * 1024 * 1024
RUNTIME_PACKAGES = {
    "dotnet10": {"tfm": "net10.0", "frameworks_key": "frameworks", "major": "10"},
    "provided.al2023": {"tfm": "net11.0", "frameworks_key": "includedFrameworks", "major": "11"},
}
REQUIRED_FRAMEWORKS = ("Microsoft.NETCore.App", "Microsoft.AspNetCore.App")


class PreflightError(ValueError):
    pass


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _archive_details(path: Path) -> dict:
    if path.is_symlink() or not path.is_file():
        raise PreflightError(f"ZIP input must be a regular file: {path.name}")
    try:
        with ZipFile(path) as archive:
            files = []
            seen = set()
            for info in archive.infolist():
                name = info.filename
                if not name:
                    raise PreflightError(f"ZIP contains an empty path: {path.name}")
                if "\\" in name:
                    raise PreflightError(f"ZIP contains a non-portable path: {path.name}")
                safe_path = PurePosixPath(name)
                if safe_path.is_absolute() or ".." in safe_path.parts:
                    raise PreflightError(f"ZIP contains a path traversal: {path.name}")
                normalized = str(safe_path)
                if normalized in seen:
                    raise PreflightError(f"ZIP contains duplicate paths: {path.name}")
                seen.add(normalized)
                if info.flag_bits & 0x1:
                    raise PreflightError(f"Encrypted ZIP entries are not supported: {path.name}")
                if info.is_dir():
                    continue
                mode = (info.external_attr >> 16) & 0xFFFF
                if stat.S_ISLNK(mode):
                    raise PreflightError(f"ZIP contains a symbolic link: {path.name}")
                if info.file_size < 0:
                    raise PreflightError(f"ZIP has an invalid expanded size: {path.name}")
                files.append({"name": name, "sizeBytes": info.file_size, "mode": mode})
            if not files:
                raise PreflightError(f"ZIP has no files: {path.name}")
            return {
                "path": path,
                "sizeBytes": path.stat().st_size,
                "sha256": sha256_file(path),
                "expandedBytes": sum(item["sizeBytes"] for item in files),
                "files": files,
            }
    except BadZipFile as error:
        raise PreflightError(f"Invalid ZIP archive: {path.name}") from error


def _verify_digest(details: dict, expected: object, label: str) -> None:
    if not isinstance(expected, str) or not re.fullmatch(r"[a-fA-F0-9]{64}", expected):
        raise PreflightError(f"{label} must declare a 64-character SHA-256 digest")
    if not hmac.compare_digest(details["sha256"].lower(), expected.lower()):
        raise PreflightError(f"SHA-256 mismatch for {label}")


def _read_runtime_config(package: dict, candidate_runtime: str) -> dict:
    mapping = RUNTIME_PACKAGES.get(candidate_runtime)
    if mapping is None:
        raise PreflightError(f"Unsupported candidate Lambda runtime: {candidate_runtime}")

    configs = [item for item in package["files"]
               if "/" not in item["name"] and item["name"].endswith(".runtimeconfig.json")]
    if len(configs) != 1:
        raise PreflightError("Candidate ZIP must contain exactly one root runtimeconfig.json")

    try:
        with ZipFile(package["path"]) as archive:
            runtime_document = json.loads(archive.read(configs[0]["name"]))
            if not isinstance(runtime_document, dict):
                raise PreflightError("Candidate runtimeconfig.json must be a JSON object")
            options = runtime_document.get("runtimeOptions")
            if not isinstance(options, dict):
                raise PreflightError("Candidate runtimeconfig.json must contain runtimeOptions")
    except (BadZipFile, KeyError, TypeError, json.JSONDecodeError) as error:
        raise PreflightError("Candidate runtimeconfig.json is invalid") from error

    if options.get("tfm") != mapping["tfm"]:
        raise PreflightError(
            f"Candidate runtime {candidate_runtime} requires TFM {mapping['tfm']}"
        )
    if candidate_runtime == "dotnet10" and "includedFrameworks" in options:
        raise PreflightError("Managed dotnet10 packages must be framework-dependent")
    if candidate_runtime == "provided.al2023" and "frameworks" in options:
        raise PreflightError("provided.al2023 candidate must contain its self-contained frameworks")

    frameworks = options.get(mapping["frameworks_key"])
    if not isinstance(frameworks, list):
        raise PreflightError("Candidate runtimeconfig does not list its required frameworks")
    versions = {}
    for name in REQUIRED_FRAMEWORKS:
        matches = [entry.get("version") for entry in frameworks
                   if isinstance(entry, dict) and entry.get("name") == name]
        if len(matches) != 1 or not isinstance(matches[0], str):
            raise PreflightError(f"Candidate runtimeconfig must contain one {name}")
        if not re.fullmatch(rf"{mapping['major']}\.\d+\.\d+", matches[0]):
            raise PreflightError(f"Candidate {name} version does not match {candidate_runtime}")
        versions[name] = matches[0]

    if candidate_runtime == "provided.al2023":
        bootstraps = [item for item in package["files"] if item["name"] == "bootstrap"]
        if len(bootstraps) != 1:
            raise PreflightError("provided.al2023 candidate must contain one root bootstrap")
        bootstrap = bootstraps[0]
        if not bootstrap["mode"] & 0o111:
            raise PreflightError("Lambda bootstrap must have an executable ZIP mode")
        try:
            with ZipFile(package["path"]) as archive:
                if archive.read("bootstrap")[:4] != b"\x7fELF":
                    raise PreflightError("provided.al2023 bootstrap must be a Linux ELF executable")
        except BadZipFile as error:
            raise PreflightError("Candidate ZIP is invalid") from error

    return {"runtime": candidate_runtime, "tfm": mapping["tfm"], "frameworks": versions}


def validate_manifest(manifest_path: Path) -> dict:
    manifest_path = manifest_path.resolve(strict=True)
    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8-sig"))
    except (OSError, json.JSONDecodeError) as error:
        raise PreflightError("Manifest is unreadable or invalid JSON") from error
    if not isinstance(manifest, dict) or manifest.get("schemaVersion") != 1:
        raise PreflightError("Manifest schemaVersion must be 1")

    upload = manifest.get("upload")
    target = manifest.get("target")
    candidate = manifest.get("candidate")
    layers = manifest.get("layers")
    if not isinstance(upload, dict) or not isinstance(target, dict) or not isinstance(candidate, dict):
        raise PreflightError("Manifest must include upload, target and candidate objects")
    if not isinstance(layers, list):
        raise PreflightError("Manifest layers must list every layer archive in the final deployment (use an explicit empty list if there are none)")

    method = upload.get("method")
    if method not in ("direct", "s3"):
        raise PreflightError("upload.method must be direct or s3")
    function_region = upload.get("functionRegion")
    if not isinstance(function_region, str) or not function_region.strip():
        raise PreflightError("upload.functionRegion is required")
    if method == "s3" and upload.get("bucketRegion") != function_region:
        raise PreflightError("S3 bucket and Lambda function must use the same AWS Region")

    function_name = target.get("functionName")
    expected_runtime = target.get("expectedCurrentRuntime")
    observed_runtime = target.get("observedCurrentRuntime")
    if not isinstance(function_name, str) or not function_name.strip():
        raise PreflightError("target.functionName is required")
    if expected_runtime not in RUNTIME_PACKAGES or observed_runtime not in RUNTIME_PACKAGES:
        raise PreflightError("Current runtime must be an explicitly supported .NET runtime")
    if expected_runtime != observed_runtime:
        raise PreflightError("Observed Lambda runtime differs from the expected target runtime")

    candidate_runtime = candidate.get("runtime")
    package_name = candidate.get("zip")
    if candidate_runtime not in RUNTIME_PACKAGES:
        raise PreflightError("candidate.runtime is unsupported")
    if not isinstance(package_name, str) or not package_name.strip():
        raise PreflightError("candidate.zip is required")
    package_path = Path(package_name)
    if not package_path.is_absolute():
        package_path = manifest_path.parent / package_path
    if package_path.is_symlink():
        raise PreflightError("Candidate ZIP path must not be a symbolic link")
    package = _archive_details(package_path.resolve(strict=True))
    _verify_digest(package, candidate.get("sha256"), "candidate.sha256")
    runtime_config = _read_runtime_config(package, candidate_runtime)

    layer_details = []
    for index, layer in enumerate(layers):
        if not isinstance(layer, dict) or not isinstance(layer.get("name"), str):
            raise PreflightError(f"layers[{index}] must declare a name")
        layer_name = layer.get("zip")
        if not isinstance(layer_name, str) or not layer_name.strip():
            raise PreflightError(f"layers[{index}].zip is required")
        layer_path = Path(layer_name)
        if not layer_path.is_absolute():
            layer_path = manifest_path.parent / layer_path
        if layer_path.is_symlink():
            raise PreflightError("Layer ZIP path must not be a symbolic link")
        details = _archive_details(layer_path.resolve(strict=True))
        _verify_digest(details, layer.get("sha256"), f"layers[{index}].sha256")
        layer_details.append({"name": layer["name"], **details})

    expanded_total = package["expandedBytes"] + sum(layer["expandedBytes"] for layer in layer_details)
    if expanded_total > TOTAL_UNZIPPED_LIMIT_BYTES:
        raise PreflightError(
            "Expanded function plus layers exceeds the 250 MiB Lambda quota"
        )

    if method == "direct":
        archives = [("candidate", package)] + [(layer["name"], layer) for layer in layer_details]
        oversized = [name for name, details in archives
                     if details["sizeBytes"] > DIRECT_ZIP_LIMIT_BYTES]
        if oversized:
            raise PreflightError(
                "Direct Lambda ZIP upload exceeds the approximate 50 MiB limit; use S3"
            )

    for details in [package] + layer_details:
        try:
            with ZipFile(details["path"]) as archive:
                bad = archive.testzip()
        except BadZipFile as error:
            raise PreflightError(f"Invalid ZIP archive: {details['path'].name}") from error
        if bad is not None:
            raise PreflightError(f"Corrupt ZIP entry in {details['path'].name}: {bad}")

    return {
        "result": "pass",
        "upload": {
            "method": method,
            "functionRegion": function_region,
            "bucketRegion": upload.get("bucketRegion") if method == "s3" else None,
            "directZipLimitBytes": DIRECT_ZIP_LIMIT_BYTES,
            "s3BypassesDirectZipLimit": method == "s3",
            "s3UploadNote": (
                "same-region S3 is required; expanded code plus layers remains capped"
                if method == "s3" else None
            ),
        },
        "target": {
            "functionName": function_name,
            "expectedCurrentRuntime": expected_runtime,
            "observedCurrentRuntime": observed_runtime,
            "candidateRuntime": candidate_runtime,
            "candidateFramework": runtime_config["tfm"],
            "candidateFrameworkVersions": runtime_config["frameworks"],
        },
        "candidate": {
            "zip": package["path"].name,
            "compressedBytes": package["sizeBytes"],
            "expandedBytes": package["expandedBytes"],
            "sha256": package["sha256"],
        },
        "layers": [
            {"name": layer["name"], "compressedBytes": layer["sizeBytes"],
             "expandedBytes": layer["expandedBytes"], "sha256": layer["sha256"]}
            for layer in layer_details
        ],
        "totalExpandedBytesIncludingLayers": expanded_total,
        "expandedLimitBytes": TOTAL_UNZIPPED_LIMIT_BYTES,
    }


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path, help="JSON manifest with package, layers and target runtime")
    args = parser.parse_args(argv)
    try:
        result = validate_manifest(args.manifest)
    except (PreflightError, OSError, ValueError, TypeError) as error:
        print(json.dumps({"result": "fail", "error": str(error)}, indent=2), file=sys.stderr)
        return 1
    print(json.dumps(result, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

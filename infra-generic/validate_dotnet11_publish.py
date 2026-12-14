#!/usr/bin/env python3
"""Validate a staged .NET 11 Lambda directory before experimental packaging.

This is a structural check, not a security scan or proof of execution.
"""
import json
import os
import re
import stat
import struct
import sys
from pathlib import Path

ICU = ('lib/libicudata.so.67', 'lib/libicui18n.so.67', 'lib/libicuuc.so.67')
RUNTIME = ('libcoreclr.so', 'libhostfxr.so', 'libhostpolicy.so')
MAX_BYTES = 250 * 1024 * 1024


def _raise_walk_error(error):
    raise error


def validate(directory: Path, assembly: str) -> None:
    if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.-]*', assembly or '') or '..' in assembly:
        raise ValueError('Invalid assembly name')
    if directory.is_symlink():
        raise ValueError('Publish directory must not be a symlink')
    root = directory.resolve(strict=True)
    if not root.is_dir():
        raise ValueError('Publish path must be a directory')
    total = 0
    for folder, dirs, files in os.walk(root, followlinks=False, onerror=_raise_walk_error):
        for name in dirs + files:
            item = Path(folder) / name
            mode = item.lstat().st_mode
            if stat.S_ISLNK(mode):
                raise ValueError(f'Symlink in publish directory: {item.relative_to(root)}')
            if not stat.S_ISREG(mode) and not stat.S_ISDIR(mode):
                raise ValueError(f'Special file in publish directory: {item.relative_to(root)}')
            if stat.S_ISREG(mode):
                total += item.stat().st_size
                if total > MAX_BYTES:
                    raise ValueError('Publish directory exceeds the Lambda uncompressed size limit')
    required = ('bootstrap', f'{assembly}.dll', f'{assembly}.deps.json',
                f'{assembly}.runtimeconfig.json', *ICU, *RUNTIME)
    for name in required:
        item = root / name
        part = root
        for segment in Path(name).parts:
            part = part / segment
            if part.is_symlink():
                raise ValueError(f'Symlink in required path: {name}')
        if not item.is_file():
            raise ValueError(f'Missing required file: {name}')
    bootstrap = root / 'bootstrap'
    if sys.platform != 'win32' and not bootstrap.stat().st_mode & stat.S_IXUSR:
        raise ValueError('Bootstrap must be executable')
    for name in ('bootstrap', *ICU, *RUNTIME):
        with (root / name).open('rb') as stream:
            header = stream.read(64)
        valid_types = (2, 3) if name == 'bootstrap' else (3,)
        if (len(header) < 64 or header[:7] != b'\x7fELF\x02\x01\x01'
                or struct.unpack_from('<H', header, 16)[0] not in valid_types
                or struct.unpack_from('<H', header, 18)[0] != 62
                or struct.unpack_from('<I', header, 20)[0] != 1
                or struct.unpack_from('<H', header, 52)[0] != 64):
            raise ValueError(f'Expected Linux x86-64 ELF: {name}')
    config = root / f'{assembly}.runtimeconfig.json'
    if config.stat().st_size > 1024 * 1024:
        raise ValueError('Runtime configuration is too large')
    options = json.loads(config.read_text(encoding='utf-8-sig')).get('runtimeOptions', {})
    frameworks = options.get('includedFrameworks', [])
    if options.get('tfm') != 'net11.0' or not isinstance(frameworks, list):
        raise ValueError('Expected self-contained .NET 11 runtime')
    for name in ('Microsoft.NETCore.App', 'Microsoft.AspNetCore.App'):
        versions = [entry.get('version') for entry in frameworks if isinstance(entry, dict) and entry.get('name') == name]
        if len(versions) != 1 or not isinstance(versions[0], str) or not re.fullmatch(r'11\.\d+\.\d+', versions[0]):
            raise ValueError('Missing or invalid self-contained .NET 11 frameworks')
        if tuple(map(int, versions[0].split('.'))) < (11, 0, 1):
            raise ValueError('Self-contained .NET runtime is below security baseline 11.0.1')


if __name__ == '__main__':
    if len(sys.argv) != 3:
        raise SystemExit('Usage: validate_dotnet11_publish.py DIRECTORY ASSEMBLY')
    try:
        validate(Path(sys.argv[1]), sys.argv[2])
        print('Experimental publish directory validated')
    except (OSError, ValueError, TypeError, AttributeError) as error:
        raise SystemExit(str(error)) from error

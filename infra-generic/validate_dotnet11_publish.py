#!/usr/bin/env python3
"""Validate a staged .NET 11 Lambda directory before experimental packaging.

This is a structural check, not a security scan or proof of execution.
"""
import json
import re
import stat
import sys
from pathlib import Path

ICU = ('lib/libicudata.so.67', 'lib/libicui18n.so.67', 'lib/libicuuc.so.67')
RUNTIME = ('libcoreclr.so', 'libhostfxr.so', 'libhostpolicy.so')


def validate(directory: Path, assembly: str) -> None:
    if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.-]*', assembly or '') or '..' in assembly:
        raise ValueError('Invalid assembly name')
    root = directory.resolve(strict=True)
    if not root.is_dir():
        raise ValueError('Publish path must be a directory')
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
            header = stream.read(20)
        if len(header) < 20 or header[:6] != b'\x7fELF\x02\x01' or header[18:20] != b'\x3e\x00':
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


if __name__ == '__main__':
    if len(sys.argv) != 3:
        raise SystemExit('Usage: validate_dotnet11_publish.py DIRECTORY ASSEMBLY')
    try:
        validate(Path(sys.argv[1]), sys.argv[2])
        print('Experimental publish directory validated')
    except (OSError, ValueError, TypeError, AttributeError) as error:
        raise SystemExit(str(error)) from error

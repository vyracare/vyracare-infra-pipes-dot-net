"""Fail closed if a published package is incompatible with managed Lambda dotnet10."""
import json
from pathlib import Path
import re
import sys


def validate(directory: Path) -> None:
    root = directory.resolve(strict=True)
    files = list(root.glob('*.runtimeconfig.json'))
    if len(files) != 1 or not files[0].is_file():
        raise ValueError('Expected exactly one application runtimeconfig at publish root')
    options = json.loads(files[0].read_text(encoding='utf-8-sig'))['runtimeOptions']
    if options.get('tfm') != 'net10.0' or 'includedFrameworks' in options:
        raise ValueError('Managed dotnet10 requires a framework-dependent net10.0 package')
    frameworks = options.get('frameworks')
    if not isinstance(frameworks, list):
        raise ValueError('Expected framework-dependent runtime list')
    for name in ('Microsoft.NETCore.App', 'Microsoft.AspNetCore.App'):
        versions = [entry.get('version') for entry in frameworks if isinstance(entry, dict) and entry.get('name') == name]
        if len(versions) != 1 or not isinstance(versions[0], str) or not re.fullmatch(r'10\.\d+\.\d+', versions[0]):
            raise ValueError('Package framework does not match managed dotnet10')


if __name__ == '__main__':
    try:
        if len(sys.argv) != 2:
            raise ValueError('Expected published output directory')
        validate(Path(sys.argv[1]))
        print('Validated framework-dependent net10.0 package for managed dotnet10')
    except (ValueError, OSError, KeyError, TypeError, json.JSONDecodeError) as error:
        raise SystemExit(f'Runtime compatibility validation failed: {error}') from error

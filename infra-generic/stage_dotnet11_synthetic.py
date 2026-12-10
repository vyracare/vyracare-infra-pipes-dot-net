#!/usr/bin/env python3
"""Build a disposable synthetic-only .NET 11 Lambda staging directory.

This experimental tool does not create a production artifact or prove that
its input contains no secrets. Use only synthetic builds in isolated tests.
"""
import re
import shutil
import sys
from pathlib import Path

from validate_dotnet11_publish import ICU, validate

SYNTHETIC_CONFIG = '{"Jwt":{"Issuer":"synthetic","Audience":"synthetic"},"Mongo":{"Database":"synthetic"}}\n'


def stage(publish: Path, icu: Path, output: Path, assembly: str) -> None:
    if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.-]*', assembly or '') or '..' in assembly:
        raise ValueError('Invalid assembly name')
    publish = publish.resolve(strict=True)
    icu = icu.resolve(strict=True)
    output = output.resolve()
    if not publish.is_dir() or not icu.is_dir():
        raise ValueError('Publish and ICU inputs must be directories')
    if output.exists() or output.is_relative_to(publish) or publish.is_relative_to(output) or output.is_relative_to(icu) or icu.is_relative_to(output):
        raise ValueError('Output must be a new directory separate from inputs')
    if (publish / assembly).is_symlink() or not (publish / assembly).is_file():
        raise ValueError('Missing application host')
    for library in ICU:
        source = icu / Path(library).name
        if source.is_symlink() or not source.is_file():
            raise ValueError(f'Missing ICU library: {source.name}')

    def ignore_settings(_directory, names):
        return [name for name in names if name == 'appsettings.json' or
                (name.startswith('appsettings.') and name.endswith('.json'))]

    shutil.copytree(publish, output, symlinks=True, ignore=ignore_settings)
    if (output / 'bootstrap').exists() or (output / 'bootstrap').is_symlink():
        raise ValueError('Publish directory must not contain bootstrap')
    if (output / 'lib').is_symlink():
        raise ValueError('Publish lib directory must not be a symlink')
    for library in ICU:
        target = output / library
        if target.exists() or target.is_symlink():
            raise ValueError(f'Publish directory already contains {library}')
    shutil.copy2(publish / assembly, output / 'bootstrap')
    (output / 'bootstrap').chmod(0o755)
    (output / 'lib').mkdir(exist_ok=True)
    for library in ICU:
        shutil.copy2(icu / Path(library).name, output / library)
    (output / 'appsettings.json').write_text(SYNTHETIC_CONFIG, encoding='utf-8', newline='\n')
    validate(output, assembly)


if __name__ == '__main__':
    if len(sys.argv) != 5:
        raise SystemExit('Usage: stage_dotnet11_synthetic.py PUBLISH ICU_DIR NEW_STAGE ASSEMBLY')
    try:
        stage(Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]), sys.argv[4])
        print('Synthetic staging directory prepared and structurally validated')
    except (OSError, ValueError, TypeError, AttributeError) as error:
        raise SystemExit(str(error)) from error

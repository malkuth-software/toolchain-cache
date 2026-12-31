#!/usr/bin/env python3
"""The patch-set digest of llvm-<release>-gf<N>, and a check of SHA256SUMS against the files.

The digest names the toolchain: SHA-256 over the source tarball's SHA-256,
every patch file's SHA-256 in series.toml order, every recipe file's
SHA-256 (by name; the tests left out) and every file of extensions/ (the
code built in beside LLVM's tree), by path. Every host package of one cut carries the same digest
(compiler_identity.py puts release + digest into the compiler identity, so
a new patch set starts new compiler caches everywhere).

  patchset.py            print the digest
  patchset.py --check    verify SHA256SUMS (the tarball line is checked by build.sh
                         after the download) and that series.toml lists every patch
Standard library only; Python 3.11 or later.
"""
from __future__ import annotations

import hashlib
from pathlib import Path
import sys
import tomllib

HERE: Path = Path(__file__).resolve().parent
SERIES_DIR: Path = HERE.parent


def sha256_of(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def load_series() -> dict[str, object]:
    return tomllib.loads((SERIES_DIR / 'series.toml').read_text(encoding='utf-8'))


def sums() -> dict[str, str]:
    table: dict[str, str] = {}
    for line in (SERIES_DIR / 'SHA256SUMS').read_text(encoding='utf-8').splitlines():
        if line.strip():
            digest, name = line.split(None, 1)
            table[name.strip()] = digest
    return table


def check() -> list[str]:
    problems: list[str] = []
    series: dict[str, object] = load_series()
    table: dict[str, str] = sums()
    listed: list[str] = [entry['file'] for entry in series['patch']]
    if table.get(Path(str(series['source']['url'])).name) != series['source']['sha256']:
        problems.append('SHA256SUMS and series.toml name different source digests')
    for name in listed:
        path: Path = SERIES_DIR / name
        if not path.is_file():
            problems.append(f'{name}: listed in series.toml but missing')
        elif table.get(name) != sha256_of(path):
            problems.append(f'{name}: SHA-256 differs from SHA256SUMS')
    for name in extension_files():
        if table.get(name) != sha256_of(SERIES_DIR / name):
            problems.append(f'{name}: SHA-256 differs from SHA256SUMS, or SHA256SUMS does not list it')
    on_disk: set[str] = {'patches/' + path.name for path in (SERIES_DIR / 'patches').glob('*.patch')}
    for name in sorted(on_disk - set(listed)):
        problems.append(f'{name}: a patch file series.toml does not list')
    return problems


def extension_files() -> list[str]:
    """Every file of the extensions built into the toolchain (extensions/), relative to the series."""
    root: Path = SERIES_DIR / 'extensions'
    if not root.is_dir():
        return []
    return sorted(str(path.relative_to(SERIES_DIR)) for path in root.rglob('*') if path.is_file())


def digest() -> str:
    series: dict[str, object] = load_series()
    lines: list[str] = ['source ' + str(series['source']['sha256'])]
    for entry in series['patch']:
        lines.append('patch ' + entry['file'] + ' ' + sha256_of(SERIES_DIR / entry['file']))
    for path in sorted(HERE.iterdir()):
        if path.is_file() and path.suffix in ('.cmake', '.sh', '.py') and not path.name.startswith('test_'):
            lines.append('recipe ' + path.name + ' ' + sha256_of(path))
    for name in extension_files():
        lines.append('extension ' + name + ' ' + sha256_of(SERIES_DIR / name))
    return hashlib.sha256(('\n'.join(lines) + '\n').encode('utf-8')).hexdigest()


def main(argv: list[str]) -> int:
    if argv == ['--check']:
        problems: list[str] = check()
        for problem in problems:
            print('patchset: ' + problem, file=sys.stderr)
        return 1 if problems else 0
    if argv:
        print(__doc__, file=sys.stderr)
        return 2
    print(digest())
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))

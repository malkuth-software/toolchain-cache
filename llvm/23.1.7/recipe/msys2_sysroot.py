#!/usr/bin/env python3
"""A MinGW sysroot for cross-compiling the Windows package from Linux.

  msys2_sysroot.py aarch64|x86_64 DIRECTORY

Downloads MSYS2's current CLANGARM64 (or CLANG64) headers, C runtime import libraries, winpthreads,
libc++ and its DLL, libunwind and compiler-rt packages, checks each against the SHA-256 in MSYS2's package
database, and unpacks them into DIRECTORY/clangarm64 (or clang64). Nothing is installed. The package
versions used are written to DIRECTORY/packages.txt. Standard library only, plus tar and zstd.
"""
from __future__ import annotations

import hashlib
from pathlib import Path
import subprocess
import sys
import urllib.request

REPOSITORY: dict[str, str] = {'aarch64': 'clangarm64', 'x86_64': 'clang64'}
PARTS: tuple[str, ...] = ('headers', 'crt', 'winpthreads', 'libwinpthread', 'libc++', 'libc++-runtime', 'libunwind', 'compiler-rt')


def fetch(url: str) -> bytes:
    with urllib.request.urlopen(url, timeout=120) as reply:
        return reply.read()


def unpack(archive: Path, directory: Path) -> None:
    directory.mkdir(parents=True, exist_ok=True)
    subprocess.run(['tar', '-C', str(directory), '--zstd', '-xf', str(archive)], check=True)


def database(root: Path, repository: str, base: str) -> dict[str, dict[str, str]]:
    """Every package's fields by name, from the repository's database."""
    archive: Path = root / 'db.tar.zst'
    archive.write_bytes(fetch(f'{base}{repository}.db.tar.zst'))
    unpack(archive, root / 'db')
    table: dict[str, dict[str, str]] = {}
    path: Path
    for path in (root / 'db').glob('*/desc'):
        fields: dict[str, str] = {}
        block: str
        for block in path.read_text(encoding='utf-8').split('\n\n'):
            lines: list[str] = block.strip().split('\n')
            if len(lines) >= 2:
                fields[lines[0].strip('%')] = lines[1]
        table[fields['NAME']] = fields
    return table


def main(argv: list[str]) -> int:
    if len(argv) != 2 or argv[0] not in REPOSITORY:
        print(__doc__, file=sys.stderr)
        return 2
    repository: str = REPOSITORY[argv[0]]
    root: Path = Path(argv[1])
    root.mkdir(parents=True, exist_ok=True)
    base: str = f'https://repo.msys2.org/mingw/{repository}/'
    table: dict[str, dict[str, str]] = database(root, repository, base)
    used: list[str] = []
    part: str
    for part in PARTS:
        name: str = f'mingw-w64-clang-{argv[0]}-{part}'
        if name not in table:
            print(f'{name}: not in {repository}; MSYS2 may have renamed it', file=sys.stderr)
            return 1
        fields: dict[str, str] = table[name]
        content: bytes = fetch(base + fields['FILENAME'])
        if hashlib.sha256(content).hexdigest() != fields['SHA256SUM']:
            print(f'{fields["FILENAME"]}: SHA-256 differs from the database', file=sys.stderr)
            return 1
        archive: Path = root / 'package.tar.zst'
        archive.write_bytes(content)
        unpack(archive, root)
        used.append(f'{fields["FILENAME"]} {fields["SHA256SUM"]}')
    (root / 'packages.txt').write_text('\n'.join(used) + '\n', encoding='utf-8')
    print('\n'.join(used))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))

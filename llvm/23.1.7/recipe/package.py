#!/usr/bin/env python3
"""Stage, check and pack one host package of llvm-<release>-gf<N> from an install-distribution-stripped prefix.

  package.py --prefix DIR --host HOST --source DIR --strip PROGRAM --out DIR
             [--runtime-from DIR] [--dll FILE ...] [--budget-mb 350]

HOST is macos-arm64, linux-x64-gnu, linux-arm64-gnu, linux-x64-musl,
linux-arm64-musl, windows-x64 or windows-arm64. Steps, in place on --prefix:

1. compiler-rt: keep only this host's target directory under
   lib/clang/<major>/lib (a native Linux build carries both machines'),
   taking it from --runtime-from when the toolchain was cross-compiled;
   remove debug information from its archives (`<strip> --strip-debug`):
   the source build's macOS libFuzzer archive was 28 MB, the official Linux
   one 3.5 MB.
2. Licences and provenance (Apache-2.0 section 4, study 1.6): every
   project's LICENSE.TXT, series.toml, SHA256SUMS and the patch files under
   share/llvm-gf/.
3. Windows: the runtime DLLs the programs load (--dll: libc++.dll,
   libunwind.dll from the bootstrap environment, or from bootstrap-mingw.sh).
   Elsewhere: the versioned names CMake's Compiler/Clang-FindBinUtils.cmake
   looks for before the plain one (llvm-ar, llvm-ranlib, clang-scan-deps as
   <tool>-<major>.<minor>, <tool>-<major>, <tool><major>), as links to the
   package's own program. find_program tries each name in every directory
   before the next name, so without them a stock LLVM of the same major on
   PATH (clang-scan-deps-23 in /usr/local/bin) wins over the package's
   unversioned program beside the compiler. Windows LLVM installs carry no
   versioned names, so there is nothing there for the package's to win over.
4. The size gate: the package's files (links counted once, as a link)
   must total at most --budget-mb MB (10^6 bytes; owner, 2026-12-06: "350mb
   at most"). Over it, the step fails and lists the 25 largest files and the
   largest directories.
5. toolchain.json (host, release, vendor, patch-set digest, file count,
   unpacked bytes), then <out>/llvm-<release>-<vendor>-<host>.tar.zst
   (sorted entries, owner and times zeroed, `zstd -19 --long=27`) and its
   .sha256, and a report of the unpacked and compressed sizes.

Exit status: 0 packed, 1 over budget or a missing part, 2 usage.
Standard library only, plus the zstd program; Python 3.11 or later.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tomllib

HERE: Path = Path(__file__).resolve().parent
SERIES_DIR: Path = HERE.parent
sys.path.insert(0, str(HERE))
import patchset  # noqa: E402

TRIPLES: dict[str, str] = {
    'macos-arm64': 'darwin',
    'linux-x64-gnu': 'x86_64-unknown-linux-gnu',
    'linux-arm64-gnu': 'aarch64-unknown-linux-gnu',
    'linux-x64-musl': 'x86_64-alpine-linux-musl',
    'linux-arm64-musl': 'aarch64-alpine-linux-musl',
    'windows-x64': '',
    'windows-arm64': '',
}
LICENSED: tuple[str, ...] = ('llvm', 'clang', 'lld', 'clang-tools-extra', 'compiler-rt')
MEGABYTE: int = 1000 * 1000
ZSTD: list[str] = ['zstd', '-19', '--long=27', '-T0', '-q', '-f']


class PackageError(Exception):
    """A missing part or a package over budget; the message lists what to look at."""


def resource_lib(prefix: Path) -> Path:
    candidates: list[Path] = sorted((prefix / 'lib' / 'clang').glob('*/lib'))
    if len(candidates) != 1:
        raise PackageError(f'expected one lib/clang/<major>/lib under {prefix}, found {len(candidates)}')
    return candidates[0]


def trim_runtimes(prefix: Path, host: str, runtime_from: Path | None, strip: str) -> None:
    keep: str = TRIPLES[host]
    if not keep:
        return
    lib: Path
    if runtime_from is None:
        lib = resource_lib(prefix)
    else:
        # A cross-compiled toolchain installs no compiler-rt, so it has no such directory yet.
        native: Path = resource_lib(runtime_from)
        lib = prefix / 'lib' / 'clang' / native.parent.name / 'lib'
        lib.mkdir(parents=True, exist_ok=True)
        source: Path = native / keep
        if not source.is_dir():
            raise PackageError(f'{source} is missing: the native build makes the cross package\'s compiler-rt')
        shutil.rmtree(lib / keep, ignore_errors=True)
        shutil.copytree(source, lib / keep, symlinks=True)
    directory: Path
    for directory in sorted(lib.iterdir()):
        if directory.is_dir() and directory.name != keep:
            shutil.rmtree(directory)
    if not (lib / keep).is_dir():
        raise PackageError(f'no compiler-rt for {keep} in {lib}')
    archive: Path
    for archive in sorted((lib / keep).rglob('*.a')):
        subprocess.run([strip, '--strip-debug', str(archive)], check=True)


def add_provenance(prefix: Path, source: Path) -> None:
    share: Path = prefix / 'share' / 'llvm-gf'
    shutil.rmtree(share, ignore_errors=True)
    (share / 'patches').mkdir(parents=True)
    project: str
    for project in LICENSED:
        licence: Path = source / project / 'LICENSE.TXT'
        if not licence.is_file():
            raise PackageError(f'no {licence}')
        shutil.copyfile(licence, share / (project + '-LICENSE.TXT'))
    for name in ('series.toml', 'SHA256SUMS'):
        shutil.copyfile(SERIES_DIR / name, share / name)
    patch: Path
    for patch in sorted((SERIES_DIR / 'patches').glob('*.patch')):
        shutil.copyfile(patch, share / 'patches' / patch.name)


def add_dlls(prefix: Path, dlls: list[str]) -> None:
    name: str
    for name in dlls:
        path: Path = Path(name)
        if not path.is_file():
            raise PackageError(f'no runtime DLL {path}')
        shutil.copyfile(path, prefix / 'bin' / path.name)


VERSIONED_TOOLS: tuple[str, ...] = ('llvm-ar', 'llvm-ranlib', 'clang-scan-deps')


def add_versioned_names(prefix: Path, host: str, release: str) -> None:
    if host.startswith('windows-'):
        return
    major, minor = release.split('.')[:2]
    tool: str
    for tool in VERSIONED_TOOLS:
        if not (prefix / 'bin' / tool).exists():
            raise PackageError(f'no bin/{tool} to give its versioned names')
        name: str
        for name in (f'{tool}-{major}.{minor}', f'{tool}-{major}', f'{tool}{major}'):
            link: Path = prefix / 'bin' / name
            if link.is_symlink() or link.exists():
                link.unlink()
            link.symlink_to(tool)


def sizes(prefix: Path) -> dict[str, int]:
    """Every entry's size in bytes by relative path; a link counts as its own (tiny) size, never its target."""
    table: dict[str, int] = {}
    path: Path
    for path in sorted(prefix.rglob('*')):
        if path.is_symlink():
            table[path.relative_to(prefix).as_posix()] = len(os.readlink(path))
        elif path.is_file():
            table[path.relative_to(prefix).as_posix()] = path.stat().st_size
    return table


def gate(table: dict[str, int], budget: int) -> str:
    """'' within budget; else the report naming the largest files and directories."""
    total: int = sum(table.values())
    if total <= budget:
        return ''
    directories: dict[str, int] = {}
    name: str
    size: int
    for name, size in table.items():
        parts: list[str] = name.split('/')
        for depth in (1, 2, 3):
            if len(parts) > depth:
                key: str = '/'.join(parts[:depth]) + '/'
                directories[key] = directories.get(key, 0) + size
    lines: list[str] = [f'the package is {total / MEGABYTE:.1f} MB, over the {budget / MEGABYTE:.0f} MB budget; '
                        'largest files:']
    for name, size in sorted(table.items(), key=lambda item: -item[1])[:25]:
        lines.append(f'  {size / MEGABYTE:8.1f} MB  {name}')
    lines.append('largest directories:')
    for name, size in sorted(directories.items(), key=lambda item: -item[1])[:15]:
        lines.append(f'  {size / MEGABYTE:8.1f} MB  {name}')
    return '\n'.join(lines)


def write_tar(prefix: Path, top: str, tar_path: Path) -> None:
    """A deterministic tar of prefix under top/: sorted entries, owner and times zeroed."""
    with tarfile.open(tar_path, mode='w', format=tarfile.PAX_FORMAT) as archive:
        path: Path
        for path in [prefix] + sorted(prefix.rglob('*')):
            name: str = top + ('/' + path.relative_to(prefix).as_posix() if path != prefix else '')
            info: tarfile.TarInfo = archive.gettarinfo(str(path), name)
            info.uid = info.gid = 0
            info.uname = info.gname = ''
            info.mtime = 0
            if info.isfile():
                with path.open('rb') as handle:
                    archive.addfile(info, handle)
            else:
                archive.addfile(info)


def pack(prefix: Path, out: Path, host: str, budget: int) -> Path:
    series: dict[str, object] = tomllib.loads((SERIES_DIR / 'series.toml').read_text(encoding='utf-8'))
    release: str = str(series['release'])
    vendor: str = str(series['vendor'])
    table: dict[str, int] = sizes(prefix)
    report: str = gate(table, budget)
    if report:
        raise PackageError(report)
    manifest: dict[str, object] = {'schema': 1, 'host': host, 'release': release, 'vendor': vendor,
                                   'patchset': patchset.digest(), 'files': len(table),
                                   'unpacked_bytes': sum(table.values())}
    (prefix / 'toolchain.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
    top: str = f'llvm-{release}-{vendor}-{host}'
    out.mkdir(parents=True, exist_ok=True)
    tar_path: Path = out / (top + '.tar')
    write_tar(prefix, top, tar_path)
    subprocess.run(ZSTD + [str(tar_path), '-o', str(out / (top + '.tar.zst'))], check=True)
    tar_path.unlink()
    asset: Path = out / (top + '.tar.zst')
    digest: str = hashlib.sha256(asset.read_bytes()).hexdigest()
    (out / (asset.name + '.sha256')).write_text(f'{digest}  {asset.name}\n', encoding='utf-8')
    print(f'{asset.name}: {manifest["unpacked_bytes"] / MEGABYTE:.1f} MB unpacked, '
          f'{asset.stat().st_size / MEGABYTE:.1f} MB compressed, sha256 {digest}, {asset.stat().st_size} bytes')
    return asset


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    parser.add_argument('--prefix', type=Path, required=True)
    parser.add_argument('--host', choices=sorted(TRIPLES), required=True)
    parser.add_argument('--source', type=Path, required=True)
    parser.add_argument('--strip', required=True)
    parser.add_argument('--out', type=Path, required=True)
    parser.add_argument('--runtime-from', type=Path)
    parser.add_argument('--dll', action='append', default=[])
    parser.add_argument('--budget-mb', type=int, default=350)
    arguments = parser.parse_args(argv)
    try:
        trim_runtimes(arguments.prefix, arguments.host, arguments.runtime_from, arguments.strip)
        add_provenance(arguments.prefix, arguments.source)
        add_dlls(arguments.prefix, arguments.dll)
        add_versioned_names(arguments.prefix, arguments.host,
                            str(tomllib.loads((SERIES_DIR / 'series.toml').read_text(encoding='utf-8'))['release']))
        pack(arguments.prefix, arguments.out, arguments.host, arguments.budget_mb * MEGABYTE)
    except PackageError as error:
        print('package: ' + str(error), file=sys.stderr)
        return 1
    except subprocess.CalledProcessError as error:
        print('package: ' + ' '.join(error.cmd) + f' failed with status {error.returncode}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))

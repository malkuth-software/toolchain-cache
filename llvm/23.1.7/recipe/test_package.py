"""Unit tests for package.py and patchset.py (no toolchain needed).

  P1  the size gate passes a package within budget and refuses one over it, naming the largest files
      and directories; a link counts as a link, never as its target;
  P2  packing is deterministic (two packs of one tree give one SHA-256) and writes toolchain.json with
      the series' release, vendor and patch-set digest;
  P3  the shipped series checks: every listed patch exists with its SHA256SUMS digest, and no patch
      file is unlisted.
"""
from __future__ import annotations

import hashlib
import json
from pathlib import Path
import shutil
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import package  # noqa: E402
import patchset  # noqa: E402


class GateTests(unittest.TestCase):
    def test_p1_budget_and_report(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            prefix: Path = Path(directory)
            (prefix / 'lib').mkdir()
            (prefix / 'bin').mkdir()
            (prefix / 'lib' / 'libLLVM.so').write_bytes(b'x' * 3000)
            (prefix / 'bin' / 'clang').write_bytes(b'x' * 100)
            (prefix / 'bin' / 'clang++').symlink_to('clang')
            table: dict[str, int] = package.sizes(prefix)
            self.assertEqual(table['bin/clang++'], len('clang'))
            self.assertEqual(package.gate(table, 4000), '')
            report: str = package.gate(table, 1000)
            self.assertIn('over the 0 MB budget', report)
            self.assertLess(report.index('lib/libLLVM.so'), report.index('bin/clang\n'))
            self.assertIn('lib/', report.split('largest directories:')[1])


@unittest.skipUnless(shutil.which('zstd'), 'zstd is not installed')
class PackTests(unittest.TestCase):
    def test_p2_deterministic_with_manifest(self) -> None:
        digests: list[str] = []
        with tempfile.TemporaryDirectory() as directory:
            for round_ in ('a', 'b'):
                prefix: Path = Path(directory) / round_ / 'prefix'
                (prefix / 'bin').mkdir(parents=True)
                (prefix / 'bin' / 'clang').write_bytes(b'compiler')
                (prefix / 'bin' / 'clang++').symlink_to('clang')
                asset: Path = package.pack(prefix, Path(directory) / round_ / 'out', 'linux-x64-gnu', 10 ** 6)
                digests.append(hashlib.sha256(asset.read_bytes()).hexdigest())
                manifest: dict[str, object] = json.loads((prefix / 'toolchain.json').read_text(encoding='utf-8'))
                self.assertEqual((manifest['release'], manifest['vendor']), ('23.1.7', 'gf1'))
                self.assertEqual(manifest['patchset'], patchset.digest())
                self.assertEqual(asset.name, 'llvm-23.1.7-gf1-linux-x64-gnu.tar.zst')
        self.assertEqual(digests[0], digests[1])


class SeriesTests(unittest.TestCase):
    def test_p3_the_series_checks(self) -> None:
        self.assertEqual(patchset.check(), [])
        self.assertRegex(patchset.digest(), '^[0-9a-f]{64}$')


if __name__ == '__main__':
    unittest.main()

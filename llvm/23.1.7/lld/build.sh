#!/bin/bash
# Builds and packs lld-23.1.7-gf1: LLVM 23.1.7's ld64.lld with the five
# lld-macho patches the macos-arm64 asset carries (template_harness
# harness/toolchain.lock [lld] patches, docs/patched-linker.md), for one host.
# Nothing here runs in CI: CI downloads the published asset by SHA-256
# (template_harness harness/pinned_lld.py --host <host>) and never falls back
# to a stock ld64.lld.
#
#   build.sh linux-x64     on the NUC (the Linux x64 build host), in a
#                          ubuntu:24.04 container (the CI jobs' glibc 2.39),
#                          compiled by the pinned LLVM 23.1.7 on PATH; the
#                          macOS cross builds link with it (owner ruling,
#                          2026-12-23: the NUC builds every macOS target)
#   build.sh macos-arm64   on the M4: the existing asset's recipe, written down
#
# Environment: WORK (default ./work), JOBS (default: all cores), OUT (default
# $WORK/out), CC and CXX (default clang and clang++).
#
# Every build: download the source tarball and check its SHA-256 (../series.toml),
# check ../SHA256SUMS (../recipe/patchset.py --check), apply the PATCHES below in
# order with `git apply` and nothing else, configure lld alone (vendor gf1, the
# LLVM libraries static, the C++ standard library linked statically on Linux),
# build ld64.lld, check `ld64.lld --version` prints "gf1 LLD 23.1.7", and pack
# lld-23.1.7-gf1/bin/ld64.lld (with LLVM's licence) as
# lld-23.1.7-gf1-<host>.tar.xz, deterministically, with its SHA256SUMS line and
# the program's own SHA-256 for the lock's program_sha256.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
series_dir=$(dirname "$here")
WORK=${WORK:-$PWD/work}
OUT=${OUT:-$WORK/out}
JOBS=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu)}
CC=${CC:-clang}
CXX=${CXX:-clang++}
release=$(sed -n 's/^release = "\([0-9.]*\)"$/\1/p' "$series_dir/series.toml")
url=$(sed -n 's/^url = "\(.*\)"$/\1/p' "$series_dir/series.toml")
source_sha=$(sed -n '/^\[source\]/,/^\[/s/^sha256 = "\([0-9a-f]*\)"$/\1/p' "$series_dir/series.toml")
top=$(sed -n 's/^top = "\(.*\)"$/\1/p' "$series_dir/series.toml")
vendor=gf1
name="lld-$release-$vendor"
# The lld gf1 set, in order: #225055 (unwind), 83cbe76f112b, 3bd152ddbb6d,
# 88d89008c958 (chained fixups), 1ca4b1fd048e (alt entries). 0006 (#238485) is
# in the llvm gf1 package's series but not in this linker's pin.
PATCHES="0001-pr225055.patch 0002-pr233911.patch 0003-pr234006.patch 0004-pr233895.patch 0005-pr224466.patch"

say() { printf '%s lld/build.sh: %s\n' "$(date +%T)" "$*"; }
sha256() { if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }

host=${1:?linux-x64 or macos-arm64}
extra=()
case "$host" in
linux-x64)
    [ "$(uname -s)-$(uname -m)" = Linux-x86_64 ] || { echo "lld/build.sh: linux-x64 builds on a Linux x86_64 host" >&2; exit 2; }
    extra=(-DLLVM_STATIC_LINK_CXX_STDLIB=ON -DLLVM_USE_LINKER=lld)
    ;;
macos-arm64)
    [ "$(uname -s)-$(uname -m)" = Darwin-arm64 ] || { echo "lld/build.sh: macos-arm64 builds on an arm64 Mac" >&2; exit 2; }
    extra=(-DCMAKE_OSX_DEPLOYMENT_TARGET=14.0)
    ;;
*) echo "lld/build.sh: linux-x64 or macos-arm64, not $host" >&2; exit 2 ;;
esac

python3 -B "$series_dir/recipe/patchset.py" --check
mkdir -p "$WORK/dl" "$WORK/src" "$OUT"
tarball="$WORK/dl/$(basename "$url")"
[ -f "$tarball" ] || curl -fsSL --retry 3 -o "$tarball" "$url"
[ "$(sha256 "$tarball")" = "$source_sha" ] || { echo "lld/build.sh: $tarball is not the pinned source" >&2; exit 1; }
rm -rf "$WORK/src/$top"
tar -C "$WORK/src" -xf "$tarball"
src="$WORK/src/$top"
(
    cd "$src"
    git init -q
    for patch in $PATCHES; do
        git apply "$series_dir/patches/$patch"
        say "applied $patch"
    done
)

build="$WORK/build-lld-$host"
rm -rf "$build"
cmake -S "$src/llvm" -B "$build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_COMPILER="$CC" -DCMAKE_CXX_COMPILER="$CXX" \
    -DLLVM_ENABLE_PROJECTS=lld -DLLVM_TARGETS_TO_BUILD="AArch64;X86" \
    -DLLVM_LINK_LLVM_DYLIB=OFF -DBUILD_SHARED_LIBS=OFF \
    -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_ENABLE_TERMINFO=OFF \
    -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_DOCS=OFF \
    -DLLD_VENDOR="$vendor" -DCLANG_VENDOR="$vendor" "${extra[@]}"
ninja -C "$build" -j "$JOBS" lld

stage="$WORK/stage-$host"
rm -rf "$stage"
mkdir -p "$stage/$name/bin"
cp "$build/bin/lld" "$stage/$name/bin/ld64.lld"
"$build/bin/llvm-strip" "$stage/$name/bin/ld64.lld" 2>/dev/null || strip "$stage/$name/bin/ld64.lld"
cp "$src/lld/LICENSE.TXT" "$stage/$name/LICENSE.TXT"
version=$("$stage/$name/bin/ld64.lld" --version)
case "$version" in *"$vendor LLD $release"*) ;; *) echo "lld/build.sh: --version says '$version'" >&2; exit 1 ;; esac

asset="$name-$host.tar.xz"
# Deterministic: sorted names, fixed owner and time.
tar -C "$stage" --sort=name --owner=0 --group=0 --numeric-owner --mtime='2000-01-01 00:00:00Z' \
    -cf - "$name" | xz -9 -T1 > "$OUT/$asset"
echo "$(sha256 "$OUT/$asset")  $asset" > "$OUT/$asset.sha256"
program=$(sha256 "$stage/$name/bin/ld64.lld")
cat <<SUMMARY
lld/build.sh: $OUT/$asset
  SHA256SUMS line:  $(cat "$OUT/$asset.sha256")
  member:           $name/bin/ld64.lld
  program_sha256:   $program
  version:          $version
Publish it as an asset of release $name (add the line to that release's SHA256SUMS; never replace an
asset), then fill [lld_host."$host"] of template_harness harness/toolchain.lock with those values.
SUMMARY

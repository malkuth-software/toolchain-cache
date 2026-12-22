#!/bin/bash
# Builds and packs llvm-23.1.7-gf<N> for one host family (TOOLCHAIN.md says
# who runs which). Nothing here runs in CI: CI only downloads the published
# packages by SHA-256.
#
#   build.sh macos                       on the M4 (macos-arm64)
#   build.sh linux gnu|musl              on the NUC (podman or docker): starts a container
#                                        (ubuntu:24.04 or alpine:3.24, the machine's own
#                                        architecture), copies this folder in, runs
#                                        `inside`, copies the two packages (one native,
#                                        the other cross-compiled) out
#   build.sh inside gnu|musl             inside that container
#   build.sh windows x64|arm64           on the Shadow desktop, in an MSYS2 CLANG64 shell
#                                        (arm64 cross-compiled there), or arm64 natively
#                                        on RAVEN in a CLANGARM64 shell once its disk grows
#
# Environment: WORK (default ./work; about 30 GB per build tree, deleted after
# packing unless KEEP=1), JOBS (default: all cores), LINK_JOBS (default 2 on
# Linux), OUT (default $WORK/out).
#
# Every build: download the source tarball, check its SHA-256 (series.toml),
# check SHA256SUMS (patchset.py --check), unpack, apply series.toml's patches in
# order with `git apply` (nothing else), configure with -C <host>.cmake,
# `ninja distribution`, `ninja install-distribution-stripped`, then package.py
# (compiler-rt trim, bindings, licences, size gate, tar.zst, sha256).
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
series_dir=$(dirname "$here")
WORK=${WORK:-$PWD/work}
OUT=${OUT:-$WORK/out}
JOBS=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu)}
vendor=$(sed -n 's/^vendor = "\(gf[0-9]*\)"$/\1/p' "$series_dir/series.toml")
release=$(sed -n 's/^release = "\([0-9.]*\)"$/\1/p' "$series_dir/series.toml")
url=$(sed -n 's/^url = "\(.*\)"$/\1/p' "$series_dir/series.toml")
source_sha=$(sed -n '/^\[source\]/,/^\[/s/^sha256 = "\([0-9a-f]*\)"$/\1/p' "$series_dir/series.toml")
top=$(sed -n 's/^top = "\(.*\)"$/\1/p' "$series_dir/series.toml")

say() { printf '%s build.sh: %s\n' "$(date +%T)" "$*"; }

prepare_source() {
    # $1: the directory to unpack into; prints the patched tree.
    python3 -B "$here/patchset.py" --check
    mkdir -p "$WORK/dl" "$1"
    tarball="$WORK/dl/$(basename "$url")"
    [ -f "$tarball" ] || curl -fsSL -o "$tarball" "$url"
    echo "$source_sha  $tarball" | sha256sum -c - >/dev/null 2>&1 ||
        echo "$source_sha  $tarball" | shasum -a 256 -c - >/dev/null
    rm -rf "$1/$top"
    tar -C "$1" -xf "$tarball"
    (
        cd "$1/$top"
        git init -q
        sed -n 's/^file = "\(patches\/.*\.patch\)"$/\1/p' "$series_dir/series.toml" | while read -r patch; do
            git apply "$series_dir/$patch"
            say "applied $patch" >&2
        done
    )
    echo "$1/$top"
}

configure_build_install() {
    # $1 source tree, $2 build dir, $3 install prefix, $4 cache file, then extra cmake arguments.
    src=$1 build=$2 prefix=$3 cache=$4
    shift 4
    rm -rf "$build" "$prefix"
    cmake -S "$src/llvm" -B "$build" -G Ninja -DGF_VENDOR="$vendor" -DCMAKE_INSTALL_PREFIX="$prefix" \
        -DLLVM_PARALLEL_LINK_JOBS="${LINK_JOBS:-$JOBS}" "$@" -C "$here/$cache"
    ninja -C "$build" -j "$JOBS" distribution
    ninja -C "$build" install-distribution-stripped
}

pack() {
    # $1 prefix, $2 host, $3 source tree, $4 strip program, then extra package.py arguments.
    prefix=$1 host=$2 src=$3 strip=$4
    shift 4
    python3 -B "$here/package.py" --prefix "$prefix" --host "$host" --source "$src" --strip "$strip" \
        --out "$OUT" "$@"
}

case "${1:-}" in
macos)
    src=$(prepare_source "$WORK/src")
    sdk=$(xcrun --sdk macosx --show-sdk-path)
    case "$(basename "$sdk")" in MacOSX15*.sdk) ;; *)
        sdk=$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX15*.sdk | sort -V | tail -1) ;;
    esac
    configure_build_install "$src" "$WORK/build-macos" "$WORK/install-macos" macos.cmake \
        -DCMAKE_OSX_SYSROOT="$sdk" -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++
    pack "$WORK/install-macos" macos-arm64 "$src" "$WORK/install-macos/bin/llvm-strip"
    ;;
linux)
    libc=${2:?gnu or musl}
    case "$libc" in gnu) image=ubuntu:24.04 ;; musl) image=alpine:3.24 ;; *) exit 2 ;; esac
    name="llvm-$release-$vendor-linux-$libc"
    engine=$(command -v podman || command -v docker)
    "$engine" rm -f "$name" >/dev/null 2>&1 || true
    "$engine" run -d --name "$name" "docker.io/library/$image" sleep infinity >/dev/null
    "$engine" exec "$name" mkdir -p /recipe
    "$engine" cp "$series_dir/." "$name:/recipe/"
    "$engine" exec -e JOBS="$JOBS" -e LINK_JOBS="${LINK_JOBS:-2}" -e KEEP="${KEEP:-0}" -e WORK=/work "$name" \
        sh -c 'command -v bash >/dev/null || apk add --no-cache bash >/dev/null; bash /recipe/recipe/build.sh inside '"$libc"
    mkdir -p "$OUT"
    "$engine" cp "$name:/work/out/." "$OUT/"
    [ "${KEEP:-0}" = 1 ] || "$engine" rm -f "$name" >/dev/null
    ;;
inside)
    libc=${2:?gnu or musl}
    # The machine's own architecture is native, the other is cross-compiled.
    case "$(uname -m)" in
    x86_64) arch=x86_64 host=x64 deb=amd64 other=aarch64 other_host=arm64 other_deb=arm64
        mirror=http://ports.ubuntu.com/ubuntu-ports/ ;;
    aarch64) arch=aarch64 host=arm64 deb=arm64 other=x86_64 other_host=x64 other_deb=amd64
        mirror=http://archive.ubuntu.com/ubuntu/ ;;
    *) echo "build.sh inside: no recipe for $(uname -m)" >&2; exit 2 ;;
    esac
    if [ "$libc" = gnu ]; then
        # The native builder, and the other machine's sysroot from Debian multiarch packages.
        export DEBIAN_FRONTEND=noninteractive
        dpkg --add-architecture "$other_deb"
        sed -i "s/^Types: deb$/Types: deb\nArchitectures: $deb/" /etc/apt/sources.list.d/ubuntu.sources
        printf 'Types: deb\nURIs: %s\nSuites: noble noble-updates\nComponents: main universe\nArchitectures: %s\nSigned-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg\n' \
            "$mirror" "$other_deb" > /etc/apt/sources.list.d/other.sources
        apt-get update -q
        apt-get install -y -q --no-install-recommends clang lld cmake ninja-build python3 git curl ca-certificates \
            xz-utils zstd libstdc++-13-dev "libc6-dev:$other_deb" "libstdc++-13-dev:$other_deb" \
            "libgcc-13-dev:$other_deb" "linux-libc-dev:$other_deb"
        cross_sysroot=/
    else
        apk add --no-cache clang lld cmake ninja python3 git curl xz zstd musl-dev libstdc++-dev g++ linux-headers \
            >/dev/null
        cross_sysroot="/sysroot-$other"
        apk add --no-cache --arch "$other" --root "$cross_sysroot" --initdb --no-scripts \
            --keys-dir "/usr/share/apk/keys/$other" --repositories-file /etc/apk/repositories \
            musl-dev libstdc++-dev gcc linux-headers >/dev/null
    fi
    src=$(prepare_source "$WORK/src")
    # Native, with compiler-rt for both machines.
    configure_build_install "$src" "$WORK/build-$host" "$WORK/install-$host" linux.cmake \
        -DGF_ARCH="$arch" -DGF_LIBC="$libc" -DGF_OTHER_SYSROOT="$cross_sysroot" \
        -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++
    # The other machine's, cross-compiled with the native build's table generators.
    configure_build_install "$src" "$WORK/build-$other_host" "$WORK/install-$other_host" linux.cmake \
        -DGF_ARCH="$other" -DGF_LIBC="$libc" -DGF_CROSS_SYSROOT="$cross_sysroot" \
        -DGF_NATIVE_TOOLS="$WORK/build-$host/bin" -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++
    strip="$WORK/install-$host/bin/llvm-strip"
    pack "$WORK/install-$other_host" "linux-$other_host-$libc" "$src" "$strip" --runtime-from "$WORK/install-$host"
    pack "$WORK/install-$host" "linux-$host-$libc" "$src" "$strip"
    [ "${KEEP:-0}" = 1 ] || rm -rf "$WORK/build-arm64" "$WORK/build-x64"
    ;;
windows)
    arch=${2:?x64 or arm64}
    if [ "${MSYSTEM:-}" = CLANGARM64 ] && [ "$arch" = arm64 ]; then
        # Native on RAVEN (owner Q3: its disk grows for this).
        pacman -S --needed --noconfirm mingw-w64-clang-aarch64-{clang,lld,cmake,ninja,python} git >/dev/null
        src=$(prepare_source "$WORK/src")
        configure_build_install "$src" "$WORK/build-arm64" "$WORK/install-arm64" windows-mingw.cmake \
            -DGF_ARCH=aarch64 -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++
        pack "$WORK/install-arm64" windows-arm64 "$src" "$WORK/install-arm64/bin/llvm-strip.exe" \
            --dll "$MINGW_PREFIX/bin/libc++.dll" --dll "$MINGW_PREFIX/bin/libunwind.dll"
        say "done: $(ls "$OUT"/*.tar.zst 2>/dev/null | tr '\n' ' ')"
        exit 0
    fi
    [ "${MSYSTEM:-}" = CLANG64 ] || { echo "build.sh windows: run in an MSYS2 CLANG64 shell" >&2; exit 2; }
    pacman -S --needed --noconfirm mingw-w64-clang-x86_64-{clang,lld,cmake,ninja,python} git >/dev/null
    src=$(prepare_source "$WORK/src")
    native="$WORK/install-x64"
    if [ "$arch" = x64 ] || [ ! -x "$WORK/build-x64/bin/llvm-tblgen.exe" ]; then
        configure_build_install "$src" "$WORK/build-x64" "$native" windows-mingw.cmake \
            -DGF_ARCH=x86_64 -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++
    fi
    if [ "$arch" = x64 ]; then
        pack "$native" windows-x64 "$src" "$native/bin/llvm-strip.exe" \
            --dll "$MINGW_PREFIX/bin/libc++.dll" --dll "$MINGW_PREFIX/bin/libunwind.dll"
    else
        # An aarch64 sysroot from MSYS2's CLANGARM64 packages, unpacked, never installed.
        sysroot="$WORK/sysroot-arm64"
        rm -rf "$sysroot" "$WORK/pkg-arm64" && mkdir -p "$sysroot" "$WORK/pkg-arm64"
        pacman -Sw --noconfirm --cachedir "$WORK/pkg-arm64" \
            mingw-w64-clang-aarch64-{headers-git,crt-git,winpthreads,libc++,libunwind,compiler-rt} >/dev/null
        for package in "$WORK"/pkg-arm64/*.pkg.tar.zst; do tar -C "$sysroot" --zstd -xf "$package"; done
        configure_build_install "$src" "$WORK/build-arm64" "$WORK/install-arm64" windows-mingw.cmake \
            -DGF_ARCH=aarch64 -DGF_CROSS_SYSROOT="$sysroot/clangarm64" -DGF_NATIVE_TOOLS="$WORK/build-x64/bin" \
            -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++
        pack "$WORK/install-arm64" windows-arm64 "$src" "$native/bin/llvm-strip.exe" \
            --dll "$sysroot/clangarm64/bin/libc++.dll" --dll "$sysroot/clangarm64/bin/libunwind.dll"
    fi
    ;;
*)
    sed -n '2,16p' "$0" >&2
    exit 2
    ;;
esac
say "done: $(ls "$OUT"/*.tar.zst 2>/dev/null | tr '\n' ' ')"

#!/bin/bash
# The second Windows recipe: a full llvm-mingw-style bootstrap, so that no
# MSYS2 binary is left in the package (owner Q4: accepted "if you feel
# confident this is going to have a deeper reward"). build.sh windows is the
# first recipe and the one to publish first; this one replaces its MSYS2
# libc++.dll and libunwind.dll with ones built from the patched tree.
#
#   bootstrap-mingw.sh x64|arm64         in an MSYS2 CLANG64 shell on the Shadow
#
# Stages (WORK as in build.sh):
#   1. stage1: clang + lld for this host from the patched tree, built by
#      MSYS2's clang (AArch64;X86, no runtimes, static, nothing installed but
#      what stage 2 needs).
#   2. sysroot, for x86_64-w64-mingw32 and aarch64-w64-mingw32, all built by
#      stage1: mingw-w64 headers and CRT, winpthreads (mingw-w64 at the pinned
#      tag MINGW_W64_TAG, its tarball checked against MINGW_W64_SHA256), then
#      compiler-rt builtins, libunwind, libc++abi and libc++ from the patched
#      tree.
#   3. stage2: the package, configured with windows-mingw.cmake exactly as
#      build.sh does, compiled by stage1 against that sysroot, then
#      package.py with the sysroot's libc++.dll and libunwind.dll.
#
# What it costs, against build.sh windows: one more LLVM build per machine
# (stage1, about half a full build since it has no tools-extra, no dylib and
# no runtimes), plus about 15 minutes of runtimes: about 1.5x to 2x the wall
# time. mingw-w64 is ZPL/MIT-style with public-domain parts; its COPYING
# files go into share/llvm-gf beside LLVM's. The output's identity does not
# change (same series, same recipe digest plus this file); the runtime DLLs
# become ours.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-$PWD/work}
JOBS=${JOBS:-$(nproc)}
MINGW_W64_TAG=${MINGW_W64_TAG:-v13.0.0}
MINGW_W64_SHA256=${MINGW_W64_SHA256:?pin the mingw-w64 release tarball digest before the first run}
arch=${1:?x64 or arm64}
[ "${MSYSTEM:-}" = CLANG64 ] || { echo "bootstrap-mingw.sh: run in an MSYS2 CLANG64 shell" >&2; exit 2; }

# shellcheck source=/dev/null
. <(sed -n '/^prepare_source()/,/^}/p; /^configure_build_install()/,/^}/p; /^pack()/,/^}/p; /^say()/p' "$here/build.sh")
series_dir=$(dirname "$here")
vendor=$(sed -n 's/^vendor = "\(gf[0-9]*\)"$/\1/p' "$series_dir/series.toml")
url=$(sed -n 's/^url = "\(.*\)"$/\1/p' "$series_dir/series.toml")
source_sha=$(sed -n '/^\[source\]/,/^\[/s/^sha256 = "\([0-9a-f]*\)"$/\1/p' "$series_dir/series.toml")
top=$(sed -n 's/^top = "\(.*\)"$/\1/p' "$series_dir/series.toml")
OUT=${OUT:-$WORK/out}

src=$(prepare_source "$WORK/src")
stage1="$WORK/stage1"

# 1. stage1
cmake -S "$src/llvm" -B "$WORK/build-stage1" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$stage1" \
    -DLLVM_ENABLE_PROJECTS="clang;lld" -DLLVM_TARGETS_TO_BUILD="AArch64;X86" -DLLVM_ENABLE_ASSERTIONS=OFF \
    -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_DOCS=OFF \
    -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_USE_LINKER=lld \
    -DLLVM_DEFAULT_TARGET_TRIPLE=x86_64-w64-windows-gnu -DCLANG_DEFAULT_RTLIB=compiler-rt \
    -DCLANG_DEFAULT_UNWINDLIB=libunwind -DCLANG_DEFAULT_CXX_STDLIB=libc++ -DCLANG_DEFAULT_LINKER=lld \
    -DLLVM_INSTALL_TOOLCHAIN_ONLY=ON -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++
ninja -C "$WORK/build-stage1" -j "$JOBS" install

# 2. sysroot per machine
mingw="$WORK/mingw-w64-$MINGW_W64_TAG"
if [ ! -d "$mingw" ]; then
    curl -fsSL -o "$WORK/dl/mingw-w64.tar.bz2" \
        "https://sourceforge.net/projects/mingw-w64/files/mingw-w64/mingw-w64-release/mingw-w64-$MINGW_W64_TAG.tar.bz2/download"
    echo "$MINGW_W64_SHA256  $WORK/dl/mingw-w64.tar.bz2" | sha256sum -c -
    tar -C "$WORK" -xjf "$WORK/dl/mingw-w64.tar.bz2"
fi
for machine in x86_64 aarch64; do
    triple="$machine-w64-mingw32"
    root="$WORK/sysroot/$triple"
    flags="--target=$triple --sysroot=$root -rtlib=compiler-rt -fuse-ld=lld"
    export PATH="$stage1/bin:$PATH" CC="clang $flags" CXX="clang++ $flags" AR=llvm-ar RANLIB=llvm-ranlib \
        DLLTOOL=llvm-dlltool
    mkdir -p "$root" "$WORK/b-$triple"/{headers,crt,winpthreads}
    (cd "$WORK/b-$triple/headers" && "$mingw/mingw-w64-headers/configure" --host="$triple" --prefix="$root" \
        --with-default-msvcrt=ucrt >/dev/null && make install >/dev/null)
    crt_arch=$([ "$machine" = x86_64 ] && echo "--disable-lib32 --enable-lib64" || \
        echo "--disable-lib32 --disable-lib64 --enable-libarm64")
    # shellcheck disable=SC2086
    (cd "$WORK/b-$triple/crt" && "$mingw/mingw-w64-crt/configure" --host="$triple" --prefix="$root" \
        --with-default-msvcrt=ucrt $crt_arch >/dev/null && make -j "$JOBS" >/dev/null && make install >/dev/null)
    cmake -S "$src/compiler-rt/lib/builtins" -B "$WORK/b-$triple/builtins" -G Ninja -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_C_COMPILER=clang -DCMAKE_C_COMPILER_TARGET="$triple" \
        -DCMAKE_SYSROOT="$root" -DCMAKE_INSTALL_PREFIX="$("$stage1/bin/clang" -print-resource-dir)" \
        -DCOMPILER_RT_DEFAULT_TARGET_ONLY=ON -DCOMPILER_RT_USE_BUILTINS_LIBRARY=ON
    ninja -C "$WORK/b-$triple/builtins" install
    (cd "$WORK/b-$triple/winpthreads" && "$mingw/mingw-w64-libraries/winpthreads/configure" --host="$triple" \
        --prefix="$root" >/dev/null && make -j "$JOBS" >/dev/null && make install >/dev/null)
    cmake -S "$src/runtimes" -B "$WORK/b-$triple/runtimes" -G Ninja -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ \
        -DCMAKE_C_COMPILER_TARGET="$triple" -DCMAKE_CXX_COMPILER_TARGET="$triple" -DCMAKE_SYSROOT="$root" \
        -DCMAKE_INSTALL_PREFIX="$root" -DLLVM_ENABLE_RUNTIMES="libunwind;libcxxabi;libcxx" \
        -DLIBUNWIND_USE_COMPILER_RT=ON -DLIBCXXABI_USE_COMPILER_RT=ON -DLIBCXX_USE_COMPILER_RT=ON \
        -DLIBCXXABI_USE_LLVM_UNWINDER=ON -DLIBCXX_HAS_WIN32_THREAD_API=ON -DLIBCXXABI_HAS_WIN32_THREAD_API=ON \
        -DLIBCXX_ENABLE_STATIC_ABI_LIBRARY=ON -DLIBCXX_INCLUDE_TESTS=OFF -DLIBCXX_INCLUDE_BENCHMARKS=OFF
    ninja -C "$WORK/b-$triple/runtimes" install
done

# 3. stage2: the package
case "$arch" in x64) machine=x86_64 ;; arm64) machine=aarch64 ;; *) exit 2 ;; esac
root="$WORK/sysroot/$machine-w64-mingw32"
cross=()
[ "$machine" = aarch64 ] && cross=(-DGF_CROSS_SYSROOT="$root" -DGF_NATIVE_TOOLS="$WORK/build-stage1/bin")
configure_build_install "$src" "$WORK/build-stage2-$arch" "$WORK/install-stage2-$arch" windows-mingw.cmake \
    -DGF_ARCH="$machine" -DCMAKE_C_COMPILER="$stage1/bin/clang" -DCMAKE_CXX_COMPILER="$stage1/bin/clang++" \
    -DCMAKE_C_FLAGS="--sysroot=$root" -DCMAKE_CXX_FLAGS="--sysroot=$root" "${cross[@]}"
cp "$mingw"/COPYING* "$WORK/install-stage2-$arch/" 2>/dev/null || true
pack "$WORK/install-stage2-$arch" "windows-$arch" "$src" "$stage1/bin/llvm-strip.exe" \
    --dll "$root/bin/libc++.dll" --dll "$root/bin/libunwind.dll"
say "bootstrap done ($vendor, windows-$arch)"

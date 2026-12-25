# llvm-23.1.7-gf2: our LLVM, one package per host

LLVM 23.1.7 with the patches in `series.toml`, built on our own hosts and published here. Each host
gets one package of at most 350 MB unpacked. CI imports these packages by SHA-256 instead of LLVM's
official archive, apt.llvm.org, Homebrew or MSYS2's compiler. We patch the compiler as we
need to: most of the series is upstream fixes; 0011, the `<arch>-stx-windows-msvc` target, and
0012, function tracing (`-fstx-trace`), are our own, and so is 0013, which makes clang built on any host vectorize alike. 0014 to 0020 are ours too: seven places where Clang read a value again after a store or call that could not change it (SmallVector, FunctionDecl::getBuiltinID, tok::isAnnotation, the Profile functions), which make Clang itself faster and its objects no different. 0021 is a test of the safe-point extension below.
The compiler also carries our ManagedThread safe-point pass (`extensions/managed_safepoints`, a
self-contained copy of STXlib's), built beside LLVM's tree and linked in as a static extension. It acts
only in units compiled with `-mllvm -managed-safepoints-enable`, and only then do its passes join a pipeline: every other compile runs LLVM's own pipelines, unchanged.

## What is here

| path | what |
| --- | --- |
| `series.toml` | the source tarball (SHA-256) and the twenty-one patches, in order, each with its upstream PR, commit, status, reason, components, affected hosts and backport note |
| `patches/` | the patch files. 0001 is the open upstream PR's head. 0002-0005, 0007, 0008 and 0010 are upstream commits applied unchanged. 0006 and 0009 are manual backports, each with a header saying what was resolved. 0011 to 0021 are ours. All twenty-one apply in order to llvmorg-23.1.7 |
| `extensions/managed_safepoints/` | STXlib's safe-point pass (a copy; SOURCE.md), built as an LLVM external project with `LLVM_STXLIBMANAGEDSAFEPOINTS_LINK_INTO_TOOLS`, so clang, opt and lld's LTO backend run it under `-mllvm -managed-safepoints-enable` on every host, Windows included |
| `SHA256SUMS` | the tarball, every patch and every extension file |
| `recipe/common.cmake` | the shared CMake cache: AArch64 and X86 only; one shared libLLVM and libclang-cpp that every program, the Clang plugin and the LibTooling tools link; only the programs our builds and gates call; compiler-rt with our sanitizers, libFuzzer and profile; vendor `gf2` |
| `recipe/macos.cmake`, `linux.cmake`, `windows-mingw.cmake` | one cache per host family |
| `recipe/build.sh` | fetch, verify, patch, configure, `ninja distribution`, `install-distribution-stripped`, package, per host |
| `recipe/package.py` | trims compiler-rt to the host's target and strips its debug information, adds licences and provenance, runs the **size gate** (fails over 350 MB and lists the largest files and directories), then writes `toolchain.json`, the deterministic `.tar.zst` and its `.sha256` |
| `recipe/patchset.py` | the patch-set digest (source + patches + recipe), which every package's `toolchain.json` and the compiler identity carry |
| `recipe/msys2_sysroot.py` | the MinGW sysroot the Linux builder compiles the Windows package against, checked against MSYS2's database |
| `recipe/bootstrap-mingw.sh` | the second Windows recipe: a full llvm-mingw-style bootstrap |
| `recipe/test_package.py` | the size gate, determinism and series checks (no toolchain needed) |

Why the packages fit in 350 MB when LLVM's own archive is 12.4 GB unpacked: see the patch-set study's
SIZE.md. In short, one shared libLLVM instead of a copy in every program, two backends instead of
twenty, only the programs we call, no flang, MLIR, LLDB, BOLT or Polly, and nothing left over from BOLT.

## Who builds what

Nothing here runs in CI. A cut is built once per `gf<N>` and published as release `llvm-23.1.7-gf<N>`
of this repository, with assets `llvm-23.1.7-gf<N>-<host>.tar.zst` and `.sha256` (gf1 is published;
gf2, with patches 0010 to 0021 and the extension, is the next cut).

| host package | built by | where | command | wall time (estimate) |
| --- | --- | --- | --- | --- |
| macos-arm64 | the integrator | the M4, SDK 15.x, macOS 14 floor | `recipe/build.sh macos` | ~25-35 min (the static build took 30; the dylib build links far less) |
| linux-x64-gnu, linux-arm64-gnu | the integrator | the NUC, podman, one `ubuntu:24.04` container: x64 native, then arm64 cross-compiled against Debian multiarch `:arm64` packages with the x64 build's table generators. The x64 build makes compiler-rt for both machines | `recipe/build.sh linux gnu` | see Status |
| linux-x64-musl, linux-arm64-musl | the integrator | the NUC, podman, one `alpine:3.24` container (arm64 sysroot by `apk --arch aarch64 --root`) | `recipe/build.sh linux musl` | see Status |
| windows-x64 | the Shadow | MSYS2 CLANG64, MSYS2's clang as bootstrap | `recipe/build.sh windows x64` | ~1-2 h |
| windows-arm64 | the integrator | the NUC, in the kept gnu container, by the Linux compiler of the same cut against a sysroot unpacked from MSYS2's CLANGARM64 packages | `recipe/build.sh inside windows arm64` | see Status |

A family needs about 70 GB free (two build trees and the source). Delete the trees
after packing (the default; `KEEP=1` keeps them). RAVEN proves the Windows packages (compile and test
turns) as it does today.

## The Windows bootstrap

- **First recipe (`build.sh windows`), publish this first.** MSYS2's own clang compiles the final
  compiler, so MSYS2's version (23.1.6-4 today) no longer holds us back. The programs run on MSYS2's
  `libc++.dll` and `libunwind.dll`, which go into the package beside them. The MSYS2 build environment
  (cmake, ninja, ccache, python, nsis, git; template_harness `windows_toolchain.json`) stays as it is,
  minus clang, lld and llvm-tools.
  - The recipe needs a current MSYS2 (`pacman -Syu`, twice): on an older one, installing the bootstrap
    clang is a partial upgrade and fails on llvm-libs. A private copy of MSYS2 keeps a pinned one untouched.
- **Second recipe (`bootstrap-mingw.sh`), the full llvm-mingw-style bootstrap.** First a stage-1
  clang+lld from the patched tree. Then a sysroot per machine built by stage 1: mingw-w64 headers, CRT
  and winpthreads at a pinned release, plus compiler-rt builtins, libunwind, libc++abi and libc++ from
  the patched tree. Then the package itself, compiled by stage 1 against that sysroot. No MSYS2 binary
  is left in it.
  - Cost: one more LLVM build per machine (stage 1, about half a full build) plus ~15 minutes of
    runtimes, so about 1.5-2x the first recipe's wall time.
  - It adds a mingw-w64 source pin (ZPL/MIT-style, with public-domain parts; its COPYING ships beside
    LLVM's licences).
  - It must not run before `MINGW_W64_SHA256` is pinned.
  - Its reward: the runtime DLLs under the compiler become ours and carry our libc++ and libunwind
    patches. Worth it once the first recipe is published and proved; not before.

## No libclang

libclang (the C API) links Clang's static libraries rather than libclang-cpp, so it is a second copy of
Clang: 43 MB in Homebrew's build, 221 MB in the official one. Only template_harness's AST reader
(`clang_ast_libclang.py`) uses it, and that reader has a JSON backend. The packages leave it out, and
CI's AST reader runs `HARNESS_AST_READER=json` (coordinator ruling, 2026-12-06). The libclang backend
stays for developer machines that have one (Homebrew, MSYS2). There is no separate libclang package.

## CI import

template_harness `harness/toolchain.lock` gets a `[toolchain."<host>"]` table per host package:
repository, tag, asset, sha256, bytes, release, vendor, patchset. These stay `PLACEHOLDER` until
published, and the installers then take the old route.

- **Linux:** `harness/pinned_toolchain.py` (used by `linux_llvm.py`) fetches, verifies and unpacks a
  pinned package, then installs it as `/usr/lib/llvm-23` like the official archive. The linux-llvm
  actions/cache keys on its SHA-256.
- **macOS and Windows:** `pinned_toolchain.py path --host macos-arm64|windows-x64|windows-arm64` prints
  the unpacked prefix for the job to put first on PATH, instead of Homebrew's `llvm@23` or MSYS2's
  clang.

The official-archive route (`[linux_llvm.*]`) stays only as the documented fallback until every Linux
table is filled.

## Status

Nothing has been built. Checked so far:

- the series applies in order to llvmorg-23.1.7 (M4);
- the four CMake caches evaluate with their required arguments (M4, `cmake -C` on an empty project);
- `patchset.py --check` passes;
- `test_package.py` passes.

The projected sizes in SIZE.md are projections, and the size gate is what holds the line.

## Inputs

- An earlier sentence here, "The patches carry no code of our own (owner Q8)", added in 26ce324 on
  2026-12-06, was not an owner ruling; the owner has said they never made it. The rule now is the
  one stated at the top: the compiler carries our self-contained safe-point pass as a static
  extension, gated by `-mllvm -managed-safepoints-enable`.

# Shared CMake cache for llvm-23.1.7-gf<N>, every host (cmake -C <host>.cmake,
# which sets GF_EXTRA_COMPONENTS and then includes this file). Only what
# GUI.Forms, STXlib and the apps' builds and gates run is built and
# installed (`ninja distribution`, `install-distribution-stripped`); the tool
# list was taken from every first-party repository's scripts, CMake files
# and workflows on 2026-12-06 (SIZE.md, "What our builds call").
#
# One shared libLLVM and libclang-cpp: every program links them, so each
# executable is a few hundred kilobytes instead of carrying its own copy of
# LLVM (the official archive's clang is 270 MB, its lld 213 MB, its
# clang-tidy 188 MB). The Clang plugin and the LibTooling tools link the same
# two libraries (`clang-cpp`, `LLVM` targets of the installed CMake packages).

set(CMAKE_BUILD_TYPE Release CACHE STRING "")
set(LLVM_ENABLE_PROJECTS "clang;lld;clang-tools-extra" CACHE STRING "")

# AArch64 and X86 only: GUI.Forms builds macOS arm64, Linux x64/arm64 and
# Windows x64/arm64. WebAssembly goes through emsdk 7.0.3's own LLVM (owner
# Q5), so this compiler never targets it. The other backends are 77% of the
# official archive's backend code (SIZE.md).
set(LLVM_TARGETS_TO_BUILD "AArch64;X86" CACHE STRING "")

set(LLVM_BUILD_LLVM_DYLIB ON CACHE BOOL "")
set(LLVM_LINK_LLVM_DYLIB ON CACHE BOOL "")
set(CLANG_LINK_CLANG_DYLIB ON CACHE BOOL "")
set(LLVM_ENABLE_PLUGINS ON CACHE BOOL "")
set(CLANG_PLUGIN_SUPPORT ON CACHE BOOL "")

# The ManagedThread safe-point pass (STXlib tools/managed_safepoints; a copy
# in ../extensions/managed_safepoints, SOURCE.md there) built in as LLVM's
# static extension: clang, opt and lld's LTO backend run it through
# llvm/Support/Extension.def, and it is on in units given
# -mllvm -managed-safepoints-enable (stxlib_managed_profile). Built in on
# every host because clang cannot load pass plugins reliably on Windows,
# and the profile is no single-OS feature. It is our own code beside LLVM's
# tree, not a patch to it: the series' patches stay upstream code only.
set(LLVM_EXTERNAL_PROJECTS "stxlib_managed_safepoints" CACHE STRING "")
set(LLVM_EXTERNAL_STXLIB_MANAGED_SAFEPOINTS_SOURCE_DIR
    "${CMAKE_CURRENT_LIST_DIR}/../extensions/managed_safepoints/llvm" CACHE PATH "")
set(LLVM_STXLIBMANAGEDSAFEPOINTS_LINK_INTO_TOOLS ON CACHE BOOL "")

set(LLVM_ENABLE_ASSERTIONS OFF CACHE BOOL "")
set(LLVM_INCLUDE_TESTS OFF CACHE BOOL "")
set(LLVM_INCLUDE_BENCHMARKS OFF CACHE BOOL "")
set(LLVM_INCLUDE_EXAMPLES OFF CACHE BOOL "")
set(LLVM_INCLUDE_DOCS OFF CACHE BOOL "")
set(LLVM_BUILD_DOCS OFF CACHE BOOL "")
set(CLANG_INCLUDE_TESTS OFF CACHE BOOL "")
set(CLANG_INCLUDE_DOCS OFF CACHE BOOL "")
set(LLVM_INSTALL_UTILS OFF CACHE BOOL "")

# No optional third-party library is linked, so the package carries only
# LLVM's own licence (study §1.6).
foreach(_gf_feature ZLIB ZSTD LIBXML2 LIBEDIT LIBPFM CURL HTTPLIB Z3_SOLVER FFI)
    set(LLVM_ENABLE_${_gf_feature} OFF CACHE BOOL "")
endforeach()

# The vendor every --version prints ("gf2 clang version 23.1.7",
# "gf2 LLD 23.1.7"); compiler_identity.py reads the release after it.
set(GF_VENDOR "gf2" CACHE STRING "llvm-23.1.7-gf<N>: set by build.sh from series.toml")
set(CLANG_VENDOR "${GF_VENDOR}" CACHE STRING "")
set(LLD_VENDOR "${GF_VENDOR}" CACHE STRING "")
set(PACKAGE_VENDOR "${GF_VENDOR}" CACHE STRING "")

# The programs installed. clang (clang++, clang-cl, clang-cpp links), lld
# (ld.lld, ld64.lld, lld-link, wasm-ld links), the clang-tidy CERT gate with
# run-clang-tidy and clang-apply-replacements, clang-format, clang-scan-deps
# (CMake's C++ module scanning, cmake/Module.cmake), and the binutils
# replacements the toolchain files, the runtime builders and the gates name.
set(LLVM_TOOLCHAIN_TOOLS
    llvm-ar llvm-ranlib llvm-lib llvm-dlltool llvm-nm llvm-objdump llvm-objcopy llvm-strip llvm-readobj
    llvm-readelf llvm-size llvm-symbolizer llvm-profdata llvm-cov llvm-dwarfdump llvm-cxxfilt llvm-link
    llvm-rc llvm-config
    CACHE STRING "")
# libclang (the C API) is left out: it links Clang's static libraries, not
# libclang-cpp, so it would carry a second copy of Clang (Homebrew's is
# 43 MB, the official Linux one 221 MB). Only the harness's AST reader uses
# it, and that reader has a JSON backend (clang -Xclang -ast-dump=json);
# see TOOLCHAIN.md, "libclang".
set(LLVM_DISTRIBUTION_COMPONENTS
    clang clang-resource-headers clang-headers clang-cmake-exports clang-cpp
    lld
    clang-tidy clang-apply-replacements clang-format clang-scan-deps
    LLVM llvm-headers cmake-exports
    ${LLVM_TOOLCHAIN_TOOLS}
    ${GF_EXTRA_COMPONENTS}
    CACHE STRING "")

# compiler-rt: the builtins, the sanitizers the CI rows use (address,
# undefined through ubsan_standalone, thread, leak), libFuzzer
# (-fsanitize=fuzzer, fuzz-smoke) and profile (--coverage). No XRay, ORC,
# MemProf, contextual profiling, GWP-ASan, scudo, rtsan, tysan, nsan.
set(COMPILER_RT_BUILD_BUILTINS ON CACHE BOOL "")
set(COMPILER_RT_BUILD_SANITIZERS ON CACHE BOOL "")
# lsan comes with the sanitizer build: compiler-rt always adds lib/lsan when
# COMPILER_RT_BUILD_SANITIZERS is on, and naming it here adds it twice.
set(COMPILER_RT_SANITIZERS_TO_BUILD "asan;tsan;ubsan_minimal" CACHE STRING "")
set(COMPILER_RT_BUILD_LIBFUZZER ON CACHE BOOL "")
set(COMPILER_RT_BUILD_PROFILE ON CACHE BOOL "")
foreach(_gf_part XRAY ORC MEMPROF CTX_PROFILE GWP_ASAN)
    set(COMPILER_RT_BUILD_${_gf_part} OFF CACHE BOOL "")
endforeach()
set(COMPILER_RT_INCLUDE_TESTS OFF CACHE BOOL "")
set(COMPILER_RT_DEBUG OFF CACHE BOOL "")

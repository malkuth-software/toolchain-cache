# llvm-23.1.7-gf<N> for Windows (owner Q4 (a): MinGW-w64 + libc++), built on
# the Shadow desktop in MSYS2 CLANG64: cmake -DGF_VENDOR=gf1
# -DGF_ARCH=x86_64|aarch64 [-DGF_CROSS_SYSROOT=<dir> -DGF_NATIVE_TOOLS=<dir>]
# -C windows-mingw.cmake.
#
# Bootstrap ("use their clang to bootstrap"): MSYS2's own clang builds the
# final compiler, so its version no longer matters. The toolchain's programs
# run on libc++.dll and libunwind.dll; package.py copies them from the
# bootstrap environment beside the programs (the full llvm-mingw-style
# bootstrap, bootstrap-mingw.sh, builds them from this tree instead).
#
# aarch64 is cross-compiled on the x64 Shadow against a sysroot unpacked
# from MSYS2's CLANGARM64 packages (mingw-w64 headers and CRT, winpthreads,
# libc++), with the x64 build's table generators; RAVEN builds it natively
# once its disk grows (owner Q3).
#
# No compiler-rt: products target *-pc-windows-msvc with -rtlib=platform
# (cmake/llvm-windows-msvc.cmake), no Windows CI row uses a sanitizer, and
# the MinGW builtins come with the MSYS2 build environment.
set(GF_EXTRA_COMPONENTS "" CACHE STRING "")
include(${CMAKE_CURRENT_LIST_DIR}/common.cmake)

if(NOT GF_ARCH MATCHES "^(aarch64|x86_64)$")
    message(FATAL_ERROR "windows-mingw.cmake needs -DGF_ARCH=aarch64|x86_64")
endif()
set(_gf_triple "${GF_ARCH}-w64-windows-gnu")
set(LLVM_HOST_TRIPLE "${_gf_triple}" CACHE STRING "")
set(LLVM_DEFAULT_TARGET_TRIPLE "${_gf_triple}" CACHE STRING "")
set(LLVM_ENABLE_RUNTIMES "" CACHE STRING "")
set(LLVM_USE_LINKER "lld" CACHE STRING "")
set(CMAKE_EXE_LINKER_FLAGS "-Wl,--icf=all -Wl,--gc-sections" CACHE STRING "")
set(CMAKE_SHARED_LINKER_FLAGS "-Wl,--icf=all" CACHE STRING "")
set(CMAKE_MODULE_LINKER_FLAGS "-Wl,--icf=all" CACHE STRING "")
set(LLVM_ENABLE_LIBCXX ON CACHE BOOL "")
# The plugin and the LibTooling tools link libclang-cpp.dll and
# libLLVM-23.dll (tools/localizable_plugin/CMakeLists.txt finds LLVM-23),
# the names a MinGW dylib build gives them.
if(GF_CROSS_SYSROOT)
    set(CMAKE_SYSTEM_NAME Windows CACHE STRING "")
    set(CMAKE_SYSTEM_PROCESSOR "${GF_ARCH}" CACHE STRING "")
    set(CMAKE_SYSROOT "${GF_CROSS_SYSROOT}" CACHE PATH "")
    set(CMAKE_C_COMPILER_TARGET "${_gf_triple}" CACHE STRING "")
    set(CMAKE_CXX_COMPILER_TARGET "${_gf_triple}" CACHE STRING "")
    set(CMAKE_RC_COMPILER "llvm-rc" CACHE STRING "")
    set(LLVM_NATIVE_TOOL_DIR "${GF_NATIVE_TOOLS}" CACHE PATH "")
endif()

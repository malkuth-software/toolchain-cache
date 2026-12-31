# llvm-23.1.7-gf<N> for Linux: cmake -DGF_VENDOR=gf2 -DGF_ARCH=aarch64|x86_64
# -DGF_LIBC=gnu|musl [-DGF_CROSS_SYSROOT=<dir> -DGF_NATIVE_TOOLS=<dir>] -C linux.cmake.
#
# Built on the NUC (build.sh): glibc in an ubuntu:24.04 container, musl in an
# alpine:3.24 container (owner Q10: the floors we have now; the glibc floor
# is the container's). The machine's own architecture is native; the other is
# cross-compiled in the same container against its sysroot (Debian multiarch
# packages, or `apk --arch <other> --root`), with the native build's table
# generators (GF_NATIVE_TOOLS); its compiler-rt comes from the native build,
# which builds the runtimes for both machines.
if(GF_CROSS_SYSROOT)
    set(GF_EXTRA_COMPONENTS "" CACHE STRING "")
else()
    set(GF_EXTRA_COMPONENTS "builtins;runtimes" CACHE STRING "")
endif()
include(${CMAKE_CURRENT_LIST_DIR}/common.cmake)

if(NOT GF_ARCH MATCHES "^(aarch64|x86_64)$" OR NOT GF_LIBC MATCHES "^(gnu|musl)$")
    message(FATAL_ERROR "linux.cmake needs -DGF_ARCH=aarch64|x86_64 and -DGF_LIBC=gnu|musl")
endif()
if(GF_LIBC STREQUAL "musl")
    set(_gf_vendor_os "alpine-linux-musl")
else()
    set(_gf_vendor_os "unknown-linux-gnu")
endif()
set(_gf_triple "${GF_ARCH}-${_gf_vendor_os}")
set(LLVM_HOST_TRIPLE "${_gf_triple}" CACHE STRING "")
set(LLVM_DEFAULT_TARGET_TRIPLE "${_gf_triple}" CACHE STRING "")
set(LLVM_ENABLE_PER_TARGET_RUNTIME_DIR ON CACHE BOOL "")

# lld links the toolchain itself: identical code folding and section garbage
# collection (LLVM adds -ffunction-sections -fdata-sections on ELF). The flags
# name lld themselves: CMake links its compiler check before LLVM_USE_LINKER.
set(LLVM_USE_LINKER "lld" CACHE STRING "")
set(CMAKE_EXE_LINKER_FLAGS "-fuse-ld=lld -Wl,--icf=all -Wl,--gc-sections" CACHE STRING "")
set(CMAKE_SHARED_LINKER_FLAGS "-fuse-ld=lld -Wl,--icf=all" CACHE STRING "")
set(CMAKE_MODULE_LINKER_FLAGS "-fuse-ld=lld -Wl,--icf=all" CACHE STRING "")
# The toolchain's own programs run on the container's libstdc++ (Ubuntu
# 24.04's or Alpine 3.24's), which every CI image of that distribution has.

if(GF_CROSS_SYSROOT)
    # The other machine's toolchain, cross-compiled on the native builder.
    set(CMAKE_SYSTEM_NAME Linux CACHE STRING "")
    set(CMAKE_SYSTEM_PROCESSOR "${GF_ARCH}" CACHE STRING "")
    set(CMAKE_SYSROOT "${GF_CROSS_SYSROOT}" CACHE PATH "")
    set(CMAKE_C_COMPILER_TARGET "${_gf_triple}" CACHE STRING "")
    set(CMAKE_CXX_COMPILER_TARGET "${_gf_triple}" CACHE STRING "")
    set(CMAKE_ASM_COMPILER_TARGET "${_gf_triple}" CACHE STRING "")
    set(LLVM_NATIVE_TOOL_DIR "${GF_NATIVE_TOOLS}" CACHE PATH "")
    # The builder's own strip knows only its own machine's files.
    set(CMAKE_STRIP "${GF_NATIVE_TOOLS}/llvm-strip" CACHE FILEPATH "")
    set(LLVM_ENABLE_RUNTIMES "" CACHE STRING "")
else()
    # The native build: compiler-rt for both machines of this C
    # library; the other one goes into the other package (package.py).
    if(GF_ARCH STREQUAL "aarch64")
        set(_gf_other "x86_64-${_gf_vendor_os}")
    else()
        set(_gf_other "aarch64-${_gf_vendor_os}")
    endif()
    set(LLVM_ENABLE_RUNTIMES "compiler-rt" CACHE STRING "")
    set(LLVM_BUILTIN_TARGETS "${_gf_triple};${_gf_other}" CACHE STRING "")
    set(LLVM_RUNTIME_TARGETS "${_gf_triple};${_gf_other}" CACHE STRING "")
    if(GF_OTHER_SYSROOT)
        set(BUILTINS_${_gf_other}_CMAKE_SYSROOT "${GF_OTHER_SYSROOT}" CACHE PATH "")
        set(RUNTIMES_${_gf_other}_CMAKE_SYSROOT "${GF_OTHER_SYSROOT}" CACHE PATH "")
    endif()
    foreach(_gf_t IN ITEMS ${_gf_triple} ${_gf_other})
        foreach(_gf_v SANITIZERS_TO_BUILD BUILD_LIBFUZZER BUILD_PROFILE BUILD_XRAY BUILD_ORC BUILD_MEMPROF
                      BUILD_CTX_PROFILE BUILD_GWP_ASAN INCLUDE_TESTS)
            set(RUNTIMES_${_gf_t}_COMPILER_RT_${_gf_v} "${COMPILER_RT_${_gf_v}}" CACHE STRING "")
        endforeach()
    endforeach()
endif()

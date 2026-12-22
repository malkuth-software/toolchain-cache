# llvm-23.1.7-gf<N> for macos-arm64 (the M4): cmake -DGF_VENDOR=gf2 -C macos.cmake.
# Bootstrap compiler: Homebrew llvm@22 or any recent clang; SDK 15.x (owner
# rule, 2026-12-05); macOS 14 floor (owner Q10: the floors we have now).
set(GF_EXTRA_COMPONENTS "dsymutil;runtimes" CACHE STRING "")
include(${CMAKE_CURRENT_LIST_DIR}/common.cmake)

set(CMAKE_OSX_DEPLOYMENT_TARGET "14.0" CACHE STRING "")
set(CMAKE_OSX_ARCHITECTURES "arm64" CACHE STRING "")
set(LLVM_HOST_TRIPLE "arm64-apple-darwin" CACHE STRING "")
set(LLVM_DEFAULT_TARGET_TRIPLE "arm64-apple-darwin" CACHE STRING "")
set(LLVM_ENABLE_RUNTIMES "compiler-rt" CACHE STRING "")

# compiler-rt for macOS arm64 only: the source build's darwin directory was
# 170 MB with x86_64 slices and iOS/iOS-simulator variants (SIZE.md).
set(COMPILER_RT_ENABLE_IOS OFF CACHE BOOL "")
set(COMPILER_RT_ENABLE_WATCHOS OFF CACHE BOOL "")
set(COMPILER_RT_ENABLE_TVOS OFF CACHE BOOL "")
set(COMPILER_RT_ENABLE_XROS OFF CACHE BOOL "")
set(DARWIN_osx_ARCHS "arm64" CACHE STRING "")
set(DARWIN_osx_BUILTIN_ARCHS "arm64" CACHE STRING "")

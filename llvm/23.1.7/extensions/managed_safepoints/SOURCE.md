# managed_safepoints: the built-in ManagedThread safe-point pass

A copy of STXlib's `tools/managed_safepoints` (MIT, ours): `pass.cpp`,
`pass.hpp`, `plugin.cpp` and `llvm/CMakeLists.txt`, the files LLVM's build
needs. STXlib holds the master copy (its IR tests and the plugin form live
there); copy these four over when they change, which makes a new `gf<N>`
(the digest covers them, `recipe/patchset.py`).

`recipe/common.cmake` adds `llvm/` as an LLVM external project with
`LLVM_STXLIBMANAGEDSAFEPOINTS_LINK_INTO_TOOLS=ON`, so the pass is linked
into libLLVM as a static extension: clang, opt and lld's LTO backend run
it, and a unit turns it on with `-mllvm -managed-safepoints-enable`.

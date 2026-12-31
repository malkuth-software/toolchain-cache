# toolchain-cache

Prebuilt toolchain pieces for the GUI.Forms builds. Each release names its
upstream source, the patches applied, how it was built and tested, and the
SHA256 of every file; consumers verify the checksum before use.

## llvm/23.1.7: our LLVM, llvm-23.1.7-gf2

The patch series, the recipe and the packaging of our own LLVM 23.1.7 build:
one package of at most 350 MB per host (macOS arm64, Linux glibc and musl
x64/arm64, Windows x64/arm64), published as release `llvm-23.1.7-gf2` and
imported by CI by SHA-256. `llvm/23.1.7/TOOLCHAIN.md` says what is there,
who builds which package and how CI takes it.

# lld-23.1.7-gf1: the patched ld64.lld, one asset per host

The ld64.lld every macOS link runs: LLVM 23.1.7's lld with the five lld-macho
patches of `../series.toml` 0001 to 0005 (the unwind fix #225055, three chained-fixup
checks and coincident alt entries; template_harness `docs/patched-linker.md` says why).
Release `lld-23.1.7-gf1` of this repository holds one asset per host that links for macOS:

| asset | host | built by | command |
| --- | --- | --- | --- |
| `lld-23.1.7-gf1-macos-arm64.tar.xz` | an arm64 Mac | the integrator, on the M4 | `lld/build.sh macos-arm64` |
| `lld-23.1.7-gf1-linux-x64.tar.xz` | Linux x86_64, glibc 2.39 | the integrator, on the NUC, in a `ubuntu:24.04` container with the pinned LLVM 23.1.7 on PATH | `lld/build.sh linux-x64` |

The Linux asset is the linker of the NUC's macOS cross builds (owner ruling, 2026-12-23: the
NUC builds every macOS target, GitHub's Macs only run what it built). Each asset holds
`lld-23.1.7-gf1/bin/ld64.lld` and LLVM's licence. template_harness pins them in
`harness/toolchain.lock`: `[lld]` for macos-arm64, `[lld_host."<host>"]` for the others;
`harness/pinned_lld.py --host <host>` fetches and checks one and fails while its table holds
placeholders. Nothing falls back to a stock ld64.lld.

The recipe lives apart from `../recipe/` so it is not part of the llvm gf1 package's patch-set
digest. A new linker build is a new tag (gf2, ...); an asset is never replaced.

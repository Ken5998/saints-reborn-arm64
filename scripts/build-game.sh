#!/usr/bin/env bash
# Builds Saints Reborn for Linux (the saintsrow program and glyphgen) against
# the SDK that build-sdk.sh installed, for the target of the toolchain
# folder: linux-arm64 (natively on aarch64, or cross-compiled on x86-64) or
# linux-x86_64 (on x86-64).
#
#   scripts/build-game.sh SAINTS_REBORN SDK_INSTALL TOOLCHAIN GENERATED [BUILD]
#
# SAINTS_REBORN  Saints Reborn made by prepare.sh (patches/game applied)
# SDK_INSTALL    build-sdk.sh's install prefix (SDK/out/install/linux-<arch>)
# TOOLCHAIN      fetch-toolchain.sh's folder
# GENERATED      the code `rexglue codegen` made from the game
#                (SAINTS_REBORN/build/generated), or placeholder-codegen.py's
#                to check the build without the game
# BUILD          build folder (default SAINTS_REBORN/build/linux-<arch>)
#
# Parallel jobs: SR_JOBS, else one per logical CPU but at most one per 2 GB of
# memory, as Saints Reborn's own setup does (the recompiled files are huge).
# On x86-64 the game code is built for this machine's CPU level (SR_CPU_LEVEL
# overrides it: v3, v2 or sse41).
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
sr="$(cd "$1" && pwd)"
sdk="$(cd "$2" && pwd)"
tc="$(cd "$3" && pwd)"
export SR_ARM64_TOOLCHAIN="$tc" SR_TOOLCHAIN="$tc"
target="$(cat "$tc/target" 2>/dev/null || echo aarch64)"
if [ "$target" = x86_64 ]; then
    platform=linux-x86_64
    elf=3e00  # ELF machine 62 (0x3e): x86-64
    # The CPU level of the game code (Saints Reborn's auto probe cannot run
    # in this toolchain's cross mode): v3 when this CPU has all of AVX2, BMI,
    # FMA, F16C, LZCNT and MOVBE, else v2.
    level=v3
    flags="$(grep -m1 '^flags' /proc/cpuinfo)"
    for f in avx2 bmi1 bmi2 fma f16c abm movbe; do
        case " ${flags#*:} " in *" $f "*) ;; *) level=v2 ;; esac
    done
    extra=("-DSR_CPU_LEVEL=${SR_CPU_LEVEL:-$level}")
else
    platform=linux-arm64
    elf=b700  # ELF machine 183 (0xb7): AArch64
    extra=()
fi
generated="$(cd "$4" && pwd)"
build="${5:-$sr/build/$platform}"
llvm="$tc/llvm/bin"
export PATH="$tc/bin:$PATH"

if [ -n "${SR_JOBS:-}" ]; then
    jobs="$SR_JOBS"
else
    mem_gb=$(( $(sed -n 's/^MemTotal: *\([0-9]*\) kB/\1/p' /proc/meminfo) / 1048576 ))
    jobs=$(( mem_gb / 2 ))
    [ "$jobs" -le "$(nproc)" ] || jobs="$(nproc)"
    [ "$jobs" -ge 1 ] || jobs=1
fi
echo "Building with $jobs parallel jobs ($(nproc) CPU threads)"

# find_package(rexglue) looks only inside the sysroot and the SDK
# (CMAKE_FIND_ROOT_PATH); "/" makes it search the SDK's lib/cmake there.
cmake -S "$sr/project" -B "$build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
    "-DCMAKE_TOOLCHAIN_FILE=$repo/cmake/toolchains/$platform.cmake" \
    "-DCMAKE_C_COMPILER=$llvm/clang" "-DCMAKE_CXX_COMPILER=$llvm/clang++" \
    "-DCMAKE_FIND_ROOT_PATH=$sdk" -DCMAKE_PREFIX_PATH=/ \
    "-DSR_GENERATED_DIR=$generated" "${extra[@]}"
cmake --build "$build" --target saintsrow glyphgen --parallel "$jobs"

for f in "$build/saintsrow" "$build/glyphgen"; do
    [ "$(od -An -tx1 -j18 -N2 "$f" | tr -d ' \n')" = "$elf" ] || { echo "error: $f is not $target" >&2; exit 1; }
    echo "OK $f ($target)"
done

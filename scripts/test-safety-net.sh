#!/usr/bin/env bash
# Builds Saints Reborn's guest memory safety net for the toolchain's target
# with its test against the installed SDK, and runs it:
# tests/safety_net_test.cpp for AArch64 (natively on aarch64, under
# qemu-aarch64 elsewhere), tests/safety_net_test_x86_64.cpp for x86-64.
#
#   scripts/test-safety-net.sh SAINTS_REBORN SDK_INSTALL TOOLCHAIN
#
# SAINTS_REBORN  Saints Reborn with patches/game applied
# SDK_INSTALL    the SDK installed by build-sdk.sh (out/install/linux-<arch>)
# TOOLCHAIN      fetch-toolchain.sh's folder
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
sr="$(cd "$1" && pwd)"
sdk="$(cd "$2" && pwd)"
tc="$(cd "$3" && pwd)"
target="$(cat "$tc/target" 2>/dev/null || echo aarch64)"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT

linker=()
if [ -e "$tc/bin/ld.lld" ]; then
    linker=(--ld-path="$tc/bin/ld.lld")
fi
if [ "$target" = x86_64 ]; then
    "$tc/llvm/bin/clang++" --target=x86_64-linux-gnu --sysroot="$tc/sysroot" \
        --gcc-toolchain="$tc/sysroot/usr/lib/gcc-14" -march=x86-64-v3 \
        -std=c++23 -O2 -fuse-ld=lld "${linker[@]}" -L "$tc/libgcc" -static-libstdc++ \
        -I "$sr/project/src" -I "$sdk/include" \
        "$repo/tests/safety_net_test_x86_64.cpp" "$sr/project/src/guest_safety_net_x86_64.cpp" \
        -L "$sdk/lib" -lrexruntime -Wl,-rpath,"$sdk/lib" -pthread \
        -o "$out/safety_net_test"
    "$out/safety_net_test"
    exit
fi

"$tc/llvm/bin/clang++" --target=aarch64-linux-gnu --sysroot="$tc/sysroot" -march=armv8.2-a \
    -std=c++23 -O2 -fuse-ld=lld "${linker[@]}" -static-libstdc++ \
    -I "$sr/project/src" -I "$sdk/include" \
    "$repo/tests/safety_net_test.cpp" "$sr/project/src/guest_safety_net_posix.cpp" \
    -L "$sdk/lib" -lrexruntime -Wl,-rpath,"$sdk/lib" -pthread \
    -o "$out/safety_net_test"

if [ "$(uname -m)" = aarch64 ]; then
    "$out/safety_net_test"
else
    qemu="$(command -v qemu-aarch64 || command -v qemu-aarch64-static)"
    # qemu's default CPU has SVE, so this also checks that skipped vector
    # loads reach the SVE part of the signal frame (patches/sdk/0004).
    QEMU_LD_PREFIX="$tc/sysroot" "$qemu" "$out/safety_net_test"
fi

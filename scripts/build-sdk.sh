#!/usr/bin/env bash
# Builds and installs the patched ReXGlue SDK for Linux with the Vulkan
# backend: the runtime (librexruntime.so), the GPU plugin
# (librexgpu-xenos.so) and the rexglue recompiler, for the target of the
# toolchain folder: linux-arm64 (natively on aarch64, or cross-compiled on
# x86-64) or linux-x86_64 (on x86-64).
#
#   scripts/build-sdk.sh SDK TOOLCHAIN [INSTALL]
#
# SDK        a tree made by prepare.sh
# TOOLCHAIN  a folder made by fetch-toolchain.sh
# INSTALL    install prefix (default SDK/out/install/linux-arm64 or
#            SDK/out/install/linux-x86_64)
#
# For linux-arm64 on x86-64 the recompiler is run under qemu-aarch64 when it
# is installed.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
sdk="$(cd "$1" && pwd)"
tc="$(cd "$2" && pwd)"
export SR_ARM64_TOOLCHAIN="$tc" SR_TOOLCHAIN="$tc"
target="$(cat "$tc/target" 2>/dev/null || echo aarch64)"
jobs="${JOBS:-$(nproc)}"
llvm="$tc/llvm/bin"
export PATH="$tc/bin:$PATH"

if [ "$target" = x86_64 ]; then
    platform=linux-x86_64
    preset=linux-amd64
    # x86-64-v3 (AVX2, BMI2, FMA, MOVBE: Haswell, Zen and newer, the Steam
    # Deck and the ROG Ally included), as Saints Reborn builds its game code
    # for such CPUs; v2 on an older one. Built on the machine that plays.
    arch="-march=x86-64-v3"
    flags="$(grep -m1 '^flags' /proc/cpuinfo)"
    for f in avx2 bmi1 bmi2 fma f16c abm movbe; do
        case " ${flags#*:} " in *" $f "*) ;; *) arch="-march=x86-64-v2" ;; esac
    done
    elf=3e00  # ELF machine 62 (0x3e): x86-64
else
    platform=linux-arm64
    preset=linux-arm64
    # The preset builds for plain armv8-a; ARMv8.2 adds the LSE atomics and
    # RCpc loads its locks and the GPU emulation lean on (every handheld this is
    # for has them), tuned for the RP6's Cortex-A715 class cores.
    arch="-march=armv8.2-a+rcpc -mtune=cortex-a715"
    elf=b700  # ELF machine 183 (0xb7): AArch64
fi
install="${3:-$sdk/out/install/$platform}"
echo "Building the SDK for $platform ($arch)"

# rex/version.h carries the configure time, so every run of this script
# rewrote it and rebuilt what includes it (the SDK's tools, its debug overlay
# and the game's rex_app.cpp). CMake takes that time from SOURCE_DATE_EPOCH
# when set: the SDK commit's own time keeps it the same between runs.
SOURCE_DATE_EPOCH="$(git -C "$sdk" log -1 --format=%ct 2>/dev/null || echo 0)"
export SOURCE_DATE_EPOCH
cmake -S "$sdk" --preset "$preset" \
    "-DCMAKE_C_FLAGS=$arch" "-DCMAKE_CXX_FLAGS=$arch" \
    "-DCMAKE_TOOLCHAIN_FILE=$repo/cmake/toolchains/$platform.cmake" \
    "-DCMAKE_C_COMPILER=$llvm/clang" "-DCMAKE_CXX_COMPILER=$llvm/clang++" \
    "-DCMAKE_INSTALL_PREFIX=$install" \
    -DREXGLUE_USE_VULKAN=ON -DREXGLUE_ENABLE_TRACY=OFF -DSDL_HIDAPI_LIBUSB=OFF
cmake --build "$sdk/out/build/$preset" --config Release --target install --parallel "$jobs"

for f in "$install/bin/rexglue" "$install"/lib/librexruntime.so "$install"/lib/librexgpu-xenos.so; do
    if [ ! -e "$f" ]; then
        echo "error: $f was not built" >&2
        exit 1
    fi
    [ "$(od -An -tx1 -j18 -N2 "$f" | tr -d ' \n')" = "$elf" ] || { echo "error: $f is not $target" >&2; exit 1; }
    echo "OK $f ($target)"
done

run=()
case "$target-$(uname -m)" in
    aarch64-aarch64|aarch64-arm64|x86_64-x86_64) ;;
    *) if command -v qemu-aarch64-static >/dev/null; then
           run=(qemu-aarch64-static -L "$tc/sysroot")
       elif command -v qemu-aarch64 >/dev/null; then
           run=(qemu-aarch64 -L "$tc/sysroot")
       else
           echo "qemu-aarch64 not installed: not running the recompiler"
           exit 0
       fi ;;
esac
LD_LIBRARY_PATH="$install/lib" "${run[@]}" "$install/bin/rexglue" --version

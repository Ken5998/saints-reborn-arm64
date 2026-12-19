#!/usr/bin/env bash
# Adds the game build.sh made to the Steam library, as a non-Steam game that
# runs natively (no Proton), with artwork drawn from Saints Reborn's own logo
# and icon. build.sh runs it at the end; run it by hand after an earlier
# build, or again to redo the entry.
#
#   scripts/add-to-steam.sh [DIR]
#
# DIR  build.sh's folder (default ~/.local/share/SaintsReborn-arm64 on ARM64,
#      ~/.local/share/SaintsReborn on x86-64)
#
# With Decky Loader the entry goes in through Steam itself, at once; without
# it a running Steam is closed first (it writes its own copy of the library
# back when it closes) and started again afterwards.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
case "$(uname -m)" in
    x86_64|amd64) default="$HOME/.local/share/SaintsReborn" ;;
    *) default="$HOME/.local/share/SaintsReborn-arm64" ;;
esac
dir="$(cd "${1:-$default}" && pwd)"
tc="$dir/toolchain"
sr="$dir/SaintsReborn"
artwork="$dir/artwork"
[ -f "$sr/dist/saintsrow" ] || { echo "error: no game in $sr/dist: run build.sh first" >&2; exit 1; }

# The artwork: drawn by tools/steam_art.cpp, built with the port's toolchain
# for the machine the game is for.
run=()
if [ "$(cat "$tc/target" 2>/dev/null || echo aarch64)" = x86_64 ]; then
    cxx=("$tc/llvm/bin/clang++" --target=x86_64-linux-gnu "--sysroot=$tc/sysroot"
         "--gcc-toolchain=$tc/sysroot/usr/lib/gcc-14" -L "$tc/libgcc")
else
    cxx=("$tc/llvm/bin/clang++" --target=aarch64-linux-gnu "--sysroot=$tc/sysroot")
    case "$(uname -m)" in
        aarch64|arm64) ;;
        *) run=("$(command -v qemu-aarch64-static || command -v qemu-aarch64)" -L "$tc/sysroot") ;;
    esac
fi
tool="$sr/build/steam_art"
if [ ! -x "$tool" ] || [ "$repo/tools/steam_art.cpp" -nt "$tool" ] || [ "$tc/target" -nt "$tool" ]; then
    linker=()
    [ ! -e "$tc/bin/ld.lld" ] || linker=("--ld-path=$tc/bin/ld.lld")
    mkdir -p "$sr/build"
    "${cxx[@]}" -std=c++17 -O2 -fuse-ld=lld "${linker[@]}" -static-libstdc++ -w \
        -I "$dir/rexglue-sdk/thirdparty/stb" "$repo/tools/steam_art.cpp" \
        -Wl,-Bstatic -lz -Wl,-Bdynamic -o "$tool"
fi
mkdir -p "$artwork"
"${run[@]}" "$tool" "$sr/core/SaintsRebornLogo/logo.png" "$sr/project/res/SaintsReborn.ico" "$artwork"

python3 "$repo/scripts/add-to-steam.py" "$sr/dist" "$artwork"

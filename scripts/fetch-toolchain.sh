#!/usr/bin/env bash
# Downloads the pinned toolchain for one target into DEST, all checked
# against toolchain.json, and writes the target to DEST/target:
#
#   aarch64  LLVM 20.1.8 for this machine (aarch64 or x86-64), the Ubuntu
#            24.04 arm64 sysroot that pinyon-shift-arm64 publishes and, on
#            aarch64, CMake and Ninja (ArmadaOS has neither; x86-64 build
#            machines use their own). Read by cmake/toolchains/linux-arm64.cmake.
#   x86_64   LLVM 20.1.8 for x86-64, the Steam Runtime 3 "sniper" SDK sysroot
#            (glibc 2.31, GCC 14's libstdc++: what Pinyon Shift's own Linux
#            build uses, so the game runs on SteamOS and any current
#            distribution), CMake and Ninja (SteamOS has neither). Read by
#            cmake/toolchains/linux-x86_64.cmake. Built on an x86-64 machine.
#
#   scripts/fetch-toolchain.sh DEST [TARGET]
#
# TARGET defaults to SR_TARGET, else this machine's own architecture. DEST/bin
# goes first in PATH. Needs only curl, tar, xz and python3, so it also runs on
# ArmadaOS and SteamOS.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
dest="$(mkdir -p "$1" && cd "$1" && pwd)"
arch="$(uname -m)"
case "$arch" in
    aarch64|arm64) arch=aarch64 ;;
    x86_64|amd64) arch=x86_64 ;;
    *) echo "error: unsupported machine $arch" >&2; exit 1 ;;
esac
target="${2:-${SR_TARGET:-$arch}}"
case "$target" in
    aarch64|arm64) target=aarch64 ;;
    x86_64|amd64|x64) target=x86_64 ;;
    *) echo "error: unknown target $target (aarch64 or x86_64)" >&2; exit 2 ;;
esac
if [ "$target" = x86_64 ] && [ "$arch" != x86_64 ]; then
    echo "error: the x86_64 build runs on an x86-64 machine" >&2
    exit 1
fi

field() {  # field KEY... : a value from toolchain.json
    python3 -c 'import json, sys
v = json.load(open(sys.argv[1]))
for k in sys.argv[2:]: v = v[k]
print(v)' "$repo/toolchain.json" "$@"
}

# One target per folder. Folders from before DEST/target existed are told by
# their sysroot.
had=""
if [ -f "$dest/target" ]; then
    had="$(cat "$dest/target")"
elif [ -f "$dest/sysroot/.sha256" ]; then
    case "$(cat "$dest/sysroot/.sha256")" in
        "$(field sysroot sha256)") had=aarch64 ;;
        "$(field sysroot_x86_64 sha256)") had=x86_64 ;;
    esac
fi
if [ -n "$had" ] && [ "$had" != "$target" ]; then
    echo "error: $dest holds the $had toolchain; use another folder for $target" >&2
    exit 1
fi

fetch() {  # fetch URL SHA256 FOLDER [TAR OPTIONS...]: unpack once into DEST/FOLDER
    local url="$1" sha="$2" folder="$3"
    shift 3
    if [ -f "$dest/$folder/.sha256" ] && [ "$(cat "$dest/$folder/.sha256")" = "$sha" ]; then
        return
    fi
    local archive="$dest/${url##*/}"
    echo "Downloading ${url##*/}"
    curl -fsSL --retry 4 -o "$archive" "$url"
    if [ "$(sha256sum "$archive" | cut -d' ' -f1 | tr a-f A-F)" != "$sha" ]; then
        echo "error: ${url##*/} does not match toolchain.json" >&2
        exit 1
    fi
    rm -rf "${dest:?}/$folder.tmp"
    mkdir -p "$dest/$folder.tmp"
    case "$archive" in
        *.zip) python3 -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' \
                   "$archive" "$dest/$folder.tmp" ;;
        *) if [ "${1:-}" = --relative-links ]; then
               extract_relative "$archive" "$dest/$folder.tmp"
           else
               tar -xf "$archive" -C "$dest/$folder.tmp" "$@"
           fi ;;
    esac
    rm -f "$archive"
    echo "$sha" > "$dest/$folder.tmp/.sha256"
    rm -rf "${dest:?}/$folder"
    mv "$dest/$folder.tmp" "$dest/$folder"
}

extract_relative() {  # extract_relative ARCHIVE FOLDER: unpack with absolute links made relative
    # A root file system's absolute links point at the build machine's / until
    # they point inside FOLDER instead, rewritten before they reach the disk.
    python3 -I - "$1" "$2" <<'PYTHON'
import os, sys, tarfile
archive, folder = sys.argv[1:3]
trusted = {"filter": "fully_trusted"} if hasattr(tarfile, "fully_trusted_filter") else {}
with tarfile.open(archive) as tar:
    for member in tar:
        if member.issym() and member.linkname.startswith("/"):
            parent = os.path.dirname(os.path.normpath(member.name))
            member.linkname = os.path.relpath(member.linkname, "/" + parent)
        tar.extract(member, folder, **trusted)
PYTHON
}

wrap() {  # wrap PROGRAM LIBS: DEST/bin/<name> runs PROGRAM with LIBS added to the library path
    local tool="$1" libs="$2"
    rm -f "$dest/bin/${tool##*/}"
    cat > "$dest/bin/${tool##*/}" <<WRAPPER
#!/bin/sh
LD_LIBRARY_PATH="$libs\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}" exec "$dest/$tool" "\$@"
WRAPPER
    chmod +x "$dest/bin/${tool##*/}"
}

host_tools() {  # CMake and Ninja for this machine, in DEST/bin
    fetch "$(field cmake "$arch" url)" "$(field cmake "$arch" sha256)" cmake --strip-components=1
    fetch "$(field ninja "$arch" url)" "$(field ninja "$arch" sha256)" ninja
    chmod +x "$dest/ninja/ninja"
    for tool in cmake ctest cpack; do ln -sfn "../cmake/bin/$tool" "$dest/bin/$tool"; done
    ln -sfn ../ninja/ninja "$dest/bin/ninja"
}

mkdir -p "$dest/bin"
fetch "$(field llvm "$arch" url)" "$(field llvm "$arch" sha256)" llvm --strip-components=1

if [ "$target" = aarch64 ]; then
    fetch "$(field sysroot url)" "$(field sysroot sha256)" sysroot
    # Clang finds GCC's C++ headers through the sysroot's lib -> usr/lib link, as
    # sysroot/lib/gcc/aarch64-linux-gnu/14/../../../../include/c++/14. Ninja
    # shortens that to sysroot/include/c++/14, which did not exist, so it took
    # every file as changed and each build recompiled the whole game. This link
    # makes that path real.
    [ -e "$dest/sysroot/include" ] || ln -sfn usr/include "$dest/sysroot/include"
    [ "$arch" != aarch64 ] || host_tools

    # The LLVM release's ld.lld needs libxml2.so.2, which current distributions
    # (Fedora 44 included) no longer ship, and the sysroot's own pkgconf and
    # wayland-scanner (aarch64 programs the build runs on aarch64) need
    # libpkgconf, libexpat and libxml2. On aarch64 the sysroot has them all:
    # bin/ld.lld, bin/pkgconf and bin/wayland-scanner run those programs with only
    # these few libraries added, never the sysroot's glibc.
    if [ "$arch" = aarch64 ]; then
        libs="$dest/ld-libs"
        mkdir -p "$libs"
        for lib in libxml2.so.2 libicuuc.so.74 libicudata.so.74 liblzma.so.5 libexpat.so.1 libpkgconf.so.3; do
            ln -sfn "../sysroot/usr/lib/aarch64-linux-gnu/$lib" "$libs/$lib"
        done
        for tool in llvm/bin/ld.lld sysroot/usr/bin/pkgconf sysroot/usr/bin/wayland-scanner; do
            wrap "$tool" "$libs"
        done
        "$dest/bin/pkgconf" --version
        "$dest/bin/wayland-scanner" --version
    else
        ln -sfn ../llvm/bin/ld.lld "$dest/bin/ld.lld"
    fi
else
    # The sniper SDK sysroot: a whole Debian 11 root file system.
    fetch "$(field sysroot_x86_64 url)" "$(field sysroot_x86_64 sha256)" sysroot --relative-links
    [ -e "$dest/sysroot/include" ] || ln -sfn usr/include "$dest/sysroot/include"
    # The sysroot has libgcc_s.so (a linker script) and libgcc_eh.a only
    # beside GCC 10, not beside the GCC 14 the build takes its C++ library
    # from; the link finds them here.
    mkdir -p "$dest/libgcc"
    for lib in libgcc_s.so libgcc_eh.a; do
        cp -f "$dest/sysroot/usr/lib/gcc/x86_64-linux-gnu/10/$lib" "$dest/libgcc/$lib"
    done
    host_tools

    # The LLVM release's ld.lld and the sysroot's wayland-scanner need
    # libxml2.so.2, which SteamOS, Arch and other current distributions no
    # longer have (libxml2 2.14 renamed it): they run with the sysroot's, and
    # the ICU it needs, and nothing else from it.
    libs="$dest/host-libs"
    rm -rf "$libs"
    mkdir -p "$libs"
    for lib in "$dest"/sysroot/usr/lib/x86_64-linux-gnu/lib{xml2.so.2,icuuc.so.*,icudata.so.*}; do
        [ -e "$lib" ] || continue
        ln -sfn "$lib" "$libs/${lib##*/}"
    done
    for tool in llvm/bin/ld.lld sysroot/usr/bin/wayland-scanner; do
        wrap "$tool" "$libs"
    done
    "$dest/bin/wayland-scanner" --version
    "$dest/bin/cmake" --version | head -n1
    echo "ninja $("$dest/bin/ninja" --version)"
fi
"$dest/bin/ld.lld" --version
echo "$target" > "$dest/target"
echo "Toolchain for $target ready in $dest"

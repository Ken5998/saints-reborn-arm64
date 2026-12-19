# Builds the ReXGlue SDK and Saints Reborn for x86-64 Linux (SteamOS on the
# ROG Ally or the Steam Deck, or any current distribution) with LLVM 20.1.8,
# against the Steam Runtime 3 "sniper" SDK sysroot, as Pinyon Shift's own
# Linux build does. The binaries need glibc 2.31 at most; GCC 14's libstdc++
# is linked statically and libgcc_s.so.1 is on every glibc system. Nothing
# from the build machine's own libraries is used, so it builds the same on
# SteamOS, which has no compilers or development files of its own.
#
# SR_TOOLCHAIN (cache or environment) holds, as fetch-toolchain.sh x86_64
# sets it up:
#   llvm/       LLVM 20.1.8 for x86-64
#   sysroot/    the sniper SDK sysroot, absolute links made relative
#   libgcc/     libgcc_s.so (a linker script) and libgcc_eh.a, which the
#               sysroot ships only beside GCC 10, not beside GCC 14
#   bin/        ld.lld and wayland-scanner with the libxml2.so.2 current
#               distributions lack, CMake and Ninja
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR x86_64)

if(NOT SR_TOOLCHAIN)
  set(SR_TOOLCHAIN "$ENV{SR_TOOLCHAIN}")
endif()
if(NOT EXISTS "${SR_TOOLCHAIN}/llvm/bin/clang" OR NOT EXISTS "${SR_TOOLCHAIN}/libgcc")
  message(FATAL_ERROR "SR_TOOLCHAIN must hold the x86_64 toolchain (scripts/fetch-toolchain.sh DEST x86_64)")
endif()
set(SR_TOOLCHAIN "${SR_TOOLCHAIN}" CACHE PATH "LLVM and the sniper sysroot for linux-x86_64")
# try_compile projects see the variable too.
list(APPEND CMAKE_TRY_COMPILE_PLATFORM_VARIABLES SR_TOOLCHAIN)

set(_sr_llvm "${SR_TOOLCHAIN}/llvm/bin")
set(CMAKE_SYSROOT "${SR_TOOLCHAIN}/sysroot")
set(CMAKE_C_COMPILER "${_sr_llvm}/clang")
set(CMAKE_CXX_COMPILER "${_sr_llvm}/clang++")
set(CMAKE_ASM_COMPILER "${_sr_llvm}/clang")
set(CMAKE_AR "${_sr_llvm}/llvm-ar" CACHE FILEPATH "")
set(CMAKE_RANLIB "${_sr_llvm}/llvm-ranlib" CACHE FILEPATH "")
foreach(_lang C CXX ASM)
  set(CMAKE_${_lang}_COMPILER_TARGET x86_64-linux-gnu)
  # Passed as --gcc-toolchain: clang takes GCC 14's headers and libstdc++
  # (C++23) from here instead of GCC 10's in the sysroot's /usr/lib/gcc.
  set(CMAKE_${_lang}_COMPILER_EXTERNAL_TOOLCHAIN "${CMAKE_SYSROOT}/usr/lib/gcc-14")
endforeach()

set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)

# pkg-config reads only the sysroot's .pc files. SteamOS has no pkg-config of
# its own; the sysroot's runs on any system with GLib.
set(ENV{PKG_CONFIG_SYSROOT_DIR} "${CMAKE_SYSROOT}")
set(ENV{PKG_CONFIG_LIBDIR}
    "${CMAKE_SYSROOT}/usr/lib/x86_64-linux-gnu/pkgconfig:${CMAKE_SYSROOT}/usr/share/pkgconfig")
set(ENV{PKG_CONFIG_PATH} "")
if(NOT PKG_CONFIG_EXECUTABLE)
  find_program(_sr_host_pkg_config NAMES pkg-config pkgconf NO_CMAKE_FIND_ROOT_PATH)
  if(NOT _sr_host_pkg_config)
    set(PKG_CONFIG_EXECUTABLE "${CMAKE_SYSROOT}/usr/bin/pkg-config" CACHE FILEPATH "")
  endif()
endif()
# SDL's Wayland backend generates its protocol code at build time.
if(NOT WAYLAND_SCANNER AND EXISTS "${SR_TOOLCHAIN}/bin/wayland-scanner")
  set(WAYLAND_SCANNER "${SR_TOOLCHAIN}/bin/wayland-scanner" CACHE FILEPATH "")
endif()

# libstdc++ is linked statically, so the GCC 14 library is never needed on
# the machine that plays.
set(_sr_link "-fuse-ld=lld \"-L${SR_TOOLCHAIN}/libgcc\" -static-libstdc++")
if(EXISTS "${SR_TOOLCHAIN}/bin/ld.lld")
  string(APPEND _sr_link " \"--ld-path=${SR_TOOLCHAIN}/bin/ld.lld\"")
endif()
set(CMAKE_EXE_LINKER_FLAGS_INIT "${_sr_link}")
set(CMAKE_SHARED_LINKER_FLAGS_INIT "${_sr_link}")
set(CMAKE_MODULE_LINKER_FLAGS_INIT "${_sr_link}")

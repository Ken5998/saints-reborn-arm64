# saints-reborn-arm64

Work towards running [Saints Reborn](https://github.com/whompay/SaintsReborn)
(Saints Row for Xbox 360, recompiled with the
[ReXGlue SDK](https://github.com/rexglue/rexglue-sdk)) natively on Linux
handhelds: ARM64 ones such as the Retroid Pocket 6 with ArmadaOS, the way
[pinyon-shift-arm64](https://github.com/Ken5998/pinyon-shift-arm64) does for
Pinyon Shift, and x86-64 ones such as the ROG Ally or the Steam Deck with
SteamOS, without Proton.

**Status:** Saints Reborn builds for linux-arm64 and linux-x86_64: the ReXGlue
SDK with Saints Reborn's patch and the Vulkan backend, and the game itself.
CI checks linux-arm64 natively on ARM64 and cross-compiled on x86-64, and
linux-x86_64 with the same toolchain SteamOS gets. Built from a disc on the
Retroid Pocket 6, it plays at 30 fps, the game's own cap (see
[Performance](#performance)), and the build adds it to Steam with its
artwork. A [launcher](#with-the-launcher) builds and updates it from a window.
On x86-64 (SteamOS on the [ROG Ally or the Steam Deck](#on-the-rog-ally-or-the-steam-deck))
the same build is new and not yet tried with a disc.
Next come the Vulkan versions of the fixes Saints Reborn made only for D3D12
([docs/FEASIBILITY.md](docs/FEASIBILITY.md)).

This repository is an overlay: patches, scripts and CI only. It never
contains the game, files extracted from your disc, or the code and binaries
generated from them, and none may be published here.

## Not in the Linux builds

- **Online co-op and online play over Epic.** Saints Reborn ships them as a
  Windows-only online pack; this port leaves them out.
- **Zombies and the native mods** (Whompay's Trainer, the native example):
  they are Windows DLLs.
- **Code hooks in Lua mods** (`wml.hook`). They are MinHook detours, which
  only exist for Windows on x86; on Linux the mod log says hooks are not
  supported yet.
  First Person (the V key), SixtyFPS and Living Stilwater need them. Lua
  mods that read and write game memory or patch game files work.
- **World Studio**, the Windows editor.
- **Your own songs in the phone's MP3 player.** Saints Reborn plays them
  through Windows MCI; here the phone keeps the game's own tracks.

## What is here

| Path | What it does |
| --- | --- |
| `upstream.json` | The Saints Reborn commit and the SDK commit it pins, last verified here. |
| `toolchain.json` | LLVM 20.1.8, CMake, Ninja, the ARM64 sysroot from pinyon-shift-arm64 and the Steam Runtime 3 (sniper) SDK sysroot for x86-64, with their checksums. |
| `cmake/toolchains/linux-arm64.cmake` | Builds for aarch64 Linux against the ARM64 sysroot, natively or from x86-64. |
| `cmake/toolchains/linux-x86_64.cmake` | Builds for x86-64 Linux against the sniper sysroot (glibc 2.31, GCC 14's libstdc++), as Pinyon Shift's own Linux build does: runs on SteamOS and any current distribution. |
| `patches/sdk/` | What Linux needs on top of Saints Reborn's `patches/rexglue-sdk.patch`. |
| `patches/game/` | Saints Reborn for Linux: the build, the Windows-only parts, and guest memory safety nets for AArch64 and x86-64. |
| `launcher/` | The launcher window (Rust, egui): runs `scripts/build.sh` from a fresh copy of this repository, then plays the game or adds it to Steam. |
| `scripts/build.sh ISO\|- [DIR]` | Everything below, from your disc to a game folder ready to play (`-` reuses the game files already extracted). |
| `scripts/fetch-toolchain.sh DEST [TARGET]` | Downloads and checks the toolchain for `aarch64` or `x86_64` (default: this machine's). |
| `scripts/prepare.sh WORKDIR [REF]` | Checks out Saints Reborn and its SDK commit and applies all the patches; files that come out the same keep their times (`scripts/keep-times.py`), so rebuilds stay small. |
| `scripts/build-sdk.sh SDK TOOLCHAIN` | Builds and installs the SDK with Vulkan for the toolchain's target. |
| `scripts/build-game.sh SR SDK TOOLCHAIN GENERATED` | Builds the game from the recompiled code. |
| `scripts/add-to-steam.sh [DIR]` | Adds the built game to Steam with its artwork (`tools/steam_art.cpp` draws it, `scripts/add-to-steam.py` writes the entry). |
| `scripts/placeholder-codegen.py SR SDK OUT` | Stand-in recompiled code, so CI can build the game without it (the result does not run). |
| `scripts/test-safety-net.sh SR SDK TOOLCHAIN` | Checks the safety net of the toolchain's target with fake guest memory, natively or under qemu. |
| `scripts/package-launcher.sh [OUT]` | Builds the launcher and packs it for a release. |
| `.github/workflows/ci.yml` | All of it without game files: linux-arm64 natively on an ARM64 runner in Fedora 44 (the base of ArmadaOS) and cross-compiled on x86-64, linux-x86_64 with the pinned toolchain; the launcher for both, with its window opened on a virtual screen. |
| `.github/workflows/release.yml` | Publishes the launcher for ARM64 and x86-64 Linux as a release. |

## Building the game

You need your own Saints Row disc image (Xbox 360), and the handheld needs
`git`, `python3`, `curl`, `tar` and `xz`, as ArmadaOS and SteamOS have. The
build takes
about 40 GB of space and can take an hour or more, so keep the handheld on
its charger.

### With the launcher

![The launcher with a disc image found in Downloads](docs/launcher-setup.png)

1. In Desktop Mode, download `SaintsReborn-Launcher-linux-arm64.tar.gz` from
   [Releases](https://github.com/Ken5998/saints-reborn-arm64/releases/latest)
   and unpack it.
2. Start `SaintsReborn/saintsreborn-launcher`. It looks for disc images in
   your home folder, Downloads, ROM folders and SD cards; **Browse...** picks
   another one.
3. Press **Build**. It fetches this repository's scripts and patches and runs
   `scripts/build.sh` (below); **Details** shows its output. When it is done,
   **Saints Reborn** is in the Steam library.

![The launcher building the game](docs/launcher-building.png)

Later, **Update** gets the latest fixes and rebuilds only what they change;
the disc is not read again. **Cancel** or closing the window stops a build,
and the next one goes on from there. The launcher's log is
`~/.local/share/SaintsReborn-arm64/launcher.log`.

### From a terminal

In Desktop Mode:

```bash
git clone https://github.com/Ken5998/saints-reborn-arm64
saints-reborn-arm64/scripts/build.sh "/path/to/Saints Row.iso"
```

It downloads the toolchain, builds the SDK, extracts the game from the disc,
recompiles it and builds it; run it again to resume, finished steps are
skipped. The game ends up in
`~/.local/share/SaintsReborn-arm64/SaintsReborn/dist`, the same folder the
launcher uses, so either one can update a game the other built.

To update, pull this repository and run the same command again: only what
the new patches change is recompiled, which takes minutes rather than hours.

At the end it adds **Saints Reborn** to the Steam library as a non-Steam game
(native, no Proton) with its artwork, drawn from Saints Reborn's own logo and
icon. With [Decky Loader](https://decky.xyz) installed the entry goes in
through Steam itself and shows up at once; without it Steam is closed for a
moment and started again, since it would otherwise overwrite the new entry.
When the entry is already there it is updated in place, launch options and
artwork you set included. For a game built before this existed:

```bash
git -C saints-reborn-arm64 pull
saints-reborn-arm64/scripts/add-to-steam.sh
```

Start the game from Steam: on ArmadaOS the handheld's controls reach a game
only when Steam launches it. For the GPU driver, Armada Control > Compatibility > Advanced > Drivers >
Turnip **Devel** is the one that gave Pinyon Shift its best performance.

To build the ARM64 game on an x86-64 PC instead, run `build.sh` with
`SR_TARGET=aarch64` and `qemu-user` installed (CMake, Ninja and
`wayland-scanner` too), then copy the `dist` folder to the handheld.

### On the ROG Ally or the Steam Deck

On SteamOS (or any x86-64 Linux) the same launcher and scripts build the
x86-64 game natively, no Proton: download
`SaintsReborn-Launcher-linux-x86_64.tar.gz` from
[Releases](https://github.com/Ken5998/saints-reborn-arm64/releases/latest)
in Desktop Mode, or from a terminal (also over SSH, even with the handheld in
Game Mode):

```bash
git clone https://github.com/Ken5998/saints-reborn-arm64
saints-reborn-arm64/scripts/build.sh ~/Downloads/"Saints Row.iso"
```

SteamOS has no compilers, so the build downloads its own: LLVM, the
[Steam Runtime](https://gitlab.steamos.cloud/steamrt/steam-runtime-tools)'s
sniper SDK as the system to build against (the game then needs only glibc
2.31 and runs on any SteamOS), CMake and Ninja. Nothing is installed on the
system. The game is built for the CPU it runs on (x86-64-v3, with AVX2, on
the Ally's Z1 and the Deck's APU) and ends up in
`~/.local/share/SaintsReborn/SaintsReborn/dist`, the launcher's folder there.
**OPTIONS > DISPLAY > GPU Tweaks** starts **Off** on x86-64: those three
changes were measured only on the RP6's Adreno.

## Performance

Saints Row runs at up to **30 fps**, as on the Xbox 360: the game holds
itself there. Saints Reborn's SixtyFPS mod lifts that to 60, but it needs Lua
code hooks, which this port does not have yet.

On the Retroid Pocket 6 it played at 20-30 fps at 1280 x 720. ARM64
handhelds, whose GPU is part of the SoC, now start with lighter defaults:

- **OPTIONS > DISPLAY > Resolution (restart)**: 1280 x 720, the game's own
  resolution. 2x and 3x cost far too much here (about 10 fps at 2x), and a
  change applies the next time the game starts.
- **Shadows**: Low (shadow maps only, without the stencil shadows the CPU
  builds). **Off** gives the most frame rate; it applies at once.
- The GPU work is sent once per frame, and Turnip runs without shader
  preambles (`IR3_SHADER_DEBUG=nopreamble`, as Pinyon Shift's Android build
  sets on the same GPUs). Launch options in Steam can override that, e.g.
  `IR3_SHADER_DEBUG= %command%`.
- **OPTIONS > DISPLAY > GPU Tweaks (restart)**: On by default. Three changes
  from [shiftglue-sdk](https://github.com/arcanite24/shiftglue-sdk), Pinyon
  Shift's SDK, that took GPU time off it on the same GPU (Adreno 740) with
  the same image: vertex data is read through one texel buffer instead of a
  choice among four storage buffers, vertex shaders multiply as plain IEEE
  floats, and quad lists are drawn as triangle lists. If geometry goes
  missing or flickers, turn it **Off**.
- The FPS Counter and other overlays no longer make the window redraw
  between the game's frames: each redraw ran the upscaling again on the same
  frame.

Also pick Turnip **Devel** in Armada Control (see above).

### Upscaling

The frame is drawn at the resolution above, then stretched to the screen.
**OPTIONS > DISPLAY > Upscaling (restart)** picks how:

- **Bilinear**: the original, a little soft when stretched (the default at
  1280 x 720).
- **FSR 1**: AMD FidelityFX Super Resolution 1, an edge-preserving upscale
  and sharpening. Sharper on a 1080p screen for a small GPU cost.
- **CAS**: sharpening only (Contrast Adaptive Sharpening).

**Resolution > 960 x 540 (restart)** (experimental) draws 44 % fewer pixels
than 1280 x 720 and starts with FSR 1, for when the GPU holds the frame rate.
If its menus or HUD look wrong, go back to 1280 x 720.

To measure, create an empty file named `perf_log` in the game folder
(`~/.local/share/SaintsReborn-arm64/SaintsReborn/dist`, or
`~/.local/share/SaintsReborn/SaintsReborn/dist` on x86-64), play for a couple of
minutes and look at `saintsrow_sdk.log` there: every 2 seconds a `PERF` line
gives the frame rate and frame times, the CPU use of the busiest threads and
the GPU clock against its highest, which tells whether the CPU or the GPU
holds the frame rate. Delete `perf_log` afterwards.

## If MangoHud or the Steam overlay flickers

On the Retroid Pocket 6, MangoHud, the Steam overlay and the Quick Access
menu can flicker and break into blocks while the game itself looks fine (with
Force Composite on, the whole screen does). The kernel lets gamescope
interrupt the game's GPU work to draw them (GPU preemption), and on this
Adreno 740 the interruption corrupts what gamescope draws. Turning preemption
off fixes it without costing frame rate. The launcher shows whether it is on
and turns it off with **Turn it off** (it asks for your password, the one
`sudo` takes), then restart. Or, in Desktop Mode, open Konsole and run:

```bash
sudo rpm-ostree kargs --append=msm.enable_preemption=0
```

then restart. `sudo cat /sys/module/msm/parameters/enable_preemption` shows
`0` afterwards. To undo it, run
`sudo rpm-ostree kargs --delete=msm.enable_preemption=0` and restart.
`TU_DEBUG=noubwc %command%` in the launch options hides the flicker too, but
slows the game down.

## License

Apache License 2.0, like Saints Reborn. See [NOTICE](NOTICE) for the credits.

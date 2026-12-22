# SDL2 2.32.10 for OpenHarmony / HarmonyOS

This directory is a copy of the OHOS SDL2 2.32.10 port recipe from
[OpenHarmonyPCDeveloper/build_in_harmonyos](https://gitcode.com/OpenHarmonyPCDeveloper/build_in_harmonyos),
`archives/s/sdl2/2.32.10`.

It adds:

- `nativewindow` video driver: ArkUI XComponent surface → OH_NativeWindow →
  EGL/GLES2. The selected surface is supplied with
  `SDL_VIDEODRIVER=nativewindow` and the
  `SDL_NATIVEWINDOW_SURFACE_ID` / `SDL_NATIVEWINDOW_WIDTH` /
  `SDL_NATIVEWINDOW_HEIGHT` hints.
- `ohaudio` audio driver.
- Capability-gated build checks for the OHOS providers.

The upstream source is SDL2 `release-2.32.10` from
`https://github.com/libsdl-org/SDL/releases/download/release-2.32.10/SDL2-2.32.10.tar.gz`
(sha256 `5f5993c530f084535c65a6879e9b26ad441169b3e25d789d83287040a9ca5165`).
`conandata.yml` in this directory contains the patch list and per-patch base
paths.

## Build on the Windows OHOS builder

1. Apply the patches to a fresh SDL2 2.32.10 tree:

   ```bash
   tools/apply_sdl2_ohos_patches.sh /path/to/SDL2-2.32.10
   ```

2. Copy the patched tree to
   `C:\Users\zwq90\wpr\sdl2-2.32.10-ohos-src` on the Windows builder and run:

   ```powershell
   .\tools\build_sdl2_ohos.ps1
   ```

   The script uses the DevEco SDK's `ohos.toolchain.cmake`, CMake and Ninja.
   It builds only `libSDL2.so` (shared, unversioned), with
   `SDL_OHAUDIO=ON`, `SDL_NATIVEWINDOW=ON`, `SDL_OPENGLES=ON`,
   `SDL_OPENGL=OFF`, `SDL_VULKAN=OFF`, and the non-OHOS audio/video backends
   disabled. The resulting `libSDL2.so` is installed to
   `C:\Users\zwq90\wpr\sdl2-ohos-prefix` by a manual `cmake --install` step
   (used by the FNA native build).

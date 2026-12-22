# FNA native libraries for OpenHarmony / HarmonyOS

This directory holds the top-level CMake project used to build FNA's native
libraries against the OHOS SDL2 port.

Sources (not duplicated here):

- `FNA3D`, `FAudio`, `Theorafile`: from
  [8212369/WPRNativeBuild](https://github.com/8212369/WPRNativeBuild) `Source/`
  submodules. The WPR FNA fork uses the same native stack on Android.
- Managed `FNA.dll`: from the WPR FNA submodule
  (`8212369/fna`), `netstandard2.0` target.
- `FnaProbe.dll`: `WPR-harmonyos/src/FnaProbe` (netstandard2.0).

The rawfile zip with the Mono 6.12 `4.5` BCL + Facades, `FNA.dll` and
`FnaProbe.dll` is built by `tools/build_fna_runtime_zip.sh`.

The CMake file in this directory builds:

- `libFNA3D.so` (FNA3D 0.22.09, OpenGL + Vulkan compiled; the managed FNA is
  forced to the OpenGL/ES3 driver on HarmonyOS)
- `libFAudio.so` (FAudio 0.22.09 with `USE_CUBEB_FOR_AUDIO=OFF`, i.e. the
  SDL2 audio backend, so it uses the SDL2 OHAudio driver)
- `libtheorafile.so`

with the OHOS toolchain and links against the OHOS SDL2 build.

## Build on the Windows OHOS builder

1. Create `C:\Users\zwq90\wpr\fna-native-ohos-src` containing:

   ```
   CMakeLists.txt            (copy from this directory)
   FNA3D/                    (from WPRNativeBuild/Source/FNA3D, with nested
                              MojoShader and Vulkan-Headers submodules)
   FAudio/                   (from WPRNativeBuild/Source/FAudio)
   Theorafile/               (from WPRNativeBuild/Source/Theorafile)
   ```

2. Ensure `C:\Users\zwq90\wpr\sdl2-ohos-prefix` contains the installed
   `lib/libSDL2.so` and `include/SDL2/` from `patches/sdl2-ohos`.

3. Run:

   ```powershell
   .\tools\build_fna_native_ohos.ps1
   ```

4. Copy the resulting `libFNA3D.so`, `libFAudio.so`, `libtheorafile.so` (use
   the real versioned `.so` files, not the symlinks) to
   `hap/entry/libs/arm64-v8a/` and add `libSDL2.so` as well.

The HAP's root `tools/build_hap.ps1` restores these prebuilt libraries after
hvigor's `DoNativeStrip`, alongside the Mono runtime and AOT mscorlib image.

# WPR.Core on .NET Framework 4.7.2

This directory contains the patches used to build upstream WPR's Core projects as
`net472` assemblies for the Mono 6.12 AOT+interpreter runtime used by the
HarmonyOS port.

## Patches

- `wpr-core-net472.patch` — retargets the Core projects to `net472`, adds
  `.NET Framework` compatibility shims, and removes UI-only dependencies:
  - `net472` target frameworks and reference assemblies.
  - `Directory.Build.props` with `LangVersion=latest`.
  - `Directory.Build.targets` adding `System.Net.Http` and
    `System.IO.Compression` references for `net472`.
  - `AssemblyLoadContext` fallback to `AppDomain.AssemblyResolve` /
    `Assembly.LoadFrom` under `NETFRAMEWORK`.
  - `File.Move(..., overwrite)` helper, `Path.GetRelativePath` helper, and a
    `MaybeNullWhenAttribute` polyfill.
  - Non-generic `TaskCompletionSource` replaced with
    `TaskCompletionSource<bool>`.
  - `NuGet.Config` limited to nuget.org (the Avalonia feed was unreachable and
    is not needed for Core).
  - WPR.Common keeps a minimal no-op notification manager and references only
    the base DesktopNotifications project; the platform notification projects
    and Xamarin.Essentials are not needed for the Core build.
  - `WprHarmonyProbe.Run()` is the tiny managed entry used to verify the Core
    assembly loads and executes on-device.
- `fna-netstandard20.patch` — limits `FNA.Core.csproj` to `netstandard2.0`
  (the Android workload is not available in the build environment).
- `desktopnotifications-netstandard20.patch` — limits the DesktopNotifications
  projects to `netstandard2.0`.

## Build

```bash
# from the port checkout
WPR_DIR=/path/to/WPR ./tools/prepare_wpr_net472.sh
```

The script initializes the required submodules, applies the patches (idempotently),
and runs:

```bash
dotnet restore Core/WPR/WPR.csproj -p:SolutionDir="$WPR_DIR/" --disable-parallel -m:1
dotnet build   Core/WPR/WPR.csproj -p:SolutionDir="$WPR_DIR/" --no-restore -m:1
```

`--disable-parallel -m:1` is intentional. On this ARM64 setup, restoring a
project graph with multiple project references hangs in MSBuild's
`_GetAllRestoreProjectPathItems` target unless restore is serialized.

The output is `Core/WPR/bin/Debug/net472/WPR.dll` (58 managed DLLs in total,
about 18 MB with all dependencies).

## Validation

The built `WPR.dll` was loaded by the same musl aarch64 Mono 6.12 runtime used by
the HAP (`libmonointerp.so`, sha256
`a60ab17c471938cdff5344c13b51432c5ca20932df60e6e52fbee61c46dc3499`) with the
`--aot=full,interp` mscorlib image. Calling

```text
WPR.WprHarmonyProbe.Run()
```

returned `9`, with zero anonymous executable mappings reported before and after
the call. The probe uses `System.Text.RegularExpressions` via
`AssemblyNameStandardization.Process`, so it also verifies the framework's
`System.dll` was resolved. The framework class libraries were taken from Mono
6.12's `4.5` profile; the only assemblies loaded for this probe were
`mscorlib`, `System`, and `WPR`.

This validates the managed WPR Core assembly, not the full graphics/game path:
the FNA native backends are now built and smoke-tested in the HAP; the HarmonyOS
platform glue, input, XAP bootstrap and `ApplicationLaunch.Start` integration
are still needed before a real XAP can run.

## HAP

`dist/WPRInterp-unsigned.hap` (v0.0.14) includes the v0.0.2 WPR.Core probe plus the
first native FNA/SDL2 render path.

- WPR.Core probe: rawfiles `WPR.dll` and `System.dll`, button **Load WPR core**;
  it runs `WPR.WprHarmonyProbe.Run()` and reports the anonymous executable mapping
  count.
- FNA render smoke test:
  - SDL2 2.32.10 with the OHOS NativeWindow EGL/GLES2 + OHAudio patches from
    `OpenHarmonyPCDeveloper/build_in_harmonyos` (`archives/s/sdl2/2.32.10`).
  - FNA3D 0.22.09, FAudio 0.22.09 (SDL2 audio backend), Theorafile; built with the
    DevEco OHOS NDK.
  - Rawfile `fna_runtime.zip` contains the Mono 6.12 4.5 class library + Facades,
    `FNA.dll`, and `FnaProbe.dll`; it is extracted to `filesDir/fna`.
  - Button **Start FNA (SDL2)**: an XComponent of type SURFACE provides a
    surfaceId; `runFna(surfaceId, width, height, assemblyPath)` sets
    `SDL_VIDEODRIVER=nativewindow` plus the `SDL_NATIVEWINDOW_*` hints, forces
    FNA3D OpenGL/ES3, and runs `FnaProbe.Program.Run()` on a detached native
    thread. The status line is polled once per second.
  - `FnaProbe` clears the screen with a cycling color for about 20 seconds.
  - v0.0.4 adds diagnostics for the first on-device crash: ArkTS staging writes
    `fna_stage.log`, the native bridge writes `fna_native.log`, and the managed
    game writes `fna_managed.log` (all under `filesDir`). **Show FNA log**
    displays their tails. `runFna` also sets the SDL hints through `SDL_SetHint`
    in addition to the environment variables.
  - v0.0.5 reserves fixed heights for the stage/status text so the
    XComponent/SDL NativeWindow surface does not resize while status text
    changes, and shows the managed log first in **Show FNA log**.
  - v0.0.6 adds `fna-ohos-runtime-workarounds.patch`: the minimal AOT+interp
    runtime crashes in field-like event add (for example
    `System.AppDomain:add_UnhandledException` / `add_ProcessExit`) and in the
    FNA Game/GraphicsDeviceManager/Components event subscriptions. The patch
    removes those optional subscriptions and makes the FNA optional
    `File.Exists` checks tolerate the missing `System.Native`. FnaProbe now
    writes its managed log through the native
    `wpr_append_managed_log` P/Invoke, and `runFna` calls
    `FnaProbe.Program.ManagedProbe` first (the native log should contain
    `ManagedProbe result=100`).
  - v0.0.8 keeps the FNA `GetBaseDirectory` fallback to the directory
    containing `FNA.dll` when `AppDomain.CurrentDomain.BaseDirectory` is null.
    The v0.0.7 `mono_domain_set_config` call was removed: it crashed inside
    `ensureMonoInitialized` in this AOT+interp runtime, before any managed code
    could run. The fallback alone fixes the `FNAPlatform` static initializer
    `ArgumentNullException` without touching the runtime domain setup.
  - v0.0.9 replaces FNA `MediaPlayer`'s `System.Random` field with a small
    deterministic LCG. `System.Random`'s static constructor calls
    `Interop.GetRandomBytes` (`System.Native`), which throws
    `DllNotFoundException` in this runtime and made the `MediaPlayer` static
    constructor fail from `FrameworkDispatcher.Update`/`Game..ctor`.
  - v0.0.10 replaces FNA's `System.Diagnostics.Stopwatch` usages (`Game`,
    `MediaPlayer`, `VideoPlayer`) with an internal `FNAStopwatch`. The 4.5
    class library's `Stopwatch.GetTimestamp` goes through
    `Interop.Sys`/`System.Native`; on hardware the first `DateTime.UtcNow`
    version of `FNAStopwatch` hit the same `Interop.Sys` static initializer.
  - v0.0.11 switches `FNAStopwatch` to `SDL_GetTicks` (P/Invoke into the
    already-loaded SDL2, which works on this runtime) and initializes the SDL
    timer subsystem with `SDL_Init(SDL_INIT_TIMER)` in the native bridge before
    the FNA thread starts.
  - v0.0.12: the FNA probe reached `Game.RunLoop` (so the SDL window/GL/FNA3D
    and `GraphicsDeviceManager.CreateDevice` succeeded) but its own
    `Update first total={...:F3}` log formatted a `double`, which goes through
    `System.Number.DoubleToNumber`/`FormatDouble` -> `Interop.Sys` ->
    `System.Native`. The log now emits integer milliseconds instead.
  - v0.0.14: the runtime zip contained a stale `FnaProbe.dll`
    (`build_fna_runtime_zip.sh` copied whatever was previously built), and
    `Index.ets` skipped extraction when `.ready` existed. The zip script now
    rebuilds `FnaProbe`, and the marker stores a runtime revision
    (`FNA_RUNTIME_REV`) so the app re-extracts the zip after each HAP update.
  - Known limitation: the SDL2 OHOS NativeWindow event pump has no touch/keyboard
    input yet. The minimal runtime also lacks `libmono-native`/`System.Native`,
    so managed `System.IO.File` APIs throw; the FNA probe avoids them, but the
    WPR Core XAP/product-folder bootstrap will need `libmono-native` before
    `ApplicationLaunch.Start` can be wired up. A standalone musl
    `libSystem.Native.so` was built from the corefx PAL sources and loaded via
    dllmap, but P/Invoke into it from this AOT+interp runtime currently crashes
    in the runtime's P/Invoke stub (`SystemNative_GetTimestamp`) or hangs
    (`File.Exists`), so `System.Native` is not shippable yet.

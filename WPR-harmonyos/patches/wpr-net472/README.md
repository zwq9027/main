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
FNA's native backends (SDL2/FNA3D/FAudio) and the HarmonyOS platform glue are
still needed before `ApplicationLaunch.Start` can run a XAP.

## HAP

`dist/WPRInterp-unsigned.hap` (v0.0.2) adds the rawfiles `WPR.dll` and `System.dll`
and a **Load WPR core** button. The app runs the same `WPR.WprHarmonyProbe.Run()`
entry on the device and reports the anonymous executable mapping count.

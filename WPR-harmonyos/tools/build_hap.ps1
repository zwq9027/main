# Build the unsigned HAP on a Windows machine with DevEco Studio installed.
# Usage (PowerShell):
#   .\tools\build_hap.ps1
# The project uses the API 26 "one SDK" format:
#   compileSdkVersion / targetSdkVersion / compatibleSdkVersion are strings.
param(
  [string]$DevEcoHome = 'C:\Program Files\Huawei\DevEco Studio'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$env:JAVA_HOME = Join-Path $DevEcoHome 'jbr'
$env:DEVECO_SDK_HOME = Join-Path $DevEcoHome 'sdk'
$env:NODE_HOME = Join-Path $DevEcoHome 'tools\node'
$env:PATH = "$DevEcoHome\tools\node;$DevEcoHome\tools\hvigor\bin;$DevEcoHome\tools\ohpm\bin;$env:PATH"
Push-Location (Join-Path $root 'hap')
try {
  & (Join-Path $DevEcoHome 'tools\hvigor\bin\hvigorw.bat') assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
  if ($LASTEXITCODE -ne 0) { throw "hvigor failed with exit code $LASTEXITCODE" }
  $out = Get-ChildItem 'entry\build' -Recurse -Filter '*-unsigned.hap' -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $out) { throw 'hvigor did not produce an unsigned HAP' }
  $dist = Join-Path $root 'dist'
  New-Item -ItemType Directory -Force $dist | Out-Null
  $target = Join-Path $dist 'WPRInterp-unsigned.hap'
  Copy-Item $out.FullName $target -Force

  # hvigor's DoNativeStrip rewrites prebuilt ELF file offsets. The Mono runtime
  # has a third LOAD segment aligned to 0x10000; the rewrite can break that
  # alignment and segfault on load. Restore the validated prebuilt libs.
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $zip = [System.IO.Compression.ZipFile]::Open($target, 'Update')
  try {
    $map = @{
      'libs/arm64-v8a/libmonointerp.so' = 'hap\entry\libs\arm64-v8a\libmonointerp.so'
      'libs/arm64-v8a/mscorlib.dll.so' = 'hap\entry\libs\arm64-v8a\mscorlib.dll.so'
      'libs/arm64-v8a/libSDL2.so' = 'hap\entry\libs\arm64-v8a\libSDL2.so'
      'libs/arm64-v8a/libFNA3D.so' = 'hap\entry\libs\arm64-v8a\libFNA3D.so'
      'libs/arm64-v8a/libFAudio.so' = 'hap\entry\libs\arm64-v8a\libFAudio.so'
      'libs/arm64-v8a/libtheorafile.so' = 'hap\entry\libs\arm64-v8a\libtheorafile.so'
      'libs/arm64-v8a/libSystem.Native.so' = 'hap\entry\libs\arm64-v8a\libSystem.Native.so'
    }
    foreach ($rel in $map.Keys) {
      $src = Join-Path $root $map[$rel]
      if (-not (Test-Path $src)) { throw "missing prebuilt lib: $src" }
      $entry = $zip.GetEntry($rel)
      if ($entry) { $entry.Delete() }
      $newEntry = $zip.CreateEntry($rel, [System.IO.Compression.CompressionLevel]::NoCompression)
      $si = [System.IO.File]::OpenRead($src)
      $di = $newEntry.Open()
      try { $si.CopyTo($di) } finally { $si.Dispose(); $di.Dispose() }
    }
  } finally {
    $zip.Dispose()
  }

  Write-Output "READY: $target"
} finally {
  Pop-Location
}

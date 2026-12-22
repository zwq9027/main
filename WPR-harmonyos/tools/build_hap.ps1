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
  Write-Output "READY: $target"
} finally {
  Pop-Location
}

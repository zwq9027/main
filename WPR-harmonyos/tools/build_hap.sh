#!/usr/bin/env bash
# One-command build of WPRInterp-unsigned.hap for side-loading with 轻启 (quietstart).
#
# Run on an x86_64 Linux host with DevEco Studio / HarmonyOS SDK installed:
#   export DEVECO_SDK_HOME=/path/to/HarmonyOS-SDK   # contains hvigorbin, native, openharmony
#   export JAVA_HOME=/path/to/jdk-17
#   ./tools/build_hap.sh
#
# Why x86_64 host: DevEco Studio, hvigor, ArkCompiler (es2abc) and the OHOS
# NDK clang toolchain are x86_64-only; a Raspberry Pi 5 (aarch64) cannot run
# them natively. The Mono interpreter itself is built for aarch64 musl inside
# an arm64v8 Alpine container (see build_mono_interp.sh), which works on both
# x86_64 (via QEMU/binfmt) and aarch64 hosts.
#
# Output: dist/WPRInterp-unsigned.hap  -> open in 轻启 on the phone to
# self-sign with your Huawei developer account and install.

set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
sdk="${DEVECO_SDK_HOME:-${OHOS_SDK_HOME:-}}"

if [ -z "$sdk" ]; then
  echo "ERROR: set DEVECO_SDK_HOME to your HarmonyOS SDK directory" >&2
  exit 1
fi
if [ -z "${JAVA_HOME:-}" ] || [ ! -x "$JAVA_HOME/bin/java" ]; then
  echo "ERROR: set JAVA_HOME to a JDK 17 installation" >&2
  exit 1
fi

echo "[1/4] compile IL probe assembly"
"$root/tools/build_probe_assembly.sh"

echo "[2/4] stage interpreter-only libmonointerp.so"
libs="$root/hap/entry/libs/arm64-v8a"
mkdir -p "$libs"
if [ -f "${MONO_INTERP_SO:-}" ]; then
  cp "$MONO_INTERP_SO" "$libs/libmonointerp.so"
elif [ ! -f "$libs/libmonointerp.so" ]; then
  echo "ERROR: no libmonointerp.so. Run tools/build_mono_interp.sh first," >&2
  echo "       then set MONO_INTERP_SO=<path to libmonointerp.so>" >&2
  exit 1
fi

echo "[3/4] build HAP via hvigor"
cd "$root/hap"
if command -v hvigorw >/dev/null 2>&1; then
  hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
else
  node "$sdk/hvigor/bin/hvigorw.js" assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
fi

echo "[4/4] stage unsigned HAP for 轻启"
mkdir -p "$root/dist"
unsigned=$(find entry/build -name '*-unsigned.hap' -o -name 'entry-default.hap' | head -1)
if [ -z "$unsigned" ]; then
  echo "ERROR: hvigor did not produce an unsigned HAP" >&2
  exit 1
fi
cp "$unsigned" "$root/dist/WPRInterp-unsigned.hap"
echo "READY: $root/dist/WPRInterp-unsigned.hap"
echo "Open it in 轻启 on the phone to self-sign and install."

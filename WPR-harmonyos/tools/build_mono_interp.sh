#!/usr/bin/env bash
# Build Mono 6.12 with --enable-minimal=jit (interpreter-only) and apply the
# ARM64 trampoline patches validated on Raspberry Pi 5 (aarch64 Debian).
#
# Verified facts:
#   * configure: --enable-minimal=jit --enable-interpreter --disable-btls \
#                --disable-boehm --disable-large-tests --disable-nls
#     (BoringSSL/corefx submodules are absent from the GitHub tarball, so
#      only `make -C mono/mini mono-sgen` is needed — that is the runtime.)
#   * `mono-sgen --version` -> 0 anonymous PROT_EXEC syscalls.
#   * Running real IL still triggers 1x mmap(NULL, 256KB, RWX, ANONYMOUS)
#     via mono_global_codeman_reserve() when generating ARM64 trampolines.
#     HarmonyOS 5+ blocks this; see STATUS below.
#
# STATUS: BLOCKED on static trampoline conversion (or switching to a newer
# dotnet/runtime Mono interpreter with static ARM64 trampolines).
#
# Run on an aarch64 Linux host:
#   ./tools/build_mono_interp.sh
# For the final HarmonyOS .so, repeat inside arm64v8/alpine (musl ABI).

set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
build="$root/build"
src="$build/mono-mono-6.12.0.199"
tarball="$build/mono-6.12.0.199.tar.gz"

mkdir -p "$build"
if [ ! -f "$tarball" ]; then
  curl -fL -o "$tarball" https://github.com/mono/mono/archive/refs/tags/mono-6.12.0.199.tar.gz
fi
if [ ! -d "$src" ]; then
  tar xzf "$tarball" -C "$build"
fi

cd "$src"
if [ ! -f configure ]; then
  ./autogen.sh --prefix="$build/out" \
    --enable-minimal=jit --enable-interpreter \
    --disable-boehm --disable-btls --disable-large-tests --disable-nls
else
  ./configure --prefix="$build/out" \
    --enable-minimal=jit --enable-interpreter \
    --disable-boehm --disable-btls --disable-large-tests --disable-nls
fi

# Apply ARM64 interpreter trampoline patches (idempotent via check)
if ! grep -q 'WPR-HarmonyOS' mono/mini/tramp-arm64.c; then
  patch -p1 < "$root/patches/mono-6.12-tramp-arm64-nojit.patch"
  patch -p1 < "$root/patches/mono-6.12-mini-arm64-nojit.patch"
fi

# AOT image search path (MONO_AOT_PATH) and no-remoting field wrappers.
# The minimal no-JIT interpreter cannot transform Mono's runtime-generated
# remoting ldfld/ldflda/stfld wrappers; AppDomain and MarshalByRefObject
# event accessors otherwise segfault in the interpreter. This embedded
# single-AppDomain runtime does not require remoting.
if ! grep -q 'MONO_AOT_PATH' mono/mini/aot-runtime.c; then
  patch -p1 < "$root/patches/mono-6.12-aot-path-env.patch"
fi
if ! grep -q 'if (0 && ((mono_class_is_marshalbyref' mono/mini/method-to-ir.c; then
  patch -p1 < "$root/patches/mono-6.12-no-remoting-field-wrappers.patch"
fi

make -C mono/mini -j3 mono-sgen

echo "=== runtime check ==="
"$root/tools/verify_no_rwx.sh" "$src/mono/mini/mono-sgen" --version
echo "=== IL execution check (currently expected FAIL: 1 RWX) ==="
"$root/tools/build_probe_assembly.sh"
tmp=$(mktemp -d)
cp "$root/hap/entry/src/main/resources/rawfile/probe.dll" "$tmp/"
printf 'class T { static void Main() { System.Console.WriteLine(Probe.Entry.Run()); } }\n' > "$tmp/T.cs"
mcs -r:"$tmp/probe.dll" -out:"$tmp/T.exe" "$tmp/T.cs"
"$root/tools/verify_no_rwx.sh" "$src/mono/mini/mono-sgen" --interpreter "$tmp/T.exe" || true
rm -rf "$tmp"

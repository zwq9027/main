#!/usr/bin/env bash
# Build an interpreter-only Mono runtime for HarmonyOS 7.0 (linux-musl-arm64 ABI).
#
# HarmonyOS embeds a musl-compatible Linux ABI, so a statically-linked musl
# arm64 libmono*.so can be dlopen'd by the HAP native module.
# Run this inside an aarch64 Alpine Linux container (or native musl arm64 host):
#   docker run --rm -v "$PWD":/work -w /work arm64v8/alpine:3.20 ./build_mono_interp.sh
#
# Key switches:
#   --enable-minimal=jit   drop the JIT engine entirely
#   --enable-interpreter   keep the IL interpreter (default on newer Mono)
#   --disable-shared? no: we need libmonointerp.so to dlopen
#
# After building, verify ZERO anonymous RWX mappings with strace; stock Mono
# 6.12 --interpreter still allocates 2x256KB anonymous RWX pages (see
# mono_interp_probe.sh) which HarmonyOS 5+ would reject.

set -euo pipefail

MONO_REF="${MONO_REF:-mono-6.12.0.199}"
PREFIX="${PREFIX:-/work/out/mono-interp}"

apk add --no-cache build-base autoconf automake libtool pkgconfig \
  python3 git zlib-dev strace >/dev/null

if [ ! -d "$MONO_REF" ]; then
  git clone --depth 1 --branch "$MONO_REF" https://github.com/mono/mono.git "$MONO_REF"
fi

cd "$MONO_REF"
./autogen.sh \
  --prefix="$PREFIX" \
  --enable-minimal=jit \
  --enable-interpreter \
  --disable-boehm \
  --disable-large-tests

make -j"$(nproc)"
make install

echo "=== installed libs ==="
find "$PREFIX/lib" -name 'libmono*.so*' | head -30
echo "=== strace RWX check (must be 0 anonymous RWX) ==="
"$PREFIX/bin/mono" --interpreter --version >/dev/null
strace -f -e trace=mmap,mprotect "$PREFIX/bin/mono" --interpreter --version 2>&1 \
  | grep -c 'mmap(NULL.*PROT_EXEC\|mprotect.*PROT_EXEC' || true

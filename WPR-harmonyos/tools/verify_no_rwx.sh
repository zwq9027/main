#!/usr/bin/env bash
# Assert that a Mono interpreter binary creates NO anonymous executable memory.
# HarmonyOS 5.0+ forbids anonymous mmap(PROT_EXEC) and mprotect(PROT_EXEC),
# so this is the go/no-go gate before packing libmonointerp.so into a HAP.
#
# Usage: ./verify_no_rwx.sh /path/to/mono [args...]
# Exit 0 = zero anonymous PROT_EXEC syscalls; exit 1 = blocked on HarmonyOS.

set -euo pipefail
bin="$1"; shift
trace=$(mktemp)
trap 'rm -f "$trace"' EXIT

strace -f -e trace=mmap,mprotect -o "$trace" "$bin" "$@" >/dev/null 2>&1 || true

anon_mmap=$(grep -cE 'mmap\(NULL,.*PROT_EXEC.*MAP_ANONYMOUS' "$trace" || true)
anon_mprotect=$(grep -cE 'mprotect\(.*PROT_EXEC' "$trace" || true)
total=$((anon_mmap + anon_mprotect))

echo "anonymous mmap(PROT_EXEC):   $anon_mmap"
echo "mprotect(PROT_EXEC):         $anon_mprotect"
echo "total RWX-enabling syscalls: $total"

if [ "$total" -eq 0 ]; then
  echo "PASS: no anonymous executable memory — compatible with HarmonyOS 5+ policy"
else
  echo "FAIL: $total RWX syscalls — will be blocked on HarmonyOS 5+"
  grep -E 'mmap\(NULL,.*PROT_EXEC.*MAP_ANONYMOUS|mprotect\(.*PROT_EXEC' "$trace" | head -10
  exit 1
fi

#!/usr/bin/env bash
# Empirical check of the core assumption behind the HarmonyOS native WPR port:
#   Does Mono's pure interpreter execute IL without creating anonymous
#   executable (PROT_EXEC) memory mappings? HarmonyOS 5+ forbids anonymous
#   PROT_EXEC, so if the interpreter produces zero such mappings, an
#   interpreter-only Mono .so is a plausible native HAP runtime for XAP IL.
#
# Requires: mono-runtime (with Interpreter: yes), mono-mcs
# Usage: ./mono_interp_probe.sh

set -euo pipefail

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

cat > "$tmp/Probe.cs" <<'EOF'
using System;
using System.Threading;

class Probe
{
    static int Add(int a, int b) => a + b;

    static void Main()
    {
        Console.WriteLine("PID=" + System.Diagnostics.Process.GetCurrentProcess().Id);
        int sum = 0;
        for (int i = 0; i < 10000; i++) sum = Add(sum, i);
        Console.WriteLine("SUM=" + sum);
        Thread.Sleep(3000);
    }
}
EOF

mcs -out:"$tmp/Probe.exe" "$tmp/Probe.cs"

count_anon_exec() {
    local pid=$1
    # Anonymous executable mappings: permissions contain 'x' and no pathname column.
    awk '$2 ~ /x/ && NF == 5 { n++ } END { print n+0 }' "/proc/$pid/maps"
}

run_mode() {
    local label=$1
    shift
    local out="$tmp/$label.log"
    "$@" "$tmp/Probe.exe" > "$out" 2>&1 &
    local child=$!
    local pid=""
    for _ in $(seq 1 40); do
        pid=$(grep -oP 'PID=\K[0-9]+' "$out" || true)
        [ -n "$pid" ] && break
        sleep 0.05
    done
    if [ -z "$pid" ]; then
        echo "$label: FAILED to start" >&2; cat "$out" >&2; return 1
    fi
    local anon=""
    for _ in $(seq 1 20); do
        if [ -r "/proc/$pid/maps" ]; then
            anon=$(count_anon_exec "$pid")
            [ -n "$anon" ] && break
        fi
        sleep 0.05
    done
    echo "$label: anonymous executable mappings = $anon" >&2
    grep '^SUM=' "$out" >&2 || true
    kill "$child" 2>/dev/null || true
    wait "$child" 2>/dev/null || true
    echo "$anon"
}

echo "Mono interpreter support: $(mono --version | grep -i interpreter | xargs)"
echo "---"
jit=$(run_mode "jit" mono)
interp=$(run_mode "interpreter" mono --interpreter)
echo "---"
echo "JIT anonymous exec mappings:         $jit"
echo "Interpreter anonymous exec mappings: $interp"
if [ "$interp" -eq 0 ]; then
    echo "RESULT: interpreter created NO anonymous executable mappings (good for HarmonyOS)."
else
    echo "RESULT: interpreter created $interp anonymous exec mappings; inspect before porting."
fi

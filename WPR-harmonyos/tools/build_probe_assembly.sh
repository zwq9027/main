#!/usr/bin/env bash
# Compile the minimal IL probe assembly and stage it into the HAP rawfile.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
rawfile="$root/hap/entry/src/main/resources/rawfile"
mkdir -p "$rawfile"
mcs -target:library -out:"$rawfile/probe.dll" "$root/tools/Probe.cs"
echo "staged $rawfile/probe.dll"

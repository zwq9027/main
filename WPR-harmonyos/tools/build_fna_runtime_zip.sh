#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PORT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
WPR_DIR="${WPR_DIR:-$PORT_ROOT/../WPR}"
FNA_MANAGED="${FNA_MANAGED:-$WPR_DIR/ThirdParty/fna/bin/Debug/netstandard2.0/FNA.dll}"
FNA_GAME="${FNA_GAME:-$PORT_ROOT/src/FnaProbe/bin/Debug/netstandard2.0/FnaProbe.dll}"
MONO45="${MONO45:-/usr/lib/mono/4.5}"
OUT="${OUT:-$PORT_ROOT/hap/entry/src/main/resources/rawfile/fna_runtime.zip}"

# Always rebuild FnaProbe so FNA_GAME cannot be a stale DLL from a previous HAP.
DOTNET_BIN="${DOTNET_BIN:-$HOME/.dotnet/dotnet}"
TMP_DIR="${TMPDIR:-$PORT_ROOT/build/tmp}"
mkdir -p "$TMP_DIR"
export TMPDIR="$TMP_DIR"
if [ -x "$DOTNET_BIN" ]; then
    (cd "$PORT_ROOT/src/FnaProbe" && DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 "$DOTNET_BIN" build -c Debug -v minimal >/dev/null)
fi

for f in "$FNA_MANAGED" "$FNA_GAME" "$MONO45/mscorlib.dll"; do
    if [ ! -f "$f" ]; then
        echo "required file missing: $f" >&2
        exit 1
    fi
done

TMP_DIR="${TMPDIR:-$PORT_ROOT/build/tmp}"
mkdir -p "$TMP_DIR"
STAGE="$(mktemp -d "$TMP_DIR/fna-runtime.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT

cp -aL "$MONO45/." "$STAGE/"
cp "$FNA_MANAGED" "$STAGE/FNA.dll"
cp "$FNA_GAME" "$STAGE/FnaProbe.dll"

mkdir -p "$(dirname "$OUT")"
rm -f "$OUT"
(cd "$STAGE" && zip -qr "$OUT" .)

echo "fna_runtime.zip written to $OUT"
ls -lh "$OUT"

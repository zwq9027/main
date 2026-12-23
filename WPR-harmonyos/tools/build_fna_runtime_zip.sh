#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PORT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
WPR_DIR="${WPR_DIR:-$PORT_ROOT/../WPR}"
FNA_MANAGED="${FNA_MANAGED:-$WPR_DIR/ThirdParty/fna/bin/Debug/netstandard2.0/FNA.dll}"
FNA_GAME="${FNA_GAME:-$PORT_ROOT/src/FnaProbe/bin/Debug/netstandard2.0/FnaProbe.dll}"
WPR_CORE="${WPR_CORE:-$WPR_DIR/Core/WPR/bin/Debug/net472}"
MONO45="${MONO45:-/usr/lib/mono/4.5}"
OUT="${OUT:-$PORT_ROOT/hap/entry/src/main/resources/rawfile/fna_runtime.zip}"
TEST_XAP="${TEST_XAP:-$PORT_ROOT/hap/entry/src/main/resources/rawfile/test_fnaprobe.xap}"
TEST_XAP_SRC="${TEST_XAP_SRC:-$PORT_ROOT/src/TestXap}"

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

# WPR.Core and its NuGet dependencies. Only copy assemblies Mono's 4.5 BCL
# does not already provide, so the runtime keeps using its own BCL types.
if [ ! -f "$WPR_CORE/WPR.dll" ]; then
    echo "WPR core not built: $WPR_CORE/WPR.dll" >&2
    exit 1
fi
for f in "$WPR_CORE"/*.dll; do
    base="$(basename "$f")"
    if [ "$base" = "FNA.dll" ]; then
        continue
    fi
    if [ -f "$MONO45/$base" ]; then
        continue
    fi
    cp "$f" "$STAGE/$base"
done

# Synthetic test XAPs are for development diagnostics only; the release HAP
# does not bundle them unless BUILD_TEST_XAP=1 is requested.
if [ "${BUILD_TEST_XAP:-0}" = "1" ]; then
    # Synthetic WP-style XAP used by the "Run built-in test XAP" diagnostics button.
    # Its entry assembly is the same FnaProbe.dll, so touching the surface during
    # the 20s animation validates both WPR's XAP pipeline and touch forwarding.
    TMP_XAP="$(mktemp -d "$TMP_DIR/test-xap.XXXXXX")"
    cp "$TEST_XAP_SRC/WMAppManifest.xml" "$TEST_XAP_SRC/AppManifest.xaml" "$FNA_GAME" "$TMP_XAP/"
    mkdir -p "$(dirname "$TEST_XAP")"
    rm -f "$TEST_XAP"
    (cd "$TMP_XAP" && zip -qr "$TEST_XAP" .)
    rm -rf "$TMP_XAP"
fi

mkdir -p "$(dirname "$OUT")"
rm -f "$OUT"
(cd "$STAGE" && zip -qr "$OUT" .)

echo "fna_runtime.zip written to $OUT"
ls -lh "$OUT"

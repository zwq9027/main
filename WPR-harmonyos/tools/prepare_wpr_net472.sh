#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PORT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd "$PORT_ROOT/.." && pwd)"
WPR_DIR="${1:-$REPO_ROOT/WPR}"
PATCH_DIR="$PORT_ROOT/patches/wpr-net472"

if [ ! -f "$WPR_DIR/Core/WPR/WPR.csproj" ]; then
    echo "WPR checkout not found at $WPR_DIR" >&2
    echo "Usage: $0 [/path/to/WPR]" >&2
    exit 1
fi

if [ -z "${DOTNET:-}" ]; then
    if [ -x "$HOME/.dotnet/dotnet" ]; then
        DOTNET="$HOME/.dotnet/dotnet"
    else
        DOTNET="$(command -v dotnet || true)"
    fi
fi
if [ -z "${DOTNET:-}" ] || [ ! -x "$DOTNET" ]; then
    echo "dotnet SDK not found; set DOTNET=/path/to/dotnet" >&2
    exit 1
fi

git_wpr() {
    git -C "$WPR_DIR" -c safe.directory='*' "$@"
}
git_fna() {
    git -C "$WPR_DIR/ThirdParty/fna" -c safe.directory='*' "$@"
}
git_dn() {
    git -C "$WPR_DIR/ThirdParty/DesktopNotifications" -c safe.directory='*' "$@"
}

git_wpr rev-parse --git-dir >/dev/null 2>&1 || {
    echo "$WPR_DIR is not a git checkout" >&2
    exit 1
}

# The Core build needs these two submodules; Icons.Avalonia is UI-only.
git_wpr submodule update --init ThirdParty/DesktopNotifications ThirdParty/fna
git_fna submodule update --init --recursive

apply_patch() {
    local repo="$1"
    local patch="$2"
    if git -C "$repo" -c safe.directory='*' apply --check "$patch" 2>/dev/null; then
        git -C "$repo" -c safe.directory='*' apply "$patch"
        echo "applied: $(basename "$patch")"
    elif git -C "$repo" -c safe.directory='*' apply --reverse --check "$patch" 2>/dev/null; then
        echo "already applied: $(basename "$patch")"
    else
        echo "patch does not apply cleanly: $patch" >&2
        exit 1
    fi
}

apply_patch "$WPR_DIR" "$PATCH_DIR/wpr-core-net472.patch"
apply_patch "$WPR_DIR/ThirdParty/fna" "$PATCH_DIR/fna-netstandard20.patch"
apply_patch "$WPR_DIR/ThirdParty/fna" "$PATCH_DIR/fna-ohos-runtime-workarounds.patch"
apply_patch "$WPR_DIR/ThirdParty/DesktopNotifications" "$PATCH_DIR/desktopnotifications-netstandard20.patch"
# HarmonyOS host overlay (final versions after the legacy WPR patches).
# The interpreter remoting fix lets AppDomain.AssemblyResolve work again, so the
# product-folder resolver is restored. WPR's EF/SQLite installer is still not
# used by this HAP; GamerServices degrades gracefully when its database is absent.
cp -f "$PATCH_DIR/files/ApplicationLaunch.cs" "$WPR_DIR/Core/WPR/ApplicationLaunch.cs"
cp -f "$PATCH_DIR/files/WprHarmonyHost.cs" "$WPR_DIR/Core/WPR/WprHarmonyHost.cs"
mkdir -p "$WPR_DIR/Core/Microsoft.Xna.Framework.GamerServices"
cp -f "$PATCH_DIR/files/Microsoft.Xna.Framework.GamerServices/SignedInGamer.cs" \
    "$WPR_DIR/Core/Microsoft.Xna.Framework.GamerServices/SignedInGamer.cs"
cp -f "$PATCH_DIR/files/Microsoft.Xna.Framework.GamerServices/Gamer.cs" \
    "$WPR_DIR/Core/Microsoft.Xna.Framework.GamerServices/Gamer.cs"

# FNA's SongReader lists .wma as a supported audio format, but our FAudio build
# has no WMA decoder and XNA_PlaySong crashes natively on the WMA files found in
# WP7 games. Removing .wma makes Content.Load<Song> throw a managed
# ContentLoadException (which games such as iBlast Moki catch) instead of
# crashing the process. OGG/OGG-A music still works, so a future WMA->OGG
# conversion step remains compatible.
cp -f "$PATCH_DIR/files/fna/src/Content/ContentReaders/SongReader.cs" \
    "$WPR_DIR/ThirdParty/fna/src/Content/ContentReaders/SongReader.cs"

# OHOS compatibility overlays (silent WMA Song placeholders, case-insensitive
# TitleContainer paths, Game.RequestExit hook, SDL touch device registration at
# video init, visibility relaxation / AssemblyRef dedupe / IsolatedStorage
# shim / Splinter Cell static-singleton fix, WP7 Launching lifecycle event).
cp -f "$PATCH_DIR/files/wpr/ApplicationPatcher.cs" "$WPR_DIR/Core/WPR/ApplicationPatcher.cs"
cp -f "$PATCH_DIR/files/wpr/PhoneApplicationService.cs" \
    "$WPR_DIR/Core/Microsoft.Phone/Shell/PhoneApplicationService.cs"
cp -f "$PATCH_DIR/files/wpr/IsolatedStorageCompat.cs" \
    "$WPR_DIR/Core/WPR.WindowsCompability/IsolatedStorageCompat.cs"
cp -f "$PATCH_DIR/files/wpr/IsolatedStorageSettings.cs" \
    "$WPR_DIR/Core/WPR.WindowsCompability/IsolatedStorageSettings.cs"
cp -f "$PATCH_DIR/files/fna/src/TitleContainer.cs" "$WPR_DIR/ThirdParty/fna/src/TitleContainer.cs"
cp -f "$PATCH_DIR/files/fna/src/Game.cs" "$WPR_DIR/ThirdParty/fna/src/Game.cs"
cp -f "$PATCH_DIR/files/fna/src/Media/Song.cs" "$WPR_DIR/ThirdParty/fna/src/Media/Song.cs"
cp -f "$PATCH_DIR/files/fna/src/Media/MediaPlayer.cs" "$WPR_DIR/ThirdParty/fna/src/Media/MediaPlayer.cs"
cp -f "$PATCH_DIR/files/fna/src/FNAPlatform/SDL2_FNAPlatform.cs" \
    "$WPR_DIR/ThirdParty/fna/src/FNAPlatform/SDL2_FNAPlatform.cs"
cp -f "$PATCH_DIR/files/fna/lib/SDL2-CS/src/SDL2.cs" \
    "$WPR_DIR/ThirdParty/fna/lib/SDL2-CS/src/SDL2.cs"


export DOTNET_CLI_TELEMETRY_OPTOUT=1
export DOTNET_NOLOGO=1
export MSBUILDDISABLENODEREUSE=1
export DOTNET_CLI_USE_MSBUILD_SERVER=0

# /tmp is not writable for the build user in this environment. MSBuild and
# NuGet need a writable temp directory.
if [ -z "${TMPDIR:-}" ] || [ ! -d "${TMPDIR:-}" ] || [ ! -w "${TMPDIR:-}" ]; then
    TMPDIR="$PORT_ROOT/build/tmp"
fi
mkdir -p "$TMPDIR"
export TMPDIR
export TMP="$TMPDIR"
export TEMP="$TMPDIR"

# Parallel project-graph restore deadlocks on this ARM64 setup; keep it serial.
"$DOTNET" restore "$WPR_DIR/Core/WPR/WPR.csproj" \
    -p:SolutionDir="$WPR_DIR/" --disable-parallel -m:1
"$DOTNET" build "$WPR_DIR/Core/WPR/WPR.csproj" \
    -p:SolutionDir="$WPR_DIR/" --no-restore -m:1

OUT="$WPR_DIR/Core/WPR/bin/Debug/net472/WPR.dll"
echo "WPR.Core built: $OUT"
ls -lh "$OUT"

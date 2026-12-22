#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PORT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PATCH_DIR="$PORT_ROOT/patches/sdl2-ohos/patches"

if [ $# -lt 1 ]; then
    echo "usage: $0 /path/to/SDL2-2.32.10" >&2
    exit 1
fi
SRC="$1"
if [ ! -f "$SRC/CMakeLists.txt" ]; then
    echo "not an SDL2 source tree: $SRC" >&2
    exit 1
fi

mkdir -p "$SRC/src/audio/ohaudio" "$SRC/src/video/nativewindow"

apply() {
    local base="$1"
    local file="$2"
    echo "applying $file (base: ${base:-.})"
    (cd "$SRC/${base}" && patch -p1 --forward --batch < "$PATCH_DIR/$file")
}

# The root-relative patches and the virtual-joystick CMake patch.
for f in \
    0001-CMakeLists.txt.patch \
    0002-cmake-sdlchecks.cmake.patch \
    0003-include-SDL_config.h.cmake.patch \
    0004-src-audio-SDL_audio.c.patch \
    0005-src-thread-pthread-SDL_systhread.c.patch \
    0006-src-video-SDL_video.c.patch \
    0007-include-SDL_hints.h.patch \
    0008-src-audio-SDL_sysaudio.h.patch \
    0009-src-video-SDL_sysvideo.h.patch \
    0017-CMakeLists-virtual-joystick.patch; do
    apply "" "$f"
done

for f in \
    0010-src-audio-ohaudio-SDL_ohaudio.c.patch \
    0011-src-audio-ohaudio-SDL_ohaudio.h.patch; do
    apply "src/audio/ohaudio" "$f"
done

for f in \
    0012-src-video-nativewindow-SDL_nativewindowopengles.c.patch \
    0013-src-video-nativewindow-SDL_nativewindowvideo.c.patch \
    0014-src-video-nativewindow-SDL_nativewindowopengles.h.patch \
    0015-src-video-nativewindow-SDL_nativewindowvideo.h.patch; do
    apply "src/video/nativewindow" "$f"
done

apply "src/video" "0016-src-video-SDL_egl.c.patch"

echo "SDL2 OHOS patches applied to $SRC"

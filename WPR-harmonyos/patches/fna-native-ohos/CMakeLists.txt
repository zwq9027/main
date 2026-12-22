cmake_minimum_required(VERSION 3.15)
project(WprFnaNative C CXX)

set(CMAKE_C_STANDARD 99)
set(CMAKE_CXX_STANDARD 14)
set(CMAKE_BUILD_TYPE Release)

set(BUILD_SHARED_LIBS ON CACHE BOOL "" FORCE)
set(USE_CUBEB_FOR_AUDIO OFF CACHE BOOL "" FORCE)
set(BUILD_UTILS OFF CACHE BOOL "" FORCE)
set(BUILD_TESTS OFF CACHE BOOL "" FORCE)

set(SDL2_INCLUDE_DIRS "C:/Users/zwq90/wpr/sdl2-ohos-prefix/include/SDL2")
set(SDL2_LIBRARIES "C:/Users/zwq90/wpr/sdl2-ohos-prefix/lib/libSDL2.so")
set(CMAKE_LIBRARY_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/libs")

add_definitions(-DFAUDIO_DISABLE_DEBUGCONFIGURATION)
link_libraries(m)

add_subdirectory(FNA3D)
add_subdirectory(FAudio)

add_library(theorafile SHARED
    Theorafile/theorafile.c
    Theorafile/lib/ogg/bitwise.c
    Theorafile/lib/ogg/framing.c
    Theorafile/lib/theora/apiwrapper.c
    Theorafile/lib/theora/bitpack.c
    Theorafile/lib/theora/cpu.c
    Theorafile/lib/theora/decapiwrapper.c
    Theorafile/lib/theora/decinfo.c
    Theorafile/lib/theora/decode.c
    Theorafile/lib/theora/dequant.c
    Theorafile/lib/theora/fragment.c
    Theorafile/lib/theora/huffdec.c
    Theorafile/lib/theora/idct.c
    Theorafile/lib/theora/internal.c
    Theorafile/lib/theora/quant.c
    Theorafile/lib/theora/state.c
    Theorafile/lib/theora/tinfo.c
    Theorafile/lib/vorbis/analysis.c
    Theorafile/lib/vorbis/bitrate.c
    Theorafile/lib/vorbis/block.c
    Theorafile/lib/vorbis/codebook.c
    Theorafile/lib/vorbis/envelope.c
    Theorafile/lib/vorbis/floor0.c
    Theorafile/lib/vorbis/floor1.c
    Theorafile/lib/vorbis/vinfo.c
    Theorafile/lib/vorbis/lookup.c
    Theorafile/lib/vorbis/lpc.c
    Theorafile/lib/vorbis/lsp.c
    Theorafile/lib/vorbis/mapping0.c
    Theorafile/lib/vorbis/mdct.c
    Theorafile/lib/vorbis/psy.c
    Theorafile/lib/vorbis/registry.c
    Theorafile/lib/vorbis/res0.c
    Theorafile/lib/vorbis/sharedbook.c
    Theorafile/lib/vorbis/smallft.c
    Theorafile/lib/vorbis/synthesis.c
    Theorafile/lib/vorbis/window.c
)

target_include_directories(theorafile PUBLIC Theorafile Theorafile/lib)

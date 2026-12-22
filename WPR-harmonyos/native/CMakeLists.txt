# OHOS NDK cross-build sketch for WPR's native dependency stack.
#
# Upstream WPR (UI/WPR.UI.Android/Libraries) ships arm64-v8a .so for:
#   libFNA3D.so  libFAudio.so  libtheorafile.so  libSDL2.so  libcubeb.so
#   libffmpegkit.so (+ libavcodec/libavformat/...)
#
# HarmonyOS 7.0 kernel is Linux-ABI/musl-compatible and exposes Vulkan 1.3,
# so these C libraries can in principle be rebuilt with the OHOS CMake toolchain
# instead of the Android NDK. The missing piece is SDL2's video driver:
# SDL2 has no OHOS backend, so FNA3D must either get a small OHOS window
# adapter (OH_NativeWindow + VK_KHR_android_surface / VK_OHOS_surface) or
# keep SDL2's Android backend running inside the ZhuoyiTong container.
#
# Usage (on a machine with HarmonyOS SDK / DevEco Studio installed):
#   cmake -DCMAKE_TOOLCHAIN_FILE=$OHOS_SDK/native/build/cmake/ohos.toolchain.cmake \
#         -DOHOS_ARCH=arm64-v8a -DFNA3D_SRC=... -B build -S .
#   cmake --build build

cmake_minimum_required(VERSION 3.16)
project(wpr_harmonyos_native LANGUAGES C CXX)

set(CMAKE_C_STANDARD 11)
set(CMAKE_CXX_STANDARD 17)

# Must be provided by the caller (upstream WPRNativeBuild / FNA3D / FAudio trees)
set(FNA3D_SRC "" CACHE PATH "Path to FNA3D source")
set(FAUDIO_SRC "" CACHE PATH "Path to FAudio source")
set(LIBTHEORAFILE_SRC "" CACHE PATH "Path to libtheorafile source")
set(SDL2_SRC "" CACHE PATH "Path to SDL2 source with OHOS video driver")

if(NOT FNA3D_SRC OR NOT FAUDIO_SRC OR NOT LIBTHEORAFILE_SRC)
  message(FATAL_ERROR "Set FNA3D_SRC, FAUDIO_SRC and LIBTHEORAFILE_SRC")
endif()

# HarmonyOS exposes Vulkan natively on Mate 80 Pro Max (Maleoon 935, Vulkan 1.3).
# FNA3D selects its Vulkan renderer at runtime when FNA3D_FORCE_DRIVER=vulkan.
add_subdirectory(${FNA3D_SRC} ${CMAKE_BINARY_DIR}/fna3d)
add_subdirectory(${FAUDIO_SRC} ${CMAKE_BINARY_DIR}/faudio)
add_subdirectory(${LIBTHEORAFILE_SRC} ${CMAKE_BINARY_DIR}/theorafile)

if(SDL2_SRC)
  add_subdirectory(${SDL2_SRC} ${CMAKE_BINARY_DIR}/sdl2)
endif()

# OHOS NDK libraries that replace Android's libandroid / libEGL / libGLESv2
set(OHOS_PLATFORM_LIBS
  libnative_window.so
  libnative_xcomponent.so
  libsensor.so
  libace_napi.z.so
  libvulkan.so
  libz.so
)

add_library(wpr_ohos_bridge SHARED wpr_ohos_bridge.c)
target_link_libraries(wpr_ohos_bridge PRIVATE FNA3D FAudio theorafile ${OHOS_PLATFORM_LIBS})

cmake_minimum_required(VERSION 3.4.1)
project(wprinterp)

set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})
include_directories(${NATIVERENDER_ROOT_PATH} ${NATIVERENDER_ROOT_PATH}/include)

add_library(wprinterp SHARED napi_init.cpp)
target_link_libraries(wprinterp PUBLIC libace_napi.z.so libdl.so)

# When libmonointerp.so (interpreter-only Mono built for linux-musl-arm64)
# is ready, stage it into entry/src/main/libs/arm64-v8a/ so HAP packs it.

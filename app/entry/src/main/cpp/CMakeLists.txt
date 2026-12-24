cmake_minimum_required(VERSION 3.5.0)
project(octave_bridge)
set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})

# Prebuilt GNU Octave 11.3.0 core libraries (aarch64-unknown-linux-ohos, musl),
# staged by CI from the octave-ohos-prefix release into prebuilt/octave/.
set(OCT_PREBUILT ${CMAKE_CURRENT_SOURCE_DIR}/prebuilt/octave)
include_directories(
    ${NATIVERENDER_ROOT_PATH}
    ${OCT_PREBUILT}/include)

add_library(octave_bridge SHARED napi_init.cpp)
target_compile_options(octave_bridge PRIVATE -O2 -std=gnu++17 -fPIC -Wno-deprecated-declarations)
# Link the prebuilt Octave core (liboctinterp.so.15 / liboctave.so.13) through
# link options rather than target_link_libraries: hvigor's ProcessLibs expects
# path-linked shared libraries to be copied into its CMake output dir, while the
# Octave libs are packaged from entry/libs/arm64-v8a/ next to this bridge.
# RUNPATH=$ORIGIN makes the device loader resolve them from libs/arm64-v8a/.
target_link_options(octave_bridge PRIVATE
    "-L${OCT_PREBUILT}/lib"
    "-loctinterp"
    "-loctave"
    "-Wl,-rpath,$ORIGIN")
target_link_libraries(octave_bridge PUBLIC
    libace_napi.z.so
    libhilog_ndk.z.so
    dl
    m)

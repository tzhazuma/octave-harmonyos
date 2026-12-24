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
target_link_libraries(octave_bridge PUBLIC
    ${OCT_PREBUILT}/lib/liboctinterp.so
    ${OCT_PREBUILT}/lib/liboctave.so
    libace_napi.z.so
    libhilog_ndk.z.so
    dl
    m)
set_target_properties(octave_bridge PROPERTIES
    BUILD_RPATH "$ORIGIN"
    INSTALL_RPATH "$ORIGIN")

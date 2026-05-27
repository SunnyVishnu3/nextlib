# For more information about using CMake with Android Studio, read the
# documentation: https://d.android.com/studio/projects/add-native-code.html

# Sets the minimum version of CMake required to build the native library.

cmake_minimum_required(VERSION 3.22.1)

# Declares and names the project.

project("media3ext")

set(ffmpeg_dir ${CMAKE_SOURCE_DIR}/../../../../ffmpeg/output)
set(ffmpeg_libs ${ffmpeg_dir}/lib/${ANDROID_ABI})

include_directories(${ffmpeg_dir}/include/${ANDROID_ABI})

# FFmpeg static libraries (order matters for static linking)
# avcodec depends on swresample, avutil, dav1d, uavs3d
# swresample depends on avutil
# swscale depends on avutil
# avutil is the base library
set(
        # List variable name
        ffmpeg_libs_names
        # Values in the list - order matters for static linking
        avcodec swresample swscale avutil)

foreach (ffmpeg_lib_name ${ffmpeg_libs_names})
    add_library(
            ${ffmpeg_lib_name}
            STATIC
            IMPORTED)
    set_target_properties(
            ${ffmpeg_lib_name}
            PROPERTIES
            IMPORTED_LOCATION
            ${ffmpeg_libs}/lib${ffmpeg_lib_name}.a)
endforeach ()

# Third-party static libraries (no libvpx - using built-in VP8/VP9 decoders)
add_library(dav1d STATIC IMPORTED)
set_target_properties(dav1d PROPERTIES IMPORTED_LOCATION ${ffmpeg_libs}/libdav1d.a)

add_library(uavs3d STATIC IMPORTED)
set_target_properties(uavs3d PROPERTIES IMPORTED_LOCATION ${ffmpeg_libs}/libuavs3d.a)

add_library(${CMAKE_PROJECT_NAME} SHARED
        # List C/C++ source files with relative paths to this CMakeLists.txt.
        ffmain.cpp
        ffcommon.cpp
        ffaudio.cpp
        ffvideo.cpp)

set(CMAKE_SHARED_LINKER_FLAGS "${CMAKE_SHARED_LINKER_FLAGS} -Wl,-z,max-page-size=16384 -Wl,-Bsymbolic")

target_link_libraries(${CMAKE_PROJECT_NAME}
        # List libraries link to the target library
        log
        android
        m
        z
        # FFmpeg static libraries (order matters)
        ${ffmpeg_libs_names}
        # Third-party static libraries
        dav1d
        uavs3d)

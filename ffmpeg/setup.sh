#!/bin/bash

# Versions
DAV1D_VERSION=1.5.3
UAVS3D_VERSION=1.2.1
FFMPEG_VERSION=6.0

# Directories
BASE_DIR=$(cd "$(dirname "$0")" && pwd)
BUILD_DIR=$BASE_DIR/build
OUTPUT_DIR=$BASE_DIR/output
SOURCES_DIR=$BASE_DIR/sources
PATCHES_DIR=$BASE_DIR/patches
FFMPEG_DIR=$SOURCES_DIR/ffmpeg-$FFMPEG_VERSION
DAV1D_DIR=$SOURCES_DIR/dav1d-$DAV1D_VERSION
UAVS3D_DIR=$SOURCES_DIR/uavs3d-$UAVS3D_VERSION

# Configuration
ANDROID_ABIS="x86 x86_64 armeabi-v7a arm64-v8a"
ANDROID_PLATFORM=21
# Use built-in VP8/VP9 decoders instead of external libvpx
ENABLED_DECODERS="vorbis opus flac alac ape wavpack tta nellymoser pcm_mulaw pcm_alaw mp3 mp2 amrnb amrwb aac ac3 eac3 dca truehd h264 hevc mpeg2video mpeg1video theora ffv1 dnxhd h263 vp8 vp9 libdav1d libuavs3d wmv3 vc1 wmv2 prores rv40 mpeg4 mjpeg atrac3 adpcm_ms adpcm_ima_wav wmalossless wmapro cook atrac3p"
JOBS=$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || sysctl -n hw.pysicalcpu || echo 4)

# Set up host platform variables
HOST_PLATFORM="linux-x86_64"
case "$OSTYPE" in
darwin*) HOST_PLATFORM="darwin-x86_64" ;;
linux*) HOST_PLATFORM="linux-x86_64" ;;
msys)
  case "$(uname -m)" in
  x86_64) HOST_PLATFORM="windows-x86_64" ;;
  i686) HOST_PLATFORM="windows" ;;
  esac
  ;;
esac

# Build tools
TOOLCHAIN_PREFIX="${ANDROID_NDK_HOME}/toolchains/llvm/prebuilt/${HOST_PLATFORM}"
CMAKE_EXECUTABLE="${ANDROID_SDK_HOME}/cmake/${ANDROID_CMAKE_VERSION}/bin/cmake"

# Check if cmake is already installed
CMAKE_EXECUTABLE="${ANDROID_SDK_HOME}/cmake/${ANDROID_CMAKE_VERSION}/bin/cmake"
if [[ ! -x "$CMAKE_EXECUTABLE" ]]; then
  # Check if sdkmanager is in PATH
  if command -v sdkmanager &> /dev/null; then
    # Use sdkmanager from PATH
    echo "Using sdkmanager from PATH"
    echo y | sdkmanager --sdk_root="${ANDROID_SDK_HOME}" "cmake;${ANDROID_CMAKE_VERSION}"
  else
    # Try various sdkmanager locations
    SDKMANAGER_EXECUTABLE=""
    for candidate in \
      "${ANDROID_SDK_HOME}/cmdline-tools/latest/bin/sdkmanager" \
      "${ANDROID_SDK_HOME}/latest/bin/sdkmanager" \
      "${ANDROID_SDK_HOME}/tools/bin/sdkmanager"; do
      if [[ -x "$candidate" ]]; then
        SDKMANAGER_EXECUTABLE="$candidate"
        break
      fi
    done

    if [[ -n "$SDKMANAGER_EXECUTABLE" ]]; then
      echo "Using sdkmanager from: $SDKMANAGER_EXECUTABLE"
      echo y | "$SDKMANAGER_EXECUTABLE" --sdk_root="${ANDROID_SDK_HOME}" "cmake;${ANDROID_CMAKE_VERSION}"
    else
      echo "Warning: sdkmanager not found, skipping cmake installation"
      echo "Make sure cmake ${ANDROID_CMAKE_VERSION} is installed in ${ANDROID_SDK_HOME}/cmake/"
    fi
  fi
else
  echo "CMake ${ANDROID_CMAKE_VERSION} already installed at: $CMAKE_EXECUTABLE"
fi

# Install meson and ninja (dav1d dependency)
if ! command -v meson &> /dev/null; then
  echo "Installing meson and ninja..."
  pip3 install meson ninja
fi

mkdir -p $SOURCES_DIR

function downloadDav1d() {
  pushd $SOURCES_DIR
  echo "Downloading dav1d source code of version $DAV1D_VERSION..."
  DAV1D_FILE=dav1d-$DAV1D_VERSION.tar.xz
  curl -L "https://download.videolan.org/videolan/dav1d/${DAV1D_VERSION}/dav1d-${DAV1D_VERSION}.tar.xz" -o $DAV1D_FILE
  [ -e $DAV1D_FILE ] || { echo "$DAV1D_FILE does not exist. Exiting..."; exit 1; }
  tar -xJf $DAV1D_FILE
  rm $DAV1D_FILE
  popd
}

function downloadUavs3d() {
  pushd $SOURCES_DIR
  echo "Downloading uavs3d source code of version $UAVS3D_VERSION..."
  UAVS3D_FILE=uavs3d-$UAVS3D_VERSION.tar.gz
  curl -L "https://github.com/uavs3/uavs3d/archive/refs/heads/master.tar.gz" -o $UAVS3D_FILE
  [ -e $UAVS3D_FILE ] || { echo "$UAVS3D_FILE does not exist. Exiting..."; exit 1; }
  mkdir -p uavs3d-$UAVS3D_VERSION
  tar -zxf $UAVS3D_FILE -C uavs3d-$UAVS3D_VERSION --strip-components=1
  rm $UAVS3D_FILE
  popd
}

function downloadFfmpeg() {
  pushd $SOURCES_DIR
  echo "Downloading FFmpeg source code of version $FFMPEG_VERSION..."
  FFMPEG_FILE=ffmpeg-$FFMPEG_VERSION.tar.bz2
  curl -L "https://ffmpeg.org/releases/ffmpeg-${FFMPEG_VERSION}.tar.bz2" -o $FFMPEG_FILE
  [ -e $FFMPEG_FILE ] || { echo "$FFMPEG_FILE does not exist. Exiting..."; exit 1; }
  tar -xjf $FFMPEG_FILE
  rm $FFMPEG_FILE
  popd
}

function buildDav1d() {
    echo "=========================================="
    echo "Building dav1d ${DAV1D_VERSION}"
    echo "=========================================="

    for ABI in $ANDROID_ABIS; do
        echo "--- dav1d $ABI ---"

        case $ABI in
            arm64-v8a)  T=aarch64-linux-android21-; ARCH=aarch64; ASM=true ;;
            armeabi-v7a) T=armv7a-linux-androideabi21-; ARCH=arm; ASM=true ;;
            x86)        T=i686-linux-android21-; ARCH=x86; ASM=false ;;
            x86_64)     T=x86_64-linux-android21-; ARCH=x86_64; ASM=false ;;
        esac

        local DAV1D_BUILD=$BUILD_DIR/dav1d_build_$ABI
        rm -rf $DAV1D_BUILD && mkdir -p $DAV1D_BUILD

        # Create cross compile file for Meson
        cat > $DAV1D_BUILD/cross_file.ini <<EOF
[binaries]
c = '${TOOLCHAIN_PREFIX}/bin/${T}clang'
ar = '${TOOLCHAIN_PREFIX}/bin/llvm-ar'
strip = '${TOOLCHAIN_PREFIX}/bin/llvm-strip'

[host_machine]
system = 'android'
cpu_family = '${ARCH}'
cpu = '${ARCH}'
endian = 'little'
EOF

        # Configure Meson build with install prefix
        meson setup $DAV1D_BUILD $SOURCES_DIR/dav1d-${DAV1D_VERSION} \
          --cross-file=$DAV1D_BUILD/cross_file.ini \
          -Ddefault_library=static \
          -Denable_asm=$ASM \
          -Denable_tools=false -Denable_tests=false -Denable_examples=false \
          -Db_staticpic=true \
          -Dc_args="-fPIC -O3" \
          --prefix=$BUILD_DIR/external/$ABI \
          --libdir=lib \
          --includedir=include

        # Compile and install
        meson compile -C $DAV1D_BUILD
        meson install -C $DAV1D_BUILD

    done
}

function buildUavs3d() {
    echo "=========================================="
    echo "Building uavs3d ${UAVS3D_VERSION}"
    echo "=========================================="

    # Fix CMakeLists.txt issues for Android builds
    pushd $UAVS3D_DIR

    # Fix 1: Change -mfloat-abi=hard to -mfloat-abi=softfp for Android ARMv7
    sed -i 's/-mfloat-abi=hard/-mfloat-abi=softfp/g' source/CMakeLists.txt

    # Fix 2: Add i686 detection for Android x86 builds
    sed -i 's/"${CMAKE_SYSTEM_PROCESSOR}" STREQUAL "i386" OR/"${CMAKE_SYSTEM_PROCESSOR}" STREQUAL "i386" OR\n       "${CMAKE_SYSTEM_PROCESSOR}" STREQUAL "i686" OR/g' source/CMakeLists.txt

    # Fix 3: Update cmake_minimum_required to avoid deprecation warning
    sed -i 's/cmake_minimum_required(VERSION 3.1)/cmake_minimum_required(VERSION 3.5)/g' CMakeLists.txt

    popd

    for ABI in $ANDROID_ABIS; do
        echo "--- uavs3d $ABI ---"

        local UAVS3D_BUILD=$BUILD_DIR/uavs3d_build_$ABI
        rm -rf $UAVS3D_BUILD && mkdir -p $UAVS3D_BUILD

        pushd $UAVS3D_BUILD

        ${CMAKE_EXECUTABLE} $UAVS3D_DIR \
          -DANDROID_PLATFORM=${ANDROID_PLATFORM} \
          -DANDROID_ABI=$ABI \
          -DCMAKE_TOOLCHAIN_FILE=${ANDROID_NDK_HOME}/build/cmake/android.toolchain.cmake \
          -DCMAKE_INSTALL_PREFIX=$BUILD_DIR/external/$ABI \
          -DCMAKE_SHARED_LINKER_FLAGS="-Wl,-z,max-page-size=16384" \
          -DCOMPILE_10BIT=1 \
          -DBUILD_SHARED_LIBS=0 \
          -DCMAKE_BUILD_TYPE=Release

        ${CMAKE_EXECUTABLE} --build . --config Release
        ${CMAKE_EXECUTABLE} --install . --strip

        # Fix pkg-config file: remove -lpthread which doesn't exist on Android
        local PC_FILE=$BUILD_DIR/external/$ABI/lib/pkgconfig/uavs3d.pc
        if [ -f "$PC_FILE" ]; then
            sed -i 's/-lpthread//g' "$PC_FILE"
            echo "Fixed uavs3d pkg-config file: removed -lpthread"
        fi

        popd
    done
}

function buildFfmpeg() {
  pushd $FFMPEG_DIR
  EXTRA_BUILD_CONFIGURATION_FLAGS=""
  COMMON_OPTIONS=""

  # Add enabled decoders to FFmpeg build configuration
  for decoder in $ENABLED_DECODERS; do
    COMMON_OPTIONS="${COMMON_OPTIONS} --enable-decoder=${decoder}"
  done

  # Add parsers for specific decoders
  for decoder in $ENABLED_DECODERS; do
    case $decoder in
      h264|hevc|mpeg2video|mpeg1video|mpeg4|vp8|vp9|av1|avs3)
        COMMON_OPTIONS="${COMMON_OPTIONS} --enable-parser=${decoder}"
        ;;
    esac
  done

  # Enable av3a parser for AVS3/uavs3d support
  COMMON_OPTIONS="${COMMON_OPTIONS} --enable-parser=av3a"

  # Apply patches to FFmpeg source if any
  if [ -d "$PATCHES_DIR/ffmpeg" ]; then
    for patch_file in $PATCHES_DIR/ffmpeg/*.patch; do
      if [ -f "$patch_file" ]; then
        echo "Applying FFmpeg patch: $patch_file"
        patch -p1 -N < "$patch_file" || true
      fi
    done
  fi

  # Build FFmpeg for each architecture and platform
  for ABI in $ANDROID_ABIS; do

    # Set up environment variables
    case $ABI in
    armeabi-v7a)
      TOOLCHAIN=armv7a-linux-androideabi21-
      CPU=armv7-a
      ARCH=arm
      # Enable NEON and ASM for ARM architectures
      EXTRA_BUILD_CONFIGURATION_FLAGS="--enable-neon --enable-asm --enable-inline-asm"
      ;;
    arm64-v8a)
      TOOLCHAIN=aarch64-linux-android21-
      CPU=armv8-a
      ARCH=aarch64
      # Enable NEON and ASM for ARM architectures
      EXTRA_BUILD_CONFIGURATION_FLAGS="--enable-neon --enable-asm --enable-inline-asm"
      ;;
    x86)
      TOOLCHAIN=i686-linux-android21-
      CPU=i686
      ARCH=i686
      # Disable NEON and ASM for x86
      EXTRA_BUILD_CONFIGURATION_FLAGS="--disable-neon --disable-asm --disable-inline-asm"
      ;;
    x86_64)
      TOOLCHAIN=x86_64-linux-android21-
      CPU=x86_64
      ARCH=x86_64
      # Disable NEON and ASM for x86_64
      EXTRA_BUILD_CONFIGURATION_FLAGS="--disable-neon --disable-asm --disable-inline-asm"
      ;;
    *)
      echo "Unsupported architecture: $ABI"
      exit 1
      ;;
    esac

    # Referencing dependencies without pkgconfig
    DEP_CFLAGS="-I$BUILD_DIR/external/$ABI/include"
    DEP_LD_FLAGS="-L$BUILD_DIR/external/$ABI/lib"
    # Set PKG_CONFIG environment variables to find dav1d and uavs3d
    export PKG_CONFIG_PATH="$BUILD_DIR/external/$ABI/lib/pkgconfig"
    export PKG_CONFIG_LIBDIR="$BUILD_DIR/external/$ABI/lib/pkgconfig"

    # Configure FFmpeg build (static linking for independent .so)
    # Note: No --enable-libvpx, using built-in VP8/VP9 decoders instead
    ./configure \
      --prefix=$BUILD_DIR/$ABI \
      --enable-cross-compile \
      --arch=$ARCH \
      --cpu=$CPU \
      --cross-prefix="${TOOLCHAIN_PREFIX}/bin/$TOOLCHAIN" \
      --nm="${TOOLCHAIN_PREFIX}/bin/llvm-nm" \
      --ar="${TOOLCHAIN_PREFIX}/bin/llvm-ar" \
      --ranlib="${TOOLCHAIN_PREFIX}/bin/llvm-ranlib" \
      --strip="${TOOLCHAIN_PREFIX}/bin/llvm-strip" \
      --extra-cflags="-O3 -fPIC $DEP_CFLAGS" \
      --extra-ldflags="$DEP_LD_FLAGS -Wl,-z,max-page-size=16384" \
      --pkg-config="$(which pkg-config)" \
      --target-os=android \
      --enable-pic \
      --disable-shared \
      --enable-static \
      --disable-doc \
      --disable-programs \
      --disable-everything \
      --disable-vulkan \
      --disable-avdevice \
      --disable-postproc \
      --disable-avfilter \
      --disable-symver \
      --enable-swresample \
      --disable-avformat \
      --enable-libdav1d \
      --enable-libuavs3d \
      --enable-zlib \
      --extra-ldexeflags=-pie \
      --disable-v4l2-m2m \
      ${EXTRA_BUILD_CONFIGURATION_FLAGS} \
      ${COMMON_OPTIONS}

    # Build FFmpeg
    echo "Building FFmpeg for $ARCH..."
    make clean
    make -j$JOBS
    make install

    OUTPUT_LIB=${OUTPUT_DIR}/lib/${ABI}
    mkdir -p "${OUTPUT_LIB}"

    # Copy FFmpeg static libraries
    cp "${BUILD_DIR}"/"${ABI}"/lib/*.a "${OUTPUT_LIB}/"

    # Copy dependency static libraries (dav1d, uavs3d)
    if [ -d "$BUILD_DIR/external/$ABI/lib" ]; then
      for dep_lib in "$BUILD_DIR/external/$ABI/lib"/libdav1d.a "$BUILD_DIR/external/$ABI/lib"/libuavs3d.a; do
        if [ -f "$dep_lib" ]; then
          cp "$dep_lib" "${OUTPUT_LIB}/"
        fi
      done
    fi

    OUTPUT_HEADERS=${OUTPUT_DIR}/include/${ABI}
    mkdir -p "${OUTPUT_HEADERS}"
    cp -r "${BUILD_DIR}"/"${ABI}"/include/* "${OUTPUT_HEADERS}"

  done
  popd
}

if [[ ! -d "$OUTPUT_DIR" ]]; then
  # Download dav1d source code if it doesn't exist
  if [[ ! -d "$DAV1D_DIR" ]]; then
    downloadDav1d
  fi

  # Download uavs3d source code if it doesn't exist
  if [[ ! -d "$UAVS3D_DIR" ]]; then
    downloadUavs3d
  fi

  # Download Ffmpeg source code if it doesn't exist
  if [[ ! -d "$FFMPEG_DIR" ]]; then
    downloadFfmpeg
  fi

  # Building library
  buildDav1d
  buildUavs3d
  buildFfmpeg
fi

#!/usr/bin/env bash

set -euo pipefail

# Keep the build variables and manifest entries in sync.
DEPENDENCY_VERSIONS=(
  FFMPEG_VERSION=9.1
  LIBASS_VERSION=0.17.5
  FREETYPE_VERSION=2.15.0
  FRIBIDI_VERSION=1.0.18
  HARFBUZZ_VERSION=15.2.0
  LIBUNIBREAK_VERSION=8.0.1
  CURL_VERSION=8.24.0
  AWSLC_VERSION=5.18.0
  AWSLC_COMMIT=aab3ef02096e74352532e22ed1664588d65aad90
  LIBSMB2_VERSION=7.0.0
)
readonly "${DEPENDENCY_VERSIONS[@]}"

DEPLOYMENT_TARGET_IOS="${DEPLOYMENT_TARGET_IOS:-15.0}"
DEPLOYMENT_TARGET_TVOS="${DEPLOYMENT_TARGET_TVOS:-17.0}"
DEPLOYMENT_TARGET_MACOS="${DEPLOYMENT_TARGET_MACOS:-10.15}"
JOBS="${JOBS:-$(sysctl -n hw.logicalcpu 2>/dev/null || echo 4)}"

SCRIPTS_DIR="$(cd "$(dirname "$0")" && pwd)"
PACKAGE_DIR="$(dirname "$SCRIPTS_DIR")"
BUILD_DIR="${BUILD_DIR:-$SCRIPTS_DIR/build}"
SOURCES_DIR="$BUILD_DIR/sources"
WORK_DIR="$BUILD_DIR/work"
INSTALL_DIR="$BUILD_DIR/install"
PRODUCTS_DIR="$BUILD_DIR/package/Frameworks"

PLATFORMS=("MacOSX" "iPhoneOS" "iPhoneSimulator" "AppleTVOS" "AppleTVSimulator")
STATIC_LIBS=("libavcodec" "libavfilter" "libavformat" "libavutil" "libswresample" "libswscale" "libavdevice"
  libass libfreetype libfribidi libharfbuzz libunibreak libcurl libssl libcrypto)

require_tool() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "error: missing required tool '$1'" >&2
    echo "install prerequisites with: brew install meson ninja pkg-config yasm nasm" >&2
    exit 1
  fi
}

download_source() {
  local name="$1" version="$2" url="$3" checksum="$4"
  local source_dir="$SOURCES_DIR/$name-$version" archive="$BUILD_DIR/archives/$name-$version.tar.${url##*.}"
  mkdir -p "$BUILD_DIR/archives"
  if [ ! -f "$archive" ]; then
    curl -fsSL --retry 4 "$url" -o "$archive"
  fi
  echo "$checksum  $archive" | shasum -a 256 -c -
  rm -rf "$source_dir"
  mkdir -p "$source_dir"
  tar -xf "$archive" -C "$source_dir" --strip-components=1
}

download_freetype_source() {
  local version="$1"
  local source_dir="$SOURCES_DIR/freetype-$version"
  local tag="VER-${version//./-}"
  local repo="https://github.com/freetype/freetype.git"

  if [ -d "$source_dir" ] && [ ! -d "$source_dir/.git" ]; then
    rm -rf "$source_dir"
  fi

  if [ ! -d "$source_dir" ]; then
    mkdir -p "$SOURCES_DIR"
    echo "cloning freetype $version"
    git clone --depth 1 --branch "$tag" "$repo" "$source_dir"
  fi

  test "$(git -C "$source_dir" rev-parse HEAD)" = 37515cf56ba3349656049edbed89ffc6f6466f2d
  if [ ! -x "$source_dir/builds/unix/configure" ]; then
    pushd "$source_dir" >/dev/null
    ./autogen.sh
    popd >/dev/null
  fi
}

download_sources() {
  download_source "ffmpeg" "$FFMPEG_VERSION" "https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VERSION.tar.xz" \
    1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433
  download_source "libass" "$LIBASS_VERSION" "https://github.com/libass/libass/releases/download/$LIBASS_VERSION/libass-$LIBASS_VERSION.tar.xz" \
    2dca25c0e0c837ddf00b52011b3f82cac1e4ddd3ad018227806b0c2288864acc
  download_freetype_source "$FREETYPE_VERSION"
  download_source "fribidi" "$FRIBIDI_VERSION" "https://github.com/fribidi/fribidi/releases/download/v$FRIBIDI_VERSION/fribidi-$FRIBIDI_VERSION.tar.xz" \
    1de5e8073d035388b71d0b2d452b1da1f8caeea8a7702997b401fe1b6250727f
  download_source "harfbuzz" "$HARFBUZZ_VERSION" "https://github.com/harfbuzz/harfbuzz/releases/download/$HARFBUZZ_VERSION/harfbuzz-$HARFBUZZ_VERSION.tar.xz" \
    e2ec49090744383cdbe7df808c1cedaafba06a97be8dc4211fe546ba585f12cb
  download_source "libunibreak" "$LIBUNIBREAK_VERSION" "https://github.com/adah1972/libunibreak/releases/download/libunibreak_${LIBUNIBREAK_VERSION//./_}/libunibreak-$LIBUNIBREAK_VERSION.tar.gz" \
    ac0dcc96c395bc86ff7f86f6b91d8b45bc8c39db775f3f1e73f947a11520737b
  download_source curl "$CURL_VERSION" "https://github.com/curl/curl/releases/download/curl-${CURL_VERSION//./_}/curl-$CURL_VERSION.tar.xz" \
    fc2186817a3966cc99567da5d7284bcd5ed0538d654a634f666ebeeeebe4b174
  local awslc="$SOURCES_DIR/aws-lc-$AWSLC_VERSION"
  if [[ ! -d "$awslc/.git" ]]; then
    git clone --depth 1 --branch "v$AWSLC_VERSION" https://github.com/aws/aws-lc.git "$awslc"
  fi
  test "$(git -C "$awslc" rev-parse HEAD)" = "$AWSLC_COMMIT"
  download_source libsmb2 "$LIBSMB2_VERSION" "https://github.com/sahlberg/libsmb2/archive/refs/tags/libsmb2-$LIBSMB2_VERSION.tar.gz" \
    494c238c7b067781d5ceaa89bb588add88d3e6ad3733fb1f65d296ac23fc5590
}

sdk_name() {
  case "$1" in
    MacOSX) echo "macosx" ;;
    iPhoneOS) echo "iphoneos" ;;
    iPhoneSimulator) echo "iphonesimulator" ;;
    AppleTVOS) echo "appletvos" ;;
    AppleTVSimulator) echo "appletvsimulator" ;;
    *) echo "error: unsupported platform $1" >&2; exit 1 ;;
  esac
}

archs_for_platform() {
  case "$1" in
    MacOSX|iPhoneSimulator|AppleTVSimulator) echo "arm64 x86_64" ;;
    iPhoneOS|AppleTVOS) echo "arm64" ;;
    *) echo "error: unsupported platform $1" >&2; exit 1 ;;
  esac
}

deployment_flag() {
  case "$1" in
    MacOSX) echo "-mmacosx-version-min=$DEPLOYMENT_TARGET_MACOS" ;;
    iPhoneOS) echo "-miphoneos-version-min=$DEPLOYMENT_TARGET_IOS" ;;
    iPhoneSimulator) echo "-mios-simulator-version-min=$DEPLOYMENT_TARGET_IOS" ;;
    AppleTVOS) echo "-mtvos-version-min=$DEPLOYMENT_TARGET_TVOS" ;;
    AppleTVSimulator) echo "-mtvos-simulator-version-min=$DEPLOYMENT_TARGET_TVOS" ;;
    *) echo "error: unsupported platform $1" >&2; exit 1 ;;
  esac
}

host_for_arch() {
  case "$1" in
    arm64) echo "aarch64-apple-darwin" ;;
    x86_64) echo "x86_64-apple-darwin" ;;
    *) echo "error: unsupported arch $1" >&2; exit 1 ;;
  esac
}

meson_cpu_family() {
  case "$1" in
    arm64) echo "aarch64" ;;
    x86_64) echo "x86_64" ;;
    *) echo "error: unsupported arch $1" >&2; exit 1 ;;
  esac
}

write_meson_cross_file() {
  local platform="$1"
  local arch="$2"
  local prefix="$3"
  local file="$4"
  local sdk
  local sdkroot
  local min_flag
  local cpu_family

  sdk="$(sdk_name "$platform")"
  sdkroot="$(xcrun --sdk "$sdk" --show-sdk-path)"
  min_flag="$(deployment_flag "$platform")"
  cpu_family="$(meson_cpu_family "$arch")"

  cat >"$file" <<EOF
[binaries]
c = ['xcrun', '--sdk', '$sdk', 'clang']
cpp = ['xcrun', '--sdk', '$sdk', 'clang++']
ar = ['xcrun', '--sdk', '$sdk', 'ar']
strip = ['xcrun', '--sdk', '$sdk', 'strip']
pkgconfig = 'pkg-config'
pkg-config = 'pkg-config'

[built-in options]
c_args = ['-arch', '$arch', '$min_flag', '-isysroot', '$sdkroot', '-I$prefix/include', '-I$prefix/include/freetype2']
cpp_args = ['-arch', '$arch', '$min_flag', '-isysroot', '$sdkroot', '-I$prefix/include', '-I$prefix/include/freetype2']
c_link_args = ['-arch', '$arch', '$min_flag', '-isysroot', '$sdkroot', '-L$prefix/lib']
cpp_link_args = ['-arch', '$arch', '$min_flag', '-isysroot', '$sdkroot', '-L$prefix/lib']
pkg_config_path = '$prefix/lib/pkgconfig'

[host_machine]
system = 'darwin'
cpu_family = '$cpu_family'
cpu = '$arch'
endian = 'little'
EOF
}

# libsmb2 remains a replaceable dynamic framework. Do not link it into libcurl.
build_smb2() {
  local platform="$1" arch="$2" prefix="$3" sdk src="$SOURCES_DIR/libsmb2-$LIBSMB2_VERSION"
  sdk="$(sdk_name "$platform")"
  mkdir -p "$prefix/lib" "$prefix/include/libsmb2"
  xcrun --sdk "$sdk" clang -Os -arch "$arch" "$(deployment_flag "$platform")" \
    -isysroot "$(xcrun --sdk "$sdk" --show-sdk-path)" -dynamiclib \
    -install_name '@rpath/libsmb2.framework/libsmb2' -current_version "$LIBSMB2_VERSION" \
    -DHAVE_CONFIG_H=1 '-D_U_=__attribute__((unused))' -DHAVE_COMMONCRYPTO_COMMONCRYPTOR_H=1 \
    -I"$src/include" -I"$src/include/apple" -I"$src/include/smb2" -I"$src/lib" \
    "$src"/lib/*.c -o "$prefix/lib/libsmb2"
  for header in smb2.h smb2-errors.h libsmb2.h libsmb2-raw.h libsmb2-share-enum.h; do
    sed 's|#include <smb2/|#include <libsmb2/|g' "$src/include/smb2/$header" > "$prefix/include/libsmb2/$header"
  done
  cat > "$prefix/include/libsmb2/libsmb2_module.h" <<'HEADER'
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>
#include <time.h>
#include <libsmb2/smb2.h>
#include <libsmb2/libsmb2.h>
#include <libsmb2/libsmb2-raw.h>
HEADER
}

build_awslc() {
  local platform="$1" arch="$2" prefix="$3" sdk system min
  local build="$WORK_DIR/$platform-$arch/aws-lc"
  sdk="$(sdk_name "$platform")"
  case "$platform" in
    MacOSX) system=Darwin; min="$DEPLOYMENT_TARGET_MACOS" ;;
    iPhone*) system=iOS; min="$DEPLOYMENT_TARGET_IOS" ;;
    AppleTV*) system=tvOS; min="$DEPLOYMENT_TARGET_TVOS" ;;
  esac
  cmake -S "$SOURCES_DIR/aws-lc-$AWSLC_VERSION" -B "$build" -G Ninja \
    -DCMAKE_SYSTEM_NAME="$system" -DCMAKE_OSX_ARCHITECTURES="$arch" \
    -DCMAKE_OSX_SYSROOT="$(xcrun --sdk "$sdk" --show-sdk-path)" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$min" -DCMAKE_INSTALL_PREFIX="$prefix" \
    -DCMAKE_BUILD_TYPE=MinSizeRel -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -DBUILD_SHARED_LIBS=OFF -DBUILD_LIBSSL=ON -DBUILD_TESTING=OFF -DBUILD_TOOL=OFF \
    -DOPENSSL_SMALL=ON -DDISABLE_GO=ON -DENABLE_SOURCE_MODIFICATION=OFF
  cmake --build "$build" --parallel "$JOBS" --target install
  grep -q 'define OPENSSL_IS_AWSLC' "$prefix/include/openssl/base.h"
  test -s "$prefix/lib/libssl.a" && test -s "$prefix/lib/libcrypto.a"
}

build_curl() {
  local platform="$1"
  local arch="$2"
  local prefix="$3"
  local source="$SOURCES_DIR/curl-$CURL_VERSION"
  local build="$WORK_DIR/$platform-$arch/curl"
  local sdk
  local sdkroot
  local cflags
  local ldflags
  local cc

  sdk="$(sdk_name "$platform")"
  sdkroot="$(xcrun --sdk "$sdk" --show-sdk-path)"
  cflags="-Os -arch $arch $(deployment_flag "$platform") -isysroot $sdkroot -I$prefix/include"
  ldflags="-arch $arch $(deployment_flag "$platform") -isysroot $sdkroot -L$prefix/lib"
  cc="xcrun --sdk $sdk clang"

  # --with-openssl selects the API; the isolated prefix contains only AWS-LC.
  echo "building curl $CURL_VERSION for $platform $arch"
  rm -rf "$build"
  mkdir -p "$build"

  pushd "$build" >/dev/null
  env \
    CC="$cc" \
    AR="$(xcrun --sdk "$sdk" --find ar)" \
    RANLIB="$(xcrun --sdk "$sdk" --find ranlib)" \
    PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig" \
    PKG_CONFIG_PATH="$prefix/lib/pkgconfig" \
    CFLAGS="$cflags" \
    CPPFLAGS="$cflags" \
    LDFLAGS="$ldflags" \
    LIBS="-lssl -lcrypto -lc++ -lz -framework Security -framework CoreFoundation -framework SystemConfiguration" \
    "$source/configure" \
      --host="$(host_for_arch "$arch")" \
      --prefix="$prefix" \
      --disable-shared \
      --enable-static \
      --disable-debug \
      --disable-dependency-tracking \
      --disable-manual \
      --enable-ipv6 \
      --enable-ftp \
      --disable-file \
      --disable-ldap \
      --disable-ldaps \
      --disable-rtsp \
      --disable-dict \
      --disable-telnet \
      --disable-tftp \
      --disable-pop3 \
      --disable-imap \
      --disable-smtp \
      --disable-gopher \
      --disable-mqtt \
      --disable-websockets \
      --without-brotli \
      --without-zstd \
      --without-nghttp2 \
      --without-nghttp3 \
      --without-ngtcp2 \
      --without-libidn2 \
      --without-libpsl \
      --without-libssh2 \
      --without-gnutls \
      --without-mbedtls \
      --without-wolfssl \
      --without-ca-bundle \
      --without-ca-path \
      --with-apple-sectrust \
      --with-openssl="$prefix"
  grep -A 4 'checking for AWS-LC' config.log | grep 'result: yes'
  grep -qx '#define USE_APPLE_SECTRUST 1' lib/curl_config.h
  grep -qx '#define USE_OPENSSL 1' lib/curl_config.h
  make -C lib -j"$JOBS"
  make -C lib install
  make -C include install
  make install-pkgconfigDATA
  # FFmpeg uses static pkg-config in isolation. Apple's SDK provides zlib but
  # not zlib.pc. Specify our exact link dependencies, never Homebrew libraries.
  sed -i '' -e 's/^Requires\.private:.*/Requires.private:/' \
    -e 's/^Requires:.*/Requires:/' \
    -e 's/^Libs:.*/Libs: -L${libdir} -lcurl/' \
    -e 's/^Libs\.private:.*/Libs.private: -lssl -lcrypto -lc++ -lz -framework CoreFoundation -framework CoreServices -framework Security -framework SystemConfiguration/' \
    "$prefix/lib/pkgconfig/libcurl.pc"
  PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig" PKG_CONFIG_PATH= pkg-config --static --libs libcurl
  popd >/dev/null
}

build_freetype() {
  local platform="$1"
  local arch="$2"
  local prefix="$3"
  local source="$SOURCES_DIR/freetype-$FREETYPE_VERSION"
  local build="$WORK_DIR/$platform-$arch/freetype"
  local sdk
  local sdkroot
  local cflags
  local cc

  sdk="$(sdk_name "$platform")"
  sdkroot="$(xcrun --sdk "$sdk" --show-sdk-path)"
  cflags="-arch $arch $(deployment_flag "$platform") -isysroot $sdkroot"
  cc="xcrun --sdk $sdk clang"

  rm -rf "$build"
  mkdir -p "$build"
  pushd "$build" >/dev/null
  env \
    CC="$cc" \
    AR="$(xcrun --sdk "$sdk" --find ar)" \
    RANLIB="$(xcrun --sdk "$sdk" --find ranlib)" \
    CFLAGS="$cflags" \
    LDFLAGS="$cflags" \
    "$source/configure" \
      --host="$(host_for_arch "$arch")" \
      --prefix="$prefix" \
      --disable-shared \
      --enable-static \
      --without-bzip2 \
      --without-brotli \
      --without-harfbuzz \
      --without-png \
      --without-zlib
  make -j"$JOBS"
  make install
  popd >/dev/null
}

build_meson_project() {
  local name="$1"
  local platform="$2"
  local arch="$3"
  local prefix="$4"
  local source="$5"
  shift 5

  local build="$WORK_DIR/$platform-$arch/$name"
  local cross_file="$WORK_DIR/$platform-$arch/$name-cross.ini"
  local sdk
  local sdkroot
  local common_flags

  sdk="$(sdk_name "$platform")"
  sdkroot="$(xcrun --sdk "$sdk" --show-sdk-path)"
  common_flags="-arch $arch $(deployment_flag "$platform") -isysroot $sdkroot -I$prefix/include -I$prefix/include/freetype2 -L$prefix/lib"

  rm -rf "$build"
  mkdir -p "$(dirname "$cross_file")"
  write_meson_cross_file "$platform" "$arch" "$prefix" "$cross_file"

  env \
    PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig" \
    PKG_CONFIG_PATH="$prefix/lib/pkgconfig" \
    CFLAGS="$common_flags" \
    LDFLAGS="$common_flags" \
    meson setup "$build" "$source" \
      --cross-file "$cross_file" \
      --prefix "$prefix" \
      --libdir lib \
      --buildtype release \
      --default-library static \
      "$@"

  ninja -C "$build"
  ninja -C "$build" install
}

build_fribidi() {
  build_meson_project \
    "fribidi" "$1" "$2" "$3" "$SOURCES_DIR/fribidi-$FRIBIDI_VERSION" \
    -Ddeprecated=false \
    -Ddocs=false \
    -Dtests=false \
    -Dbin=false
}

build_harfbuzz() {
  build_meson_project \
    "harfbuzz" "$1" "$2" "$3" "$SOURCES_DIR/harfbuzz-$HARFBUZZ_VERSION" \
    -Dglib=disabled \
    -Dgobject=disabled \
    -Dcairo=disabled \
    -Dpng=disabled -Dgpu=disabled -Draster=disabled -Dvector=disabled -Dsubset=disabled \
    -Dchafa=disabled \
    -Dicu=disabled \
    -Dgraphite=disabled \
    -Dgraphite2=disabled \
    -Dfreetype=disabled \
    -Dcoretext=disabled \
    -Dtests=disabled \
    -Dintrospection=disabled \
    -Ddocs=disabled \
    -Dutilities=disabled
}

build_libunibreak() {
  local platform="$1"
  local arch="$2"
  local prefix="$3"
  local source="$SOURCES_DIR/libunibreak-$LIBUNIBREAK_VERSION"
  local build="$WORK_DIR/$platform-$arch/libunibreak"
  local sdk
  local sdkroot
  local cflags
  local cc

  sdk="$(sdk_name "$platform")"
  sdkroot="$(xcrun --sdk "$sdk" --show-sdk-path)"
  cflags="-arch $arch $(deployment_flag "$platform") -isysroot $sdkroot"
  cc="xcrun --sdk $sdk clang"

  rm -rf "$build"
  mkdir -p "$build"
  pushd "$build" >/dev/null
  env \
    CC="$cc" \
    AR="$(xcrun --sdk "$sdk" --find ar)" \
    RANLIB="$(xcrun --sdk "$sdk" --find ranlib)" \
    CFLAGS="$cflags" \
    LDFLAGS="$cflags" \
    "$source/configure" \
      --host="$(host_for_arch "$arch")" \
      --prefix="$prefix" \
      --disable-shared \
      --enable-static
  make -j"$JOBS"
  make install
  popd >/dev/null
}

build_libass() {
  build_meson_project \
    "libass" "$1" "$2" "$3" "$SOURCES_DIR/libass-$LIBASS_VERSION" \
    -Dlibunibreak=enabled \
    -Dfontconfig=disabled \
    -Dcoretext=enabled \
    -Dtest=disabled \
    -Dcompare=disabled \
    -Dprofile=disabled \
    -Dfuzz=disabled \
    -Dcheckasm=disabled
}

# FFmpeg can silently drop requested components when a dependency is missing.
# Check the generated configuration on every target, not just the host slice.
verify_playback_config() {
  local component
  local required=(
    H264_VIDEOTOOLBOX_HWACCEL HEVC_VIDEOTOOLBOX_HWACCEL
    H264_DECODER HEVC_DECODER AAC_DECODER AC3_DECODER EAC3_DECODER DCA_DECODER TRUEHD_DECODER
    ASS_DECODER SUBRIP_DECODER PGSSUB_DECODER DVBSUB_DECODER DVDSUB_DECODER
    MATROSKA_DEMUXER MOV_DEMUXER MPEGTS_DEMUXER HLS_DEMUXER ASS_DEMUXER SRT_DEMUXER
    FILE_PROTOCOL HTTP_PROTOCOL HTTPS_PROTOCOL TLS_PROTOCOL LIBCURL_PROTOCOL
    PCM_S16LE_ENCODER AAC_ENCODER HLS_MUXER MOV_MUXER MP4_MUXER MATROSKA_MUXER
    AAC_ADTSTOASC_BSF ASS_FILTER SUBTITLES_FILTER
  )
  if [ "$FFMPEG_VERSION" = 9.1 ]; then
    required+=(DOVI_SPLIT_BSF PCM_DVDA_DECODER WEBP_ANIM_DECODER WEBP_ANIM_DEMUXER)
  fi
  for component in "${required[@]}"; do
    if ! grep -qx "#define CONFIG_${component} 1" config_components.h; then
      echo "error: $1 $2 missing FFmpeg component: $component" >&2
      return 1
    fi
  done
}

build_ffmpeg() {
  local platform="$1"
  local arch="$2"
  local prefix="$3"
  local source="$SOURCES_DIR/ffmpeg-$FFMPEG_VERSION"
  local build="$WORK_DIR/$platform-$arch/ffmpeg"
  local sdk
  local sdkroot
  local cc
  local as
  local cflags
  local ldflags
  local extra_ldflags
  local configure_flags

  sdk="$(sdk_name "$platform")"
  sdkroot="$(xcrun --sdk "$sdk" --show-sdk-path)"
  cc="xcrun -sdk $sdk clang"
  cflags="-arch $arch $(deployment_flag "$platform") -isysroot $sdkroot -I$prefix/include -I$prefix/include/freetype2"
  ldflags="-arch $arch $(deployment_flag "$platform") -isysroot $sdkroot -L$prefix/lib"
  extra_ldflags="$ldflags -lass -lfreetype -lfribidi -lharfbuzz -lunibreak -lc++ -framework CoreText -framework CoreFoundation -framework CoreGraphics"

  if command -v gas-preprocessor.pl >/dev/null 2>&1; then
    if [ "$arch" = "x86_64" ]; then
      as="gas-preprocessor.pl -arch amd64 -- $cc"
    else
      as="gas-preprocessor.pl -arch aarch64 -- $cc"
    fi
  else
    as="$cc"
  fi

  configure_flags=(
    --target-os=darwin
    --arch="$arch"
    --cc="$cc"
    --as="$as"
    --enable-cross-compile
    --disable-debug
    --disable-programs
    --disable-doc
    --enable-pic
    # Keep the default demuxers, decoders, parsers and BSFs for arbitrary media.
    --enable-videotoolbox
    --enable-network
    --enable-securetransport
    --enable-avdevice
    --disable-devices
    # SPRMDecoder writes HLS/fMP4 with PCM fallback. Keep AAC as an alternative
    # and Matroska for StarPlayer's out-of-order subtitle fixture.
    --disable-encoders
    --enable-encoder=pcm_s16le,aac
    --disable-muxers
    --enable-muxer=hls,mp4,mov,mpegts,webvtt,matroska
    --enable-libcurl
    --enable-libass
    --disable-filters
    --enable-filter=ass,subtitles,scale
    --pkg-config-flags=--static
    --extra-cflags="$cflags"
    --extra-ldflags="$extra_ldflags"
    --prefix="$prefix"
  )

  case "$platform" in
    iPhoneOS|iPhoneSimulator)
      configure_flags+=(--disable-audiotoolbox)
      ;;
  esac

  rm -rf "$build"
  mkdir -p "$build"
  pushd "$build" >/dev/null
  env \
    PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig" \
    PKG_CONFIG_PATH="$prefix/lib/pkgconfig" \
    TMPDIR="${TMPDIR:-/tmp}" \
    "$source/configure" "${configure_flags[@]}" || {
      grep -E 'libcurl|curl_easy_init|undefined symbol|ld: |error:' ffbuild/config.log | tail -40
      exit 1
    }
  verify_playback_config "$platform" "$arch"
  make -j"$JOBS"
  make install
  popd >/dev/null
}

build_arch() {
  local platform="$1"
  local arch="$2"
  local prefix="$INSTALL_DIR/$platform/$arch"

  echo "building $platform $arch"
  rm -rf "$prefix"
  mkdir -p "$prefix"

  build_smb2 "$platform" "$arch" "$prefix"
  build_awslc "$platform" "$arch" "$prefix"
  build_curl "$platform" "$arch" "$prefix"
  build_freetype "$platform" "$arch" "$prefix"
  build_fribidi "$platform" "$arch" "$prefix"
  build_harfbuzz "$platform" "$arch" "$prefix"
  build_libunibreak "$platform" "$arch" "$prefix"
  build_libass "$platform" "$arch" "$prefix"
  build_ffmpeg "$platform" "$arch" "$prefix"

}

combined_library_path() {
  local lib="$1"
  local platform="$2"
  local first_arch
  local archs

  read -r -a archs <<<"$(archs_for_platform "$platform")"
  first_arch="${archs[0]}"

  if [ "${#archs[@]}" -eq 1 ]; then
    echo "$INSTALL_DIR/$platform/$first_arch/lib/$lib.a"
    return
  fi

  local output="$WORK_DIR/$platform/universal/lib/$lib.a"
  mkdir -p "$(dirname "$output")"
  lipo -create \
    "$INSTALL_DIR/$platform/arm64/lib/$lib.a" \
    "$INSTALL_DIR/$platform/x86_64/lib/$lib.a" \
    -output "$output"
  echo "$output"
}

headers_path() {
  local platform="$1"
  local lib="$2"
  local source
  local headers

  case "$lib" in
    libass|libcurl) lib="${lib#lib}" ;;
  esac
  case "$lib" in
    libav*|libsw*|ass|curl)
      source="$INSTALL_DIR/$platform/arm64/include/$lib"
      headers="$WORK_DIR/$platform/headers/$lib"
      rm -rf "$headers"
      mkdir -p "$headers/$lib"
      cp -R "$source/." "$headers/$lib/"
      echo "$headers"
      ;;
    *) return 0 ;;
  esac
}

platform_supports_library() {
  return 0
}

create_xcframework() {
  local lib="$1"
  local args=()
  local platform
  local library
  local headers

  echo "creating $lib.xcframework"
  for platform in "${PLATFORMS[@]}"; do
    if ! platform_supports_library "$platform" "$lib"; then
      continue
    fi

    library="$(combined_library_path "$lib" "$platform")"
    headers="$(headers_path "$platform" "$lib")"
    args+=(-library "$library")
    if [ -n "$headers" ]; then args+=(-headers "$headers"); fi
  done

  rm -rf "$PRODUCTS_DIR/$lib.xcframework"
  xcodebuild -create-xcframework "${args[@]}" -output "$PRODUCTS_DIR/$lib.xcframework"
}

create_smb2_framework() {
  local platform framework base resources min entry args=() binaries=()
  for platform in "${PLATFORMS[@]}"; do
    framework="$WORK_DIR/$platform/libsmb2.framework"
    rm -rf "$framework"
    base="$framework"
    resources="$base"
    case "$platform" in
      MacOSX)
        min="$DEPLOYMENT_TARGET_MACOS"
        base="$framework/Versions/A"
        resources="$base/Resources"
        mkdir -p "$resources"
        ln -s A "$framework/Versions/Current"
        for entry in libsmb2 Headers Modules Resources; do ln -s "Versions/Current/$entry" "$framework/$entry"; done ;;
      iPhone*) min="$DEPLOYMENT_TARGET_IOS" ;;
      AppleTV*) min="$DEPLOYMENT_TARGET_TVOS" ;;
    esac
    mkdir -p "$base/Modules"
    cp -R "$INSTALL_DIR/$platform/arm64/include/libsmb2" "$base/Headers"
    echo 'framework module libsmb2 [system] { umbrella header "libsmb2_module.h" export * }' > "$base/Modules/module.modulemap"
    binaries=("$INSTALL_DIR/$platform"/*/lib/libsmb2)
    lipo -create "${binaries[@]}" -output "$base/libsmb2"
    chmod 755 "$base/libsmb2"
    cat > "$resources/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>org.cffmpeg.libsmb2</string>
<key>CFBundleName</key><string>libsmb2</string>
<key>CFBundleExecutable</key><string>libsmb2</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>$LIBSMB2_VERSION</string>
<key>MinimumOSVersion</key><string>$min</string>
<key>CFBundleSupportedPlatforms</key><array><string>$platform</string></array>
</dict></plist>
PLIST
    args+=(-framework "$framework")
  done
  xcodebuild -create-xcframework "${args[@]}" -output "$PRODUCTS_DIR/libsmb2.xcframework"
}

install_frameworks() {
  # Keep the current package usable until all frameworks have been assembled.
  echo "installing frameworks in $PACKAGE_DIR/Frameworks"
  rm -rf "$PACKAGE_DIR/Frameworks"
  mv "$PRODUCTS_DIR" "$PACKAGE_DIR/Frameworks"
  (
    cd "$PACKAGE_DIR"
    printf '%s\n' "${DEPENDENCY_VERSIONS[@]}"
    echo 'libcurl TLS: AWS-LC + Apple SecTrust'
    find Frameworks -type f \( -name '*.a' -o -name libsmb2 \) -print0 | sort -z | xargs -0 shasum -a 256
  ) > "$SCRIPTS_DIR/manifest.txt"
}

main() {
  if [[ "${1:-}" == version ]]; then
    echo "$FFMPEG_VERSION"
    return
  fi
  if [[ "${1:-}" != package ]]; then
    for tool in curl git tar make xcodebuild xcrun lipo autoconf aclocal glibtoolize pkg-config meson ninja cmake; do
      require_tool "$tool"
    done
    download_sources
    if [[ "${1:-}" == slice ]]; then
      sdk_name "$2" >/dev/null
      host_for_arch "$3" >/dev/null
      build_arch "$2" "$3"
      return
    fi
    for platform in "${PLATFORMS[@]}"; do
      read -r -a archs <<<"$(archs_for_platform "$platform")"
      for arch in "${archs[@]}"; do build_arch "$platform" "$arch"; done
    done
  fi
  rm -rf "$PRODUCTS_DIR"
  mkdir -p "$PRODUCTS_DIR"
  for lib in "${STATIC_LIBS[@]}"; do create_xcframework "$lib"; done
  create_smb2_framework
  install_frameworks
}

main "$@"

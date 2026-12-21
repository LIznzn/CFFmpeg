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
    "$src"/lib/*.c "$ROOT_DIR/Scripts/smb2_state.c" -o "$prefix/lib/libsmb2"
  for header in smb2.h smb2-errors.h libsmb2.h libsmb2-raw.h libsmb2-share-enum.h; do
    sed 's|#include <smb2/|#include <libsmb2/|g' "$src/include/smb2/$header" > "$prefix/include/libsmb2/$header"
  done
  cp "$ROOT_DIR/Scripts/smb2_state.h" "$prefix/include/libsmb2/"
  cat > "$prefix/include/libsmb2/libsmb2_module.h" <<'HEADER'
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>
#include <time.h>
#include <libsmb2/smb2.h>
#include <libsmb2/libsmb2.h>
#include <libsmb2/libsmb2-raw.h>
#include <libsmb2/smb2_state.h>
HEADER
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

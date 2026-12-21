# libsmb2 remains a replaceable dynamic framework. Do not link it into libcurl.
build_smb2() {
  local platform="$1" arch="$2" prefix="$3" sdk src="$SOURCES_DIR/libsmb2-$LIBSMB2_VERSION"
  sdk="$(sdk_name "$platform")"
  mkdir -p "$prefix/lib" "$prefix/include/SMB2"
  xcrun --sdk "$sdk" clang -Os -arch "$arch" "$(deployment_flag "$platform")" \
    -isysroot "$(xcrun --sdk "$sdk" --show-sdk-path)" -dynamiclib \
    -install_name '@rpath/SMB2.framework/SMB2' -current_version "$LIBSMB2_VERSION" \
    -DHAVE_CONFIG_H=1 '-D_U_=__attribute__((unused))' -DHAVE_COMMONCRYPTO_COMMONCRYPTOR_H=1 \
    -I"$src/include" -I"$src/include/apple" -I"$src/include/smb2" -I"$src/lib" \
    "$src"/lib/*.c "$ROOT_DIR/Scripts/smb2_state.c" -o "$prefix/lib/SMB2"
  for header in smb2.h smb2-errors.h libsmb2.h libsmb2-raw.h libsmb2-share-enum.h; do
    sed 's|#include <smb2/|#include <SMB2/|g' "$src/include/smb2/$header" > "$prefix/include/SMB2/$header"
  done
  cp "$ROOT_DIR/Scripts/smb2_state.h" "$prefix/include/SMB2/"
  cat > "$prefix/include/SMB2/SMB2Module.h" <<'HEADER'
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>
#include <time.h>
#include <SMB2/smb2.h>
#include <SMB2/libsmb2.h>
#include <SMB2/libsmb2-raw.h>
#include <SMB2/smb2_state.h>
HEADER
}

create_smb2_framework() {
  local platform framework base resources min entry args=() binaries=()
  for platform in "${PLATFORMS[@]}"; do
    framework="$WORK_DIR/$platform/SMB2.framework"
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
        for entry in SMB2 Headers Modules Resources; do ln -s "Versions/Current/$entry" "$framework/$entry"; done ;;
      iPhone*) min="$DEPLOYMENT_TARGET_IOS" ;;
      AppleTV*) min="$DEPLOYMENT_TARGET_TVOS" ;;
    esac
    mkdir -p "$base/Modules"
    cp -R "$INSTALL_DIR/$platform/arm64/include/SMB2" "$base/Headers"
    echo 'framework module SMB2 [system] { umbrella header "SMB2Module.h" export * }' > "$base/Modules/module.modulemap"
    binaries=("$INSTALL_DIR/$platform"/*/lib/SMB2)
    lipo -create "${binaries[@]}" -output "$base/SMB2"
    chmod 755 "$base/SMB2"
    cat > "$resources/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>org.cffmpeg.SMB2</string>
<key>CFBundleName</key><string>SMB2</string>
<key>CFBundleExecutable</key><string>SMB2</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>$LIBSMB2_VERSION</string>
<key>MinimumOSVersion</key><string>$min</string>
<key>CFBundleSupportedPlatforms</key><array><string>$platform</string></array>
</dict></plist>
PLIST
    args+=(-framework "$framework")
  done
  xcodebuild -create-xcframework "${args[@]}" -output "$PRODUCTS_DIR/SMB2.xcframework"
}

openssl_target() {
  local platform="$1"
  local arch="$2"

  case "$platform-$arch" in
    MacOSX-arm64|AppleTVOS-arm64|AppleTVSimulator-arm64) echo "darwin64-arm64-cc" ;;
    MacOSX-x86_64|AppleTVSimulator-x86_64) echo "darwin64-x86_64-cc" ;;
    iPhoneOS-arm64) echo "ios64-xcrun" ;;
    iPhoneSimulator-arm64|iPhoneSimulator-x86_64) echo "iossimulator-xcrun" ;;
    *) echo "error: unsupported OpenSSL target $platform $arch" >&2; exit 1 ;;
  esac
}

build_openssl() {
  local platform="$1"
  local arch="$2"
  local prefix="$3"
  local source="$SOURCES_DIR/openssl-$OPENSSL_VERSION"
  local build="$WORK_DIR/$platform-$arch/openssl"
  local sdk
  local sdkroot
  local cflags
  local target

  sdk="$(sdk_name "$platform")"
  sdkroot="$(xcrun --sdk "$sdk" --show-sdk-path)"
  cflags="-Os -arch $arch $(deployment_flag "$platform") -isysroot $sdkroot"
  target="$(openssl_target "$platform" "$arch")"

  echo "building OpenSSL $OPENSSL_VERSION for $platform $arch"
  rm -rf "$build"
  mkdir -p "$build"
  cp -R "$source/." "$build/"

  pushd "$build" >/dev/null
  env \
    CC="xcrun --sdk $sdk clang" \
    AR="$(xcrun --sdk "$sdk" --find ar)" \
    RANLIB="$(xcrun --sdk "$sdk" --find ranlib)" \
    CFLAGS="$cflags" \
    LDFLAGS="$cflags" \
    ./Configure \
      "$target" \
      --libdir=lib \
      no-shared \
      no-dso \
      no-tests \
      no-apps \
      no-docs \
      --prefix="$prefix" \
      --openssldir="$prefix/ssl"
  make -j"$JOBS"
  make install_sw
  popd >/dev/null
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
    LIBS="-lssl -lcrypto -lz -framework Security -framework CoreFoundation -framework SystemConfiguration" \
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
  grep -qx '#define USE_APPLE_SECTRUST 1' lib/curl_config.h
  grep -qx '#define USE_OPENSSL 1' lib/curl_config.h
  make -C lib -j"$JOBS"
  make -C lib install
  make -C include install
  make install-pkgconfigDATA
  popd >/dev/null
}

#!/bin/bash
# Builds the three libraries Lock it uses to keep the 25th word on a
# YubiKey (docs/passphrase.md, section 6), as static libraries for Apple
# silicon, macOS 13, from pinned sources:
#   libfido2 1.17.0  (Yubico, BSD-2)       git tag, commit pinned below
#   libcbor  0.14.1  (MIT)                 git tag, commit pinned below
#   OpenSSL  3.5.9   (Apache-2.0, LTS)     release tarball, SHA-256 pinned below
# zlib is macOS's own (the SDK's libz), nothing is downloaded for it.
#
# Output (not in git): FIDO/lib/*.a and FIDO/include/. Their SHA-256 go into
# FIDO/lib.sha256 (in git), which the build checks. Run from the repository
# root:   scripts/build-fido.sh
# Needs: Xcode command line tools, cmake, pkg-config (pkgconf), perl, git.
set -euo pipefail

LIBFIDO2_TAG=1.17.0
LIBFIDO2_COMMIT=b974e7cf2ee7392134cc12c08b76a068cf250dd8
LIBCBOR_TAG=v0.14.1          # security fix release of 14 Nov 2026 (GHSA-frh9-3gqx-pqg2, GHSA-pj89-8hch-p7vp)
LIBCBOR_COMMIT=4218162778124ab87b108bac3456aecd6d9d1938
OPENSSL_VERSION=3.5.9
OPENSSL_SHA256=603f5602e2eef00d77fbd429d34dcd5822bb301757a1bc9cdb24c670f1eb859a
MACOS_MIN=13.0
ARCH=arm64

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
F="$ROOT/FIDO"
SRC="$F/src"; BUILD="$F/build"; PREFIX="$F/build/prefix"
mkdir -p "$SRC" "$BUILD"
for tool in cmake pkg-config perl git make; do
  command -v "$tool" >/dev/null || { echo "build-fido: $tool is missing."; exit 1; }
done

# Same input, same output: no dates in archives, no build paths in objects.
export ZERO_AR_DATE=1
# OpenSSL writes its build time into libcrypto; a fixed time
# (2026-11-10 00:00 UTC, chosen once) keeps it the same on every build.
export SOURCE_DATE_EPOCH=1794268800
export MACOSX_DEPLOYMENT_TARGET="$MACOS_MIN"
CFLAGS_COMMON="-arch $ARCH -mmacosx-version-min=$MACOS_MIN -O2 -ffile-prefix-map=$SRC=. -ffile-prefix-map=$BUILD=."

checkout() { # name url tag commit
  local dir="$SRC/$1"
  if [ ! -d "$dir/.git" ]; then git clone -q --depth 1 --branch "$3" "$2" "$dir"; fi
  local got; got="$(git -C "$dir" rev-parse HEAD)"
  [ "$got" = "$4" ] || { echo "build-fido: $1 is at $got, expected $4. Stopping."; exit 1; }
  git -C "$dir" diff --quiet || { echo "build-fido: $1 has local changes. Stopping."; exit 1; }
  echo "build-fido: $1 $3 at the pinned commit"
}

# 1. OpenSSL: libcrypto only, minimal.
TARBALL="$SRC/openssl-$OPENSSL_VERSION.tar.gz"
[ -f "$TARBALL" ] || curl -sSfL -o "$TARBALL" "https://github.com/openssl/openssl/releases/download/openssl-$OPENSSL_VERSION/openssl-$OPENSSL_VERSION.tar.gz"
echo "$OPENSSL_SHA256  $TARBALL" | shasum -a 256 -c - >/dev/null || { echo "build-fido: OpenSSL tarball does not match its pinned SHA-256. Stopping."; exit 1; }
echo "build-fido: OpenSSL $OPENSSL_VERSION tarball matches its pinned SHA-256"
rm -rf "$SRC/openssl-$OPENSSL_VERSION" && tar -xzf "$TARBALL" -C "$SRC"
( cd "$SRC/openssl-$OPENSSL_VERSION"
  ./Configure darwin64-arm64-cc no-shared no-module no-apps no-docs no-tests \
      no-quic no-legacy no-engine \
      -mmacosx-version-min=$MACOS_MIN "-ffile-prefix-map=$SRC=." \
      --prefix=/zecky-fido --openssldir=/zecky-fido/ssl --libdir=lib >/dev/null
  make -j"$(sysctl -n hw.ncpu)" build_libs >/dev/null
  # OpenSSL writes its install folder into libcrypto: a fixed, neutral name
  # (/zecky-fido, never used) instead of this Mac's path, then staged here.
  rm -rf "$BUILD/stage" && make install_dev DESTDIR="$BUILD/stage" >/dev/null )
mkdir -p "$PREFIX/lib" "$PREFIX/include"
cp -R "$BUILD/stage/zecky-fido/lib/." "$PREFIX/lib/"
cp -R "$BUILD/stage/zecky-fido/include/." "$PREFIX/include/"
# Its pkg-config file points at /zecky-fido: point it here for libfido2.
sed -i '' "s#^prefix=.*#prefix=$PREFIX#" "$PREFIX/lib/pkgconfig/libcrypto.pc"
echo "build-fido: libcrypto built"

# 2. libcbor.
checkout libcbor https://github.com/PJK/libcbor "$LIBCBOR_TAG" "$LIBCBOR_COMMIT"
cmake -S "$SRC/libcbor" -B "$BUILD/libcbor" -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_ARCHITECTURES=$ARCH -DCMAKE_OSX_DEPLOYMENT_TARGET=$MACOS_MIN \
  -DCMAKE_C_FLAGS="$CFLAGS_COMMON" -DBUILD_SHARED_LIBS=OFF -DWITH_EXAMPLES=OFF \
  -DCMAKE_INSTALL_PREFIX="$PREFIX" >/dev/null
cmake --build "$BUILD/libcbor" -j >/dev/null && cmake --install "$BUILD/libcbor" >/dev/null
echo "build-fido: libcbor built"

# 3. libfido2: static, no tools, no tests, no smart-card (PC/SC) support.
checkout libfido2 https://github.com/Yubico/libfido2 "$LIBFIDO2_TAG" "$LIBFIDO2_COMMIT"
mkdir -p "$PREFIX/lib/pkgconfig"
cat > "$PREFIX/lib/pkgconfig/zlib.pc" <<PC
Name: zlib
Description: macOS's own zlib
Version: 1.2
Libs: -lz
Cflags:
PC
PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig" PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig" \
cmake -S "$SRC/libfido2" -B "$BUILD/libfido2" -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_ARCHITECTURES=$ARCH -DCMAKE_OSX_DEPLOYMENT_TARGET=$MACOS_MIN \
  -DCMAKE_C_FLAGS="$CFLAGS_COMMON" -DCMAKE_PREFIX_PATH="$PREFIX" \
  -DBUILD_SHARED_LIBS=OFF -DBUILD_STATIC_LIBS=ON -DBUILD_TOOLS=OFF -DBUILD_EXAMPLES=OFF \
  -DBUILD_MANPAGES=OFF -DBUILD_TESTS=OFF -DUSE_PCSC=OFF -DCMAKE_INSTALL_PREFIX="$PREFIX" >/dev/null
cmake --build "$BUILD/libfido2" -j >/dev/null && cmake --install "$BUILD/libfido2" >/dev/null
echo "build-fido: libfido2 built"

# 4. Copy the results and record their fingerprints.
rm -rf "$F/lib" "$F/include" && mkdir -p "$F/lib" "$F/include"
cp "$PREFIX/lib/libfido2.a" "$PREFIX/lib/libcbor.a" "$PREFIX/lib/libcrypto.a" "$F/lib/"
cp -R "$PREFIX/include/." "$F/include/"
( cd "$F/lib" && shasum -a 256 libfido2.a libcbor.a libcrypto.a ) > "$F/lib.sha256"
echo "build-fido: done. Fingerprints in FIDO/lib.sha256:"
cat "$F/lib.sha256"
du -h "$F/lib"/*.a

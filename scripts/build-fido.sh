#!/bin/bash
# Builds the three libraries Lock it uses to keep the 25th word on a
# YubiKey (docs/passphrase.md, section 6), as static libraries for Apple
# silicon and Intel (one universal library each), macOS 13, from pinned
# sources:
#   libfido2 1.17.0  (Yubico, BSD-2)       git tag, commit pinned below
#   libcbor  0.14.1  (MIT)                 git tag, commit pinned below
#   OpenSSL  3.5.10  (Apache-2.0, LTS)     release tarball, SHA-256 pinned below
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
OPENSSL_VERSION=3.5.10       # security release of 1 Dec 2026 (13 fixes, all Low)
OPENSSL_SHA256=809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03
MACOS_MIN=13.0
ARCHS="arm64 x86_64"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
F="$ROOT/FIDO"
SRC="$F/src"; BUILD="$F/build"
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

checkout() { # name url tag commit
  local dir="$SRC/$1"
  if [ ! -d "$dir/.git" ]; then git clone -q --depth 1 --branch "$3" "$2" "$dir"; fi
  local got; got="$(git -C "$dir" rev-parse HEAD)"
  [ "$got" = "$4" ] || { echo "build-fido: $1 is at $got, expected $4. Stopping."; exit 1; }
  git -C "$dir" diff --quiet || { echo "build-fido: $1 has local changes. Stopping."; exit 1; }
  echo "build-fido: $1 $3 at the pinned commit"
}

build_arch() { # arch: builds OpenSSL, libcbor and libfido2 into $BUILD/<arch>/prefix
  local A="$1" B="$BUILD/$1" P="$BUILD/$1/prefix"
  local CF="-arch $A -mmacosx-version-min=$MACOS_MIN -O2 -ffile-prefix-map=$SRC=. -ffile-prefix-map=$BUILD=."
  mkdir -p "$B"

  # 1. OpenSSL: libcrypto only, minimal. No file names compiled in, and no
  #    path in its flags (OpenSSL keeps its compiler flags as a string), so
  #    no folder of this Mac ends up in the library.
  rm -rf "$B/openssl" && mkdir -p "$B/openssl" && tar -xzf "$TARBALL" -C "$B/openssl" --strip-components 1
  ( cd "$B/openssl"
    ./Configure "darwin64-$A-cc" no-shared no-module no-apps no-docs no-tests \
        no-quic no-legacy no-engine \
        no-filenames -mmacosx-version-min=$MACOS_MIN \
        --prefix=/zecky-fido --openssldir=/zecky-fido/ssl --libdir=lib >/dev/null
    make -j"$(sysctl -n hw.ncpu)" build_libs >/dev/null
    # OpenSSL writes its install folder into libcrypto: a fixed, neutral name
    # (/zecky-fido, never used) instead of this Mac's path, then staged here.
    rm -rf "$B/stage" && make install_dev DESTDIR="$B/stage" >/dev/null )
  mkdir -p "$P/lib" "$P/include"
  cp -R "$B/stage/zecky-fido/lib/." "$P/lib/"
  cp -R "$B/stage/zecky-fido/include/." "$P/include/"
  sed -i '' "s#^prefix=.*#prefix=$P#" "$P/lib/pkgconfig/libcrypto.pc"
  echo "build-fido: libcrypto built ($A)"

  # 2. libcbor. Without link-time optimisation: its LLVM bitcode would keep
  #    the source folder's full path (seen 26 Nov) and only suit one compiler.
  cmake -S "$SRC/libcbor" -B "$B/libcbor" -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES=$A -DCMAKE_OSX_DEPLOYMENT_TARGET=$MACOS_MIN \
    -DCMAKE_C_FLAGS="$CF" -DBUILD_SHARED_LIBS=OFF -DWITH_EXAMPLES=OFF \
    -DCMAKE_INTERPROCEDURAL_OPTIMIZATION_RELEASE=OFF \
    -DCMAKE_INSTALL_PREFIX="$P" >/dev/null
  cmake --build "$B/libcbor" -j >/dev/null && cmake --install "$B/libcbor" >/dev/null
  echo "build-fido: libcbor built ($A)"

  # 3. libfido2: static, no tools, no tests, no smart-card (PC/SC) support.
  mkdir -p "$P/lib/pkgconfig"
  printf 'Name: zlib\nDescription: macOS own zlib\nVersion: 1.2\nLibs: -lz\nCflags:\n' > "$P/lib/pkgconfig/zlib.pc"
  PKG_CONFIG_PATH="$P/lib/pkgconfig" PKG_CONFIG_LIBDIR="$P/lib/pkgconfig" \
  cmake -S "$SRC/libfido2" -B "$B/libfido2" -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES=$A -DCMAKE_OSX_DEPLOYMENT_TARGET=$MACOS_MIN \
    -DCMAKE_C_FLAGS="$CF" -DCMAKE_PREFIX_PATH="$P" \
    -DBUILD_SHARED_LIBS=OFF -DBUILD_STATIC_LIBS=ON -DBUILD_TOOLS=OFF -DBUILD_EXAMPLES=OFF \
    -DBUILD_MANPAGES=OFF -DBUILD_TESTS=OFF -DUSE_PCSC=OFF -DCMAKE_INSTALL_PREFIX="$P" >/dev/null
  cmake --build "$B/libfido2" -j >/dev/null && cmake --install "$B/libfido2" >/dev/null
  echo "build-fido: libfido2 built ($A)"
}

TARBALL="$SRC/openssl-$OPENSSL_VERSION.tar.gz"
[ -f "$TARBALL" ] || curl -sSfL -o "$TARBALL" "https://github.com/openssl/openssl/releases/download/openssl-$OPENSSL_VERSION/openssl-$OPENSSL_VERSION.tar.gz"
echo "$OPENSSL_SHA256  $TARBALL" | shasum -a 256 -c - >/dev/null || { echo "build-fido: OpenSSL tarball does not match its pinned SHA-256. Stopping."; exit 1; }
echo "build-fido: OpenSSL $OPENSSL_VERSION tarball matches its pinned SHA-256"
checkout libcbor https://github.com/PJK/libcbor "$LIBCBOR_TAG" "$LIBCBOR_COMMIT"
checkout libfido2 https://github.com/Yubico/libfido2 "$LIBFIDO2_TAG" "$LIBFIDO2_COMMIT"
for A in $ARCHS; do build_arch "$A"; done

# 4. Copy the results and record their fingerprints.
# One universal library each (Apple silicon and Intel, as the app is built).
rm -rf "$F/lib" "$F/include" && mkdir -p "$F/lib" "$F/include"
for L in libfido2.a libcbor.a libcrypto.a; do
  lipo -create $(for A in $ARCHS; do echo "$BUILD/$A/prefix/lib/$L"; done) -output "$F/lib/$L"
done
# Headers: fido.h and cbor are the same for both; OpenSSL's are checked to be.
FIRST="${ARCHS%% *}"
for A in $ARCHS; do
  diff -rq "$BUILD/$FIRST/prefix/include" "$BUILD/$A/prefix/include" >/dev/null ||
    { echo "build-fido: headers differ between $FIRST and $A. Stopping."; exit 1; }
done
cp -R "$BUILD/$FIRST/prefix/include/." "$F/include/"
# No folder of this Mac (it holds the user name) may end up in a library.
if LC_ALL=C grep -aq "$HOME" "$F/lib"/*.a; then echo "build-fido: a library contains this Mac's home folder. Stopping."; exit 1; fi
( cd "$F/lib" && shasum -a 256 libfido2.a libcbor.a libcrypto.a ) > "$F/lib.sha256"
# One line per object, so another Mac's build can be compared object by
# object (scripts/fido-objects.py; build-helpers.sh all does it).
/usr/bin/python3 -I "$ROOT/scripts/fido-objects.py" "$F/lib" > "$F/objects.txt"
echo "build-fido: done. Fingerprints in FIDO/lib.sha256:"
cat "$F/lib.sha256"
du -h "$F/lib"/*.a

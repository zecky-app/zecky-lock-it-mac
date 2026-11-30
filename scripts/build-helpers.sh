#!/bin/bash
# Go Max: builds a helper reproducibly (issue #10, docs/REPRODUCIBLE_BUILDS.md).
#
#   scripts/build-helpers.sh zakurad|zainod|arti [WORK]
#
# WORK is any empty or new folder (default ~/zecky-build). Source, the Cargo
# home and the build output all live inside it, and every one of those paths
# is mapped to a neutral name (/zecky/...), so two builds in two different
# folders must give the same file. Building twice, in two folders, and
# comparing is the test.
#
# Result: WORK/out/<program> (stripped with strip -S, like the pins) and
# WORK/out/<program>.versions (commit, patches, every tool version).
# It does not touch GoMax/bin; scripts/gomax-helpers.sh does that.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROG="${1:-}"
WORK="${2:-$HOME/zecky-build}"

case "$PROG" in
  zakurad)
    REPO=https://github.com/zakura-core/zakura
    COMMIT=78aecf4bb194228c1c6c636383ce4ca105e4a090   # v1.9.0
    RUST=1.100.1
    ARGS=(-p zakura --bin zakurad --features sprout)
    EXTRA_CXX=""
    ;;
  zainod)
    REPO=https://github.com/zingolabs/zaino
    COMMIT=aaf8122a703704e05147d984f08ff82c789860ad   # feat/nu7
    RUST=1.96.0                                        # its rust-toolchain.toml
    ARGS=(--bin zainod)
    EXTRA_CXX="-include cstdint"                       # its .cargo/config.toml
    ;;
  arti)
    # From crates.io, as published: cargo checks the crate against the
    # crates.io index (sha256 34f021b3...b0d4 for arti 2.8.0) and --locked
    # uses the Cargo.lock inside it.
    CRATE=arti@2.8.0
    RUST=1.100.0
    ARGS=(--features onion-service-cli-extra,onion-service-service)
    EXTRA_CXX=""
    export LZMA_API_STATIC=1                          # no Homebrew xz in the sandbox
    ;;
  *) echo "usage: scripts/build-helpers.sh zakurad|zainod|arti [WORK]" >&2; exit 2 ;;
esac

mkdir -p "$WORK"
WORK="$(cd "$WORK" && pwd -P)"
SRC="$WORK/$PROG-src"
TARGET="$WORK/$PROG-target"
OUT="$WORK/out"
export CARGO_HOME="$WORK/cargo"
RUSTUP_HOME="${RUSTUP_HOME:-$HOME/.rustup}"
CARGO="$HOME/.cargo/bin/cargo"

[ -e "$SRC" ] && { echo "build-helpers: $SRC exists; use a new WORK folder." >&2; exit 1; }
rustup run "$RUST" rustc -vV >/dev/null 2>&1 || {
  echo "build-helpers: Rust $RUST is missing. Run: rustup toolchain install $RUST" >&2; exit 1; }

PATCHES=""
if [ "$PROG" = arti ]; then
echo "build-helpers: $CRATE, Rust $RUST, in $WORK"
else
echo "build-helpers: $PROG at $COMMIT, Rust $RUST, in $WORK"
git init -q "$SRC"
git -C "$SRC" remote add origin "$REPO"
git -C "$SRC" fetch -q --depth 1 origin "$COMMIT"
git -C "$SRC" checkout -q FETCH_HEAD
[ "$(git -C "$SRC" rev-parse HEAD)" = "$COMMIT" ] || { echo "build-helpers: wrong commit." >&2; exit 1; }

if [ "$PROG" = zainod ]; then
  ( cd "$ROOT/GoMax/zaino-patches" && shasum -a 256 -c SHA256SUMS >/dev/null ) || {
    echo "build-helpers: GoMax/zaino-patches does not match SHA256SUMS." >&2; exit 1; }
  git -C "$SRC" apply "$ROOT"/GoMax/zaino-patches/*.patch
  PATCHES="$(cat "$ROOT/GoMax/zaino-patches/SHA256SUMS")"
fi
fi

MAP="--remap-path-prefix=$SRC=/zecky/src --remap-path-prefix=$CARGO_HOME=/zecky/cargo --remap-path-prefix=$TARGET=/zecky/target --remap-path-prefix=$RUSTUP_HOME=/zecky/rustup"
CMAP="-ffile-prefix-map=$SRC=/zecky/src -ffile-prefix-map=$CARGO_HOME=/zecky/cargo -ffile-prefix-map=$TARGET=/zecky/target"
export RUSTFLAGS="$MAP"
export CFLAGS="$CMAP"
export CXXFLAGS="$CMAP${EXTRA_CXX:+ $EXTRA_CXX}"
export CARGO_TARGET_DIR="$TARGET"
export ZERO_AR_DATE=1
unset CARGO_BUILD_RUSTFLAGS CARGO_ENCODED_RUSTFLAGS

mkdir -p "$OUT"
if [ "$PROG" = arti ]; then
  mkdir -p "$SRC"
  ( cd "$SRC" && "$CARGO" "+$RUST" install --locked --root "$SRC" --target-dir "$TARGET" "$CRATE" "${ARGS[@]}" )
  cp "$SRC/bin/arti" "$OUT/arti"
else
  ( cd "$SRC" && "$CARGO" "+$RUST" build --locked --release "${ARGS[@]}" )
  cp "$TARGET/release/$PROG" "$OUT/$PROG"
fi
/usr/bin/strip -S "$OUT/$PROG"

if strings -a "$OUT/$PROG" | grep -E -q "/Users/|/var/folders/|/private/var/|$WORK"; then
  echo "build-helpers: $PROG still holds a local path:" >&2
  strings -a "$OUT/$PROG" | grep -E "/Users/|/var/folders/|/private/var/|$WORK" | sort -u | head -5 >&2
  exit 1
fi

{
  echo "program: $PROG"
  if [ "$PROG" = arti ]; then echo "source: crates.io $CRATE (cargo install --locked)"; else echo "source: $REPO $COMMIT"; fi
  [ -n "$PATCHES" ] && echo "patches:" && echo "$PATCHES"
  echo "cargo: ${ARGS[*]}${LZMA_API_STATIC:+ LZMA_API_STATIC=1}"
  echo "rustc: $(rustup run "$RUST" rustc -vV | tr '\n' ' ')"
  echo "xcode: $(xcodebuild -version 2>/dev/null | tr '\n' ' ')"
  echo "clang: $(clang --version | head -1)"
  echo "macos: $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
  echo "cmake: $(cmake --version 2>/dev/null | head -1)"
  echo "strip: strip -S"
  echo "sha256: $(shasum -a 256 "$OUT/$PROG" | awk '{print $1}')"
} > "$OUT/$PROG.versions"

echo "build-helpers: done."
cat "$OUT/$PROG.versions"

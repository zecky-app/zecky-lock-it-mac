#!/bin/bash
# Go Max: builds a helper reproducibly (issue #10, docs/REPRODUCIBLE_BUILDS.md).
#
#   scripts/build-helpers.sh zakurad|zainod|arti [WORK]
#   scripts/build-helpers.sh all [WORK]
#
# "all" is the check for someone else's Mac: it builds the three helpers and
# the YubiKey libraries (scripts/build-fido.sh), compares each with the pins
# in this commit, and writes WORK/report.txt to paste into an issue. For the
# libraries it also lists which objects differ (scripts/fido-objects.py,
# against FIDO/objects.txt). Afterwards FIDO/lib holds this Mac's libraries
# and FIDO/lib.sha256 the pins again, so Xcode refuses libraries that differ.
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

if [ "$PROG" = all ]; then
  mkdir -p "$WORK"; WORK="$(cd "$WORK" && pwd -P)"
  for p in zakurad zainod arti; do
    [ -e "$WORK/$p-src" ] && { echo "build-helpers: $WORK/$p-src exists; use a new WORK folder." >&2; exit 1; }
  done
  for p in zakurad zainod arti; do "$ROOT/scripts/build-helpers.sh" "$p" "$WORK"; done
  # The pins as they are now, before build-fido.sh writes this Mac's.
  cp "$ROOT/FIDO/lib.sha256" "$WORK/fido-pins.sha256"
  cp "$ROOT/FIDO/objects.txt" "$WORK/fido-objects-pinned.txt"
  "$ROOT/scripts/build-fido.sh"
  R="$WORK/report.txt"
  {
    echo "Zecky Lock it for Mac: rebuild check, $(date -u +%Y-%m-%dT%H:%MZ)"
    echo "commit: $(git -C "$ROOT" rev-parse HEAD)$(git -C "$ROOT" diff --quiet HEAD -- . ':!FIDO/lib.sha256' ':!FIDO/objects.txt' ':!*.pbxproj' || echo ' (with local changes)')"
    echo "macos: $(sw_vers -productVersion) ($(sw_vers -buildVersion)), $(xcodebuild -version 2>/dev/null | tr '\n' ' ')"
    echo "tools: $(cmake --version | head -1), perl $(perl -e 'print $^V'), pkg-config $(pkg-config --version)"
    echo
    echo "Go Max helpers (SHA-256 after strip -S; signer-independent fingerprint as Lock it checks it):"
    for p in zakurad zainod arti; do
      pins="$ROOT/GoMax/bin.sha256"; [ "$p" = arti ] && pins="$ROOT/GoMax/arti.sha256"
      want="$(awk -v n="$p" '$2==n {print $1}' "$pins")"
      got="$(shasum -a 256 "$WORK/out/$p" | awk '{print $1}')"
      nested="$(/usr/bin/python3 -I "$ROOT/scripts/nested-code-pins.py" --check "$p" "$WORK/out/$p" >/dev/null 2>&1 && echo same || echo differs)"
      [ "$got" = "$want" ] && v=SAME || v=DIFFERENT
      echo "  $p  $v  built $got  pin $want  fingerprint: $nested"
      echo "    $(grep '^rustc:' "$WORK/out/$p.versions" | sed 's/ binary:.*//')"
    done
    echo
    echo "YubiKey libraries (FIDO/lib against FIDO/lib.sha256):"
    while read -r want name; do
      got="$(shasum -a 256 "$ROOT/FIDO/lib/$name" | awk '{print $1}')"
      [ "$got" = "$want" ] && v=SAME || v=DIFFERENT
      echo "  $name  $v  built $got  pin $want"
    done < "$WORK/fido-pins.sha256"
    /usr/bin/python3 -I "$ROOT/scripts/fido-objects.py" > "$WORK/fido-objects.txt"
    echo "  objects (A = pinned, B = this Mac; first 60 lines):"
    /usr/bin/python3 -I "$ROOT/scripts/fido-objects.py" --diff "$WORK/fido-objects-pinned.txt" "$WORK/fido-objects.txt" | head -60 | sed 's/^/    /' || true
  } > "$R"
  # build-fido.sh rewrote FIDO/lib.sha256 with this Mac's libraries; put the
  # pins of this commit back, so a build only uses libraries that match them.
  cp "$WORK/fido-pins.sha256" "$ROOT/FIDO/lib.sha256"
  cp "$WORK/fido-objects-pinned.txt" "$ROOT/FIDO/objects.txt"
  echo
  cat "$R"
  echo
  echo "build-helpers: report in $R"
  exit 0
fi

case "$PROG" in
  zakurad)
    REPO=https://github.com/zakura-core/zakura
    COMMIT=01625f5a6801f764e83125d24d3645422e7009b1   # v1.10.0 (1.10.1 is a pre-release)
    RUST=1.100.1
    ARGS=(-p zakura --bin zakurad --features sprout)
    EXTRA_CXX=""
    ;;
  zainod)
    REPO=https://github.com/umbriel-sys/zaino
    COMMIT=daf93adb955dee6ad62e40df4d5da5a32a72d161   # zainod-0.12.0 + GoMax/zaino-patches
    RUST=1.96.0                                        # its rust-toolchain.toml
    ARGS=(-p zainod --bin zainod)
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
  *) echo "usage: scripts/build-helpers.sh zakurad|zainod|arti|all [WORK]" >&2; exit 2 ;;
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
  # Zaino 0.12.0 plus one patch so it compiles on macOS (GoMax/zaino-patches/
  # README.md). Exactly the patches listed in SHA256SUMS are applied.
  ( cd "$ROOT/GoMax/zaino-patches" && shasum -a 256 -c SHA256SUMS >/dev/null ) || {
    echo "build-helpers: GoMax/zaino-patches does not match SHA256SUMS." >&2; exit 1; }
  while read -r _ name; do
    git -C "$SRC" apply "$ROOT/GoMax/zaino-patches/$name"
  done < "$ROOT/GoMax/zaino-patches/SHA256SUMS"
  PATCHES="$(cat "$ROOT/GoMax/zaino-patches/SHA256SUMS")"
fi
fi

# -reproducible alone did not make LC_UUID independent of the build folder;
# fix-uuid.py below does (11 Dec 2026). Kept: the passing test used both.
MAP="--remap-path-prefix=$SRC=/zecky/src --remap-path-prefix=$CARGO_HOME=/zecky/cargo --remap-path-prefix=$TARGET=/zecky/target --remap-path-prefix=$RUSTUP_HOME=/zecky/rustup -C link-arg=-Wl,-reproducible"
CMAP="-ffile-prefix-map=$SRC=/zecky/src -ffile-prefix-map=$CARGO_HOME=/zecky/cargo -ffile-prefix-map=$TARGET=/zecky/target"
export RUSTFLAGS="$MAP"
export CFLAGS="$CMAP"
export CXXFLAGS="$CMAP${EXTRA_CXX:+ $EXTRA_CXX}"
export CARGO_TARGET_DIR="$TARGET"
export ZERO_AR_DATE=1
# C code can write its compile time into the program (__DATE__/__TIME__): Zaino
# 0.12.0's mimalloc does ("built on Dec 17 2026, 12:52:01"), so two builds
# differed by that alone (17 Dec 2026). The compiler takes the time from
# SOURCE_DATE_EPOCH instead: the source commit's own time, the same for
# everyone. Only for zainod: zakurad and arti already reproduce without it,
# and their pins were made without it.
if [ "$PROG" = zainod ]; then
  SOURCE_DATE_EPOCH="$(git -C "$SRC" log -1 --format=%ct)"
  export SOURCE_DATE_EPOCH
fi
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
# Apple's linker derives LC_UUID from the link, including object file paths
# whose length follows the build folder and the user name: same code, other
# folder, other SHA-256 (11 Dec 2026: 48 bytes, LC_UUID and the ad-hoc
# signature). The UUID is set from the program's own content instead, then
# signed ad-hoc again under the program's name. Tested: three folders of
# 3, 15 and 37 characters gave one SHA-256.
/usr/bin/codesign --remove-signature "$OUT/$PROG"
/usr/bin/python3 -I "$ROOT/scripts/fix-uuid.py" "$OUT/$PROG"
/usr/bin/codesign -f -s - -i "$PROG" "$OUT/$PROG"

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
  [ -n "${SOURCE_DATE_EPOCH:-}" ] && echo "source_date_epoch: $SOURCE_DATE_EPOCH"
  echo "strip: strip -S, then LC_UUID from content (fix-uuid.py), ad-hoc signed as $PROG"
  echo "sha256: $(shasum -a 256 "$OUT/$PROG" | awk '{print $1}')"
} > "$OUT/$PROG.versions"

echo "build-helpers: done."
cat "$OUT/$PROG.versions"

#!/bin/bash
# Runs as the first build step. Stops the build unless the Zcash engine is
# exactly the Zecky engine release v4.0.0-zecky.7 (tag commit 8648c49),
# without local changes, and its Mac slice and header (unpacked from the
# release's SwiftPM file) match their fingerprints. See docs/ENGINE.md. Never
# change a pin without rebuilding the engine from its tag and comparing first.
set -euo pipefail

# Branch tor-submit: v4.0.0-zecky.5 plus two Swift-only commits, "Tor for
# sending only" (ef8b055) and "Genuine node: tree state from another server
# over Tor" (f754a69, 16 Nov 2026). The library and header are the zecky.5
# ones, same fingerprints. To become v4.0.0-zecky.6 once reviewed and tagged.
# Then a third Swift-only commit (24 Nov 2026, 1aba422): importing an account
# with a birthday past the newest built-in checkpoint takes the server's tree
# state at that block, so pairing a signing device no longer rescans weeks.
# A fourth Swift-only commit (8 Dec 2026, cf72705): the NU8 safety net (a
# server running NU8 no longer stops syncing; the app pauses sending) and
# GetLightdInfo's upgrade fields plus serverInfoOverTor for NU8 phase 1.
# Then adf6d1c, docs only (ZECKY.md: NU8 for every app on this engine).
# Then 01b27e6 (9 Dec 2026, branch onion-socks, Swift only): a
# lightwalletd at a .onion address is reached through the app's own Tor
# gateway (SOCKS5 on 127.0.0.1) over the normal gRPC connection. The Rust
# library and header are those of adf6d1c (no FFI change). Test build.
# Then cb36c5e (Swift only): writes held for the SOCKS tunnel are failed
# when it never opens, so gRPC reconnects.
# Then 444e384 (Swift only): block streams never reach past the server's
# tip (Ztreamer refuses such ranges; Bonsai, 10 Dec 2026).
# Then 39a0715 (Swift only): an onion server fails closed without the app's
# Tor gateway; the onion name is never handed to the system (11 Dec 2026).
# Then 9c06295 (17 Dec 2026, branch nu8): the NU8 releases of librustzcash
# (zcash_client_backend 0.26.0, zcash_client_sqlite 0.24.0, zcash_protocol
# 0.12.1 and the crates that go with them). The Rust library changes; the
# header (zcashlc.h) is byte for byte the same. Built with `make ffi-all` on
# the owner's Mac (Xcode 27.3) and placed in LocalPackages by hand: there is
# no release file for it yet, so Package.swift still names the zecky.5 one
# (only checked as text here; LocalPackages is what the build uses).
# Tagged v4.0.0-zecky.6 (signed, 17 Dec 2026), without a release file.
# Then 8648c49 (21 Dec 2026): Package.swift names the zecky.7 release file,
# the zip of that same library (made from LocalPackages, every slice),
# published on GitHub and checked after download. Tagged v4.0.0-zecky.7
# (signed). From here the build downloads the engine; LocalPackages must be
# gone, or SwiftPM would use it instead.
ENGINE_TAG="v4.0.0-zecky.7"
ENGINE_COMMIT="8648c4929f54425bac0e841c0380a90dcdea7e38"
ENGINE_URL="https://github.com/zecky-app/zecky-engine/releases/download/v4.0.0-zecky.7/libzcashlc-swiftpm.xcframework.zip"
SWIFTPM_ZIP_SHA256="3e5abc490478c98d9d901354e412d6e6d8dfdfec26bb0890b03e426037c554de"
MAC_LIB_SHA256="df7b546a50fd6aabb44727914f91a19a6ccb05f58c52b060a958d5a88dc58648"
HEADER_SHA256="1d9cada2baa1c0f3c7f8035422e1feecd9f0bd696ce7b07ea686313d2844a2dc"

ROOT="${PROJECT_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
E="$ROOT/../ZeckyEngine/zecky-engine"
fail() { echo "error: Zecky engine check: $1" >&2; exit 1; }
sha() { /usr/bin/shasum -a 256 "$1" | cut -d ' ' -f 1; }

[ -d "$E/.git" ] || fail "the engine folder ~/Documents/ZeckyEngine/zecky-engine is missing."
got=$(git -C "$E" rev-parse HEAD)
[ "$got" = "$ENGINE_COMMIT" ] || fail "the engine is at commit ${got:0:7}, not $ENGINE_TAG (${ENGINE_COMMIT:0:7})."
# The tag names exactly that commit (signed by the owner, 17 Dec 2026).
[ "$(git -C "$E" rev-parse -q --verify "$ENGINE_TAG^{commit}")" = "$ENGINE_COMMIT" ] || fail "the tag $ENGINE_TAG does not name ${ENGINE_COMMIT:0:7}."
# No local changes, and no new files either: an untracked source file would
# be built in without being in the commit (audit WP6-02). Build output is in
# .gitignore, so it does not count.
[ -z "$(git -C "$E" status --porcelain)" ] || fail "the engine folder has local changes or new files."
grep -q "checksum: \"$SWIFTPM_ZIP_SHA256\"" "$E/Package.swift" || fail "Package.swift does not pin the $ENGINE_TAG release file's checksum."
grep -q "url: \"$ENGINE_URL\"" "$E/Package.swift" || fail "Package.swift does not name the $ENGINE_TAG release file."

# The engine comes from the release file: SwiftPM downloads it and refuses
# it unless its SHA-256 is the one Package.swift pins (checked above). A
# LocalPackages folder would be used instead, so it must not exist.
[ ! -e "$E/LocalPackages" ] || fail "the engine folder has LocalPackages: the build would use it instead of the $ENGINE_TAG release file. Move it away (docs/ENGINE.md)."
# Belt and braces: the unpacked library and header, where Xcode keeps them.
A=""
for d in "${BUILD_DIR:+${BUILD_DIR%%/Build/*}/SourcePackages/artifacts}" "${BUILD_DIR:+${BUILD_DIR%%/DerivedData/*}/SourcePackages/artifacts}"; do
  [ -n "$d" ] && [ -d "$d" ] || continue
  A=$(find "$d" -type d -path "*libzcashlc.xcframework/macos-arm64_x86_64/libzcashlc.framework" -print -quit 2>/dev/null || true)
  [ -n "$A" ] && break
done
if [ -n "$A" ]; then
  [ "$(sha "$A/libzcashlc")" = "$MAC_LIB_SHA256" ] || fail "the downloaded Mac engine library does not match its fingerprint."
  [ "$(sha "$A/Headers/zcashlc.h")" = "$HEADER_SHA256" ] || fail "the downloaded engine header does not match its fingerprint."
else
  echo "warning: Zecky engine check: the unpacked engine was not found to compare (SwiftPM checked the release file's SHA-256)."
fi
# The Sapling parameters bundled in the app (never downloaded by it).
P="$ROOT/ZeckyLockIt/SaplingParams"
[ "$(sha "$P/sapling-spend.params" 2>/dev/null)" = "8e48ffd23abb3a5fd9c5589204f32d9c31285a04b78096ba40a79b75677efc13" ] &&
[ "$(sha "$P/sapling-output.params" 2>/dev/null)" = "2f0ebbcbb9bb0bcffe95a397e7eba89c29eb4dde6191c339db88570e3f3fb0e4" ] ||
    fail "the Sapling parameters are missing or do not match: run scripts/fetch-sapling-params.sh."
echo "Zecky engine $ENGINE_TAG (${ENGINE_COMMIT:0:7}) checked."
# The 25th word on a YubiKey: the FIDO libraries (scripts/build-fido.sh).
bash "$ROOT/scripts/check-fido.sh"

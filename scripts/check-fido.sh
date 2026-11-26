#!/bin/bash
# Checks the libfido2, libcbor and libcrypto libraries linked into Lock it
# against their pinned fingerprints (FIDO/lib.sha256). Run on every build
# from check-engine.sh. A missing or changed library stops the build.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
F="$ROOT/FIDO"
fail() { echo "error: FIDO libraries: $1 Run scripts/build-fido.sh (docs/passphrase.md)."; exit 1; }
[ -f "$F/lib.sha256" ] || fail "FIDO/lib.sha256 is missing."
for L in libfido2.a libcbor.a libcrypto.a; do [ -f "$F/lib/$L" ] || fail "FIDO/lib/$L is missing."; done
( cd "$F/lib" && shasum -a 256 -c "$F/lib.sha256" >/dev/null 2>&1 ) || fail "a library does not match its fingerprint."
echo "FIDO libraries checked."

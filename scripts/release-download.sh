#!/bin/bash
# The public download of Zecky Lock it for Mac (zecky.app), next to TestFlight.
#
#   scripts/release-download.sh
#
# 1. Builds the Release archive the reproducible way (scripts/reproducible-
#    archive.sh: fixed folders, the engine and helpers checked by their pins).
# 2. Exports it signed with this team's Developer ID (Xcode makes or reuses
#    the Developer ID provisioning profile).
# 3. Signs every nested program again with a secure timestamp, then the app
#    (entitlements, flags and identifiers kept as they are): notarization
#    refuses code signed without one, and the helpers and the engine
#    framework are signed in the build without it.
# 4. Notarizes the app, staples the ticket to it, puts it in a disk image,
#    signs, notarizes and staples the disk image too, and checks both with
#    Gatekeeper (spctl).
# 5. Writes SHA256SUMS for the disk image and signs it with the SSH key that
#    signs this repository's commits (namespace "file"; allowed_signers in
#    the repository root lists the key).
#
# Nothing is uploaded, pushed or tagged: the end prints the commands, to run
# by hand after checking the result. Needs: the "Developer ID Application"
# certificate in the login keychain, the notarytool profile "zecky-notary"
# (xcrun notarytool store-credentials), a committed tree.
set -euo pipefail

TEAM="${TEAM:-W2F7RNV886}"
PROFILE="${PROFILE:-zecky-notary}"
SRC="$(cd "$(dirname "$0")/.." && pwd)"
cd "$SRC"

say() { echo "release-download: $*"; }
die() { echo "release-download: $*" >&2; exit 1; }

[ -z "$(git status --porcelain)" ] || die "the tree has changes; commit first, so the download matches a commit."
COMMIT=$(git rev-parse HEAD)
IDENTITY=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*('"$TEAM"')\)".*/\1/p' | head -1)
[ -n "$IDENTITY" ] || die "no valid \"Developer ID Application\" certificate for team $TEAM in the keychain."
xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 || die "notarytool profile \"$PROFILE\" is missing (xcrun notarytool store-credentials)."
KEY=$(git config user.signingkey || true)
[ -n "$KEY" ] || die "git has no user.signingkey to sign the checksums with."
KEY="${KEY/#\~/$HOME}"

WORK="$HOME/zecky-release/lockit-${COMMIT:0:7}"
rm -rf "$WORK" && mkdir -p "$WORK"
say "commit ${COMMIT:0:7}, signing as $IDENTITY, output in $WORK"

# 1. Archive.
OUT="$WORK/ZeckyLockIt.xcarchive" TEAM="$TEAM" "$SRC/scripts/reproducible-archive.sh" download
[ -d "$WORK/ZeckyLockIt.xcarchive" ] || die "no archive."

# 2. Export with Developer ID.
cat > "$WORK/export.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>$TEAM</string>
</dict></plist>
PLIST
xcodebuild -exportArchive -archivePath "$WORK/ZeckyLockIt.xcarchive" -exportPath "$WORK/export" \
  -exportOptionsPlist "$WORK/export.plist" -allowProvisioningUpdates | grep -E "error:|EXPORT (SUCCEEDED|FAILED)" || true
APP="$WORK/export/Zecky Lock it.app"
[ -d "$APP" ] || die "the export made no app (see the lines above)."
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist")
say "Zecky Lock it $VERSION ($BUILD) exported."

# 3. Secure timestamps on everything, inside out; metadata kept.
resign() { /usr/bin/codesign --force --options runtime --timestamp \
  --preserve-metadata=identifier,entitlements,requirements,flags,runtime --sign "$IDENTITY" "$1"; }
for f in "$APP"/Contents/Frameworks/*.framework/Versions/A "$APP"/Contents/Frameworks/*.dylib; do
  [ -e "$f" ] && resign "$f"
done
for f in "$APP"/Contents/MacOS/*; do
  [ "$(basename "$f")" = "Zecky Lock it" ] && continue
  resign "$f"
done
resign "$APP"
/usr/bin/codesign --verify --deep --strict "$APP" || die "the signature does not verify."
for f in "$APP"/Contents/MacOS/* "$APP"/Contents/Frameworks/*.framework/Versions/A; do
  [ -e "$f" ] || continue
  # Read first, then search: with pipefail, grep -q ending the pipe early
  # would make codesign's exit count as a failure.
  info=$(/usr/bin/codesign -dvv "$f" 2>&1 || true)
  grep -q "^Timestamp=" <<<"$info" || die "$(basename "$f") has no secure timestamp."
done
# The helpers still match their fingerprints (Lock it refuses them otherwise).
for h in zakurad zainod arti; do
  [ -e "$APP/Contents/MacOS/$h" ] || continue
  /usr/bin/python3 -I "$SRC/scripts/nested-code-pins.py" --check "$h" "$APP/Contents/MacOS/$h" >/dev/null || die "$h no longer matches its fingerprint."
done
say "signed: every program with Developer ID, hardened runtime and a secure timestamp."

# 4. Notarize the app, staple, disk image, notarize, staple, Gatekeeper.
/usr/bin/ditto -c -k --keepParent "$APP" "$WORK/app.zip"
xcrun notarytool submit "$WORK/app.zip" --keychain-profile "$PROFILE" --wait | tee "$WORK/notary-app.txt"
grep -q "status: Accepted" "$WORK/notary-app.txt" || die "Apple did not accept the app (see notary-app.txt; xcrun notarytool log <id> --keychain-profile $PROFILE)."
xcrun stapler staple "$APP"

DMG="$WORK/ZeckyLockIt-$VERSION.dmg"
mkdir -p "$WORK/dmg"
/usr/bin/ditto "$APP" "$WORK/dmg/Zecky Lock it.app"
ln -s /Applications "$WORK/dmg/Applications"
hdiutil create -volname "Zecky Lock it $VERSION" -srcfolder "$WORK/dmg" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
/usr/bin/codesign --force --timestamp --sign "$IDENTITY" "$DMG"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait | tee "$WORK/notary-dmg.txt"
grep -q "status: Accepted" "$WORK/notary-dmg.txt" || die "Apple did not accept the disk image (see notary-dmg.txt)."
xcrun stapler staple "$DMG"
spctl -a -vv -t install "$DMG" 2>&1 | tee "$WORK/spctl.txt"
spctl -a -vv -t exec "$APP" 2>&1 | tee -a "$WORK/spctl.txt"
grep -q "source=Notarized Developer ID" "$WORK/spctl.txt" || die "Gatekeeper does not see a notarized Developer ID app."

# 5. Checksums, signed.
( cd "$WORK" && /usr/bin/shasum -a 256 "$(basename "$DMG")" > SHA256SUMS )
rm -f "$WORK/SHA256SUMS.sig"
ssh-keygen -Y sign -f "$KEY" -n file "$WORK/SHA256SUMS" >/dev/null
ssh-keygen -Y verify -f "$SRC/allowed_signers" -I dev@zecky.app -n file -s "$WORK/SHA256SUMS.sig" < "$WORK/SHA256SUMS" \
  || die "the checksum signature does not verify against allowed_signers."

say "done: $(cat "$WORK/SHA256SUMS")"
cat <<NEXT

Next, by hand, after opening $DMG on this Mac once:
  1. The BLAKE3-bound release tag on this commit (signed):
       git bolt tag v$VERSION ${COMMIT:0:7} --digest-name -m "Zecky Lock it for Mac $VERSION ($BUILD)"
  2. Check it (git-bolt 6: "verify tag"; "tag --verify" no longer exists):
       git bolt verify tag "\$(git tag --points-at ${COMMIT:0:7} | grep '^v$VERSION+b3-')"
     Push it:  git push origin "\$(git tag --points-at ${COMMIT:0:7} | grep '^v$VERSION+b3-')"
  3. The release, with the four files (allowed_signers so the sums can be
     checked without cloning):
       gh release create "\$(git tag --points-at ${COMMIT:0:7} | grep '^v$VERSION+b3-')" \\
         "$DMG" "$WORK/SHA256SUMS" "$WORK/SHA256SUMS.sig" "$SRC/allowed_signers" \\
         --repo zecky-app/zecky-lock-it-mac --verify-tag --title "Zecky Lock it for Mac $VERSION"
NEXT

#!/bin/bash
# Builds, notarizes and publishes a Disbar release.
#   ./scripts/release.sh            # uses the version in Info.plist
# Needs: Developer ID cert, notarytool keychain profile "disbar-notary",
#        Sparkle EdDSA key in the keychain (account "disbar"), gh CLI.
# Release notes: scripts/notes/<version>.md (optional).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

BRANCH="$(git rev-parse --abbrev-ref HEAD)"
if [[ "$BRANCH" != "main" ]]; then
    echo "error: release.sh must be run from main (currently on $BRANCH)" >&2
    exit 1
fi
if [[ -n "$(git status --porcelain)" ]]; then
    echo "error: working tree is not clean; commit or stash changes first" >&2
    exit 1
fi

VERSION="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
BUILD="$(plutil -extract CFBundleVersion raw Info.plist)"
MIN_OS="$(plutil -extract LSMinimumSystemVersion raw Info.plist)"
TAG="v$VERSION"
PROFILE="${NOTARY_PROFILE:-disbar-notary}"
DIST="$ROOT_DIR/dist"
SPARKLE_BIN="$ROOT_DIR/Vendor/VerifiedSparkle/bin"
REPO="stuible/disbar"

echo "==> Building Disbar $VERSION ($BUILD)"
./build.sh
echo "==> Checking translations"
./scripts/sync-strings.sh --check
APP="$ROOT_DIR/build/Disbar.app"

rm -rf "$DIST"; mkdir -p "$DIST"

echo "==> Notarizing app"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$DIST/notary.zip"
xcrun notarytool submit "$DIST/notary.zip" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$APP"
rm "$DIST/notary.zip"

echo "==> Packaging zip (Sparkle updates + Homebrew)"
ZIP="$DIST/Disbar-$VERSION.zip"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

echo "==> Packaging DMG (drag to Applications)"
DMG="$DIST/Disbar-$VERSION.dmg"
./scripts/make_dmg.sh "$APP" "$DMG"
SIGN_IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application:/ { print $2; exit }')"
codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"

echo "==> Updating appcast.xml"
SIG_ATTRS="$("$SPARKLE_BIN/sign_update" --account disbar "$ZIP")"
LENGTH="$(stat -f%z "$ZIP")"
PUBDATE="$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')"
URL="https://github.com/$REPO/releases/download/$TAG/Disbar-$VERSION.zip"
NOTES_FILE="scripts/notes/$VERSION.md"
if [[ -f "$NOTES_FILE" ]]; then
    # Sparkle shows this HTML directly in its update window.
    NOTES_XML="      <description><![CDATA[
$(python3 scripts/notes_to_html.py "$NOTES_FILE")
      ]]></description>"
else
    NOTES_XML="      <sparkle:releaseNotesLink>https://github.com/$REPO/releases/tag/$TAG</sparkle:releaseNotesLink>"
fi
ITEM="    <item>
      <title>Disbar $VERSION</title>
      <pubDate>$PUBDATE</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$MIN_OS</sparkle:minimumSystemVersion>
$NOTES_XML
      <enclosure url=\"$URL\" $SIG_ATTRS type=\"application/octet-stream\"/>
    </item>"
if [[ ! -f appcast.xml ]]; then
    cat > appcast.xml <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Disbar</title>
    <link>https://raw.githubusercontent.com/$REPO/main/appcast.xml</link>
<!-- ITEMS -->
  </channel>
</rss>
EOF
fi
python3 - "$ITEM" <<'PY'
import sys
s = open("appcast.xml").read()
s = s.replace("<!-- ITEMS -->", "<!-- ITEMS -->\n" + sys.argv[1], 1)
open("appcast.xml", "w").write(s)
PY

echo "==> Publishing GitHub release $TAG"
if [[ -f "$NOTES_FILE" ]]; then NOTES_ARGS=(--notes-file "$NOTES_FILE"); else NOTES_ARGS=(--generate-notes); fi
git push origin main   # the release tag must point at the code being released
gh release create "$TAG" "$DMG" "$ZIP" --repo "$REPO" --title "Disbar $TAG" "${NOTES_ARGS[@]}" --target main

# The appcast goes live only after the release assets exist.
git add appcast.xml
git commit -m "Appcast: $TAG"
git push origin main

echo "==> Updating Homebrew cask (stuible/homebrew-tap)"
SHA="$(shasum -a 256 "$ZIP" | awk '{print $1}')"
TAP="$(mktemp -d)"
gh repo clone stuible/homebrew-tap "$TAP" -- -q
sed -e "s/^  version \".*\"/  version \"$VERSION\"/" -e "s/^  sha256 \".*\"/  sha256 \"$SHA\"/" \
    Casks/disbar.rb > "$TAP/Casks/disbar.rb"
( cd "$TAP" && git add Casks/disbar.rb && git commit -qm "disbar $VERSION" && git push -q )
rm -rf "$TAP"
sed -i '' -e "s/^  version \".*\"/  version \"$VERSION\"/" -e "s/^  sha256 \".*\"/  sha256 \"$SHA\"/" Casks/disbar.rb
git add Casks/disbar.rb && git commit -qm "Cask: $VERSION" && git push -q origin main

echo "==> Done: $TAG released (DMG + zip), appcast and Homebrew cask updated."

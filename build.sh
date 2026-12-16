#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="Disbar"
APP_BUNDLE="$ROOT_DIR/build/$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"

SPARKLE_VERSION="2.11.0"
SPARKLE_DIR="$ROOT_DIR/Vendor/VerifiedSparkle"
FRAMEWORKS_DIR="$CONTENTS/Frameworks"

SPARKLE_SHA256="34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e"
# Verify the cached archive too, then extract into a clean directory.
mkdir -p "$ROOT_DIR/Vendor"
archive="$ROOT_DIR/Vendor/Sparkle-$SPARKLE_VERSION.tar.xz"
(
    cd "$ROOT_DIR/Vendor"
    tmp=$(mktemp -d ./sparkle.XXXXXX)
    trap 'rm -rf "$tmp"' EXIT
    if [[ ! -f "$archive" ]]; then
        curl -fsSL "https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VERSION/Sparkle-$SPARKLE_VERSION.tar.xz" > "$tmp/download"
        echo "$SPARKLE_SHA256  $tmp/download" | shasum -a 256 -c -
        mv "$tmp/download" "$archive"
    else
        echo "$SPARKLE_SHA256  ${archive##*/}" | shasum -a 256 -c -
    fi
    mkdir "$tmp/extracted"
    tar -xJf "$archive" -C "$tmp/extracted"
    rm -rf "$SPARKLE_DIR"
    mv "$tmp/extracted" "$SPARKLE_DIR"
)

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$FRAMEWORKS_DIR"
ditto "$SPARKLE_DIR/Sparkle.framework" "$FRAMEWORKS_DIR/Sparkle.framework"

cp "$ROOT_DIR/Info.plist" "$CONTENTS/Info.plist"
if [[ -d "$ROOT_DIR/Assets/AppIcon.icon" ]] && xcrun --find actool >/dev/null 2>&1; then
    xcrun actool "$ROOT_DIR/Assets/AppIcon.icon" \
        --compile "$RESOURCES_DIR" \
        --output-format human-readable-text \
        --output-partial-info-plist "$(mktemp -t disbar_actool)" \
        --app-icon AppIcon \
        --include-all-app-icons \
        --enable-on-demand-resources NO \
        --development-region en \
        --target-device mac \
        --minimum-deployment-target 27.3 \
        --platform macosx >/dev/null
elif [[ -f "$ROOT_DIR/Assets/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/Assets/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi

swiftc \
    ${DISBAR_TRACE_FLAG:-} \
    -O \
    -target arm64-apple-macosx27.3 \
    -parse-as-library \
    -framework AppKit \
    -framework ApplicationServices \
    -framework CoreGraphics \
    -framework SwiftUI \
    -framework Foundation \
    -framework ServiceManagement \
    -F "$SPARKLE_DIR" \
    -framework Sparkle \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    "$ROOT_DIR/Sources/ProtectionOverrideManager.swift" \
    "$ROOT_DIR/Sources/ControlCenterMenuBarHider.swift" \
    "$ROOT_DIR/Sources/LoginTrace.swift" \
    "$ROOT_DIR/Sources/MenuBarPacing.swift" \
    "$ROOT_DIR/Sources/LiveActivityLogWatcher.swift" \
    "$ROOT_DIR/Sources/AppSupport.swift" \
    "$ROOT_DIR/Sources/DisbarApp.swift" \
    -o "$MACOS_DIR/$APP_NAME"

# Prefer Developer ID Application (supports hardened runtime & notarization),
# then Apple Development (keeps TCC permissions across rebuilds), else ad-hoc ("-").
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
        | awk -F'"' '/Developer ID Application:/ { print $2; exit }')"
fi
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
        | awk -F'"' '/Apple Development:/ { print $2; exit }')"
fi
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

echo "Signing with: $SIGN_IDENTITY"
if [[ "$SIGN_IDENTITY" == Developer\ ID\ Application:* ]]; then
    SIGN_FLAGS=(--force --options runtime --timestamp --sign "$SIGN_IDENTITY")
else
    SIGN_FLAGS=(--force --sign "$SIGN_IDENTITY")
fi
# Sign Sparkle's nested helpers inside-out (per Sparkle's docs), then the app.
SPK="$FRAMEWORKS_DIR/Sparkle.framework/Versions/B"
codesign "${SIGN_FLAGS[@]}" "$SPK/XPCServices/Installer.xpc"
codesign "${SIGN_FLAGS[@]}" --preserve-metadata=entitlements "$SPK/XPCServices/Downloader.xpc"
codesign "${SIGN_FLAGS[@]}" "$SPK/Autoupdate"
codesign "${SIGN_FLAGS[@]}" "$SPK/Updater.app"
codesign "${SIGN_FLAGS[@]}" "$FRAMEWORKS_DIR/Sparkle.framework"
codesign "${SIGN_FLAGS[@]}" "$APP_BUNDLE"

echo "Built: $APP_BUNDLE"

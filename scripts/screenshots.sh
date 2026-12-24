#!/bin/bash
# Takes the READMEs' screenshots of the main window, Light and Dark, in every language that has a README.
#   ./scripts/screenshots.sh             # every language: English, plus each docs/README.<language>.md
#   ./scripts/screenshots.sh ru zh-Hans  # only these
#
# Builds a throwaway copy of the app from the current Sources/ and Localization/, with its own bundle
# ID and a fixed state: enabled, everything allowed, and the same time on the clock. The installed
# Disbar and its settings aren't touched. Each language's window comes to the front for a few seconds,
# so don't type meanwhile.
#
# Needs full Xcode, a Retina display, and Screen Recording permission for the app you run it from.
set -euo pipefail
cd "$(dirname "$0")/.."

out="Assets/screenshots"
bundle_id="com.stuible.Disbar.screenshots"

languages=("$@")
if [[ ${#languages[@]} -eq 0 ]]; then
    languages=(en)
    for readme in docs/README.*.md; do
        language=${readme#docs/README.}
        languages+=("${language%.md}")
    done
fi

# English keeps the plain names: main-light.png. The others are main-light.<language>.png.
suffix() { if [[ "$1" == en ]]; then echo ""; else echo ".$1"; fi; }

for language in "${languages[@]}"; do
    if [[ "$language" != en ]] && ! grep -q "\"$language\" : {" Localization/Localizable.xcstrings; then
        echo "error: Localizable.xcstrings has no translation for $language" >&2
        exit 1
    fi
done
if ! swift -e 'import CoreGraphics; import Foundation; exit(CGPreflightScreenCaptureAccess() ? 0 : 1)'; then
    echo "error: allow Screen Recording for the app you run this from, in System Settings › Privacy & Security" >&2
    exit 1
fi

tmp=$(mktemp -d)
cleanup() {
    rm -rf "$tmp"
    # The throwaway app's own preferences, such as its window position.
    defaults delete "$bundle_id" >/dev/null 2>&1 || true
}
trap cleanup EXIT

mkdir "$tmp/src" "$tmp/shots"
cp -R Sources Assets Localization Info.plist build.sh "$tmp/src/"
mkdir "$tmp/src/Vendor"
# Saves downloading Sparkle again. build.sh checks it either way.
cp Vendor/Sparkle-*.tar.xz "$tmp/src/Vendor/" 2>/dev/null || true
cp scripts/screenshots.swift "$tmp/src/Sources/App/DisbarMain.swift"

# Fix the state, and leave out everything that reads or changes settings. Each edit has to match exactly
# once, so a change in the app stops the script here instead of giving a wrong screenshot.
python3 - "$tmp/src" "$bundle_id" <<'PY'
import sys

root, bundle_id = sys.argv[1:]


def edit(path, *changes):
    with open(f"{root}/{path}", encoding="utf-8") as f:
        text = f.read()
    for old, new in changes:
        if text.count(old) != 1:
            sys.exit(f"error: {path} has changed. Update scripts/screenshots.sh, which looks for:\n{old}")
        text = text.replace(old, new)
    with open(f"{root}/{path}", "w", encoding="utf-8") as f:
        f.write(text)


edit("Sources/App/AppModel.swift",
     ("var mode = ProtectionOverrideManager.mode", "var mode = LiveActivityMode.allApps"),
     ("var showsMenuBarIcon = !MenuBarHidingManager.shared.hidesMenuBarIcon", "var showsMenuBarIcon = false"),
     ("var iconForUntrustedApps = MenuBarHidingManager.shared.showsIconForUntrustedApps",
      "var iconForUntrustedApps = false"),
     ("var openAtLogin = LoginItemManager.isEnabled", "var openAtLogin = true"),
     ("var loginNeedsApproval = LoginItemManager.needsApproval", "var loginNeedsApproval = false"),
     ("var controlCenterAccess = FileAccess.controlCenterReadable()", "var controlCenterAccess = true"),
     ("var preferencesAccess = FileAccess.controlCenterReadable()", "var preferencesAccess = true"),
     ("var protectionOverrideAllowed = AXIsProcessTrusted()", "var protectionOverrideAllowed = true"),
     # A stray click or key press while the window is in front does nothing.
     ("func setIndicator(_ new: Indicator) { apply(new, audience) }", "func setIndicator(_ new: Indicator) {}"),
     ("        LoginItemManager.setEnabled(enabled)\n", ""))
edit("Sources/MainWindow/MainView.swift", ("        .task { await model.monitor() }\n", ""))
edit("Sources/MainWindow/IndicatorThumbnail.swift",
     ("Text(context.date,",
      "Text(Calendar.current.date(bySettingHour: 22, minute: 36, second: 0, of: context.date)!,"))
edit("Info.plist", ("<string>com.stuible.Disbar</string>", f"<string>{bundle_id}</string>"))
# Quicker to compile, and it looks the same.
edit("build.sh", ("    -O \\\n", '    -Onone -j "$(sysctl -n hw.ncpu)" \\\n'))
PY

echo "Building…"
if ! SIGN_IDENTITY=- "$tmp/src/build.sh" >"$tmp/build.log" 2>&1; then
    cat "$tmp/build.log" >&2
    exit 1
fi
app="$tmp/src/build/Disbar.app/Contents/MacOS/Disbar"

for language in "${languages[@]}"; do
    echo "Capturing ${language}…"
    SCREENSHOT_LIGHT="$tmp/shots/main-light$(suffix "$language").png" \
    SCREENSHOT_DARK="$tmp/shots/main-dark$(suffix "$language").png" \
        "$app" -AppleLanguages "($language)" -AppleLocale "$("$app" --locale-for "$language")" \
        2> >(grep -v sandbox_extension_issue_file_to_process >&2)  # harmless, printed for any app run this way
done

# Same size for every language, so the READMEs line up. Nothing is replaced unless they all match.
sizes=$(for shot in "$tmp"/shots/*.png; do
    sips -g pixelWidth -g pixelHeight "$shot" | awk '/pixel/ { printf "%s ", $2 } END { print "" }'
done | sort -u)
if [[ $(wc -l <<<"$sizes") -ne 1 ]]; then
    echo "error: the screenshots have different sizes:" >&2
    echo "$sizes" >&2
    exit 1
fi

mkdir -p "$out"
cp "$tmp"/shots/*.png "$out/"
echo "Saved to $out (${sizes% } pixels):"
(cd "$tmp/shots" && ls)

for language in "${languages[@]}"; do
    if [[ "$language" == en ]]; then readme=README.md; else readme="docs/README.$language.md"; fi
    for look in light dark; do
        image="$out/main-$look$(suffix "$language").png"
        grep -qF "$image" "$readme" 2>/dev/null || echo "note: $readme doesn't show $image" >&2
    done
done
echo "Look at each one before committing: no English left, nothing cut off, nothing scrolled out of view."

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Keep test-only access to the private budget out of the app.
cat Sources/ControlCenterMenuBarHider.swift Tests/MenuBarPacing.swift > "$tmp/Hider.swift"
swiftc -D DISBAR_TEST -parse-as-library "$tmp/Hider.swift" Sources/{MenuBarPacing,LoginTrace,LiveActivityLogWatcher,ProtectionOverrideManager}.swift -o "$tmp/org.disbar.tests.$$"
"$tmp/org.disbar.tests.$$"

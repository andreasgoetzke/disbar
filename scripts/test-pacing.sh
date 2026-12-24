#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
# removePersistentDomain leaves empty plists behind (and a failed precondition skips it), so delete
# the test-only domains here on every exit.
cleanup() {
  rm -rf "$tmp"
  rm -f ~/Library/Preferences/org.disbar.tests.*.plist ~/Library/Preferences/org.disbar.fixture.*.plist \
    ~/Library/Preferences/ByHost/org.disbar.fixture.*.plist
}
trap cleanup EXIT
# Keep test-only access to the private budget out of the app.
cat Sources/MenuBarIcon/ControlCenterMenuBarHider.swift Tests/MenuBarPacing.swift > "$tmp/Hider.swift"
swiftc -D DISBAR_TEST -parse-as-library "$tmp/Hider.swift" Sources/MenuBarIcon/{ContainerPreferences,ControlCenterAllowlist,IconExpectation,IconInterceptor,MenuBarPacing,RestartMonitor}.swift \
  Sources/LiveActivity/{LiveActivityLogWatcher,LogEvent,WakeSignals,LiveActivityClientWatcher,DisplayInUseStateObserver,ProtectionOverrideManager,DetectedClient,LiveActivityMode}.swift \
  Sources/App/{FileAccess,OnlyTarget,Indicator,IndicatorAudience,TrustStore}.swift -o "$tmp/org.disbar.tests.$$"
"$tmp/org.disbar.tests.$$"

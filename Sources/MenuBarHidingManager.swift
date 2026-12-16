import AppKit
import ApplicationServices
import SwiftUI

@MainActor
final class MenuBarHidingManager {
    static let shared = MenuBarHidingManager()

    private static let enabledKey = "coverMenuBarIconEnabled"
    private static let setupCompleteKey = "onboardingCompletedV1"

    private init() {}

    var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.enabledKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
            if newValue {
                start()
            } else {
                ControlCenterMenuBarHider.shared.disableAndRestore()
            }
        }
    }

    var hasCompletedOnboarding: Bool {
        get {
            if UserDefaults.standard.bool(forKey: Self.setupCompleteKey) {
                return true
            }
            // Existing users who already enabled hiding and granted FDA skip onboarding automatically
            return isEnabled && ControlCenterMenuBarHider.shared.hasFullDiskAccess
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.setupCompleteKey)
        }
    }

    var statusError: String? {
        ControlCenterMenuBarHider.shared.statusError
    }

    /// First-run default: hide Live Activities, hide the icon, start at login.
    func enableEverything() {
        LoginItemManager.setEnabled(true)
        if !isEnabled { isEnabled = true } else { start() }
    }

    func startIfEnabled(forceReapply: Bool = false) {
        guard isEnabled else { return }
        start(forceRestart: forceReapply)
    }

    func handleApplicationWillTerminate() {
        // Keep Control Center preference intact across quits/reboots; only stop watchers.
        ControlCenterMenuBarHider.shared.stopWatchers()
    }

    private func start(forceRestart: Bool = false) {
        ProtectionOverrideManager.hideAllInBackground()
        ControlCenterMenuBarHider.shared.start(forceRestart: forceRestart)
    }
}

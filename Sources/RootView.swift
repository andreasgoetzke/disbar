import AppKit
import ApplicationServices
import Combine
import SwiftUI

struct RootView: View {
    @State private var showingOnboarding = !MenuBarHidingManager.shared.hasCompletedOnboarding

    var body: some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .disbarShowSettings)) { _ in
                // Leave the walkthrough only once setup is done (Full Disk Access granted).
                if MenuBarHidingManager.shared.hasCompletedOnboarding || ControlCenterMenuBarHider.shared.hasFullDiskAccess {
                    MenuBarHidingManager.shared.hasCompletedOnboarding = true
                    showingOnboarding = false
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if showingOnboarding {
            OnboardingView(onComplete: { enableNow in
                MenuBarHidingManager.shared.hasCompletedOnboarding = true
                if enableNow {
                    MenuBarHidingManager.shared.enableEverything()
                }
                showingOnboarding = false
            })
        } else {
            SettingsView(onOpenPermissionsGuide: {
                showingOnboarding = true
            })
            .onReceive(NotificationCenter.default.publisher(for: .disbarShowPermissions)) { _ in
                showingOnboarding = true
            }
        }
    }
}

import AppKit
import ApplicationServices
import SwiftUI

struct OnboardingView: View {
    let onComplete: (_ enableNow: Bool) -> Void

    @State private var fullDiskAccess = ControlCenterMenuBarHider.shared.hasFullDiskAccess
    @State private var axTrusted = AXIsProcessTrusted()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: AppIconHeader.size, height: AppIconHeader.size)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Welcome to Disbar")
                        .font(.title3.weight(.semibold))
                    Text("Quick setup to hide macOS 27.3's Protection Override icon while keeping Focus, Live Activities, and Clock clicks working natively.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider()

            // Step 1: Full Disk Access (Required)
            PermissionStepCard(
                stepNumber: 1,
                title: "Full Disk Access",
                badgeText: fullDiskAccess ? "Granted" : "Required",
                badgeColor: fullDiskAccess ? .green : .orange,
                isGranted: fullDiskAccess,
                whyText: "macOS stores its \"Allow in the Menu Bar\" list inside a protected Control Center preferences file. Disbar needs Full Disk Access only to mark the Protection Override icon as disallowed and re-apply it after reboots.",
                steps: [
                    "Click \"Open Full Disk Access\" below.",
                    "Find Disbar in the list (or click + and choose Disbar in Applications) and toggle it On.",
                    "That's it. Disbar notices right away and turns everything on. If macOS offers to Quit & Reopen Disbar, either choice is fine."
                ],
                buttonTitle: "Open Full Disk Access",
                action: { SystemSettingsLinks.openFullDiskAccess() }
            )

            // Step 2: System & App Protection Override (Recommended)
            PermissionStepCard(
                stepNumber: 2,
                title: "System & App Protection Override",
                badgeText: axTrusted ? "Granted" : "Recommended",
                badgeColor: axTrusted ? .green : .blue,
                isGranted: axTrusted,
                whyText: "Disbar uses this only to check whether the icon is still showing (for example after a reboot). When it is, Disbar briefly re-toggles the allowlist so macOS removes it. Your mouse is never touched.",
                steps: [
                    "Click \"Open Protection Override\" below.",
                    "Toggle Disbar On in System & App Protection Override.",
                    "Prefer not to grant this? Skip it and ⌘-drag the icon off the menu bar yourself if it ever reappears."
                ],
                buttonTitle: "Open Protection Override",
                action: { SystemSettingsLinks.openProtectionOverride() }
            )

            HStack {
                Button("Skip to Settings") {
                    onComplete(false)
                }
                .buttonStyle(.link)
                .font(.caption)

                Spacer()

                Button(fullDiskAccess ? "Done" : "Waiting for Full Disk Access...") {
                    onComplete(true)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!fullDiskAccess)
            }
            .padding(.top, 2)
        }
        .padding(18)
        .frame(width: 500)
        .onAppear {
            if fullDiskAccess && !UserDefaults.standard.bool(forKey: "onboardingCompletedV1") {
                MenuBarHidingManager.shared.enableEverything()
            }
        }
        .task {
            // Stop as soon as the sleep is cancelled, so a closing view never polls once more.
            while (try? await Task.sleep(for: .seconds(1))) != nil {
                pollPermissions()
            }
        }
    }

    private func pollPermissions() {
        let nowFDA = ControlCenterMenuBarHider.shared.hasFullDiskAccess
        if nowFDA && !fullDiskAccess {
            // Granted: turn everything on immediately (no Quit & Reopen needed).
            MenuBarHidingManager.shared.enableEverything()
        }
        fullDiskAccess = nowFDA
        axTrusted = AXIsProcessTrusted()
    }
}

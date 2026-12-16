import AppKit
import ApplicationServices
import SwiftUI

struct SettingsView: View {
    let onOpenPermissionsGuide: () -> Void

    @AppStorage(ProtectionOverrideManager.automaticKey) private var hideActivities = true
    @State private var clients: [DetectedClient] = []
    @State private var hideIconEnabled = MenuBarHidingManager.shared.isEnabled
    @State private var startAtLogin = LoginItemManager.isEnabled
    @State private var fullDiskAccess = ControlCenterMenuBarHider.shared.hasFullDiskAccess
    @State private var controlCenterApplied = ControlCenterMenuBarHider.shared.isApplied
    @State private var axTrusted = AXIsProcessTrusted()
    @State private var hiderError: String?
    @State private var tick = 0
    @State private var loginNeedsApproval = LoginItemManager.needsApproval
    @State private var iconVisible: Bool? = nil

    private var liveActivityStatus: StatusChecklist.Item {
        if !ProtectionOverrideManager.isPrivateAPIAvailable { return .init(.bad, "Live Activities: not supported on this macOS version") }
        if clients.isEmpty { return .init(.good, "Live Activities: no apps using Protection Override yet") }
        if allLiveActivitiesHidden { return .init(.good, "Live Activities hidden for all \(clients.count) apps") }
        return .init(.warn, "Live Activities hidden for \(hiddenCount) of \(clients.count) apps")
    }

    private var iconStatus: StatusChecklist.Item {
        if !fullDiskAccess { return .init(.bad, "Menu bar icon: needs Full Disk Access", fixable: true) }
        if !hideIconEnabled { return .init(.warn, "Menu bar icon: hiding is turned off") }
        if iconVisible == true { return .init(.warn, "Menu bar icon: still visible, removing…") }
        if !controlCenterApplied { return .init(.warn, "Menu bar icon: applying…") }
        if iconVisible == nil { return .init(.good, "Menu bar icon hidden (grant Protection Override to auto-verify)", fixable: true) }
        return .init(.good, "Menu bar icon hidden")
    }

    private var loginStatus: StatusChecklist.Item {
        if startAtLogin { return .init(.good, "Starts automatically at login") }
        if loginNeedsApproval { return .init(.warn, "Start at login needs approval in Login Items") }
        return .init(.warn, "Won't start at login, so hiding stops after a restart")
    }

    private var allLiveActivitiesHidden: Bool {
        !clients.isEmpty && clients.allSatisfy(\.isLiveActivityHidden)
    }

    private var hiddenCount: Int {
        clients.filter(\.isLiveActivityHidden).count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: AppIconHeader.size, height: AppIconHeader.size)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Disbar")
                        .font(.headline)
                    Text("Hide macOS 27.3+ Protection Override Live Activity & Menu Bar Icon")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            StatusChecklist(
                liveActivities: liveActivityStatus,
                icon: iconStatus,
                loginItem: loginStatus,
                onFix: onOpenPermissionsGuide
            )

            // Option 1: Hide Live Activity immediately for all detected apps
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: Binding(
                        get: { hideActivities },
                        set: { toggleAllLiveActivities($0) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Hide Live Activity (All Detected Apps)")
                                .font(.body.weight(.medium))
                            Text("Hide detected Live Activities and keep hiding new ones while menu bar hiding is on.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                    .disabled(!ProtectionOverrideManager.isPrivateAPIAvailable || !fullDiskAccess)
                    .opacity(ProtectionOverrideManager.isPrivateAPIAvailable && fullDiskAccess ? 1 : 0.4)

                    if !ProtectionOverrideManager.isPrivateAPIAvailable {
                        Text("Private Accessibility API unavailable on this macOS version.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else if !fullDiskAccess {
                        fullDiskAccessNotice("Full Disk Access is required to save Live Activity settings.")
                    } else if clients.isEmpty {
                        Text("No Protection Override apps detected yet.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("\(hiddenCount) of \(clients.count) apps hidden: \(clients.map(\.displayName).joined(separator: ", "))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .padding(4)
            }

            // Option 2: Hide the fallback menu bar icon via Control Center allowlist
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(isOn: Binding(
                        get: { hideIconEnabled },
                        set: { toggleHideIcon($0) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Hide Fallback Menu Bar Icon")
                                .font(.body.weight(.medium))
                            Text("Updates macOS's Menu Bar allowlist and auto-reapplies after reboot. Focus, Live Activities, and Clock clicks work natively.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                    .disabled(!fullDiskAccess)
                    .opacity(fullDiskAccess ? 1 : 0.4)

                    if !fullDiskAccess {
                        fullDiskAccessNotice("Full Disk Access is required to edit Control Center's Menu Bar allowlist.")
                    } else if hideIconEnabled {
                        HStack {
                            Image(systemName: controlCenterApplied ? "checkmark.circle.fill" : "clock.fill")
                                .foregroundStyle(controlCenterApplied ? .green : .secondary)
                            Text(controlCenterApplied
                                 ? "Allowlist applied. Auto-verifies on login & wake."
                                 : "Applying allowlist...")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Reapply Now") {
                                ControlCenterMenuBarHider.shared.ensureHidden(forceRestart: true)
                                refreshState()
                            }
                            .controlSize(.small)
                        }
                    }

                    if !axTrusted {
                        HStack {
                            Image(systemName: "info.circle.fill")
                                .foregroundStyle(.secondary)
                            Text("Grant System & App Protection Override so Disbar can detect and remove the icon automatically.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Setup...") {
                                onOpenPermissionsGuide()
                            }
                            .controlSize(.small)
                        }
                    }

                    // The Full Disk Access notice above already covers that case.
                    if fullDiskAccess, let hiderError {
                        Text(hiderError)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    Toggle("Start Invisibly at Login", isOn: Binding(
                        get: { startAtLogin },
                        set: { val in
                            LoginItemManager.setEnabled(val)
                            startAtLogin = LoginItemManager.isEnabled
                            loginNeedsApproval = LoginItemManager.needsApproval
                        }
                    ))
                    .controlSize(.small)

                    if loginNeedsApproval {
                        HStack {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text("macOS needs you to allow Disbar in Login Items.")
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Open Login Items") { LoginItemManager.openLoginItemsSettings() }
                                .controlSize(.small)
                        }
                    }
                }
                .padding(4)
            }

            HStack {
                Text(hideIconEnabled
                     ? "Closing this window keeps Disbar active invisibly."
                     : "Closing this window quits Disbar.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Refresh Status", systemImage: "arrow.clockwise", action: refreshState)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                .help("Refresh status")
            }
        }
        .padding(18)
        .frame(width: 470)
        .onAppear {
            refreshState()
        }
        .task {
            // Stop as soon as the sleep is cancelled, so a closing view never polls once more.
            while (try? await Task.sleep(for: .seconds(1))) != nil {
                pollStatus()
            }
        }
    }

    private func pollStatus() {
        let nowFDA = ControlCenterMenuBarHider.shared.hasFullDiskAccess
        let nowApplied = ControlCenterMenuBarHider.shared.isApplied
        let nowTrusted = AXIsProcessTrusted()
        let nowErr = MenuBarHidingManager.shared.statusError
        tick += 1
        if tick % 3 == 0 { refreshState() }

        if nowFDA && !fullDiskAccess && hideIconEnabled {
            ControlCenterMenuBarHider.shared.ensureHidden(forceRestart: false)
        }

        if nowFDA != fullDiskAccess
            || nowApplied != controlCenterApplied
            || nowTrusted != axTrusted
            || nowErr != hiderError {
            fullDiskAccess = nowFDA
            controlCenterApplied = nowApplied
            axTrusted = nowTrusted
            hiderError = nowErr
            refreshState()
        }
    }

    private func refreshState() {
        ProtectionOverrideManager.loadDetectedClients { clients = $0 }
        fullDiskAccess = ControlCenterMenuBarHider.shared.hasFullDiskAccess
        controlCenterApplied = ControlCenterMenuBarHider.shared.isApplied
        axTrusted = AXIsProcessTrusted()
        hideIconEnabled = MenuBarHidingManager.shared.isEnabled
        startAtLogin = LoginItemManager.isEnabled
        hiderError = MenuBarHidingManager.shared.statusError
        loginNeedsApproval = LoginItemManager.needsApproval
        Task {
            iconVisible = await Task.detached(priority: .utility) {
                ControlCenterMenuBarHider.isIconVisibleNow()
            }.value
        }
    }

    private func fullDiskAccessNotice(_ message: String) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Open Settings") {
                SystemSettingsLinks.openFullDiskAccess()
            }
            .controlSize(.small)
        }
    }

    private func toggleAllLiveActivities(_ hidden: Bool) {
        ProtectionOverrideManager.setAllDetectedInBackground(hidden) { clients = $0 }
    }

    private func toggleHideIcon(_ enabled: Bool) {
        hideIconEnabled = enabled
        MenuBarHidingManager.shared.isEnabled = enabled
        refreshState()
    }
}

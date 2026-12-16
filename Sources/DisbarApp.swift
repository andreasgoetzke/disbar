import AppKit
import ApplicationServices
import Combine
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

enum SystemSettingsLinks {
    static func openFullDiskAccess() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openProtectionOverride() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let isBackgroundLaunch = CommandLine.arguments.contains("--background") || LoginItemManager.wasLaunchedAtLogin
        let forceReapply = CommandLine.arguments.contains("--reapply")

        if AppMover.moveToApplicationsIfNeeded() { return }
        installTerminationSignalHandler()
        LoginItemManager.migrateLegacyLaunchAgent()
        _ = UpdaterManager.shared

        MenuBarHidingManager.shared.startIfEnabled(forceReapply: forceReapply)

        if !isBackgroundLaunch {
            showSettingsWindow()
        }
    }

    private var terminationSource: DispatchSourceSignal?

    /// `kill`/launchd send SIGTERM, which skips applicationWillTerminate and would orphan the
    /// `log stream` child. Stop watchers first, then exit.
    private func installTerminationSignalHandler() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            MenuBarHidingManager.shared.handleApplicationWillTerminate()
            exit(0)
        }
        source.resume()
        terminationSource = source
    }

    func applicationWillTerminate(_ notification: Notification) {
        MenuBarHidingManager.shared.handleApplicationWillTerminate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettingsWindow()
        return true
    }

    func showSettingsWindow() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
            NSApp.mainMenu = Self.makeMainMenu()
        }
        if let window = settingsWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let contentView = RootView()
        let hosting = NSHostingController(rootView: contentView)
        let window = NSWindow(contentViewController: hosting)
        window.title = "Disbar"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.settingsWindow = window

        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        if !MenuBarHidingManager.shared.isEnabled {
            NSApp.terminate(nil)
            return
        }
        // Back to invisible: no Dock icon, no menu bar.
        NSApp.setActivationPolicy(.accessory)
    }

    @objc func checkForUpdates(_ sender: Any?) { UpdaterManager.shared.checkForUpdates() }
    @objc func uninstall(_ sender: Any?) { Uninstaller.confirmAndUninstall() }
    @objc func showSettings(_ sender: Any?) {
        showSettingsWindow()
        NotificationCenter.default.post(name: .disbarShowSettings, object: nil)
    }

    @objc func openHelp(_ sender: Any?) { Self.open("https://github.com/stuible/disbar#readme") }
    @objc func openReleaseNotes(_ sender: Any?) { Self.open("https://github.com/stuible/disbar/releases/latest") }
    @objc func reportIssue(_ sender: Any?) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let body = "**Disbar:** \(version)\n**macOS:** \(os)\n\n**What happened?**\n\n**What did you expect?**\n"
        var c = URLComponents(string: "https://github.com/stuible/disbar/issues/new")!
        c.queryItems = [URLQueryItem(name: "body", value: body)]
        if let url = c.url { NSWorkspace.shared.open(url) }
    }
    private static func open(_ s: String) { if let u = URL(string: s) { NSWorkspace.shared.open(u) } }

    @objc func showPermissions(_ sender: Any?) {
        showSettingsWindow()
        NotificationCenter.default.post(name: .disbarShowPermissions, object: nil)
    }

    private static func makeMainMenu() -> NSMenu {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let app = NSMenu(title: "Disbar")
        appItem.submenu = app
        app.addItem(withTitle: "About Disbar", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(withTitle: "Check for Updates…", action: #selector(AppDelegate.checkForUpdates(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Settings…", action: #selector(AppDelegate.showSettings(_:)), keyEquivalent: ",")
        app.addItem(withTitle: "Permissions…", action: #selector(AppDelegate.showPermissions(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Uninstall Disbar…", action: #selector(AppDelegate.uninstall(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Disbar", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit Disbar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let window = NSMenu(title: "Window")
        windowItem.submenu = window
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        NSApp.windowsMenu = window

        let helpItem = NSMenuItem()
        main.addItem(helpItem)
        let help = NSMenu(title: "Help")
        helpItem.submenu = help
        help.addItem(withTitle: "Disbar Help", action: #selector(AppDelegate.openHelp(_:)), keyEquivalent: "?")
        help.addItem(withTitle: "Release Notes", action: #selector(AppDelegate.openReleaseNotes(_:)), keyEquivalent: "")
        help.addItem(.separator())
        help.addItem(withTitle: "Report an Issue…", action: #selector(AppDelegate.reportIssue(_:)), keyEquivalent: "")
        NSApp.helpMenu = help
        return main
    }
}

extension Notification.Name {
    static let disbarShowPermissions = Notification.Name("DisbarShowPermissions")
    static let disbarShowSettings = Notification.Name("DisbarShowSettings")
}

@main
struct DisbarMain {
    @MainActor static func main() {
        if CommandLine.arguments.dropFirst().first == "--restore" {
            Task { @MainActor in
                let ok = await Uninstaller.restore()
                // The app is being removed either way; don't leave a Login Item pointing at it.
                LoginItemManager.setEnabled(false)
                exit(ok ? 0 : 1)
            }
            dispatchMain()
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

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

/// Shared size for the app icon in the window headers, so every screen matches.
enum AppIconHeader {
    static let size: CGFloat = 48
}

struct OnboardingView: View {
    let onComplete: (_ enableNow: Bool) -> Void

    @State private var fullDiskAccess = ControlCenterMenuBarHider.shared.hasFullDiskAccess
    @State private var axTrusted = AXIsProcessTrusted()

    private let pollTimer = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()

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
        .onReceive(pollTimer) { _ in
            let nowFDA = ControlCenterMenuBarHider.shared.hasFullDiskAccess
            if nowFDA && !fullDiskAccess {
                // Granted: turn everything on immediately (no Quit & Reopen needed).
                MenuBarHidingManager.shared.enableEverything()
            }
            fullDiskAccess = nowFDA
            axTrusted = AXIsProcessTrusted()
        }
    }
}

struct PermissionStepCard: View {
    let stepNumber: Int
    let title: String
    let badgeText: String
    let badgeColor: Color
    let isGranted: Bool
    let whyText: String
    let steps: [String]
    let buttonTitle: String
    let action: () -> Void

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: isGranted ? "checkmark.circle.fill" : "\(stepNumber).circle.fill")
                        .font(.title3)
                        .foregroundStyle(isGranted ? .green : .accentColor)

                    Text(title)
                        .font(.body.weight(.semibold))

                    Spacer()

                    Text(badgeText)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(badgeColor.opacity(0.15))
                        .foregroundStyle(badgeColor)
                        .clipShape(Capsule())
                }

                Text(whyText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !isGranted {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(steps.enumerated()), id: \.offset) { idx, step in
                            HStack(alignment: .top, spacing: 6) {
                                Text("\(idx + 1).")
                                    .font(.caption.monospacedDigit().weight(.medium))
                                    .foregroundStyle(.secondary)
                                Text(step)
                                    .font(.caption)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.vertical, 2)

                    HStack {
                        Spacer()
                        Button(buttonTitle, action: action)
                            .controlSize(.small)
                    }
                }
            }
            .padding(4)
        }
    }
}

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

    private let trustPollTimer = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()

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
                Button {
                    refreshState()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Refresh status")
            }
        }
        .padding(18)
        .frame(width: 470)
        .onAppear {
            refreshState()
        }
        .onReceive(trustPollTimer) { _ in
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
        DispatchQueue.global(qos: .utility).async {
            let visible = ControlCenterMenuBarHider.isIconVisibleNow()
            DispatchQueue.main.async { iconVisible = visible }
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

struct StatusChecklist: View {
    struct Item {
        enum Level { case good, warn, bad }
        let level: Level
        let text: String
        let fixable: Bool
        init(_ level: Level, _ text: String, fixable: Bool = false) {
            self.level = level; self.text = text; self.fixable = fixable
        }
    }

    let liveActivities: Item
    let icon: Item
    let loginItem: Item
    let onFix: () -> Void

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                row(liveActivities)
                row(icon)
                row(loginItem)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }

    @ViewBuilder
    private func row(_ item: Item) -> some View {
        HStack(spacing: 6) {
            Image(systemName: item.level == .good ? "checkmark.circle.fill"
                  : item.level == .warn ? "exclamationmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(item.level == .good ? Color.green : item.level == .warn ? Color.orange : Color.red)
            Text(item.text).font(.caption)
            Spacer()
            if item.fixable {
                Button("Fix…", action: onFix).controlSize(.mini)
            }
        }
    }
}

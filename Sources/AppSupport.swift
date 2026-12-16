import AppKit
import ServiceManagement
import Sparkle

// MARK: - Move to Applications

/// Disbar must live in /Applications (macOS ties permissions and the login item to that path).
/// If launched from anywhere else (Downloads, a DMG, an App Translocation mount), offer to move it.
@MainActor
enum AppMover {
    private static let destination = URL(fileURLWithPath: "/Applications/Disbar.app")

    /// Returns true if the app is relaunching from /Applications and this instance should exit.
    static func moveToApplicationsIfNeeded() -> Bool {
        let current = Bundle.main.bundleURL.standardizedFileURL
        let path = current.path
        if path.hasPrefix("/Applications/") { return false }
        // Local developer builds (./build/Disbar.app) are left alone.
        if path.contains("/build/") && !path.contains("/AppTranslocation/") { return false }

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Move Disbar to your Applications folder?"
        alert.informativeText = "macOS only lets Disbar keep its permissions and start at login when it runs from Applications. Disbar will move itself and reopen."
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Quit")
        guard alert.runModal() == .alertFirstButtonReturn else {
            NSApp.terminate(nil)
            return true
        }

        do {
            // Quit any other copy that's running from /Applications, then replace it.
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            where app != NSRunningApplication.current {
                app.terminate()
            }
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.trashItem(at: destination, resultingItemURL: nil)
            }
            try FileManager.default.copyItem(at: current, to: destination)
        } catch {
            let fail = NSAlert()
            fail.messageText = "Couldn't move Disbar"
            fail.informativeText = "Please drag Disbar into your Applications folder in Finder, then open it from there.\n\n\(error.localizedDescription)"
            fail.runModal()
            NSWorkspace.shared.activateFileViewerSelecting([current])
            NSApp.terminate(nil)
            return true
        }

        // Remove the original download (translocated copies are read-only mounts; skip those).
        if !path.contains("/AppTranslocation/") && !path.hasPrefix("/Volumes/") {
            try? FileManager.default.trashItem(at: current, resultingItemURL: nil)
        }

        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: destination, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
        return true
    }
}

// MARK: - Login Item (SMAppService)

@MainActor
enum LoginItemManager {
    /// The pre-1.3 hand-written LaunchAgent, migrated away from on launch.
    private static var legacyPlistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.stuible.Disbar.plist")
    }

    static var status: SMAppService.Status { SMAppService.mainApp.status }

    static var isEnabled: Bool { status == .enabled }
    static var needsApproval: Bool { status == .requiresApproval }

    static func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                if status != .enabled { try SMAppService.mainApp.register() }
            } else {
                if status != .notRegistered && status != .notFound { try SMAppService.mainApp.unregister() }
            }
        } catch {
            NSLog("Disbar: login item update failed: \(error)")
        }
    }

    /// Replaces the old LaunchAgent with a proper Login Item, keeping the user's choice.
    static func migrateLegacyLaunchAgent() {
        guard FileManager.default.fileExists(atPath: legacyPlistURL.path) else { return }
        try? FileManager.default.removeItem(at: legacyPlistURL)
        setEnabled(true)
    }

    static func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    /// True when macOS launched us as a login item (so we stay invisible).
    static var wasLaunchedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == AEEventID(kAEOpenApplication)
            && event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }
}

// MARK: - Updates (Sparkle)

@MainActor
@Observable
final class UpdaterManager {
    static let shared = UpdaterManager()

    let controller: SPUStandardUpdaterController
    private(set) var canCheckForUpdates = false
    @ObservationIgnored private var observation: NSKeyValueObservation?

    private init() {
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { _, change in
            let value = change.newValue ?? false
            // `shared` lives for the whole app, so there's no retain cycle to avoid.
            Task { @MainActor in UpdaterManager.shared.canCheckForUpdates = value }
        }
    }

    var automaticallyChecks: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    var lastCheck: Date? { controller.updater.lastUpdateCheckDate }

    func checkForUpdates() {
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }
}

// MARK: - Uninstall

@MainActor
enum Uninstaller {
    static func restore() async -> Bool {
        let menuOK = await withCheckedContinuation { continuation in
            ControlCenterMenuBarHider.shared.restorePreferences { continuation.resume(returning: $0) }
        }
        let activitiesOK = await ProtectionOverrideManager.restore()
        return menuOK && activitiesOK
    }

    static func confirmAndUninstall() {
        let alert = NSAlert()
        alert.messageText = "Uninstall Disbar?"
        alert.informativeText = "Disbar will put the Protection Override menu bar icon and Live Activities back the way macOS had them, remove itself from Login Items, and move itself to the Trash.\n\nYou can also remove Disbar from Full Disk Access and System & App Protection Override in System Settings afterwards."
        alert.addButton(withTitle: "Uninstall")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        Task {
            NSApp.windows.forEach { $0.orderOut(nil) }
            guard await restore() else {
                let error = NSAlert()
                error.messageText = "Could not restore all settings"
                error.informativeText = "Check Full Disk Access, then reopen Disbar and try uninstalling again. Your saved settings have been kept."
                error.runModal()
                NSApp.terminate(nil)
                return
            }
            LoginItemManager.setEnabled(false)
            if let bid = Bundle.main.bundleIdentifier {
                UserDefaults.standard.removePersistentDomain(forName: bid)
            }
            try? FileManager.default.trashItem(at: Bundle.main.bundleURL, resultingItemURL: nil)
            NSApp.terminate(nil)
        }
    }
}

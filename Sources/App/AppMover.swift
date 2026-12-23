import AppKit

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
        alert.messageText = String(localized: "Move Disbar to your Applications folder?")
        alert.informativeText = String(localized: "macOS only lets Disbar keep its permissions and start at login when it runs from Applications. Disbar will move itself and reopen.")
        alert.addButton(withTitle: String(localized: "Move to Applications"))
        alert.addButton(withTitle: String(localized: "Quit"))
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
            // The copy keeps the download's quarantine flag, so Gatekeeper would ask about it a
            // second time. This copy is the one the user just approved, so clear the flag.
            clearQuarantine(at: destination)
        } catch {
            let fail = NSAlert()
            fail.messageText = String(localized: "Couldn't move Disbar")
            fail.informativeText = String(localized: "Please drag Disbar into your Applications folder in Finder, then open it from there.\n\n\(error.localizedDescription)")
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

    private static func clearQuarantine(at url: URL) {
        let name = "com.apple.quarantine"
        removexattr(url.path, name, XATTR_NOFOLLOW)
        guard let files = FileManager.default.enumerator(atPath: url.path) else { return }
        for case let file as String in files {
            removexattr(url.appendingPathComponent(file).path, name, XATTR_NOFOLLOW)
        }
    }
}

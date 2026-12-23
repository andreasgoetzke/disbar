import AppKit
import Foundation
import os

/// The two protected locations Disbar edits (issue #11).
///
/// Full Disk Access isn't needed. Choosing each location in an Open panel inside Disbar gives it
/// access to just that location, and Control Center's container also gets macOS's "data from other
/// apps" prompt. macOS remembers both. The folder chooser under System Settings › Full Disk Access is
/// a different route, and it refuses these locations. Full Disk Access still works and stays as a fallback.
enum FileAccess {
    private static let home = FileManager.default.homeDirectoryForCurrentUser

    /// Control Center's preferences: the "Allow in the Menu Bar" list (menu bar icon).
    static let controlCenterURL = home
        .appendingPathComponent("Library/Group Containers/group.com.apple.controlcenter/Library/Preferences", isDirectory: true)
    /// com.apple.universalaccess, where macOS keeps the apps whose Live Activity is hidden.
    static let universalAccessURL = home
        .appendingPathComponent("Library/Preferences/com.apple.universalaccess.plist", isDirectory: false)

    static let controlCenterFolder = "~/Library/Group Containers/group.com.apple.controlcenter"
    static let universalAccessFile = "~/Library/Preferences/com.apple.universalaccess.plist"

    /// Disbar can read (and so edit) Control Center's preferences.
    nonisolated static func controlCenterReadable() -> Bool {
        ControlCenterMenuBarHider.fullDiskAccessGranted()
    }

    private static let probeKey = "DisbarAccessCheck"
    private static let cache = OSAllocatedUnfairLock<(writable: Bool, checked: Date)?>(initialState: nil)

    /// Disbar can save com.apple.universalaccess. Anyone can read that file, but macOS refuses writes
    /// without access, so this writes a throwaway key and removes it again. The answer is reused for
    /// `maxAge` seconds, since each check starts two processes.
    nonisolated static func preferencesWritable(maxAge: TimeInterval = 30) -> Bool {
        if let cached = cache.withLock({ $0 }), Date().timeIntervalSince(cached.checked) < maxAge {
            return cached.writable
        }
        let writable = run(["write", "com.apple.universalaccess", probeKey, "-bool", "true"])
        if writable { _ = run(["delete", "com.apple.universalaccess", probeKey]) }
        cache.withLock { $0 = (writable, Date()) }
        return writable
    }

    /// Whether Disbar can use at least one of the two locations.
    static func hasAny() -> Bool { controlCenterReadable() || preferencesWritable() }

    nonisolated static func forgetCachedAnswer() {
        cache.withLock { $0 = nil }
    }

    private static func run(_ arguments: [String]) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        proc.arguments = arguments
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do { try proc.run() } catch { return false }
        proc.waitUntilExit()
        return proc.terminationStatus == 0
    }

    // MARK: - Asking for access

    enum Location: String, CaseIterable {
        case controlCenter, universalAccess

        var url: URL {
            switch self {
            case .controlCenter: FileAccess.controlCenterURL
            case .universalAccess: FileAccess.universalAccessURL
            }
        }

        fileprivate var bookmarkKey: String { "accessBookmark.\(rawValue)" }
    }

    /// Asks for each location Disbar can't use yet, one Open panel at a time. Returns false if the
    /// person cancels, so the caller stops instead of showing the next panel.
    @MainActor
    @discardableResult
    static func request(_ locations: [Location]) -> Bool {
        for location in locations {
            guard request(location) else { return false }
        }
        forgetCachedAnswer()
        return true
    }

    @MainActor
    private static func request(_ location: Location) -> Bool {
        let target = location.url.standardizedFileURL
        NSApp.activate()
        if location == .controlCenter {
            // Touching the container first brings up macOS's "data from other apps" prompt.
            let fd = open(target.path, O_RDONLY)
            if fd >= 0 { close(fd) }
        }

        let delegate = OnlyTarget(path: target.path)
        let panel = NSOpenPanel()
        panel.delegate = delegate
        panel.canChooseFiles = location == .universalAccess
        panel.canChooseDirectories = location == .controlCenter
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.showsHiddenFiles = true
        panel.prompt = String(localized: "Allow")
        switch location {
        case .controlCenter:
            // Opening inside the folder means Allow chooses it, with nothing to select.
            panel.directoryURL = target
            panel.title = String(localized: "Allow Access to Menu Bar Settings")
            panel.message = String(localized: "Click Allow to choose this “Preferences” folder. Disbar changes only Control Center’s menu bar list.")
        case .universalAccess:
            // A file URL opens its folder with the file already selected; the delegate disables the rest.
            panel.directoryURL = target
            panel.title = String(localized: "Allow Access to Live Activity Settings")
            panel.message = String(localized: "Select “com.apple.universalaccess.plist”, then click Allow.")
        }
        guard panel.runModal() == .OK, let picked = panel.url?.standardizedFileURL,
              picked.path == target.path else { return false }

        // macOS records the grant itself; the bookmark is a backup that's reapplied at launch.
        if let bookmark = try? picked.bookmarkData(options: .withSecurityScope,
                                                  includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(bookmark, forKey: location.bookmarkKey)
        }
        _ = picked.startAccessingSecurityScopedResource()
        return true
    }

    /// At launch, reapplies the saved bookmarks. Access stays on until Disbar quits.
    static func restoreBookmarks() {
        for location in Location.allCases {
            guard let data = UserDefaults.standard.data(forKey: location.bookmarkKey) else { continue }
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope,
                                     bookmarkDataIsStale: &stale) else { continue }
            _ = url.startAccessingSecurityScopedResource()
            if stale, let fresh = try? url.bookmarkData(options: .withSecurityScope,
                                                       includingResourceValuesForKeys: nil, relativeTo: nil) {
                UserDefaults.standard.set(fresh, forKey: location.bookmarkKey)
            }
        }
    }
}

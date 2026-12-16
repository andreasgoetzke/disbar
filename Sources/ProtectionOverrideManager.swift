import AppKit
import CoreFoundation
import Darwin
import Foundation
import os

struct DetectedClient: Identifiable, Hashable {
    let id: String // Client identifier passed to _AXAPIUsage* (bundle ID or executable path)
    let displayName: String
    var isLiveActivityHidden: Bool
}

enum ProtectionOverrideManager {
    private static let universalAccessDomain = "com.apple.universalaccess" as CFString
    private static let log = Logger(subsystem: "com.stuible.Disbar", category: "liveActivity")

    private typealias GetHiddenFn = @convention(c) (CFString) -> Bool
    private typealias SetHiddenFn = @convention(c) (CFString, Bool) -> Void

    private static let libAccessibilityHandle: UnsafeMutableRawPointer? = dlopen("/usr/lib/libAccessibility.dylib", RTLD_LAZY)

    private static let getHiddenSymbol: GetHiddenFn? = {
        guard let handle = libAccessibilityHandle,
              let sym = dlsym(handle, "_AXAPIUsageLiveActivityHiddenForClient") else {
            return nil
        }
        return unsafeBitCast(sym, to: GetHiddenFn.self)
    }()

    private static let setHiddenSymbol: SetHiddenFn? = {
        guard let handle = libAccessibilityHandle,
              let sym = dlsym(handle, "_AXAPIUsageSetLiveActivityHiddenForClient") else {
            return nil
        }
        return unsafeBitCast(sym, to: SetHiddenFn.self)
    }()

    static var isPrivateAPIAvailable: Bool {
        getHiddenSymbol != nil && setHiddenSymbol != nil
    }

    static func isLiveActivityHidden(forClient clientID: String) -> Bool {
        guard let fn = getHiddenSymbol else { return false }
        return fn(clientID as CFString)
    }

    static func setLiveActivityHidden(_ hidden: Bool, forClient clientID: String) {
        guard let fn = setHiddenSymbol else { return }
        fn(clientID as CFString, hidden)
    }

    /// The hidden-clients list as actually saved on disk, read by a separate `defaults` process.
    ///
    /// `_AXAPIUsageSetLiveActivityHiddenForClient` writes through CFPreferences, and macOS can refuse
    /// that write (TCC gates com.apple.universalaccess on the responsible process). The API still
    /// reports success, and this process's own CFPreferences cache (which the getter reads) shows the
    /// unsaved value. A fresh process asks cfprefsd, so it sees the truth. Credit: this pitfall was
    /// documented by NoLive (https://github.com/syscl/NoLive).
    /// Returns nil if the read itself fails.
    static func persistedHiddenClients() -> Set<String>? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        proc.arguments = ["export", "com.apple.universalaccess", "-"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0,
                  let dict = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                return nil
            }
            return Set(dict["APIUsageLiveActivityHiddenClients"] as? [String] ?? [])
        } catch {
            return nil
        }
    }

    static func hiddenClientsList() -> [String] {
        CFPreferencesAppSynchronize(universalAccessDomain)
        guard let raw = CFPreferencesCopyValue(
            "APIUsageLiveActivityHiddenClients" as CFString,
            universalAccessDomain,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        ) as? [String] else {
            return []
        }
        return raw
    }

    static func detectedClients() -> [DetectedClient] {
        CFPreferencesAppSynchronize(universalAccessDomain)

        var clientsByID: [String: String] = [:]

        // 1. Parse DisplayInUseState from com.apple.universalaccess for all active/recent apps
        if let stateData = CFPreferencesCopyValue(
            "DisplayInUseState" as CFString,
            universalAccessDomain,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        ) as? Data,
           let plist = try? PropertyListSerialization.propertyList(from: stateData, options: [], format: nil) as? [String: Any],
           let entries = plist["clients"] as? [[String: Any]] {
            for entry in entries {
                guard let clientDict = entry["client"] as? [String: Any],
                      let identityKey = clientDict["identityKey"] as? String else {
                    continue
                }
                let clientID = normalizeIdentityKey(identityKey)
                let displayName = (clientDict["displayName"] as? String) ?? clientID
                clientsByID[clientID] = displayName
            }
        }

        // 2. Include any already-hidden clients from APIUsageLiveActivityHiddenClients
        for hiddenID in hiddenClientsList() where clientsByID[hiddenID] == nil {
            clientsByID[hiddenID] = friendlyName(for: hiddenID)
        }

        // Report what's saved on disk, not this process's possibly-unsaved cache.
        let persisted = persistedHiddenClients()
        return clientsByID.map { id, name in
            DetectedClient(
                id: id,
                displayName: name,
                isLiveActivityHidden: persisted.map { $0.contains(id) } ?? isLiveActivityHidden(forClient: id)
            )
        }
        .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    static func setLiveActivityHiddenForAllDetected(_ hidden: Bool) {
        // Only write clients whose saved state differs, then confirm the write reached disk.
        let pending = detectedClients().filter { $0.isLiveActivityHidden != hidden }
        guard !pending.isEmpty else { return }
        for client in pending {
            setLiveActivityHidden(hidden, forClient: client.id)
        }
        verifyPersisted(hidden: hidden, clientIDs: pending.map(\.id))
    }

    /// Clients whose last write didn't reach disk (macOS refused it); empty when everything saved.
    private(set) static var unsavedClientIDs: Set<String> = []

    private static func verifyPersisted(hidden: Bool, clientIDs: [String]) {
        guard let persisted = persistedHiddenClients() else {
            log.error("Couldn't read back com.apple.universalaccess to verify Live Activity changes")
            return
        }
        let unsaved = clientIDs.filter { persisted.contains($0) != hidden }
        unsavedClientIDs = Set(unsaved)
        if unsaved.isEmpty {
            log.notice("Live Activity \(hidden ? "hidden" : "shown", privacy: .public) for \(clientIDs.count) app(s); saved on disk")
        } else {
            log.error("macOS didn't save the Live Activity change for: \(unsaved.joined(separator: ", "), privacy: .public)")
        }
    }

    private static func normalizeIdentityKey(_ key: String) -> String {
        if key.hasPrefix("bundle:") {
            return String(key.dropFirst("bundle:".count))
        }
        if key.hasPrefix("path:") {
            return String(key.dropFirst("path:".count))
        }
        return key
    }

    private static func friendlyName(for clientID: String) -> String {
        if clientID.hasPrefix("/") {
            return URL(fileURLWithPath: clientID).lastPathComponent
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: clientID) {
            return url.deletingPathExtension().lastPathComponent
        }
        return clientID
    }
}

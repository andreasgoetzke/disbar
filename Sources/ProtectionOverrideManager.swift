import AppKit
import CoreFoundation
import Darwin
import Foundation
import notify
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
    private typealias SetHiddenFn = @convention(c) (CFString, Bool) -> Bool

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

    // MARK: - Reading what's saved

    private static let hiddenClientsKey = "APIUsageLiveActivityHiddenClients"
    /// Posted by `_AXAPIUsageSetLiveActivityHiddenForClient` after it saves; AXVisualSupportAgent
    /// listens for it and re-reads the list.
    private static let hiddenClientsChanged = "com.apple.accessibility.api-usage.live-activity-hidden-clients.changed"

    /// com.apple.universalaccess as saved on disk, read by a separate `defaults` process.
    ///
    /// `_AXAPIUsageSetLiveActivityHiddenForClient` writes through CFPreferences, and macOS can refuse
    /// that write. The API still reports success, and this process's own CFPreferences cache (which
    /// the getter reads) shows the unsaved value. A fresh process asks cfprefsd, so it sees the truth.
    /// Credit: this pitfall was documented by NoLive (https://github.com/syscl/NoLive).
    /// Returns nil if the read fails.
    private static func persistedDomain() -> [String: Any]? {
        guard let data = runDefaults(["export", universalAccessDomain as String, "-"]) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    /// The saved hidden-clients list, in order. nil when the value can't be trusted (unreadable
    /// domain, or the key holds something other than a list of strings): never write back on nil,
    /// or other apps' opt-outs would be lost. A missing key is an empty list.
    static func hiddenClients(in domain: [String: Any]?) -> [String]? {
        guard let domain else { return nil }
        guard let value = domain[hiddenClientsKey] else { return [] }
        return value as? [String]
    }

    static func persistedHiddenClients() -> [String]? {
        hiddenClients(in: persistedDomain())
    }

    /// `current` with `ids` added (appended, keeping order, no duplicates) or removed.
    static func updatedHiddenClients(_ current: [String], ids: [String], hidden: Bool) -> [String] {
        var seen = Set<String>()
        let deduped = current.filter { seen.insert($0).inserted }
        if hidden {
            return deduped + ids.filter { seen.insert($0).inserted }
        }
        let removing = Set(ids)
        return deduped.filter { !removing.contains($0) }
    }

    @discardableResult
    private static func runDefaults(_ arguments: [String]) -> Data? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        proc.arguments = arguments
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do { try proc.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return proc.terminationStatus == 0 ? data : nil
    }

    // MARK: - Detected clients

    static func detectedClients() -> [DetectedClient] {
        detectedClients(saved: persistedDomain())
    }

    /// `saved` is the on-disk domain, or nil to fall back to this process's CFPreferences cache.
    private static func detectedClients(saved: [String: Any]?) -> [DetectedClient] {
        let stateData: Data?
        let hiddenIDs: [String]
        let persisted = hiddenClients(in: saved)
        if let saved, let persisted {
            stateData = saved["DisplayInUseState"] as? Data
            hiddenIDs = persisted
        } else {
            CFPreferencesAppSynchronize(universalAccessDomain)
            stateData = CFPreferencesCopyValue(
                "DisplayInUseState" as CFString, universalAccessDomain,
                kCFPreferencesCurrentUser, kCFPreferencesAnyHost
            ) as? Data
            hiddenIDs = CFPreferencesCopyValue(
                hiddenClientsKey as CFString, universalAccessDomain,
                kCFPreferencesCurrentUser, kCFPreferencesAnyHost
            ) as? [String] ?? []
        }

        var clientsByID: [String: String] = [:]

        // 1. Parse DisplayInUseState for all active/recent apps
        if let stateData,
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

        // 2. Include any already-hidden clients
        for hiddenID in hiddenIDs where clientsByID[hiddenID] == nil {
            clientsByID[hiddenID] = friendlyName(for: hiddenID)
        }

        return clientsByID.map { id, name in
            DetectedClient(
                id: id,
                displayName: name,
                isLiveActivityHidden: persisted.map { $0.contains(id) } ?? isLiveActivityHidden(forClient: id)
            )
        }
        .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    // MARK: - Writing

    /// Serializes every read-modify-write of the list, and keeps the `defaults` processes off main.
    private static let queue = DispatchQueue(label: "com.stuible.Disbar.liveActivity", qos: .utility)
    private static let hideAllQueued = OSAllocatedUnfairLock(initialState: false)

    /// Hides every detected client and Disbar itself, in the background. Calls that arrive while one
    /// is already waiting to run are folded into it, so bursts of events cost one pass.
    static func hideAllInBackground() {
        guard isPrivateAPIAvailable else { return }
        let alreadyQueued = hideAllQueued.withLock { queued in
            defer { queued = true }
            return queued
        }
        guard !alreadyQueued else { return }
        queue.async {
            hideAllQueued.withLock { $0 = false }
            setAllDetected(true, includingSelf: true)
        }
    }

    /// Hides or shows every detected client in the background, then calls `completion` on main with
    /// the refreshed client list.
    static func setAllDetectedInBackground(_ hidden: Bool, completion: @escaping ([DetectedClient]) -> Void) {
        queue.async {
            if isPrivateAPIAvailable { setAllDetected(hidden, includingSelf: false) }
            let clients = detectedClients()
            DispatchQueue.main.async { completion(clients) }
        }
    }

    /// Reads the client list in the background (after any pending writes) and returns it on main.
    static func loadDetectedClients(completion: @escaping ([DetectedClient]) -> Void) {
        queue.async {
            let clients = detectedClients()
            DispatchQueue.main.async { completion(clients) }
        }
    }

    /// Blocks until done. Only for Uninstall, which quits right after.
    static func showAllDetectedSynchronously() {
        guard isPrivateAPIAvailable else { return }
        queue.sync { setAllDetected(false, includingSelf: false) }
    }

    private static func setAllDetected(_ hidden: Bool, includingSelf: Bool) {
        let saved = persistedDomain()
        var ids = detectedClients(saved: saved).map(\.id)
        if includingSelf, let bid = Bundle.main.bundleIdentifier, !ids.contains(bid) {
            ids.append(bid)
        }
        setHidden(hidden, forClients: ids, savedBefore: hiddenClients(in: saved))
    }

    /// The private setter first. If macOS didn't save that (seen on 27.3: cfprefsd rejects the
    /// in-process write), fall back to `/usr/bin/defaults`, which runs as a separate process with
    /// Disbar's Full Disk Access, then post the same notification the setter would have. Writes only
    /// from a list just read back from disk, never from a failed read. Credit: Firas Aleem (#9).
    private static func setHidden(_ hidden: Bool, forClients ids: [String], savedBefore: [String]?) {
        guard let setter = setHiddenSymbol else { return }

        // Skip clients already saved in the wanted state. If the read failed, try them all.
        let pending = savedBefore.map { saved in ids.filter { saved.contains($0) != hidden } } ?? ids
        guard !pending.isEmpty else { return }
        for id in pending { _ = setter(id as CFString, hidden) }

        let verb = hidden ? "hidden" : "shown"
        guard let afterSetter = persistedHiddenClients() else {
            log.error("Couldn't read back com.apple.universalaccess to verify Live Activity changes")
            return
        }
        let unsaved = pending.filter { afterSetter.contains($0) != hidden }
        if unsaved.isEmpty {
            log.notice("Live Activity \(verb, privacy: .public) for \(pending.count) app(s); saved on disk")
            return
        }

        log.notice("macOS didn't save the Live Activity change for \(unsaved.joined(separator: ", "), privacy: .public); writing with defaults")
        let updated = updatedHiddenClients(afterSetter, ids: unsaved, hidden: hidden)
        if runDefaults(["write", universalAccessDomain as String, hiddenClientsKey, "-array"] + updated) != nil {
            notify_post(hiddenClientsChanged)
        }

        let stillUnsaved = persistedHiddenClients().map { saved in unsaved.filter { saved.contains($0) != hidden } } ?? unsaved
        if stillUnsaved.isEmpty {
            log.notice("Live Activity \(verb, privacy: .public) for \(pending.count) app(s); saved on disk via defaults")
        } else {
            log.error("Couldn't save the Live Activity change for \(stillUnsaved.joined(separator: ", "), privacy: .public); check Full Disk Access")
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

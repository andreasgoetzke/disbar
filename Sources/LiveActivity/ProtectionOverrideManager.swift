import AppKit
import CoreFoundation
import CoreGraphics
import Darwin
import Foundation
import notify
import os

enum ProtectionOverrideManager {
    #if DISBAR_TEST
    static let universalAccessDomainName = "org.disbar.fixture.\(getpid())"
    #else
    static let universalAccessDomainName = "com.apple.universalaccess"
    #endif
    private static var universalAccessDomain: CFString { universalAccessDomainName as CFString }
    private static let log = Logger(subsystem: "com.stuible.Disbar", category: "liveActivity")

    private typealias GetHiddenFn = @convention(c) (CFString) -> Bool
    private typealias SetHiddenFn = @convention(c) (CFString, Bool) -> Bool

    // dlopen is reference-counted and returns the same handle each time, so no shared pointer is stored.
    private static func libAccessibilityHandle() -> UnsafeMutableRawPointer? {
        dlopen("/usr/lib/libAccessibility.dylib", RTLD_LAZY)
    }

    private static let getHiddenSymbol: GetHiddenFn? = {
        guard let handle = libAccessibilityHandle(),
              let sym = dlsym(handle, "_AXAPIUsageLiveActivityHiddenForClient") else {
            return nil
        }
        return unsafeBitCast(sym, to: GetHiddenFn.self)
    }()

    private static let setHiddenSymbol: SetHiddenFn? = {
        guard let handle = libAccessibilityHandle(),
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

    /// Seconds since the Mac started up. Unlike `systemUptime`, this includes time asleep.
    private static var timeSinceStartup: TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
    }

    /// For callers off `queue` (hiding or restoring the menu bar icon): true if a hidden client used
    /// Protection Override in the last 90 seconds. Runs on `queue` because reading clients
    /// also updates the saved last-use dates.
    static func hasRecentlyUsedHiddenClient() -> Bool {
        queue.sync { hasRecentlyUsedHiddenClient(in: detectedClients()) }
    }

    /// Saved last-use dates outlive a restart, but an app that used it before then isn't using it now.
    static func hasRecentlyUsedHiddenClient(in clients: [DetectedClient], now: Date = Date(),
                                            uptime: TimeInterval = timeSinceStartup) -> Bool {
        clients.contains { client in
            client.isLiveActivityHidden && client.lastUsed.map { now.timeIntervalSince($0) < min(90, uptime) } == true
        }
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

        var clientsByID: [String: (name: String, path: String?)] = [:]
        var seen: [String: Date] = [:]

        // 1. Parse DisplayInUseState for all active/recent apps
        var parsedActiveState = saved != nil && stateData == nil
        if let stateData,
           let plist = try? PropertyListSerialization.propertyList(from: stateData, options: [], format: nil) as? [String: Any],
           let entries = plist["clients"] as? [[String: Any]] {
            parsedActiveState = saved != nil
            for entry in entries {
                guard let clientDict = entry["client"] as? [String: Any],
                      let identityKey = clientDict["identityKey"] as? String else {
                    continue
                }
                let clientID = normalizeIdentityKey(identityKey)
                let displayName = (clientDict["displayName"] as? String) ?? clientID
                clientsByID[clientID] = (displayName, clientDict["bundlePath"] as? String)
                if let used = lastUse(in: entry) { seen[clientID] = max(seen[clientID] ?? .distantPast, used) }
            }
        }
        if parsedActiveState {
            pruneRemovedClients(activeIDs: Set(clientsByID.keys))
        }

        // 2. Include any already-hidden clients
        for hiddenID in hiddenIDs where clientsByID[hiddenID] == nil {
            clientsByID[hiddenID] = (friendlyName(for: hiddenID), nil)
        }

        let lastUsed = recordLastUse(seen)
        return clientsByID.map { id, client in
            DetectedClient(
                id: id,
                displayName: client.name,
                isLiveActivityHidden: persisted.map { $0.contains(id) } ?? isLiveActivityHidden(forClient: id),
                bundlePath: client.path,
                lastUsed: lastUsed[id]
            )
        }
        .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    /// DisplayInUseState times are seconds of system uptime. The latest one in an entry is when the
    /// app last used Protection Override (macOS saves the state every few seconds while it's in use).
    private static func lastUse(in entry: [String: Any]) -> Date? {
        var times: [Double] = []
        for key in ["addedTime", "lastTimedActivityTime"] {
            if let t = entry[key] as? Double { times.append(t) }
        }
        for tap in entry["taps"] as? [[String: Any]] ?? [] {
            if let t = tap["lastAssertedTime"] as? Double { times.append(t) }
        }
        guard let latest = times.max() else { return nil }
        let uptime = ProcessInfo.processInfo.systemUptime
        return Date().addingTimeInterval(min(0, latest - uptime))
    }

    private static let lastUsedKey = "liveActivityLastUsed"

    /// Merges `seen` into the saved last-use times (which outlive a restart, unlike DisplayInUseState)
    /// and returns them all.
    private static func recordLastUse(_ seen: [String: Date]) -> [String: Date] {
        let defaults = UserDefaults.standard
        var saved = defaults.dictionary(forKey: lastUsedKey) as? [String: Date] ?? [:]
        var changed = false
        for (id, date) in seen where date > (saved[id] ?? .distantPast).addingTimeInterval(30) {
            saved[id] = date
            changed = true
        }
        if changed { defaults.set(saved, forKey: lastUsedKey) }
        return saved
    }

    // MARK: - Writing

    /// Serializes every read-modify-write of the list, and keeps the `defaults` processes off main.
    private static let queue = DispatchQueue(label: "com.stuible.Disbar.liveActivity", qos: .utility)
    private static let applyQueued = OSAllocatedUnfairLock(initialState: false)
    private static let tapCheckQueued = OSAllocatedUnfairLock(initialState: false)

    /// Before modes existed: true meant "hide for every app", false "show".
    private static let legacyAutomaticKey = "hideLiveActivitiesAutomatically"
    private static let modeKey = "liveActivityMode"
    static let hideNewAppsKey = "hideLiveActivityForNewApps"
    /// Apps Disbar has already seen, so Selected Apps can tell which ones are new.
    private static let knownKey = "knownLiveActivityClients"
    /// Apps removed from the Selected Apps list with the minus button.
    private static let removedKey = "removedLiveActivityClients"
    private static let originalsKey = "originalLiveActivityStates"
    private static let restoring = OSAllocatedUnfairLock(initialState: false)

    static var mode: LiveActivityMode {
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: modeKey), let mode = LiveActivityMode(rawValue: raw) { return mode }
        return defaults.object(forKey: legacyAutomaticKey) as? Bool ?? true ? .allApps : .shown
    }

    static var removedClients: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: removedKey) ?? [])
    }

    /// The writes need ~/Library/Preferences; without access macOS rejects them.
    private static var canWrite: Bool {
        #if DISBAR_TEST
        true
        #else
        FileAccess.preferencesWritable()
        #endif
    }

    /// Fast path for newly registered modifying event taps: `DisplayInUseState` can lag a new
    /// client's Live Activity by ~10 s on macOS 27.3. Inspects tap registration metadata only
    /// (without installing a tap or reading input) and hides third-party bundle owners in All Apps
    /// mode. Calls `onHidden` on main if at least one new client was hidden.
    static func hideActiveTapOwnersInBackground(onHidden: (@MainActor @Sendable () -> Void)? = nil) {
        guard isPrivateAPIAvailable else { return }
        let alreadyQueued = tapCheckQueued.withLock { queued in
            defer { queued = true }
            return queued
        }
        guard !alreadyQueued else { return }
        queue.async {
            tapCheckQueued.withLock { $0 = false }
            guard !restoring.withLock({ $0 }), mode == .allApps else { return }
            let owners = activeModifyingTapBundleIDs()
            guard !owners.isEmpty else { return }
            guard let before = persistedHiddenClients() else { return }
            let toHide = owners.filter { !before.contains($0) }
            guard !toHide.isEmpty, canWrite else { return }
            log.notice("Hiding active tap owner(s) ahead of DisplayInUseState: \(toHide.joined(separator: ", "), privacy: .public)")
            rememberKnown(toHide)
            _ = setClients(toHide, hidden: true, savedBefore: before)
            if let onHidden {
                DispatchQueue.main.async { onHidden() }
            }
        }
    }

    /// Bundle IDs of third-party apps currently owning an enabled, modifying (`defaultTap`) event tap.
    static func activeModifyingTapBundleIDs() -> [String] {
        var taps = Array(repeating: CGEventTapInformation(), count: 128)
        var count: UInt32 = 0
        guard CGGetEventTapList(UInt32(taps.count), &taps, &count) == .success else { return [] }
        let entries = taps.prefix(Int(min(count, UInt32(taps.count)))).map {
            (enabled: $0.enabled, isDefault: $0.options == .defaultTap, pid: $0.tappingProcess)
        }
        let myBundleID = Bundle.main.bundleIdentifier
        return filterTapOwners(entries, excludingBundleID: myBundleID) { pid in
            NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        }
    }

    static func filterTapOwners(
        _ taps: [(enabled: Bool, isDefault: Bool, pid: pid_t)],
        excludingBundleID: String? = nil,
        resolveBundleID: (pid_t) -> String?
    ) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for tap in taps {
            guard tap.enabled, tap.isDefault, tap.pid > 0 else { continue }
            guard let bid = resolveBundleID(tap.pid),
                  !bid.isEmpty,
                  !bid.hasPrefix("com.apple."),
                  bid != excludingBundleID else { continue }
            if seen.insert(bid).inserted {
                result.append(bid)
            }
        }
        return result
    }

    /// Applies the current mode in the background: All Apps hides every detected client, Selected
    /// Apps hides only new ones (when "New apps" is on), Shown brings back what Disbar hid. Disbar itself is always hidden. Calls that
    /// arrive while one is already waiting to run are folded into it, so bursts of events cost one pass.
    static func applyInBackground() {
        guard isPrivateAPIAvailable else { return }
        let alreadyQueued = applyQueued.withLock { queued in
            defer { queued = true }
            return queued
        }
        guard !alreadyQueued else { return }
        queue.async {
            applyQueued.withLock { $0 = false }
            guard !restoring.withLock({ $0 }) else { return }
            switch mode {
            case .allApps:
                setAllDetected(true, includingSelf: true, checkAccess: true)
            case .selectedApps:
                hideNewClients()
            case .shown:
                showHiddenByDisbar(checkAccess: true)
            }
        }
    }

    /// Saves the mode and applies it, then calls `completion` on main with the refreshed client list.
    /// All Apps hides everything; Shown undoes Disbar's own hides; Selected Apps starts from what's hidden now.
    static func setModeInBackground(_ newMode: LiveActivityMode, completion: @escaping @MainActor @Sendable ([DetectedClient]) -> Void) {
        // Saved right away, so a window closing straight after sees the new mode. Without access the
        // change is applied later, by applyInBackground, once access is back.
        let defaults = UserDefaults.standard
        defaults.set(newMode.rawValue, forKey: modeKey)
        // All Apps and Shown cover every app, so apps removed from the Selected Apps list come back.
        if newMode != .selectedApps { defaults.removeObject(forKey: removedKey) }
        queue.async {
            // During uninstall restore, skip the change but still report back so callers never hang.
            if canWrite && !restoring.withLock({ $0 }) {
                if isPrivateAPIAvailable {
                    switch newMode {
                    case .allApps: setAllDetected(true, includingSelf: true)
                    case .shown: showHiddenByDisbar()
                    case .selectedApps: rememberKnown(detectedClients().map(\.id))
                    }
                }
            }
            let clients = detectedClients()
            DispatchQueue.main.async { completion(clients) }
        }
    }

    /// Hides or shows the Live Activity for specific apps (Selected Apps), then reports back on main.
    static func setHiddenInBackground(_ hidden: Bool, forClients ids: [String], completion: @escaping @MainActor @Sendable ([DetectedClient]) -> Void) {
        queue.async {
            if canWrite && !restoring.withLock({ $0 }) {
                setClients(ids, hidden: hidden)
            }
            let clients = detectedClients()
            DispatchQueue.main.async { completion(clients) }
        }
    }

    /// Live Activity for untrusted apps: hides it for `trusted` and shows it again for every other app
    /// Disbar hid, read from disk so apps hidden in the meantime count too. Disbar stays hidden.
    static func applyTrustInBackground(_ trusted: Set<String>, completion: @escaping @MainActor @Sendable ([DetectedClient]) -> Void) {
        queue.async {
            if canWrite && !restoring.withLock({ $0 }) && isPrivateAPIAvailable,
               let hidden = persistedHiddenClients() {
                let me = Bundle.main.bundleIdentifier
                // Only apps Disbar hid come back: one the user hid before Disbar stays hidden.
                let originals = UserDefaults.standard.dictionary(forKey: originalsKey) as? [String: Bool] ?? [:]
                let show = Set(hidden).subtracting(trusted).filter { $0 != me && originals[$0] == false }
                setClients(Array(trusted).sorted(), hidden: true)
                setClients(Array(show).sorted(), hidden: false)
            }
            let clients = detectedClients()
            DispatchQueue.main.async { completion(clients) }
        }
    }

    /// Adds an app to the Selected Apps list (with the plus button), hiding its Live Activity.
    static func addInBackground(clientID: String, completion: @escaping @MainActor @Sendable ([DetectedClient]) -> Void) {
        changeListInBackground(clientID: clientID, adding: true, completion: completion)
    }

    /// Removes an app from the Selected Apps list (with the minus button), showing its Live Activity.
    static func removeInBackground(clientID: String, completion: @escaping @MainActor @Sendable ([DetectedClient]) -> Void) {
        changeListInBackground(clientID: clientID, adding: false, completion: completion)
    }

    /// The list only changes once the Live Activity change is saved, so a refused write never leaves
    /// an app hidden but missing from the list.
    private static func changeListInBackground(clientID: String, adding: Bool, completion: @escaping @MainActor @Sendable ([DetectedClient]) -> Void) {
        queue.async {
            if canWrite && !restoring.withLock({ $0 }) {
                setClients([clientID], hidden: adding)
                if persistedHiddenClients()?.contains(clientID) == adding {
                    let removed = adding ? removedClients.subtracting([clientID]) : removedClients.union([clientID])
                    UserDefaults.standard.set(Array(removed).sorted(), forKey: removedKey)
                    if adding { rememberKnown([clientID]) }
                }
            }
            let clients = detectedClients()
            DispatchQueue.main.async { completion(clients) }
        }
    }

    private static func rememberKnown(_ ids: [String]) {
        let defaults = UserDefaults.standard
        let known = Set(defaults.stringArray(forKey: knownKey) ?? [])
        let updated = known.union(ids)
        if updated != known { defaults.set(Array(updated).sorted(), forKey: knownKey) }
    }

    private static func forgetKnown(_ ids: Set<String>) {
        let defaults = UserDefaults.standard
        let known = Set(defaults.stringArray(forKey: knownKey) ?? [])
        let updated = known.subtracting(ids)
        if updated != known { defaults.set(Array(updated).sorted(), forKey: knownKey) }
    }

    /// Once a removed app leaves DisplayInUseState, forget it so relaunching it later treats it
    /// like a new app again (matching System Settings › Privacy & Security › Accessibility).
    private static func pruneRemovedClients(activeIDs: Set<String>) {
        let current = removedClients
        let departed = current.subtracting(activeIDs)
        guard !departed.isEmpty else { return }
        UserDefaults.standard.set(Array(current.subtracting(departed)).sorted(), forKey: removedKey)
        forgetKnown(departed)
    }

    /// Selected Apps: apps seen for the first time follow "New apps". Disbar itself is always hidden.
    private static func hideNewClients() {
        let defaults = UserDefaults.standard
        let saved = persistedDomain()
        let ids = detectedClients(saved: saved).map(\.id)
        let known = Set(defaults.stringArray(forKey: knownKey) ?? [])
        let newApps = ids.filter { !known.contains($0) && defaults.bool(forKey: hideNewAppsKey) }
        let me = Bundle.main.bundleIdentifier.map { [$0] } ?? []
        let before = hiddenClients(in: saved)
        let after = setClients(newApps + me, hidden: true, savedBefore: before, checkAccess: true)
        // A new app counts as seen only once its hide is saved, so a failed write is retried.
        let persisted = Set(after ?? before ?? [])
        rememberKnown(ids.filter { !newApps.contains($0) || persisted.contains($0) })
    }

    /// Calls `body` on main once every change queued so far has been written.
    static func afterPendingWrites(_ body: @escaping @MainActor @Sendable () -> Void) {
        queue.async { DispatchQueue.main.async(execute: body) }
    }

    /// Reads the saved hidden list in the background (after any pending writes) and returns it on main,
    /// or nil if the read fails.
    static func loadPersistedHiddenClients(completion: @escaping @MainActor @Sendable ([String]?) -> Void) {
        queue.async {
            let hidden = persistedHiddenClients()
            DispatchQueue.main.async { completion(hidden) }
        }
    }

    /// Reads the client list in the background (after any pending writes) and returns it on main.
    static func loadDetectedClients(completion: @escaping @MainActor @Sendable ([DetectedClient]) -> Void) {
        queue.async {
            let clients = detectedClients()
            DispatchQueue.main.async { completion(clients) }
        }
    }

    static func restore() async -> Bool {
        restoring.withLock { $0 = true }
        return await withCheckedContinuation { continuation in
            queue.async {
                let ok = restoreOriginals()
                // Restore runs right before quitting; on failure let the app keep working.
                if !ok { restoring.withLock { $0 = false } }
                continuation.resume(returning: ok)
            }
        }
    }

    private static func restoreOriginals() -> Bool {
        let defaults = UserDefaults.standard
        guard let originals = defaults.dictionary(forKey: originalsKey) as? [String: Bool] else { return true }
        for hidden in [true, false] {
            let ids = originals.filter { $0.value == hidden }.map(\.key)
            guard !ids.isEmpty else { continue }
            guard let saved = persistedHiddenClients() else { return false }
            setHidden(hidden, forClients: ids, savedBefore: saved)
        }
        guard let saved = persistedHiddenClients(),
              originals.allSatisfy({ saved.contains($0.key) == $0.value }) else { return false }
        defaults.removeObject(forKey: originalsKey)
        return true
    }

    /// Shown: shows the apps Disbar hid. Apps that were hidden before Disbar stay hidden, since
    /// in this mode Disbar leaves the Live Activity alone.
    /// Each app is shown once: its original is then dropped, so if the user hides it later in System
    /// Settings, the next launch leaves it hidden.
    private static func showHiddenByDisbar(checkAccess: Bool = false) {
        rememberKnown(detectedClients().map(\.id))
        let defaults = UserDefaults.standard
        var originals = defaults.dictionary(forKey: originalsKey) as? [String: Bool] ?? [:]
        guard let saved = persistedHiddenClients() else { return }
        let ids = saved.filter { originals[$0] == false }
        guard let after = setClients(ids, hidden: false, checkAccess: checkAccess) else { return }
        let shown = ids.filter { !after.contains($0) }
        guard !shown.isEmpty else { return }
        for id in shown { originals[id] = nil }
        defaults.set(originals, forKey: originalsKey)
    }

    private static func setAllDetected(_ hidden: Bool, includingSelf: Bool, checkAccess: Bool = false) {
        let saved = persistedDomain()
        var ids = detectedClients(saved: saved).map(\.id)
        rememberKnown(ids)
        if includingSelf, let bid = Bundle.main.bundleIdentifier, !ids.contains(bid) {
            ids.append(bid)
        }
        // Showing covers every client in the hidden list, but only active clients count as detected
        // once shown. When switching back to All Apps, also re-hide clients Disbar previously hid or
        // saw recently: macOS can keep a Live Activity on screen after an unhidden app quits and
        // drops out of DisplayInUseState.
        if hidden {
            let defaults = UserDefaults.standard
            let originals = defaults.dictionary(forKey: originalsKey) as? [String: Bool] ?? [:]
            let recentCutoff = Date().addingTimeInterval(-600)
            let lastUsed = defaults.dictionary(forKey: lastUsedKey) as? [String: Date] ?? [:]
            var extra = Set(originals.keys)
            for (id, date) in lastUsed where date >= recentCutoff {
                extra.insert(id)
            }
            for id in extra.sorted() where !ids.contains(id) {
                ids.append(id)
            }
        }
        setClients(ids, hidden: hidden, savedBefore: hiddenClients(in: saved), checkAccess: checkAccess)
    }

    @discardableResult
    private static func setClients(_ ids: [String], hidden: Bool, savedBefore: [String]? = nil, checkAccess: Bool = false) -> [String]? {
        guard !ids.isEmpty else { return savedBefore }
        guard let before = savedBefore ?? persistedHiddenClients() else {
            log.error("Cannot save original Live Activity settings. Skipping change.")
            return nil
        }
        let pending = ids.filter { before.contains($0) != hidden }
        guard !pending.isEmpty else { return before }
        if checkAccess && !canWrite { return nil }
        let defaults = UserDefaults.standard
        var originals = defaults.dictionary(forKey: originalsKey) as? [String: Bool] ?? [:]
        let candidates = ids.filter { originals[$0] == nil && before.contains($0) != hidden }
        let after = setHidden(hidden, forClients: ids, savedBefore: before)
        // Record originals only for changes that actually reached disk, so a failed write never
        // makes uninstall "restore" apps Disbar didn't change.
        if !candidates.isEmpty, let after {
            let changed = candidates.filter { after.contains($0) == hidden }
            if !changed.isEmpty {
                for id in changed { originals[id] = !hidden }
                defaults.set(originals, forKey: originalsKey)
            }
        }
        return after
    }

    /// The private setter first. If macOS didn't save that (seen on 27.3: cfprefsd rejects the
    /// in-process write), fall back to `/usr/bin/defaults`, which runs as a separate process with
    /// Disbar's Full Disk Access, then post the same notification the setter would have. Writes only
    /// from a list just read back from disk, never from a failed read. Credit: Firas Aleem (#9).
    /// Returns the persisted hidden list after the write (or `savedBefore` if nothing needed writing).
    @discardableResult
    private static func setHidden(_ hidden: Bool, forClients ids: [String], savedBefore: [String]) -> [String]? {
        let pending = ids.filter { savedBefore.contains($0) != hidden }
        guard !pending.isEmpty else { return savedBefore }
        #if !DISBAR_TEST
        // Without the private setter, the defaults fallback below still saves the change.
        if let setter = setHiddenSymbol {
            for id in pending { _ = setter(id as CFString, hidden) }
        }
        #endif

        let verb = hidden ? "hidden" : "shown"
        guard let afterSetter = persistedHiddenClients() else {
            log.error("Couldn't read back com.apple.universalaccess to verify Live Activity changes")
            return nil
        }
        let unsaved = pending.filter { afterSetter.contains($0) != hidden }
        if unsaved.isEmpty {
            log.notice("Live Activity \(verb, privacy: .public) for \(pending.count) app(s); saved on disk")
            return afterSetter
        }

        log.notice("macOS didn't save the Live Activity change for \(unsaved.joined(separator: ", "), privacy: .public); writing with defaults")
        let updated = updatedHiddenClients(afterSetter, ids: unsaved, hidden: hidden)
        if runDefaults(["write", universalAccessDomain as String, hiddenClientsKey, "-array"] + updated) != nil {
            #if !DISBAR_TEST
            notify_post(hiddenClientsChanged)
            #endif
        }

        let afterDefaults = persistedHiddenClients()
        let stillUnsaved = afterDefaults.map { saved in unsaved.filter { saved.contains($0) != hidden } } ?? unsaved
        if stillUnsaved.isEmpty {
            log.notice("Live Activity \(verb, privacy: .public) for \(pending.count) app(s); saved on disk via defaults")
        } else {
            log.error("Couldn't save the Live Activity change for \(stillUnsaved.joined(separator: ", "), privacy: .public); check access to ~/Library/Preferences")
        }
        return afterDefaults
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

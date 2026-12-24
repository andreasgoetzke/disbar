import Foundation
import os

/// Reads and writes the two settings that decide whether the Protection Override menu bar icon
/// appears: Control Center's allowlist (`trackedApplications`) and AXVisualSupportAgent's own
/// menu visibility key. Saves the original values first, so `restore` can put them back.
/// Stateless and safe to call from any queue; ControlCenterMenuBarHider calls it on its work queue.
nonisolated enum ControlCenterAllowlist {
    private static let log = Logger(subsystem: "com.stuible.Disbar", category: "menubar")

    enum ApplyResult {
        case alreadyApplied
        case applied
        var changed: Bool {
            if case .applied = self { return true }
            return false
        }
        case failed(LocalizedStringResource)
        /// The list is in a format Disbar doesn't recognise, as after a macOS update.
        case unsupported(LocalizedStringResource)
    }

    /// `leavesAllowed`: Disbar allowed the icon on purpose (see `IconInterceptor`), so only the rest is
    /// checked. Asked after reading the entry, because that can happen at any moment.
    static func applyIfNeeded(
        domainPath: String,
        targetBundleID: String,
        statusItemKey: String,
        leavesAllowed: () -> Bool = { false }
    ) -> ApplyResult {
        let entries: [Any]
        do {
            entries = try readTrackedArray(domainPath: domainPath)
        } catch MenuReadError.unavailable {
            return .failed("Could not read Control Center preferences. Check Disbar’s access to its settings files.")
        } catch {
            return .unsupported("Could not parse trackedApplications.")
        }

        var didChange = false
        for scope in VisibilityScope.allCases {
            let host = scope.host
            guard CFPreferencesSynchronize(targetBundleID as CFString, kCFPreferencesCurrentUser, host) else {
                return .failed("Could not read AXVisualSupportAgent preferences.")
            }
            let raw = CFPreferencesCopyValue(statusItemKey as CFString, targetBundleID as CFString,
                                             kCFPreferencesCurrentUser, host)
            guard raw == nil || raw is Bool else { return .unsupported("Unknown menu visibility value.") }
            if raw as? Bool == false { continue }
            let defaults = UserDefaults.standard
            if defaults.object(forKey: scope.backup) == nil {
                defaults.set(raw == nil ? "missing" : "1", forKey: scope.backup)
            }
            guard writePreference(false, key: statusItemKey, domain: targetBundleID, host: host) else {
                return .failed("Could not write AXVisualSupportAgent preferences.")
            }
            didChange = true
        }

        if leavesAllowed() { return didChange ? .applied : .alreadyApplied }
        if permission(in: entries, target: targetBundleID) == false {
            return didChange ? .applied : .alreadyApplied
        }
        log.notice("Disallowing the menu bar icon: its entry was missing or allowed")
        guard updateTrackedEntry(entries, domain: domainPath, target: targetBundleID, allowed: false) else {
            return .failed("Could not update trackedApplications.")
        }
        return .applied
    }

    private enum VisibilityScope: CaseIterable {
        case current, any

        var host: CFString {
            self == .current ? kCFPreferencesCurrentHost : kCFPreferencesAnyHost
        }

        var backup: String {
            self == .current ? visibleBackup : anyHostBackup
        }
    }

    private static func writePreference(_ value: Any?, key: String, domain: String, host: CFString) -> Bool {
        CFPreferencesSetValue(key as CFString, value as CFPropertyList?, domain as CFString,
                              kCFPreferencesCurrentUser, host)
        return CFPreferencesSynchronize(domain as CFString, kCFPreferencesCurrentUser, host)
    }

    private enum MenuReadError: Error { case unavailable, malformed }

    static func readTrackedArray(domainPath: String) throws -> [Any] {
        try entries(in: readTrackedData(domainPath: domainPath))
    }

    /// The allowlist as it's stored, or nil if there isn't one yet.
    private static func readTrackedData(domainPath: String) throws -> Data? {
        let domain = domainPath as CFString
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
            throw MenuReadError.unavailable
        }
        guard let raw = CFPreferencesCopyValue("trackedApplications" as CFString, domain,
                                               kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
            // An inaccessible domain must never be treated as an empty allowlist.
            guard let keys = CFPreferencesCopyKeyList(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost),
                  CFArrayGetCount(keys) > 0 else { throw MenuReadError.unavailable }
            return nil
        }
        guard let data = raw as? Data else { throw MenuReadError.malformed }
        return data
    }

    private static func entries(in data: Data?) throws -> [Any] {
        guard let data else { return [] }
        guard let entries = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [Any],
              entries.count.isMultiple(of: 2) else { throw MenuReadError.malformed }
        return entries
    }

    private static func indices(in entries: [Any], target: String) -> [Int] {
        stride(from: 0, to: entries.count, by: 2).filter { bundleID(fromKey: entries[$0]) == target }
    }

    // A mixed list needs a write in either direction, even when the first entry already agrees.
    private static func permission(in entries: [Any], target: String) -> Bool? {
        let matches = indices(in: entries, target: target)
        guard let first = matches.first,
              let allowed = (entries[first + 1] as? [String: Any])?["isAllowed"] as? Bool,
              matches.dropFirst().allSatisfy({ (entries[$0 + 1] as? [String: Any])?["isAllowed"] as? Bool == allowed })
        else { return nil }
        return allowed
    }

    static func isAllowed(domainPath: String, targetBundleID: String) -> Bool? {
        guard let entries = try? readTrackedArray(domainPath: domainPath) else { return nil }
        return permission(in: entries, target: targetBundleID)
    }

    static func writeTrackedEntry(domainPath: String, targetBundleID: String, allowed: Bool) -> Bool {
        guard let entries = try? readTrackedArray(domainPath: domainPath) else { return false }
        return updateTrackedEntry(entries, domain: domainPath, target: targetBundleID, allowed: allowed)
    }

    /// Disallows the entry, with the new list worked out up front for when every millisecond counts.
    /// That list holds every app's entry, so if any of them changed since, this writes nothing and
    /// returns false.
    static func prepareDisallow(domainPath: String, targetBundleID: String) -> (@Sendable () -> Bool)? {
        guard let current = try? readTrackedData(domainPath: domainPath),
              let entries = try? entries(in: current),
              let updated = setAllowed(false, in: entries, target: targetBundleID),
              let list = try? PropertyListSerialization.data(fromPropertyList: updated, format: .binary, options: 0)
        else { return nil }
        saveTrackedEntry(entries, target: targetBundleID)
        return {
            guard (try? readTrackedData(domainPath: domainPath)) == current else { return false }
            return write(list, domainPath: domainPath)
        }
    }

    private static func write(_ list: Data, domainPath: String) -> Bool {
        writePreference(list, key: "trackedApplications", domain: domainPath, host: kCFPreferencesAnyHost)
    }

    private static func updateTrackedEntry(_ entries: [Any], domain: String, target: String, allowed: Bool) -> Bool {
        guard let updated = setAllowed(allowed, in: entries, target: target) else { return false }
        saveTrackedEntry(entries, target: target)
        return writeTrackedArray(updated, domain: domain)
    }

    private static func setAllowed(_ allowed: Bool, in entries: [Any], target: String) -> [Any]? {
        var updated = entries
        let matches = indices(in: entries, target: target)
        if matches.count > 1 {
            let enabled = matches.filter { (entries[$0 + 1] as? [String: Any])?["isAllowed"] as? Bool == true }.count
            log.notice("Menu bar icon has \(matches.count) entries, \(enabled) allowed before setting all to \(allowed)")
        }
        for index in matches {
            guard var value = entries[index + 1] as? [String: Any] else { return nil }
            value["isAllowed"] = allowed
            updated[index + 1] = value
        }
        if matches.isEmpty {
            let key = ["bundle": ["_0": target]]
            let value: [String: Any] = ["isAllowed": allowed, "location": key, "menuItemLocations": [key]]
            updated.insert(contentsOf: [key, value], at: 0)
        }
        return updated
    }

    private static func writeTrackedArray(_ entries: [Any], domain: String) -> Bool {
        guard let data = try? PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0) else {
            return false
        }
        return write(data, domainPath: domain)
    }

    /// Whether Disbar has changed either setting since the last restore.
    static var hasSavedOriginals: Bool {
        let defaults = UserDefaults.standard
        return [visibleBackup, anyHostBackup, trackedBackup].contains { defaults.object(forKey: $0) != nil }
    }

    private static let anyHostBackup = "originalMenuVisibilityAnyHost"
    private static let visibleBackup = "originalMenuVisibility"
    private static let trackedBackup = "originalTrackedEntry"

    // Preserve the whole key/value pair, including fields unknown to Disbar.
    private static func saveTrackedEntry(_ entries: [Any], target: String) {
        let defaults = UserDefaults.standard
        let matches = indices(in: entries, target: target)
        // Older versions saved only the first pair (or [] if Disbar created it). Keep that
        // original and capture additional occurrences before changing them for the first time.
        let original = defaults.array(forKey: trackedBackup)
        var saved = original ?? []
        let extra = defaults.bool(forKey: insertedFirst) ? 1 : 0
        let covered = original == nil ? 0 : max(1, saved.count / 2 + extra)
        guard original == nil || matches.count > covered else { return }
        for index in matches.dropFirst(covered) {
            saved += [entries[index], entries[index + 1]]
        }
        if original?.isEmpty == true {
            defaults.set(true, forKey: insertedFirst)
        }
        defaults.set(saved, forKey: trackedBackup)
    }

    private static let insertedFirst = "trackedEntryInsertedBeforeDuplicates"

    static func restore(domain: String, target: String, key: String) -> Bool {
        let defaults = UserDefaults.standard
        if let saved = defaults.array(forKey: trackedBackup) {
            guard var entries = try? readTrackedArray(domainPath: domain),
                  saved.count.isMultiple(of: 2),
                  indices(in: saved, target: target).count == saved.count / 2 else { return false }
            var matches = indices(in: entries, target: target)
            let removeFirst = saved.isEmpty || defaults.bool(forKey: insertedFirst)
            let inserted = removeFirst && !matches.isEmpty ? matches.removeFirst() : nil
            // Replace in place so interleaved apps and any later, untouched entries survive.
            for offset in stride(from: 0, to: saved.count, by: 2) {
                let pair = saved[offset...(offset + 1)]
                if offset / 2 < matches.count {
                    let index = matches[offset / 2]
                    entries.replaceSubrange(index..<(index + 2), with: pair)
                } else {
                    entries.append(contentsOf: pair)
                }
            }
            if let inserted { entries.removeSubrange(inserted..<(inserted + 2)) }
            guard writeTrackedArray(entries, domain: domain) else { return false }
            defaults.removeObject(forKey: trackedBackup)
            defaults.removeObject(forKey: insertedFirst)
        }
        for scope in VisibilityScope.allCases {
            guard let original = defaults.string(forKey: scope.backup) else { continue }
            let value: Bool? = original == "missing" ? nil : original == "1"
            guard writePreference(value, key: key, domain: target, host: scope.host) else { return false }
            defaults.removeObject(forKey: scope.backup)
        }
        return true
    }

    private static func bundleID(fromKey key: Any) -> String? {
        guard let dict = key as? [String: Any],
              let bundle = dict["bundle"] as? [String: Any],
              let id = bundle["_0"] as? String else {
            return nil
        }
        return id
    }
}

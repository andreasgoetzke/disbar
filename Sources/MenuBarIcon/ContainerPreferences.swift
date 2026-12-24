import Foundation

/// On a renamed home, CFPreferences can interpret the folder name in an absolute
/// domain as a different user (#45). Supply the container separately so cfprefsd
/// still owns the write and notifies readers. Never replace the plist directly.
nonisolated struct ContainerPreferences {
    private typealias CopyValues = @convention(c) (CFArray?, CFString, CFString, CFString, CFString) -> Unmanaged<CFDictionary>?
    private typealias SetValue = @convention(c) (CFString, CFPropertyList, CFString, CFString, CFString, CFString) -> Void
    private typealias Synchronize = @convention(c) (CFString, CFString, CFString, CFString) -> DarwinBoolean

    private let container: CFString
    private let domain: CFString
    private let user = kCFPreferencesCurrentUser
    private let host = kCFPreferencesAnyHost
    private let copyValues: CopyValues
    private let setValue: SetValue
    private let synchronize: Synchronize

    #if DISBAR_TEST
    @TaskLocal static var fixtureHome: String?
    #endif

    init?(domainPath: String, home: String = NSHomeDirectory(), account: String = NSUserName()) {
        #if DISBAR_TEST
        let home = Self.fixtureHome ?? home
        #endif
        let name = "group.com.apple.controlcenter"
        let folder = home + "/Library/Group Containers/" + name
        guard home != "/Users/\(account)",
              domainPath == folder + "/Library/Preferences/" + name else { return nil }
        let process = UnsafeMutableRawPointer(bitPattern: -2)
        guard let copy = dlsym(process, "_CFPreferencesCopyMultipleWithContainer"),
              let set = dlsym(process, "_CFPreferencesSetValueWithContainer"),
              let sync = dlsym(process, "_CFPreferencesSynchronizeWithContainer") else { return nil }
        container = folder as CFString
        domain = name as CFString
        copyValues = unsafeBitCast(copy, to: CopyValues.self)
        setValue = unsafeBitCast(set, to: SetValue.self)
        synchronize = unsafeBitCast(sync, to: Synchronize.self)
    }

    func values() -> NSDictionary? {
        guard synchronize(domain, user, host, container).boolValue else { return nil }
        return copyValues(nil, domain, user, host, container)?.takeRetainedValue() as NSDictionary?
    }

    func write(_ data: Data, key: String) -> Bool {
        setValue(key as CFString, data as CFData, domain, user, host, container)
        return values()?[key] as? Data == data
    }
}

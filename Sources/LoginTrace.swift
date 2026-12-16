import AppKit

enum LoginTrace {
    static func preferences(_ domain: String, _ phase: @autoclosure () -> String) {
        #if LOGIN_TRACE
        guard ProcessInfo.processInfo.systemUptime - start < 300 else { return }
        let label = phase()
        guard let bytes = try? Data(contentsOf: URL(fileURLWithPath: domain + ".plist")),
              let plist = try? PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any],
              let data = plist["trackedApplications"] as? Data,
              let entries = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [Any] else {
            write("disk \(label) unavailable")
            return
        }
        var flags: [String] = []
        for i in stride(from: 0, to: entries.count - 1, by: 2) {
            guard let key = entries[i] as? [String: Any],
                  let bundle = key["bundle"] as? [String: String],
                  bundle["_0"] == "com.apple.accessibility.AXVisualSupportAgent" else { continue }
            let value = entries[i + 1] as? [String: Any]
            flags.append((value?["isAllowed"] as? Bool).map { String($0) } ?? "invalid")
        }
        write("disk \(label) allowed=\(flags)")
        #endif
    }

    static func write(_ message: @autoclosure () -> String) {
        #if LOGIN_TRACE
        let now = ProcessInfo.processInfo.systemUptime
        guard now - start < 300 else { return }
        let line = String(format: "%.3f +%.3f ", now, now - start) + message() + "\n"
        output.async { file?.write(Data(line.utf8)) }
        #endif
    }

    #if LOGIN_TRACE
    private static let start = ProcessInfo.processInfo.systemUptime
    private static let output = DispatchQueue(label: "Disbar.trace")
    private static let file: FileHandle? = {
        let fm = FileManager.default
        let dir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Disbar")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "login-\(Int(Date().timeIntervalSince1970))-\(getpid()).log"
        let url = dir.appendingPathComponent(name)
        guard fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { return nil }
        return try? FileHandle(forWritingTo: url)
    }()

    @MainActor static func watch() {
        write("launch \(Date()) loginEnabled=\(LoginItemManager.isEnabled) AX=\(AXIsProcessTrusted()) FDA=\(ControlCenterMenuBarHider.shared.hasFullDiskAccess)")
        Task { @MainActor in
            var observer: AXObserver?
            var target: pid_t?
            var menu: pid_t?
            var bar: AXUIElement?
            defer {
                if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
            }
            while ProcessInfo.processInfo.systemUptime - start < 300 {
                let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.accessibility.AXVisualSupportAgent").first?.processIdentifier
                let agent = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first?.processIdentifier
                if agent != menu || pid != target {
                    write("MenuBarAgent=\(agent ?? -1) AXVisualSupportAgent=\(pid ?? -1)")
                    menu = agent
                }
                if pid != target || observer == nil {
                    if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
                    observer = nil
                    bar = nil
                    target = pid
                    if let pid, AXIsProcessTrusted() {
                        let result = AXObserverCreate(pid, { _, _, event, _ in
                            LoginTrace.write("notification \(event)")
                        }, &observer)
                        write("observer create=\(result.rawValue)")
                        if let observer {
                            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
                            register(observer, AXUIElementCreateApplication(pid), "app")
                        }
                    }
                }
                if let observer, let pid {
                    let app = AXUIElementCreateApplication(pid)
                    AXUIElementSetMessagingTimeout(app, 0.1)
                    var value: CFTypeRef?
                    if AXUIElementCopyAttributeValue(app, "AXExtrasMenuBar" as CFString, &value) == .success,
                       let value, CFGetTypeID(value) == AXUIElementGetTypeID(),
                       bar == nil || !CFEqual(bar, value) {
                        let element = value as! AXUIElement
                        bar = element
                        register(observer, element, "extras")
                    }
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private static func register(_ observer: AXObserver, _ element: AXUIElement, _ label: String) {
        for event in ["AXCreated", "AXLayoutChanged", "AXMoved", "AXUIElementDestroyed"] {
            let result = AXObserverAddNotification(observer, element, event as CFString, nil)
            write("register \(label) \(event)=\(result.rawValue)")
        }
    }
    #endif
}

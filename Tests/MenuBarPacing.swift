// Run with bash scripts/test-pacing.sh. Compiled alongside the hider for private budget access.
extension ControlCenterMenuBarHider {
    @MainActor static func testPacing() {
        let event = #"2026-12-16 10:15:43.717 Df MenuBarAgent[14759:be06] [com.apple.menubar:scenes] SceneWorkspace clientDidConnectWith: 13890 Optional("com.apple.accessibility.AXVisualSupportAgent")"#
        precondition(LiveActivityLogWatcher.connectedAgent(in: event) == 14759)
        precondition(LiveActivityLogWatcher.connectedAgent(in: event.replacingOccurrences(
            of: "AXVisualSupportAgent", with: "OtherAgent")) == nil)
        precondition(LiveActivityLogWatcher.connectedAgent(in: "Filtering the log data") == nil)
        var ready = MenuBarPacing()
        precondition(!ready.replacementReady(at: 1))
        ready.restarted(at: 10)
        precondition(ready.replacementReady(at: 13))
        precondition(ready.flipAfter == 13 && ready.restartAfter == 40)
        ready.flipped(at: 16)
        precondition(!ready.replacementReady(at: 17) && ready.flipAfter == 26)
        print("PASS: scene sender PID, unrelated logs, fast flip and preserved backoff")
        var clock = MenuBarPacing()
        precondition(clock.restartAfter == 0 && clock.flipAfter == 0)
        noteIconVisible(inLaunchWindow: true)
        precondition(takeAutomaticRestart())
        clock.restarted(at: 10)
        precondition(clock.flipAfter == 20 && clock.restartAfter == 40)
        precondition(!clock.canFlip(at: 19, pending: true, remaining: 2, failures: 1, limit: 1))
        precondition(clock.canFlip(at: 45, pending: true, remaining: 2, failures: 1, limit: 1))
        precondition(!clock.canFlip(at: 45, pending: false, remaining: 2, failures: 1, limit: 1))
        precondition(!clock.canFlip(at: 45, pending: true, remaining: 0, failures: 2, limit: 2))
        clock.flipped(at: 25)
        precondition(clock.flipAfter == 35 && clock.restartAfter == 40)
        precondition(takeAutomaticRestart())
        clock.restarted(at: 40)
        clock.flipped(at: 55)
        precondition(clock.flipAfter == 65 && clock.restartAfter == 130)
        precondition(takeAutomaticRestart())
        precondition(!takeAutomaticRestart())
        precondition(!noteIconAbsent())
        precondition(!takeAutomaticRestart())
        budget.withLock { $0.hiddenSince = Date().addingTimeInterval(-61) }
        precondition(IconState.unavailable.visible == nil)
        precondition(IconState.hidden.visible == false)
        precondition(IconState.visible(.zero).visible == true)
        interruptAbsence()
        precondition(!noteIconAbsent() && !takeAutomaticRestart())
        budget.withLock { $0.hiddenSince = Date().addingTimeInterval(-61) }
        precondition(noteIconAbsent())
        print("PASS: unknown AX state interrupts hidden confirmation without restoring budget")
        noteIconVisible(inLaunchWindow: false)
        precondition(takeAutomaticRestart() && !takeAutomaticRestart())
        print("PASS: independent deadlines, launch cap, sustained absence and single restart re-arm")
    }
}

@main enum TestRunner {
    @MainActor static func main() async throws {
        ControlCenterMenuBarHider.testPacing()
        testHiddenClients()
        #if DISBAR_TEST
        await ControlCenterMenuBarHider.testRestore()
        #endif
        let old = Process()
        old.executableURL = URL(fileURLWithPath: "/bin/sleep")
        old.arguments = ["0.4"]
        try old.run()
        let command = Process()
        command.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        let replaced = await RestartMonitor.observe(command: command, oldPID: old.processIdentifier,
            replacement: { old.isRunning ? old.processIdentifier : getpid() }, timeout: 5)
        precondition(replaced && !old.isRunning)
        let slow = Process()
        slow.executableURL = URL(fileURLWithPath: "/bin/sleep")
        slow.arguments = ["5"]
        let timedOut = await RestartMonitor.observe(command: slow, oldPID: getpid(),
            replacement: { getpid() }, timeout: 0.3)
        precondition(!timedOut)
        while slow.isRunning { try await Task.sleep(nanoseconds: 20_000_000) }
        precondition(slow.terminationReason == .uncaughtSignal)
        print("PASS: delayed replacement and timeout using isolated helper processes")
    }
}

func testHiddenClients() {
    typealias M = ProtectionOverrideManager
    let key = "APIUsageLiveActivityHiddenClients"
    // A failed read, or a value of the wrong type, must never be treated as an empty list.
    precondition(M.hiddenClients(in: nil) == nil)
    precondition(M.hiddenClients(in: [key: "oops"]) == nil)
    precondition(M.hiddenClients(in: [key: [1, 2]]) == nil)
    precondition(M.hiddenClients(in: ["Other": 1]) == [])
    precondition(M.hiddenClients(in: [key: ["b", "a"]]) == ["b", "a"])
    print("PASS: unreadable or malformed hidden list reads as nil, missing key as empty")

    let saved = ["user.set", "com.x", "/bin/tool"]
    precondition(M.updatedHiddenClients(saved, ids: ["com.new", "com.x"], hidden: true)
        == ["user.set", "com.x", "/bin/tool", "com.new"])
    precondition(M.updatedHiddenClients(["a", "a", "b"], ids: ["c", "c"], hidden: true) == ["a", "b", "c"])
    precondition(M.updatedHiddenClients(saved, ids: ["com.x"], hidden: false) == ["user.set", "/bin/tool"])
    precondition(M.updatedHiddenClients(["only"], ids: ["only"], hidden: false) == [])
    precondition(M.updatedHiddenClients(saved, ids: ["user.set"], hidden: true) == saved)
    precondition(M.updatedHiddenClients(saved, ids: ["missing"], hidden: false) == saved)
    print("PASS: hidden list updates keep order and unrelated opt-outs, without duplicates")
}

#if DISBAR_TEST
extension ControlCenterMenuBarHider {
    static func testRestore() async {
        let target = "org.disbar.fixture.\(getpid())"
        let domain = target + ".group"
        let key = "example"
        let defaults = UserDefaults.standard
        defer {
            runProcess("/usr/bin/defaults", arguments: ["-currentHost", "delete", target])
            for name in [domain, target, ProcessInfo.processInfo.processName] {
                defaults.removePersistentDomain(forName: name)
            }
        }

        let pair: [Any] = [["bundle": ["_0": target]], ["isAllowed": true, "extra": "keep"] as [String: Any]]
        let data = try! PropertyListSerialization.data(fromPropertyList: pair, format: .binary, options: 0)
        let hex = data.map { String(format: "%02x", $0) }.joined()
        precondition(runProcess("/usr/bin/defaults", arguments: ["write", domain, "trackedApplications", "-data", hex]) == 0)
        precondition(runProcess("/usr/bin/defaults", arguments: ["-currentHost", "write", target, key, "-bool", "true"]) == 0)
        precondition(applyIfNeeded(domainPath: domain, targetBundleID: target, statusItemKey: key).changed)
        for allowed in [true, false] {
            precondition(writeTrackedEntry(domainPath: domain, targetBundleID: target, allowed: allowed))
        }
        precondition(restoreMenu(domain: domain, target: target, key: key))
        precondition(NSArray(array: readTrackedArray(domainPath: domain)!).isEqual(to: pair))
        precondition(runProcessOutput("/usr/bin/defaults", arguments: ["-currentHost", "read", target, key]) == "1\n")
        print("PASS: restore original menu visibility and complete tracked entry after repeated writes")

        typealias M = ProtectionOverrideManager
        let suite = UserDefaults(suiteName: target)!
        let state = ["clients": [["client": ["identityKey": "bundle:active"]]]]
        suite.set(try! PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0),
                  forKey: "DisplayInUseState")
        suite.set(["original"], forKey: "APIUsageLiveActivityHiddenClients")
        suite.synchronize()
        precondition(M.persistedHiddenClients() == ["original"])
        M.hideAllInBackground()
        _ = await withCheckedContinuation { c in M.loadDetectedClients { c.resume(returning: $0) } }
        precondition(M.persistedHiddenClients() == ["original", "active"])
        await withCheckedContinuation { c in M.setAllDetectedInBackground(false) { _ in c.resume() } }
        M.hideAllInBackground()
        await withCheckedContinuation { c in M.loadDetectedClients { _ in c.resume() } }
        precondition(M.persistedHiddenClients() == [])
        // Hide again: clients hidden before Show was turned on come back, not just active ones.
        await withCheckedContinuation { c in M.setAllDetectedInBackground(true) { _ in c.resume() } }
        precondition(Set(M.persistedHiddenClients() ?? []) == ["original", "active"])
        let ok = await M.restore()
        precondition(ok && M.persistedHiddenClients() == ["original"])
        print("PASS: automatic checks respect Show and uninstall restores original opt-outs")
    }
}
#endif

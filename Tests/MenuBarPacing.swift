// Run with bash scripts/test-pacing.sh. Compiled alongside the hider for private budget access.
extension ControlCenterMenuBarHider {
    @MainActor static func testPacing() {
        let event = #"2026-12-16 10:15:43.717 Df MenuBarAgent[14759:be06] [com.apple.menubar:scenes] SceneWorkspace clientDidConnectWith: 13890 Optional("com.apple.accessibility.AXVisualSupportAgent")"#
        precondition(LiveActivityLogWatcher.connectedAgent(in: event) == 14759)
        precondition(LiveActivityLogWatcher.connectedAgent(in: event.replacingOccurrences(
            of: "AXVisualSupportAgent", with: "OtherAgent")) == nil)
        precondition(LiveActivityLogWatcher.connectedAgent(in: "Filtering the log data") == nil)
        let signals = WakeSignals()
        let wake = Date()
        let scene = "Df MenuBarAgent[123:abc] Registered new scene: com.apple.accessibility.AXVisualSupportAgent com.apple.appkit.status-items:ID"
        signals.observe(scene.replacingOccurrences(of: "AXVisualSupportAgent", with: "OtherAgent"))
        precondition(!signals.registered(since: wake))
        signals.observe(scene)
        precondition(signals.registered(since: wake))
        precondition(!signals.registered(since: .distantFuture))
        let change = "Df MenuBarAgent[123:abc] Preferences: changed 'trackedApplications'"
        signals.observe(change)
        let waiter = signals.arm()
        signals.observe(change.replacingOccurrences(of: "MenuBarAgent", with: "OtherAgent"))
        precondition(waiter.wait(timeout: .now()) == .timedOut)
        signals.observe(change)
        signals.observe(change)
        precondition(waiter.wait(timeout: .now()) == .success)
        precondition(waiter.wait(timeout: .now()) == .timedOut)
        print("PASS: wake registration and one-shot preference signal")
        let now = Date()
        let recent = DetectedClient(id: "com.example.new", displayName: "New", isLiveActivityHidden: true,
                                    lastUsed: now.addingTimeInterval(-10))
        let stale = DetectedClient(id: "com.example.old", displayName: "Old", isLiveActivityHidden: true,
                                   lastUsed: now.addingTimeInterval(-600))
        precondition(TrustStore.untrustedInControl([recent, stale], trusted: [], now: now).map(\.id) == ["com.example.new"])
        precondition(TrustStore.untrustedInControl([recent, stale], trusted: ["com.example.new"], now: now).isEmpty)
        precondition(TrustStore.untrustedInControl([recent, stale], trusted: [], now: now,
                                                   tapOwners: ["com.example.old"]).count == 2)
        print("PASS: only recent or tap-owning untrusted apps count as in control")
        var ready = MenuBarPacing()
        precondition(!ready.replacementReady(at: 1))
        ready.restarted(at: 10)
        precondition(ready.replacementReady(at: 13))
        precondition(ready.flipAfter == 13 && ready.restartAfter == 40)
        ready.flipped(at: 16)
        precondition(!ready.replacementReady(at: 17) && ready.flipAfter == 26)
        print("PASS: scene sender PID, unrelated logs, fast flip and preserved backoff")
        testExpectedIcon()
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

extension ControlCenterMenuBarHider {
    /// The icon coming back when the screen is unlocked, as after display sleep (#39).
    static func testExpectedIcon() {
        let shown = "2026-12-22 12:26:23.271 Df AXVisualSupportAgent[902:1f09] [com.apple.accessibility.AXVisualSupportAgent:DisplayInUsePresentation] Showing the menu extra (reason: hiddenBySource)"
        precondition(LiveActivityLogWatcher.classify(line: shown) == .menuExtraShown)

        let start = Date()
        var expectation = IconExpectation()
        precondition(!expectation.isActive(at: start))
        precondition(expectation.settle(at: start, normally: 3) == 3)
        precondition(expectation.deadline(start: start, at: start, normalSettle: 3) == start.addingTimeInterval(4))
        // A routine check began just before the unlock. It must speed up, and look long enough.
        let unlock = start.addingTimeInterval(3.5)
        expectation.note(since: unlock.addingTimeInterval(-1), at: unlock)
        precondition(expectation.isActive(at: unlock) && expectation.since == start.addingTimeInterval(2.5))
        precondition(expectation.settle(at: unlock, normally: 3) == 0.3)
        precondition(abs(expectation.deadline(start: start, at: unlock, normalSettle: 3)
            .timeIntervalSince(unlock) - 4.3) < 0.001)
        // A check that starts later gets its full time too.
        let later = unlock.addingTimeInterval(5)
        precondition(abs(expectation.deadline(start: later, at: later, normalSettle: 3)
            .timeIntervalSince(later) - 4.3) < 0.001)
        precondition(!expectation.isActive(at: unlock.addingTimeInterval(15)))
        expectation.cancel()
        precondition(!expectation.isActive(at: unlock))
        print("PASS: a running check speeds up once the icon is expected")

        // Flips that worked don't hold up the next icon macOS adds.
        var woken = MenuBarPacing()
        for wake in stride(from: 100.0, through: 220, by: 30) {
            woken.iconReplaced(at: wake)
            precondition(woken.canFlip(at: wake, pending: false, remaining: 1, failures: 0, limit: 2))
            woken.flipped(at: wake)
            precondition(!woken.canFlip(at: wake + 5, pending: false, remaining: 1, failures: 0, limit: 2))
        }
        // MenuBarAgent still gets its time to start.
        var restarting = MenuBarPacing()
        restarting.restarted(at: 10)
        restarting.iconReplaced(at: 12)
        precondition(restarting.flipAfter == 20 && restarting.restartAfter == 40)
        print("PASS: a new icon after a successful flip skips the backoff")
    }
}

/// The log is read off the main thread, where a closure isolated to the main actor crashes.
@MainActor func testLogReader() async {
    let attached = OSAllocatedUnfairLock(initialState: false)
    var reattached = 0
    let watcher = LiveActivityLogWatcher(interceptor: IconInterceptor { _ in true },
                                         onReady: { attached.withLock { $0 = true } },
                                         onReattached: { reattached += 1 }, onConnection: { _ in }) { _ in }
    watcher.start()
    for _ in 0..<200 where !attached.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(100)) }
    precondition(attached.withLock { $0 }, "the log stream never attached")
    try? await Task.sleep(for: .milliseconds(300))
    precondition(reattached == 0, "attaching for the first time misses nothing")
    print("PASS: the log stream attaches and is read off the main thread")

    // The stream dies. Once it's back, Disbar hears that it may have missed something.
    let kill = Process()
    kill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
    kill.arguments = ["-P", "\(getpid())", "-x", "log"]
    try! kill.run()
    for _ in 0..<200 where reattached == 0 { try? await Task.sleep(for: .milliseconds(100)) }
    precondition(reattached == 1 && watcher.signals.isStreamReady, "the log stream never came back")
    watcher.stop()
    try? await Task.sleep(for: .milliseconds(300))
    print("PASS: a log stream that died comes back and says so")
}

/// Hiding a new icon as it registers (#39).
func testInterceptor() {
    let writes = OSAllocatedUnfairLock(initialState: [Bool]())
    func written() -> [Bool] { writes.withLock { let all = $0; $0 = []; return all } }
    func settle() { Thread.sleep(forTimeInterval: 0.15) }
    let interceptor = IconInterceptor(armDelay: 0.05, createDelay: 0.05) { allowed in writes.withLock { $0.append(allowed) }; return true }

    interceptor.iconRemoved()
    settle()
    precondition(written().isEmpty && !interceptor.isArmed, "does nothing until started")

    interceptor.start()
    interceptor.iconRegistered()
    settle()
    precondition(written().isEmpty && interceptor.caughtAt == .distantPast, "an icon it wasn't ready for is left to the flips")

    interceptor.iconRemoved()
    settle()
    precondition(written() == [true] && interceptor.isArmed)
    interceptor.iconRegistered()
    precondition(interceptor.isArmed, "a change before the item exists would be ignored")
    interceptor.iconCreated()
    interceptor.iconRegistered() // each icon registers several scenes
    settle()
    precondition(written() == [false] && !interceptor.isArmed && interceptor.isSettling(at: Date()))

    // Without the line about the item, the icon is hidden a moment later.
    interceptor.iconRemoved()
    settle()
    interceptor.iconRegistered()
    settle()
    precondition(written() == [true, false] && !interceptor.isArmed)

    // Allowing the entry once an icon is there would leave it showing.
    interceptor.iconRemoved()
    interceptor.iconRegistered()
    settle()
    precondition(written().isEmpty && !interceptor.isArmed)
    interceptor.arm { interceptor.iconRegistered(); return true }
    settle()
    precondition(written().isEmpty && !interceptor.isArmed)
    interceptor.arm { false }
    settle()
    precondition(written().isEmpty)

    // Quitting and a detached log leave the entry disallowed, restoring leaves it alone.
    interceptor.arm { true }
    settle()
    interceptor.disarm()
    settle()
    precondition(written() == [true, false])
    interceptor.arm { true }
    settle()
    interceptor.stop()
    precondition(written() == [true, false])
    interceptor.start()
    interceptor.arm { true }
    settle()
    interceptor.abandon()
    precondition(written() == [true] && !interceptor.isArmed)

    // An icon that never registers is hidden after a while, unless it went away again first.
    let shown = IconInterceptor(armDelay: 0, createDelay: 0.05, registerDelay: 0.1) { allowed in writes.withLock { $0.append(allowed) }; return true }
    shown.start()
    shown.iconRemoved()
    settle()
    shown.iconShown()
    precondition(shown.isArmed, "a slow MenuBarAgent still gets a change it can obey")
    settle()
    precondition(written() == [true, false] && !shown.isArmed)
    shown.iconRemoved()
    settle()
    shown.iconShown()
    shown.iconRemoved()
    settle()
    precondition(written() == [true] && shown.isArmed)

    // After a flip, the entry is allowed again only for an icon that went away during it.
    shown.entryDisallowed(wasArmed: false)
    settle()
    precondition(written() == [true] && shown.isArmed)
    shown.entryDisallowed(wasArmed: true)
    settle()
    precondition(written().isEmpty && !shown.isArmed)
    shown.entryDisallowed(wasArmed: false)
    settle()
    precondition(written().isEmpty && !shown.isArmed)
    shown.stop()

    // A write that never returns doesn't hold up quitting.
    let release = DispatchSemaphore(value: 0)
    let stuck = IconInterceptor(armDelay: 0) { _ in release.wait(); return true }
    stuck.start()
    stuck.iconRemoved()
    settle()
    let quitStart = Date()
    stuck.stop()
    precondition((0.9..<2).contains(Date().timeIntervalSince(quitStart)))
    release.signal()
    release.signal()

    // Turning hiding off doesn't wait for a stuck write, but the restore does, so it has the last word.
    let slow = IconInterceptor(armDelay: 0) { allowed in Thread.sleep(forTimeInterval: 0.4); writes.withLock { $0.append(allowed) }; return true }
    slow.start()
    slow.iconRemoved()
    Thread.sleep(forTimeInterval: 0.1)
    let abandonStart = Date()
    slow.abandon()
    precondition(Date().timeIntervalSince(abandonStart) < 0.2 && written().isEmpty)
    slow.finishWrites()
    precondition(written() == [true] && !slow.isArmed)

    // The catch uses what was prepared last, and reads the list again only if that fails.
    let list = OSAllocatedUnfairLock(initialState: 0)
    let quick = OSAllocatedUnfairLock(initialState: [Int]())
    let prepared = IconInterceptor(armDelay: 0, createDelay: 0.05, prepareDisallow: {
        let current = list.withLock { $0 }
        return { quick.withLock { $0.append(current) }; return current != 3 }
    }) { allowed in writes.withLock { $0.append(allowed) }; return true }
    prepared.start()
    for (version, expected) in [(1, [true]), (3, [true, false])] {
        prepared.iconRemoved()
        settle()
        list.withLock { $0 = version }
        prepared.allowlistChanged()
        prepared.iconCreated()
        settle()
        precondition(written() == expected && quick.withLock { $0.last } == version)
    }
    // Nothing is urgent when quitting, so that reads the list again.
    quick.withLock { $0 = [] }
    prepared.iconRemoved()
    settle()
    prepared.stop()
    precondition(written() == [true, false] && quick.withLock { $0.isEmpty })

    // Only the icon's own item counts, and only its snapshot scenes mean it was drawn.
    let signals = WakeSignals()
    let scene = "2026-12-22 14:20:00.000 Df MenuBarAgent[1:2] [com.apple.FrontBoard:ProcessWorkspace] [osservice<com.apple.accessibility.AXVisualSupportAgent>:9] Registered new scene: <FBWorkspaceScene: 0x1; com.apple.appkit.status-items:972F5202-8026-457F-8CB4-2B78390516D5> (fromRemnant = 0)"
    let item = "2026-12-22 14:20:00.000 Df MenuBarAgent[1:2] [com.apple.MenuBarAgent:statusItems] Creating status item "
    let id = "2B78390516D5"
    let presentation = scene.replacingOccurrences(of: id, with: id + "-Variant[Presentation]")
    let snapshot = scene.replacingOccurrences(of: id, with: id + "-Variant[ActiveSnapshot-6-1]")
    precondition(!signals.observe(item + "0000-0, isAllowed: true"), "another app's item")
    signals.observe(presentation)
    precondition(signals.observe(item + "AAAA-1, isAllowed: true"))
    signals.observe(scene)
    precondition(!signals.isIconDrawn)
    signals.observe(snapshot)
    precondition(!signals.observe(item + "BBBB-2, isAllowed: true"), "more scenes of the same icon, then another app's item")
    precondition(signals.isIconDrawn)
    precondition(!signals.hasRecentSnapshot(after: .distantPast))
    signals.markStreamReady()
    signals.observe(snapshot)
    precondition(signals.hasRecentSnapshot(after: .distantPast))
    signals.agentConnected(1)
    precondition(signals.hasOutstandingSnapshot)
    signals.agentConnected(2)
    precondition(!signals.hasOutstandingSnapshot && !signals.hasRecentSnapshot(after: .distantPast))
    signals.observe(snapshot.replacingOccurrences(of: "MenuBarAgent[1:", with: "MenuBarAgent[2:"))
    signals.discardSnapshot(from: 1)
    precondition(signals.hasOutstandingSnapshot)
    signals.discardSnapshot(from: 2)
    precondition(!signals.hasOutstandingSnapshot && !signals.hasRecentSnapshot(after: .distantPast))
    signals.observe(snapshot.replacingOccurrences(of: "MenuBarAgent[1:", with: "MenuBarAgent[2:"))
    signals.agentConnected(2)
    precondition(signals.hasOutstandingSnapshot)
    precondition(!signals.hasRecentSnapshot(after: Date()))
    precondition(!signals.hasRecentSnapshot(after: .distantPast, now: Date().addingTimeInterval(31)))
    signals.markStreamStopped()
    signals.markStreamReady()
    precondition(!signals.hasOutstandingSnapshot)
    precondition(!signals.hasRecentSnapshot(after: .distantPast))
    signals.observe(snapshot)
    signals.observe(snapshot.replacingOccurrences(of: "Registered new", with: "Unregistering"))
    precondition(!signals.isIconDrawn)
    precondition(!signals.hasRecentSnapshot(after: .distantPast))
    signals.observe(presentation.replacingOccurrences(of: "972F5202", with: "CB35B5E5"))
    precondition(signals.observe(item + "CCCC-3, isAllowed: true") && !signals.isIconDrawn)
    print("PASS: a new icon is caught with one change, and never while one is already showing")
}

@main enum TestRunner {
    @MainActor static func main() async throws {
        ControlCenterMenuBarHider.testPacing()
        testInterceptor()
        await testLogReader()
        testFallbackLogSignals()
        ControlCenterMenuBarHider.testFallbackPacing()
        testHiddenClients()
        #if DISBAR_TEST
        try await ControlCenterMenuBarHider.testRenamedHome()
        await testEarlyClientDetection()
        await ControlCenterMenuBarHider.testRestore()
        ControlCenterMenuBarHider.testInterruptedFlips()
        ControlCenterMenuBarHider.testLoggedFlips()
        await ControlCenterMenuBarHider.testFallbackFlips()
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

func testFallbackLogSignals() {
    typealias W = LiveActivityLogWatcher
    let agent = "[osservice<com.apple.accessibility.AXVisualSupportAgent>:15812]"
    func line(_ verb: String, _ scene: String) -> String {
        "21:06:32.768 Df MenuBarAgent[67001:79a07f1] [com.apple.FrontBoard:ProcessWorkspace] \(agent) \(verb): <FBWorkspaceScene: 0x1; \(scene)>"
    }
    let item = "com.apple.appkit.status-items:4F945F50-323B-409C-A712-11EE46D1494A"
    let live = "com.apple.MenuBarAgent.SceneWorkspace.Default:liveactivity-4F945F50"

    // Live Activity scenes of the same agent are not the fallback icon.
    let signals = WakeSignals()
    let start = Date()
    for text in [line("Registered new scene", live), line("Unregistering scene", live)] {
        precondition(W.classify(line: text) == nil)
        signals.observe(text)
    }
    precondition(!signals.registered(since: start) && !signals.snapshotRegistered(since: start))
    precondition(!signals.unregistered(since: start))

    // Other apps' status items don't count either.
    let other = line("Registered new scene", item).replacingOccurrences(
        of: "com.apple.accessibility.AXVisualSupportAgent", with: "com.example.Other")
    precondition(W.classify(line: other) == nil)
    signals.observe(other)
    precondition(!signals.registered(since: start))

    let presentation = line("Registered new scene", item + "-Variant[Presentation]") + " (fromRemnant = 0)"
    precondition(W.classify(line: presentation) == .statusItemRegistered(isSnapshot: false))
    signals.observe(presentation)
    precondition(signals.registered(since: start) && !signals.snapshotRegistered(since: start))

    let snapshot = line("Registered new scene", item + "-Variant[ActiveSnapshot-11-1]") + " (fromRemnant = 0)"
    precondition(W.classify(line: snapshot) == .statusItemRegistered(isSnapshot: true))
    signals.observe(snapshot)
    precondition(signals.snapshotRegistered(since: start))
    precondition(!signals.snapshotRegistered(since: .distantFuture))

    let unregister = line("Unregistering scene", item + "-Variant[ActiveSnapshot-11-1]")
    precondition(W.classify(line: unregister) == .statusItemUnregistered)
    let waiter = signals.armUnregister()
    signals.observe(unregister.replacingOccurrences(of: "MenuBarAgent", with: "OtherAgent"))
    signals.observe(line("Unregistering scene", live))
    precondition(waiter.wait(timeout: .now()) == .timedOut)
    signals.observe(unregister)
    signals.observe(unregister)
    precondition(waiter.wait(timeout: .now()) == .success)
    precondition(waiter.wait(timeout: .now()) == .timedOut)
    precondition(signals.unregistered(since: start) && !signals.unregistered(since: .distantFuture))

    let shown = "21:06:31.000 Df AXVisualSupportAgent[15812:b593] [com.apple.accessibility.AXVisualSupportAgent:DisplayInUsePresentation] Showing the menu extra (reason: hiddenBySource)"
    precondition(W.classify(line: shown) == .menuExtraShown)
    precondition(W.classify(line: shown.replacingOccurrences(of: "AXVisualSupportAgent[", with: "Other[")) == nil)
    let changed = "21:06:32.014 Df MenuBarAgent[67001:79a07f1] [com.apple.ControlCenter:SystemItemMenuBarPreferences] Preferences: changed 'trackedApplications'"
    precondition(W.classify(line: changed) == .trackedPreferencesChanged)
    let active = "21:06:30.000 Df MenuBarAgent[67001:79a07f1] [com.apple.menubar:liveActivities] Live Activity for client: active"
    precondition(W.classify(line: active) == .liveActivityActive)
    // The stream header echoes the predicate, so it must never read as an event.
    let header = #"Filtering the log data using "process == "AXVisualSupportAgent" AND eventMessage CONTAINS "Showing the menu extra""#
    precondition(W.classify(line: header) == nil)

    precondition(!signals.isStreamReady)
    signals.markStreamReady()
    precondition(signals.isStreamReady)
    precondition(signals.stayedAttached(since: Date()))
    let attached = Date()
    signals.markStreamStopped()
    precondition(!signals.isStreamReady && !signals.stayedAttached(since: attached))
    // A stream that restarted may have missed lines.
    signals.markStreamReady()
    precondition(signals.isStreamReady && !signals.stayedAttached(since: attached))
    precondition(signals.stayedAttached(since: Date().addingTimeInterval(1)))
    print("PASS: only the fallback icon's status-item scenes count, and the log stream's readiness is tracked")
}

extension ControlCenterMenuBarHider {
    @MainActor static func testFallbackPacing() {
        // Triggers coalesce to the most specific one, and each waits for MenuBarAgent to settle.
        precondition(max(BlindFlipTrigger.wake, .logSignal) == .logSignal)
        precondition(max(BlindFlipTrigger.launch, .wake) == .wake)
        precondition(BlindFlipTrigger.logSignal.settle(manual: false) == 1.5)
        precondition(BlindFlipTrigger.wake.settle(manual: false) == 2.5)
        precondition(BlindFlipTrigger.launch.settle(manual: false) == 4)
        precondition(BlindFlipTrigger.retry.settle(manual: true) == 0)

        // Flips only run for a reason: never on the idle 15 s check.
        precondition(!shouldTryFallbackFlip(manual: false, pending: nil, episodeActive: false, absenceClockRunning: false))
        precondition(!shouldTryFallbackFlip(manual: false, pending: nil, episodeActive: true, absenceClockRunning: true))
        precondition(shouldTryFallbackFlip(manual: false, pending: .wake, episodeActive: false, absenceClockRunning: false))
        precondition(shouldTryFallbackFlip(manual: false, pending: nil, episodeActive: true, absenceClockRunning: false))
        precondition(shouldTryFallbackFlip(manual: true, pending: nil, episodeActive: false, absenceClockRunning: false))

        // A missing unregister is a failure only if the icon was expected and the log was attached.
        precondition(fallbackOutcome(removed: true, streamAttached: false, iconExpected: false, unregisterProven: false) == .removed)
        precondition(fallbackOutcome(removed: false, streamAttached: true, iconExpected: true, unregisterProven: true) == .failed)
        precondition(fallbackOutcome(removed: false, streamAttached: true, iconExpected: false, unregisterProven: true) == .noIcon)
        precondition(fallbackOutcome(removed: false, streamAttached: false, iconExpected: true, unregisterProven: true) == .unknown)
        // Until an unregister has been seen on this macOS, a miss isn't a failure (log wording unproven).
        precondition(fallbackOutcome(removed: false, streamAttached: true, iconExpected: true, unregisterProven: false) == .unknown)

        // Launch, wake and agent restarts flip only with an app using Protection Override (or as a guess at login).
        func evidence(_ trigger: BlindFlipTrigger, sawLogSignal: Bool = false, episodeActive: Bool = false,
                      hasActiveClient: Bool = false, mayGuess: Bool = false) -> IconEvidence {
            fallbackEvidence(trigger: trigger, manual: false, sawLogSignal: sawLogSignal, episodeActive: episodeActive,
                             hasActiveClient: hasActiveClient, mayGuess: mayGuess)
        }
        for trigger in [BlindFlipTrigger.wake, .agentRestart, .launch] {
            precondition(evidence(trigger, episodeActive: true) == .none)
            precondition(evidence(trigger, hasActiveClient: true) == .expected)
        }
        precondition(evidence(.launch, mayGuess: true) == .loginGuess)
        precondition(evidence(.launch, hasActiveClient: true, mayGuess: true) == .expected)
        precondition(evidence(.wake, mayGuess: true) == .none)
        precondition(evidence(.expected, episodeActive: true) == .expected)
        precondition(evidence(.wake, sawLogSignal: true) == .expected)

        budget.withLock { $0 = RestartBudget() }
        // Failed flip in the launch window: one failure is enough to restart MenuBarAgent, even without AX.
        precondition(flipsBeforeRestart == 2 && !episodeActive)
        noteIconVisible(inLaunchWindow: true)
        precondition(episodeActive && !isAbsenceClockRunning && flipsBeforeRestart == 1)
        precondition(takeAutomaticRestart() && automaticRestartsRemaining == 2)

        // Confirmed removal starts the hidden clock; a new registration interrupts it.
        noteIconVisible(inLaunchWindow: true)
        precondition(!noteIconAbsent() && isAbsenceClockRunning)
        interruptAbsence()
        precondition(!isAbsenceClockRunning)
        budget.withLock { $0.hiddenSince = Date().addingTimeInterval(-61) }
        precondition(isAbsenceClockRunning)
        interruptAbsence()
        precondition(!noteIconAbsent() && automaticRestartsRemaining == 2)

        // Quiet for 60 s after a removal ends the episode and re-arms a single restart.
        budget.withLock { $0.hiddenSince = Date().addingTimeInterval(-61) }
        precondition(noteIconAbsent() && !episodeActive && automaticRestartsRemaining == 1)

        // Out of restarts and flips: the window reports it even without Protection Override.
        budget.withLock { $0.remaining = 0 }
        let hider = ControlCenterMenuBarHider.shared
        precondition(!hider.hasGivenUpOnIcon)
        hider.consecutiveFlipFailures = 2
        precondition(hider.hasGivenUpOnIcon)
        hider.consecutiveFlipFailures = 0
        budget.withLock { $0 = RestartBudget() }
        print("PASS: fallback flips need a reason, failures need an expected icon, and the budget re-arms after quiet")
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

    // The app was used 40 seconds ago.
    let now = Date()
    func inUse(hidden: Bool = true, uptime: TimeInterval, now: Date) -> Bool {
        let client = DetectedClient(id: "com.x", displayName: "X", isLiveActivityHidden: hidden,
                                    lastUsed: Date(timeInterval: -40, since: now))
        return M.hasRecentlyUsedHiddenClient(in: [client], now: now, uptime: uptime)
    }
    precondition(inUse(uptime: 3600, now: now) && inUse(uptime: 50, now: now))
    precondition(!inUse(uptime: 30, now: now), "that was before the Mac restarted")
    precondition(!inUse(hidden: false, uptime: 3600, now: now))
    let never = DetectedClient(id: "com.y", displayName: "Y", isLiveActivityHidden: true)
    let old = DetectedClient(id: "com.z", displayName: "Z", isLiveActivityHidden: true, lastUsed: now.addingTimeInterval(-91))
    precondition(!M.hasRecentlyUsedHiddenClient(in: [never, old], now: now, uptime: 3600))
    print("PASS: an app that used Protection Override before a restart isn't using it now")
}

#if DISBAR_TEST
extension ControlCenterMenuBarHider {
    static func testRenamedHome() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let name = "group.com.apple.controlcenter"
        let suffix = "/Library/Group Containers/\(name)/Library/Preferences/\(name)"
        precondition(ContainerPreferences(domainPath: "/Users/test" + suffix, home: "/Users/test", account: "test") == nil)
        let path = home.path + suffix
        let file = URL(fileURLWithPath: path + ".plist")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        typealias List = ControlCenterAllowlist
        let target = "org.disbar.fixture.\(getpid()).renamed"
        let key = "example"
        defer {
            runProcess("/usr/bin/defaults", arguments: ["-currentHost", "delete", target])
            UserDefaults.standard.removePersistentDomain(forName: target)
        }
        try (["other": "keep"] as NSDictionary).write(to: file)
        let updated = try ContainerPreferences.$fixtureHome.withValue(home.path) {
            let initial = try List.readTrackedArray(domainPath: path)
            precondition(initial.isEmpty)
            precondition(List.applyIfNeeded(domainPath: path, targetBundleID: target, statusItemKey: key).changed)
            precondition(List.writeTrackedEntry(domainPath: path, targetBundleID: target, allowed: true))
            let disallow = List.prepareDisallow(domainPath: path, targetBundleID: target)
            precondition(disallow?() == true && List.isAllowed(domainPath: path, targetBundleID: target) == false)
            precondition(List.restore(domain: path, target: target, key: key))
            let restored = try List.readTrackedArray(domainPath: path)
            precondition(restored.isEmpty)
            return ContainerPreferences(domainPath: path)!.values()!["trackedApplications"] as! Data
        }
        // cfprefsd can acknowledge the change before it reaches disk.
        var saved = try NSDictionary(contentsOf: file, error: ())
        for _ in 0..<60 {
            if saved["trackedApplications"] as? Data == updated { break }
            try await Task.sleep(for: .milliseconds(50))
            saved = try NSDictionary(contentsOf: file, error: ())
        }
        precondition(saved["trackedApplications"] as? Data == updated && saved["other"] as? String == "keep")
        for invalid in [[:], ["trackedApplications": "invalid"]] {
            let badHome = home.appendingPathComponent(UUID().uuidString).path
            let badPath = badHome + suffix
            let badFile = URL(fileURLWithPath: badPath + ".plist")
            try FileManager.default.createDirectory(at: badFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (invalid as NSDictionary).write(to: badFile)
            ContainerPreferences.$fixtureHome.withValue(badHome) {
                let result = List.applyIfNeeded(domainPath: badPath, targetBundleID: target, statusItemKey: key)
                switch (invalid.isEmpty, result) {
                case (true, .failed), (false, .unsupported): break
                default: preconditionFailure("Unexpected handling of an empty or malformed domain")
                }
            }
        }
        print("PASS: a nonstandard home reads and persists the allowlist in the correct container")
    }

    static func testRestore() async {
        let target = "org.disbar.fixture.\(getpid())"
        let group = target + ".group"
        let domain = NSHomeDirectory() + "/Library/Preferences/" + group
        let key = "example"
        let defaults = UserDefaults.standard
        defer {
            runProcess("/usr/bin/defaults", arguments: ["-currentHost", "delete", target])
            for name in [group, target, ProcessInfo.processInfo.processName] {
                defaults.removePersistentDomain(forName: name)
            }
        }

        let pair: [Any] = [["bundle": ["_0": target]], ["isAllowed": true, "extra": "keep"] as [String: Any]]
        let data = try! PropertyListSerialization.data(fromPropertyList: pair, format: .binary, options: 0)
        let hex = data.map { String(format: "%02x", $0) }.joined()
        precondition(runProcess("/usr/bin/defaults", arguments: ["write", domain, "trackedApplications", "-data", hex]) == 0)
        precondition(runProcess("/usr/bin/defaults", arguments: ["-currentHost", "write", target, key, "-bool", "true"]) == 0)
        precondition(ControlCenterAllowlist.applyIfNeeded(domainPath: domain, targetBundleID: target, statusItemKey: key).changed)
        precondition(runProcessOutput("/usr/bin/defaults", arguments: ["read", target, key]) == "0\n")
        guard case .alreadyApplied = ControlCenterAllowlist.applyIfNeeded(domainPath: domain, targetBundleID: target, statusItemKey: key) else {
            preconditionFailure("A second application should require no changes")
        }
        for allowed in [true, false] {
            precondition(ControlCenterAllowlist.writeTrackedEntry(domainPath: domain, targetBundleID: target, allowed: allowed))
            let entries = try! ControlCenterAllowlist.readTrackedArray(domainPath: domain)
            let value = entries[1] as! [String: Any]
            precondition(value["extra"] as? String == "keep" && value["isAllowed"] as? Bool == allowed)
        }
        // A list prepared while the entry is allowed disallows it with one write and keeps the rest.
        precondition(ControlCenterAllowlist.writeTrackedEntry(domainPath: domain, targetBundleID: target, allowed: true))
        let disallow = ControlCenterAllowlist.prepareDisallow(domainPath: domain, targetBundleID: target)!
        precondition(disallow())
        let caught = try! ControlCenterAllowlist.readTrackedArray(domainPath: domain)[1] as! [String: Any]
        precondition(caught["extra"] as? String == "keep" && caught["isAllowed"] as? Bool == false)
        // If another app's entry changed since, it writes nothing instead of undoing that.
        let before = CFPreferencesCopyValue("trackedApplications" as CFString, domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        precondition(ControlCenterAllowlist.writeTrackedEntry(domainPath: domain, targetBundleID: target, allowed: true))
        let outdated = ControlCenterAllowlist.prepareDisallow(domainPath: domain, targetBundleID: target)!
        precondition(ControlCenterAllowlist.writeTrackedEntry(domainPath: domain, targetBundleID: "org.disbar.other", allowed: false))
        precondition(!outdated() && ControlCenterAllowlist.isAllowed(domainPath: domain, targetBundleID: "org.disbar.other") == false)
        precondition(ControlCenterAllowlist.isAllowed(domainPath: domain, targetBundleID: target) == true)
        CFPreferencesSetValue("trackedApplications" as CFString, before, domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        precondition(ControlCenterAllowlist.restore(domain: domain, target: target, key: key))
        precondition(NSArray(array: try! ControlCenterAllowlist.readTrackedArray(domainPath: domain)).isEqual(to: pair))
        precondition(runProcessOutput("/usr/bin/defaults", arguments: ["-currentHost", "read", target, key]) == "1\n")
        precondition(runProcessOutput("/usr/bin/defaults", arguments: ["read", target, key]) == nil)
        print("PASS: restore original menu visibility and complete tracked entry after repeated writes")

        let other: [Any] = [["bundle": ["_0": "org.disbar.other"]], ["isAllowed": true]]
        let hidden: [Any] = [pair[0], ["isAllowed": false, "extra": "first"] as [String: Any]]
        let mixed = hidden + other + pair
        func seed(_ entries: [Any]) {
            let data = try! PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0)
            CFPreferencesSetValue("trackedApplications" as CFString, data as CFData, domain as CFString,
                                  kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            precondition(CFPreferencesSynchronize(domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost))
        }
        func checkList(_ expected: [Any]) {
            let entries = try! ControlCenterAllowlist.readTrackedArray(domainPath: domain)
            precondition(NSArray(array: entries).isEqual(to: expected))
        }
        seed(mixed)
        precondition(ControlCenterAllowlist.isAllowed(domainPath: domain, targetBundleID: target) == nil)
        precondition(ControlCenterAllowlist.applyIfNeeded(domainPath: domain, targetBundleID: target, statusItemKey: key).changed)
        let bothHidden = hidden + other + [pair[0], ["isAllowed": false, "extra": "keep"] as [String: Any]]
        checkList(bothHidden)
        precondition(ControlCenterAllowlist.writeTrackedEntry(domainPath: domain, targetBundleID: target, allowed: true))
        precondition(ControlCenterAllowlist.isAllowed(domainPath: domain, targetBundleID: target) == true)
        precondition(ControlCenterAllowlist.prepareDisallow(domainPath: domain, targetBundleID: target)!())
        checkList(bothHidden)
        precondition(NSArray(array: defaults.array(forKey: "originalTrackedEntry")!).isEqual(to: hidden),
                     "1.7.0 only reads a backup of one pair")
        precondition(ControlCenterAllowlist.restore(domain: domain, target: target, key: key))
        checkList(mixed)
        // 1.7.0 restored the first pair after a downgrade, and left the duplicate hidden.
        seed(mixed)
        precondition(ControlCenterAllowlist.writeTrackedEntry(domainPath: domain, targetBundleID: target, allowed: false))
        defaults.removeObject(forKey: "originalTrackedEntry")
        precondition(ControlCenterAllowlist.writeTrackedEntry(domainPath: domain, targetBundleID: target, allowed: false))
        precondition(ControlCenterAllowlist.restore(domain: domain, target: target, key: key))
        checkList(mixed)
        precondition(defaults.object(forKey: "originalDuplicateEntries") == nil)
        // An older version either saved just the first pair or inserted it itself.
        for original in [pair, []] {
            seed(mixed)
            defaults.set(original, forKey: "originalTrackedEntry")
            for allowed in [false, true, false] {
                precondition(ControlCenterAllowlist.writeTrackedEntry(domainPath: domain, targetBundleID: target, allowed: allowed))
            }
            precondition(ControlCenterAllowlist.restore(domain: domain, target: target, key: key))
            checkList(original + other + pair)
        }
        print("PASS: duplicate permissions, prepared writes and restoration across upgrades")

        precondition(runProcess("/usr/bin/defaults", arguments: ["write", domain, "trackedApplications", "-data", "ff"]) == 0)
        guard case .unsupported = ControlCenterAllowlist.applyIfNeeded(domainPath: domain, targetBundleID: target, statusItemKey: key) else {
            preconditionFailure("Malformed allowlist should prevent all writes")
        }
        precondition(!ControlCenterAllowlist.writeTrackedEntry(domainPath: domain, targetBundleID: target, allowed: true))
        precondition(runProcessOutput("/usr/bin/defaults", arguments: ["read", target, key]) == nil)
        print("PASS: malformed allowlist blocks apply and live flips")

        typealias M = ProtectionOverrideManager
        let suite = UserDefaults(suiteName: target)!
        let state = ["clients": [["client": ["identityKey": "bundle:active"]]]]
        suite.set(try! PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0),
                  forKey: "DisplayInUseState")
        suite.set(["original"], forKey: "APIUsageLiveActivityHiddenClients")
        suite.synchronize()
        precondition(M.persistedHiddenClients() == ["original"])
        let me = Bundle.main.bundleIdentifier.map { [$0] } ?? []
        M.applyInBackground()
        _ = await withCheckedContinuation { c in M.loadDetectedClients { c.resume(returning: $0) } }
        precondition(M.persistedHiddenClients() == ["original", "active"] + me)
        await withCheckedContinuation { c in M.setModeInBackground(.shown) { _ in c.resume() } }
        M.applyInBackground()
        await withCheckedContinuation { c in M.loadDetectedClients { _ in c.resume() } }
        // Shown undoes only Disbar's hides: "original" was hidden before Disbar, so it stays hidden.
        precondition(M.persistedHiddenClients() == ["original"])
        // Hide again: clients hidden before Show was turned on come back, not just active ones.
        await withCheckedContinuation { c in M.setModeInBackground(.allApps) { _ in c.resume() } }
        precondition(Set(M.persistedHiddenClients() ?? []) == Set(["original", "active"] + me))
        print("PASS: automatic checks respect Show and All Apps hides every app again")

        // Selected Apps: per-app changes stick, and a new app follows "New apps".
        func addClient(_ id: String) {
            let clients = ["active", id].map { ["client": ["identityKey": "bundle:\($0)"]] }
            suite.set(try! PropertyListSerialization.data(fromPropertyList: ["clients": clients], format: .binary, options: 0),
                      forKey: "DisplayInUseState")
            suite.synchronize()
        }
        await withCheckedContinuation { c in M.setModeInBackground(.selectedApps) { _ in c.resume() } }
        await withCheckedContinuation { c in M.setHiddenInBackground(false, forClients: ["active"]) { _ in c.resume() } }
        addClient("newcomer")
        M.applyInBackground()
        await withCheckedContinuation { c in M.loadDetectedClients { _ in c.resume() } }
        precondition(M.persistedHiddenClients()?.contains("active") == false)
        precondition(M.persistedHiddenClients()?.contains("newcomer") == false)
        defaults.set(true, forKey: M.hideNewAppsKey)
        addClient("second")
        M.applyInBackground()
        await withCheckedContinuation { c in M.loadDetectedClients { _ in c.resume() } }
        precondition(M.persistedHiddenClients()?.contains("second") == true)
        precondition(M.persistedHiddenClients()?.contains("active") == false)
        print("PASS: Selected Apps keeps per-app choices and hides new apps only when asked")

        // Removing an active app hides it from the list while active, then forgets it once it leaves
        // DisplayInUseState so relaunching it later treats it like a new app again.
        await withCheckedContinuation { c in M.removeInBackground(clientID: "second") { _ in c.resume() } }
        precondition(M.persistedHiddenClients()?.contains("second") == false)
        precondition(M.removedClients.contains("second"))
        M.applyInBackground()
        await withCheckedContinuation { c in M.loadDetectedClients { _ in c.resume() } }
        precondition(M.persistedHiddenClients()?.contains("second") == false)
        // App quits and drops out of DisplayInUseState -> pruned & forgotten.
        suite.set(try! PropertyListSerialization.data(
            fromPropertyList: ["clients": [["client": ["identityKey": "bundle:active"]]]],
            format: .binary, options: 0), forKey: "DisplayInUseState")
        suite.synchronize()
        M.applyInBackground()
        await withCheckedContinuation { c in M.loadDetectedClients { _ in c.resume() } }
        precondition(!M.removedClients.contains("second"))
        // App relaunches and re-enters DisplayInUseState -> hidden again because "New apps" is on.
        addClient("second")
        M.applyInBackground()
        await withCheckedContinuation { c in M.loadDetectedClients { _ in c.resume() } }
        precondition(M.persistedHiddenClients()?.contains("second") == true)
        print("PASS: removing an app forgets it after it leaves DisplayInUseState")

        // Lingering Live Activity: remove an app, let it leave DisplayInUseState, then switch to
        // All Apps while it's still absent -> All Apps re-hides it immediately.
        await withCheckedContinuation { c in M.removeInBackground(clientID: "second") { _ in c.resume() } }
        suite.set(try! PropertyListSerialization.data(
            fromPropertyList: ["clients": [["client": ["identityKey": "bundle:active"]]]],
            format: .binary, options: 0), forKey: "DisplayInUseState")
        suite.synchronize()
        M.applyInBackground()
        await withCheckedContinuation { c in M.loadDetectedClients { _ in c.resume() } }
        precondition(M.persistedHiddenClients()?.contains("second") == false)
        await withCheckedContinuation { c in M.setModeInBackground(.allApps) { _ in c.resume() } }
        precondition(M.persistedHiddenClients()?.contains("second") == true)
        print("PASS: switching to All Apps re-hides recently removed apps even after they leave DisplayInUseState")

        let ok = await M.restore()
        precondition(ok && M.persistedHiddenClients() == ["original"])
        print("PASS: uninstall restores original opt-outs")
    }
}

extension ControlCenterMenuBarHider {
    /// Not async, so main stays blocked throughout, as it is while Disbar quits.
    static func testInterruptedFlips() {
        let target = "org.disbar.fixture.\(getpid()).flip"
        let group = target + ".group"
        let domain = NSHomeDirectory() + "/Library/Preferences/" + group
        let defaults = UserDefaults.standard
        defer {
            for name in [group, target, ProcessInfo.processInfo.processName] {
                defaults.removePersistentDomain(forName: name)
            }
        }
        let pair: [Any] = [["bundle": ["_0": target]], ["isAllowed": true, "extra": "keep"] as [String: Any]]
        let hex = try! PropertyListSerialization.data(fromPropertyList: pair, format: .binary, options: 0)
            .map { String(format: "%02x", $0) }.joined()
        precondition(runProcess("/usr/bin/defaults", arguments: ["write", domain, "trackedApplications", "-data", hex]) == 0)
        @Sendable func isAllowed() -> Bool {
            let entries = try! ControlCenterAllowlist.readTrackedArray(domainPath: domain)
            return (entries[1] as! [String: Any])["isAllowed"] as! Bool
        }
        @Sendable func seconds(_ body: () -> Void) -> TimeInterval {
            let start = ProcessInfo.processInfo.systemUptime
            body()
            return ProcessInfo.processInfo.systemUptime - start
        }

        // An icon is still caught when another app's entry changed and nothing reported that, and the
        // change survives.
        let other = target + ".other"
        let interceptor = IconInterceptor(armDelay: 0, prepareDisallow: {
            ControlCenterAllowlist.prepareDisallow(domainPath: domain, targetBundleID: target)
        }) { ControlCenterAllowlist.writeTrackedEntry(domainPath: domain, targetBundleID: target, allowed: $0) }
        interceptor.start()
        interceptor.iconRemoved()
        Thread.sleep(forTimeInterval: 0.3)
        precondition(ControlCenterAllowlist.isAllowed(domainPath: domain, targetBundleID: target) == true)
        precondition(ControlCenterAllowlist.writeTrackedEntry(domainPath: domain, targetBundleID: other, allowed: false))
        interceptor.iconCreated()
        Thread.sleep(forTimeInterval: 0.3)
        precondition(ControlCenterAllowlist.isAllowed(domainPath: domain, targetBundleID: target) == false)
        precondition(ControlCenterAllowlist.isAllowed(domainPath: domain, targetBundleID: other) == false)

        // Getting ready between a repair's check and its write doesn't leave the next icon uncaught.
        precondition(ControlCenterAllowlist.writeTrackedEntry(domainPath: domain, targetBundleID: target, allowed: true))
        let repaired = ControlCenterAllowlist.applyIfNeeded(domainPath: domain, targetBundleID: target, statusItemKey: "key") {
            interceptor.iconRemoved()
            Thread.sleep(forTimeInterval: 0.3)
            return false
        }
        precondition(repaired.changed && interceptor.isArmed)
        interceptor.entryDisallowed(wasArmed: false)
        Thread.sleep(forTimeInterval: 0.3)
        precondition(interceptor.isArmed && ControlCenterAllowlist.isAllowed(domainPath: domain, targetBundleID: target) == true)
        interceptor.stop()
        precondition(ControlCenterAllowlist.restore(domain: domain, target: target, key: "key"))
        precondition(runProcess("/usr/bin/defaults", arguments: ["write", domain, "trackedApplications", "-data", hex]) == 0)
        print("PASS: catching an icon keeps a change to another app's entry")

        // The long wait needs an attached log whose wording is proven on this macOS version.
        precondition(confirmTimeout(streamAttached: true, preferenceChangeProven: true, alreadyAllowed: false) == 10)
        precondition(confirmTimeout(streamAttached: true, preferenceChangeProven: false, alreadyAllowed: false) == 1.5)
        precondition(confirmTimeout(streamAttached: false, preferenceChangeProven: true, alreadyAllowed: false) == 1.5)
        precondition(confirmTimeout(streamAttached: true, preferenceChangeProven: true, alreadyAllowed: true) == 1.5)
        precondition(!LogProof.preferenceChange.isProven)
        LogProof.preferenceChange.note()
        precondition(LogProof.preferenceChange.isProven && !LogProof.unregister.isProven)
        defaults.set("Version 1.0 (Build 1A1)", forKey: LogProof.preferenceChange.rawValue)
        precondition(!LogProof.preferenceChange.isProven)

        // The waits run beside each other to keep this quick.
        DispatchQueue.concurrentPerform(iterations: 4) { test in
            let changed = DispatchSemaphore(value: 0)
            let start = ProcessInfo.processInfo.systemUptime
            func after(_ delay: TimeInterval) -> Bool { ProcessInfo.processInfo.systemUptime - start >= delay }
            var confirmed = false
            let took = seconds {
                switch test {
                case 0: // A busy MenuBarAgent confirms late.
                    DispatchQueue.global().asyncAfter(deadline: .now() + 2) { changed.signal() }
                    confirmed = waitForConfirmation(changed, timeout: 10, isAttached: { true }, cancelled: { false })
                case 1: // Unproven wording: give up at 1.5 s.
                    confirmed = waitForConfirmation(changed, timeout: 1.5, isAttached: { true }, cancelled: { false })
                case 2: // Disbar stops.
                    confirmed = waitForConfirmation(changed, timeout: 10, isAttached: { true }, cancelled: { after(0.3) })
                default: // The log detaches early, which never makes the wait shorter than 1.5 s.
                    confirmed = waitForConfirmation(changed, timeout: 10, isAttached: { !after(0.3) }, cancelled: { false })
                }
            }
            precondition(confirmed == (test == 0), "Wait \(test) returned \(confirmed)")
            let expected = [1.9..<6, 1.4..<5, 0.2..<1.4, 1.4..<5][test]
            precondition(expected.contains(took), "Wait \(test) took \(took) s")
        }
        print("PASS: a flip waits longer for a busy MenuBarAgent, but not with an unproven, detached or stopped log")

        let hider = ControlCenterMenuBarHider()
        /// Starts a flip on the work queue and returns once the entry is allowed.
        let confirmed = OSAllocatedUnfairLock<Bool?>(initialState: nil)
        func beginFlip(confirmedBy changed: DispatchSemaphore = DispatchSemaphore(value: 0)) {
            let started = hider.currentSession
            let waiting = DispatchSemaphore(value: 0)
            hider.workQueue.async {
                _ = hider.flipEntry(session: started, domain: domain, target: target, confirm: {
                    waiting.signal()
                    let result = waitForConfirmation(changed, timeout: 10, isAttached: { true },
                                                     cancelled: { hider.currentSession != started })
                    confirmed.withLock { $0 = result }
                })
            }
            waiting.wait()
            precondition(isAllowed())
        }

        var steps: [String] = []
        precondition(hider.flipEntry(session: hider.currentSession, domain: domain, target: target,
                                     confirm: { steps.append("confirm \(isAllowed())") },
                                     beforeDisallow: { steps.append("disallow \(isAllowed())") }))
        precondition(steps == ["confirm true", "disallow true"] && !isAllowed())
        beginFlip()
        hider.bumpSession()
        precondition(seconds { hider.workQueue.sync {} } < 5)
        precondition(!isAllowed())
        print("PASS: a flip ends disallowed, also when it's cancelled between its writes")

        let ended = hider.currentSession
        hider.bumpSession()
        precondition(ControlCenterAllowlist.restore(domain: domain, target: target, key: "example") && isAllowed())
        precondition(!hider.flipEntry(session: ended, domain: domain, target: target,
                                      confirm: { preconditionFailure("A flip began after its session ended") }))
        precondition(isAllowed() && !ControlCenterAllowlist.hasSavedOriginals)
        precondition(hider.pendingWrites.wait(timeout: .now()) == .success)
        print("PASS: a flip can't begin once its session has ended")

        // MenuBarAgent confirms while Disbar quits: the flip finishes normally.
        let changed = DispatchSemaphore(value: 0)
        beginFlip(confirmedBy: changed)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.9) { changed.signal() }
        precondition(seconds { hider.stopForTermination() } < 1.4)
        precondition(!isAllowed())
        precondition(confirmed.withLock { $0 } == true, "Quitting cancelled a flip that was about to be confirmed")
        // It never confirms: quitting cancels the flip, which still disallows the entry.
        beginFlip()
        hider.stopForTermination()
        precondition(confirmed.withLock { $0 } == false)
        precondition(!isAllowed(), "Quitting mid-flip left the icon allowed")
        print("PASS: quitting mid-flip leaves the entry disallowed")

        // Work without outstanding writes, such as a flip that's only settling, doesn't hold up quitting.
        let release = DispatchSemaphore(value: 0)
        hider.isFlipping = true
        hider.workQueue.async { _ = release.wait(timeout: .now() + 4) }
        let unrelated = seconds { hider.stopForTermination() }
        precondition(unrelated < 1, "Quitting waited \(unrelated) s for unrelated work")
        release.signal()
        hider.workQueue.sync {}
        hider.isFlipping = false
        print("PASS: quitting doesn't wait for unrelated work")

        // Hiding is turned off mid-flip and Disbar quits before the restore has run.
        beginFlip()
        hider.bumpSession()
        hider.workQueue.async { Thread.sleep(forTimeInterval: 0.5) }
        hider.queueRestore(domain: domain, target: target, key: "example") { ok, changed in
            precondition(ok && changed)
            _ = release.wait(timeout: .now() + 4) // The check that follows a restore.
        }
        precondition(seconds { hider.stopForTermination() } < 2.4)
        precondition(NSArray(array: try! ControlCenterAllowlist.readTrackedArray(domainPath: domain)).isEqual(to: pair))
        release.signal()
        hider.workQueue.sync {}
        print("PASS: quitting waits for a restore's writes, but not for the check after it")

        hider.pendingWrites.enter()
        let stuck = seconds { hider.stopForTermination() }
        hider.pendingWrites.leave()
        precondition(stuck > 2 && stuck < 4, "Quitting took \(stuck) s with a stuck write")
        print("PASS: quitting gives up on a stuck write")
    }
}

extension ControlCenterMenuBarHider {
    /// Flips whose log lines come from the test instead of MenuBarAgent.
    static func testLoggedFlips() {
        let changed = "Df MenuBarAgent[1:a] Preferences: changed 'trackedApplications'"
        let unregistered = "Df MenuBarAgent[1:a] Unregistering scene: com.apple.accessibility.AXVisualSupportAgent com.apple.appkit.status-items:ID"
        let base = "org.disbar.fixture.\(getpid()).logged"
        let defaults = UserDefaults.standard
        let names = ["confirmed", "busy", "restarted", "allowed"].map { "\(base).\($0)" }
        defer {
            for name in names + [ProcessInfo.processInfo.processName] { defaults.removePersistentDomain(forName: name) }
        }
        let hider = ControlCenterMenuBarHider()
        let session = hider.currentSession
        @Sendable func domain(_ name: String) -> String { NSHomeDirectory() + "/Library/Preferences/" + name }
        @Sendable func isAllowed(_ name: String) -> Bool? {
            ControlCenterAllowlist.isAllowed(domainPath: domain(name), targetBundleID: base)
        }
        @Sendable func waitUntil(_ name: String, allowed: Bool) {
            let deadline = Date().addingTimeInterval(15)
            while isAllowed(name) != allowed {
                precondition(Date() < deadline, "\(name) never became \(allowed ? "allowed" : "disallowed")")
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        /// Runs a flip while `agent` plays MenuBarAgent and the log stream.
        @Sendable func flip(_ name: String, agent: @escaping @Sendable (WakeSignals) -> Void) -> LoggedFlip {
            let signals = WakeSignals()
            signals.markStreamReady()
            let done = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                agent(signals)
                done.signal()
            }
            let flip = hider.flipWatchingLog(session: session, domain: domain(name), target: base, signals: signals)
            done.wait()
            return flip!
        }
        for name in names {
            CFPreferencesSetValue("trackedApplications" as CFString,
                                  try! PropertyListSerialization.data(fromPropertyList: [Any](), format: .binary, options: 0) as CFData,
                                  domain(name) as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            precondition(isAllowed(name) == nil)
            precondition(ControlCenterAllowlist.writeTrackedEntry(domainPath: domain(name), targetBundleID: base,
                                                                  allowed: name == names[3]))
        }

        // The first confirmed flip on a macOS version proves the log message.
        defaults.removeObject(forKey: LogProof.preferenceChange.rawValue)
        let first = flip(names[0]) { signals in
            waitUntil(names[0], allowed: true)
            signals.observe(changed)
            waitUntil(names[0], allowed: false)
            signals.observe(unregistered)
        }
        precondition(first.confirmed && first.removed && first.streamAttached)
        precondition(LogProof.preferenceChange.isProven, "A confirmed flip didn't prove the log message")

        // The rest run beside each other to keep this quick.
        DispatchQueue.concurrentPerform(iterations: 3) { test in
            switch test {
            case 0: // From then on a flip waits for a busy MenuBarAgent.
                let busy = flip(names[1]) { signals in
                    waitUntil(names[1], allowed: true)
                    Thread.sleep(forTimeInterval: 2.5)
                    precondition(isAllowed(names[1]) == true, "The flip didn't wait for a busy MenuBarAgent")
                    signals.observe(changed)
                    waitUntil(names[1], allowed: false)
                    signals.observe(unregistered)
                }
                precondition(busy.confirmed && busy.removed && busy.streamAttached)
            case 1: // The log restarts and misses the removal, which then isn't a failed flip.
                let restarted = flip(names[2]) { signals in
                    waitUntil(names[2], allowed: true)
                    signals.markStreamStopped()
                    waitUntil(names[2], allowed: false)
                    signals.markStreamReady()
                }
                precondition(!restarted.confirmed && !restarted.removed && !restarted.streamAttached)
                precondition(fallbackOutcome(removed: restarted.removed, streamAttached: restarted.streamAttached,
                                             iconExpected: true, unregisterProven: true) == .unknown)
            default: // Already allowed, so MenuBarAgent has no change to report.
                let start = ProcessInfo.processInfo.systemUptime
                let allowed = flip(names[3]) { signals in
                    waitUntil(names[3], allowed: false)
                    signals.observe(unregistered)
                }
                let took = ProcessInfo.processInfo.systemUptime - start
                precondition(!allowed.confirmed && allowed.removed)
                precondition(took < 6, "The flip left an already allowed icon showing for \(took) s")
            }
        }
        precondition(hider.pendingWrites.wait(timeout: .now()) == .success)
        print("PASS: flips follow the log: proof, a busy MenuBarAgent, a restarted log and an allowed entry")

        // A removal covers the icon reported before it, but nothing reported later or for another reason.
        let disallowed = Date()
        func left(_ triggers: Set<BlindFlipTrigger>, reported: TimeInterval, disallowedAt: Date) -> BlindFlipTrigger? {
            hider.blindFlipTriggers = triggers
            hider.lastLogSignal = disallowed.addingTimeInterval(reported)
            hider.dropRemovedLogSignal(disallowedAt: disallowedAt)
            return hider.blindFlipPending
        }
        precondition(left([.logSignal], reported: -1, disallowedAt: disallowed) == nil)
        precondition(left([.logSignal], reported: 1, disallowedAt: disallowed) == .logSignal)
        precondition(left([.logSignal], reported: -1, disallowedAt: .distantPast) == .logSignal)
        // The Mac woke during the flip: that icon is still to come.
        precondition(left([.logSignal, .wake], reported: -1, disallowedAt: disallowed) == .wake)
        precondition(left([.logSignal, .wake], reported: 1, disallowedAt: disallowed) == .logSignal)
        hider.blindFlipPending = .agentRestart
        precondition(hider.blindFlipTriggers == [.agentRestart])
        hider.blindFlipPending = nil
        precondition(hider.blindFlipTriggers.isEmpty)
        print("PASS: a removal covers only the icon reported before it")
    }

    /// Whole flips without Protection Override, on an allowlist of their own.
    @MainActor static func testFallbackFlips() async {
        let base = "org.disbar.fixture.\(getpid()).fallback"
        let target = "com.apple.accessibility.AXVisualSupportAgent"
        let names = ["waiting", "guess", "late", "shown"].map { "\(base).\($0)" }
        let defaults = UserDefaults.standard
        defer {
            for name in names + [ProcessInfo.processInfo.processName] { defaults.removePersistentDomain(forName: name) }
            budget.withLock { $0 = RestartBudget() }
        }
        func domain(_ name: String) -> String { NSHomeDirectory() + "/Library/Preferences/" + name }
        /// A hider that isn't running, so nothing it does can restart MenuBarAgent.
        func makeHider(_ name: String, hasActiveClient: @escaping @Sendable () -> Bool) -> ControlCenterMenuBarHider {
            CFPreferencesSetValue("trackedApplications" as CFString,
                                  try! PropertyListSerialization.data(fromPropertyList: [Any](), format: .binary, options: 0) as CFData,
                                  domain(name) as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            precondition(ControlCenterAllowlist.writeTrackedEntry(domainPath: domain(name), targetBundleID: target, allowed: false))
            let hider = ControlCenterMenuBarHider(domainPath: domain(name), hasActiveClient: hasActiveClient, isAtLogin: { true })
            let watcher = LiveActivityLogWatcher(interceptor: hider.interceptor, onConnection: { _ in }) { _ in }
            watcher.signals.markStreamReady()
            hider.logWatcher = watcher
            return hider
        }
        func finish(_ hider: ControlCenterMenuBarHider) async {
            for _ in 0..<300 where hider.isFlipping { try? await Task.sleep(for: .milliseconds(100)) }
            precondition(!hider.isFlipping, "the flip never ended")
        }
        budget.withLock { $0 = RestartBudget() }
        LogProof.unregister.note()
        defaults.removeObject(forKey: LogProof.preferenceChange.rawValue)

        // The old icon goes away while a flip waits to start: the flip leaves the entry allowed, so the
        // next icon can still be caught.
        let waiting = makeHider(names[0]) { true }
        waiting.interceptor.start()
        waiting.blindFlipPending = .launch
        waiting.removeIconViaLogFallback(manual: false)
        precondition(waiting.isFlipping && waiting.flipSettling)
        // Meanwhile Disbar starts without an app using Protection Override, so there's no icon.
        let guess = makeHider(names[1]) { false }
        guess.blindFlipPending = .launch
        guess.removeIconViaLogFallback(manual: false)
        // And here the old icon goes away and a new one is shown before Disbar is ready for it. The log
        // never says MenuBarAgent registered that one.
        let shown = makeHider(names[3]) { true }
        shown.interceptor.start()
        shown.blindFlipPending = .launch
        shown.removeIconViaLogFallback(manual: false)
        shown.interceptor.iconRemoved()
        shown.interceptor.iconShown()
        shown.flipSawLogSignal = true
        waiting.interceptor.arm { true }
        await finish(waiting)
        waiting.interceptor.finishWrites()
        precondition(waiting.interceptor.isArmed, "a flip called off waiting for the next icon")
        precondition(ControlCenterAllowlist.isAllowed(domainPath: domain(names[0]), targetBundleID: target) == true)
        precondition(waiting.consecutiveFlipFailures == 0 && !waiting.hasGuessedAtLogin)
        waiting.interceptor.stop()
        await finish(shown)
        for _ in 0..<50 where shown.interceptor.isArmed { try? await Task.sleep(for: .milliseconds(100)) }
        shown.interceptor.finishWrites()
        precondition(!shown.interceptor.isArmed, "an icon that was shown while a flip settled stayed allowed")
        precondition(ControlCenterAllowlist.isAllowed(domainPath: domain(names[3]), targetBundleID: target) == false)
        shown.interceptor.stop()
        print("PASS: a flip that was waiting to start doesn't call off catching the next icon, or leave it showing")

        await finish(guess)
        precondition(guess.lastBlindFlipFinished != .distantPast && guess.hasGuessedAtLogin, "it guesses once")
        precondition(guess.consecutiveFlipFailures == 0 && !episodeActive, "a wrong guess counted as a failure")
        precondition(ControlCenterAllowlist.isAllowed(domainPath: domain(names[1]), targetBundleID: target) == false)

        // The guess is checked again later, but not once a flip has dealt with an icon or Disbar stopped.
        let quick = Duration.milliseconds(50)
        let asksAgain = await guess.recheckAfterLoginGuess(delay: quick).value
        guess.isFlipping = true
        let afterRemoval = guess.recheckAfterLoginGuess(delay: quick)
        try? await Task.sleep(for: .milliseconds(400))
        guess.lastFlipAttempt = Date()
        guess.isFlipping = false
        let asksAfterRemoval = await afterRemoval.value
        let afterStop = guess.recheckAfterLoginGuess(delay: quick)
        guess.bumpSession()
        let asksAfterStop = await afterStop.value
        precondition(asksAgain && !asksAfterRemoval && !asksAfterStop)

        // macOS recorded the app during the flip, so there was an icon and it's still showing.
        let asked = OSAllocatedUnfairLock(initialState: 0)
        let late = makeHider(names[2]) { asked.withLock { $0 += 1; return $0 > 1 } }
        late.blindFlipPending = .launch
        late.removeIconViaLogFallback(manual: false)
        await finish(late)
        precondition(late.consecutiveFlipFailures == 1 && episodeActive)
        print("PASS: guessing at login that there's an icon isn't a failure when nothing uses Protection Override")
    }
}

@MainActor
func testEarlyClientDetection() async {
    typealias M = ProtectionOverrideManager

    // 1. Tap owner filtering
    let bundles: [pid_t: String] = [
        10: "com.example.AppA",
        11: "com.example.AppB",
        12: "com.apple.Siri",
        13: "com.stuible.Disbar",
        14: "",
        15: "com.example.AppA",
    ]
    let filtered = M.filterTapOwners([
        (enabled: true, isDefault: true, pid: 10),
        (enabled: false, isDefault: true, pid: 11),  // disabled
        (enabled: true, isDefault: false, pid: 11),  // listen-only
        (enabled: true, isDefault: true, pid: 12),   // Apple
        (enabled: true, isDefault: true, pid: 13),   // Disbar itself
        (enabled: true, isDefault: true, pid: 14),   // empty bundle ID
        (enabled: true, isDefault: true, pid: 99),   // unresolved PID
        (enabled: true, isDefault: true, pid: 0),    // invalid PID
        (enabled: true, isDefault: true, pid: 15),   // duplicate bundle ID
    ], excludingBundleID: "com.stuible.Disbar") { bundles[$0] }
    precondition(filtered == ["com.example.AppA"])

    // 2. KVO on DisplayInUseState: client set changes fire, timestamp-only updates don't
    let domain = "org.disbar.fixture.\(getpid())"
    var kvoHits = 0

    let watcher = LiveActivityClientWatcher(
        domainName: domain,
        onClientStateChanged: { kvoHits += 1 },
        onEventTapAdded: {}
    )
    watcher.start()

    let suite = UserDefaults(suiteName: domain)!
    func makeState(_ clients: [(String, Double)]) -> Data {
        let entries = clients.map { id, ts in
            ["client": ["identityKey": id], "lastTimedActivityTime": ts] as [String: Any]
        }
        return try! PropertyListSerialization.data(fromPropertyList: ["clients": entries], format: .binary, options: 0)
    }
    suite.set(makeState([("bundle:app1", 10.0)]), forKey: "DisplayInUseState")
    for _ in 0..<20 where kvoHits == 0 {
        try? await Task.sleep(for: .milliseconds(10))
    }
    precondition(kvoHits == 1, "Expected KVO to fire when client set changes, got \(kvoHits)")

    // Timestamp-only update for the same client should not fire
    suite.set(makeState([("bundle:app1", 20.0)]), forKey: "DisplayInUseState")
    try? await Task.sleep(for: .milliseconds(50))
    precondition(kvoHits == 1, "Expected timestamp-only DisplayInUseState update to be ignored, got \(kvoHits)")

    // Adding a second client should fire
    suite.set(makeState([("bundle:app1", 25.0), ("bundle:app2", 25.0)]), forKey: "DisplayInUseState")
    for _ in 0..<20 where kvoHits < 2 {
        try? await Task.sleep(for: .milliseconds(10))
    }
    precondition(kvoHits == 2, "Expected KVO to fire on new client, got \(kvoHits)")

    // Unrecognized payload fires conservatively
    suite.set(Data([1, 2, 3]), forKey: "DisplayInUseState")
    for _ in 0..<20 where kvoHits < 3 {
        try? await Task.sleep(for: .milliseconds(10))
    }
    precondition(kvoHits == 3, "Expected unrecognized DisplayInUseState payload to fire, got \(kvoHits)")

    // Stopping the watcher prevents further callbacks
    watcher.stop()
    suite.set(makeState([("bundle:app3", 30.0)]), forKey: "DisplayInUseState")
    try? await Task.sleep(for: .milliseconds(50))
    precondition(kvoHits == 3, "Expected no KVO callbacks after stop(), got \(kvoHits)")
    print("PASS: tap owner filtering and KVO DisplayInUseState observation")
}
#endif

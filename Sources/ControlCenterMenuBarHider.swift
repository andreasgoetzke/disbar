import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import os

@MainActor
final class ControlCenterMenuBarHider {
    static let shared = ControlCenterMenuBarHider()

    private let targetBundleID = "com.apple.accessibility.AXVisualSupportAgent"
    private let statusItemKey = "NSStatusItem VisibleCC Item-0"

    private let workQueue = DispatchQueue(label: "com.stuible.Disbar.ControlCenterHider", qos: .utility)

    private var isRunning = false
    private var isApplying = false
    private var isFlipping = false
    private var pacing = MenuBarPacing()
    private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var lastFlipAttempt: Date = .distantPast
    private var workspaceObservers: [NSObjectProtocol] = []
    private var verifyTimer: Timer?
    private var logWatcher: LiveActivityLogWatcher?
    private var pendingEventWork: [DispatchWorkItem] = []

    private(set) var statusError: String?
    private(set) var isApplied: Bool = false
    private(set) var iconCurrentlyVisible: Bool = false

    private var controlCenterPrefsDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/group.com.apple.controlcenter/Library/Preferences")
    }

    private var controlCenterDomainPath: String {
        controlCenterPrefsDir
            .appendingPathComponent("group.com.apple.controlcenter")
            .path
    }

    private var controlCenterPlistURL: URL {
        controlCenterPrefsDir
            .appendingPathComponent("group.com.apple.controlcenter.plist")
    }

    private init() {}

    /// Checks whether this process has Full Disk Access to read the Control Center group container.
    var hasFullDiskAccess: Bool {
        if FileManager.default.isReadableFile(atPath: controlCenterPlistURL.path) {
            return true
        }
        return (try? FileManager.default.contentsOfDirectory(atPath: controlCenterPrefsDir.path)) != nil
    }

    func start(forceRestart: Bool = false) {
        if !didStartOnce {
            didStartOnce = true
            launchWindowEnds = Date().addingTimeInterval(Self.launchWindow)
        }
        guard !isRunning else {
            if forceRestart { ensureHidden(forceRestart: true) }
            return
        }
        isRunning = true
        statusError = nil

        LoginTrace.write("hider started")
        #if LOGIN_TRACE
        let domain = controlCenterDomainPath
        DispatchQueue(label: "Disbar.trace.sample", qos: .utility).async {
            let start = ProcessInfo.processInfo.systemUptime
            while ProcessInfo.processInfo.systemUptime - start < 299 {
                if AXIsProcessTrusted() {
                    LoginTrace.preferences(domain, "sample")
                    _ = Self.findVisibleAXVisualSupportIconFrame(source: "sample")
                }
                Thread.sleep(forTimeInterval: ProcessInfo.processInfo.systemUptime - start < 30 ? 0.25 : 1)
            }
        }
        #endif
        installObservers()
        ensureHidden(forceRestart: forceRestart)

        logWatcher = LiveActivityLogWatcher(onConnection: { [weak self] pid in
            DispatchQueue.main.async { self?.connectedAgent = pid }
        }) { [weak self] in
            DispatchQueue.main.async { self?.handleLogEvent() }
        }
        logWatcher?.start()

        verifyTimer?.invalidate()
        verifyTimer = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.ensureHidden(forceRestart: false)
            }
        }
    }

    /// Stops background watchers without reverting the Control Center preference (used on app termination).
    func stopWatchers() {
        guard isRunning else { return }
        isRunning = false
        pendingEventWork.forEach { $0.cancel() }
        verifyTimer?.invalidate()
        verifyTimer = nil
        replacementRetry?.cancel()
        connectedAgent = nil
        logWatcher?.stop()
        logWatcher = nil
        removeObservers()
    }

    func disableAndRestore() {
        restorePreferences { [weak self] ok in
            if !ok { self?.statusError = "Could not restore menu bar settings. Check Full Disk Access." }
        }
    }

    func restorePreferences(completion: @escaping @MainActor (Bool) -> Void) {
        stopWatchers()
        isApplied = false
        iconCurrentlyVisible = false
        statusError = nil
        let domain = controlCenterDomainPath
        let target = targetBundleID
        let key = statusItemKey
        workQueue.async {
            let changed = UserDefaults.standard.object(forKey: Self.visibleBackup) != nil ||
                UserDefaults.standard.object(forKey: Self.trackedBackup) != nil
            let ok = Self.restoreMenu(domain: domain, target: target, key: key)
            if ok && changed { Self.runProcess("/usr/bin/killall", arguments: ["MenuBarAgent"]) }
            DispatchQueue.main.async { completion(ok) }
        }
    }

    /// Live check (needs Protection Override/Accessibility): is the Protection Override icon on screen right now?
    nonisolated static func isIconVisibleNow() -> Bool? {
        guard AXIsProcessTrusted() else { return nil }
        return findVisibleAXVisualSupportIconFrame() != nil
    }

    /// A Live Activity started or the fallback icon was re-shown: hide immediately, then re-check
    /// shortly after (macOS registers the new client in DisplayInUseState a moment later).
    private func handleLogEvent() {
        guard isRunning else { return }
        // A new event restarts the schedule, so a burst of events runs it once.
        pendingEventWork.forEach { $0.cancel() }
        pendingEventWork = [
            (0.25, DispatchWorkItem { [weak self] in self?.ensureHidden(forceRestart: false) }),
            (1.25, DispatchWorkItem { ProtectionOverrideManager.hideAllInBackground() }),
            (2.75, DispatchWorkItem { [weak self] in self?.ensureHidden(forceRestart: false) }),
        ].map { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            return work
        }
    }

    func ensureHidden(forceRestart: Bool = false) {
        LoginTrace.write("ensure running=\(isRunning) force=\(forceRestart) applying=\(isApplying) FDA=\(hasFullDiskAccess) AX=\(AXIsProcessTrusted())")
        guard isRunning || forceRestart else { return }

        ProtectionOverrideManager.hideAllInBackground()

        guard hasFullDiskAccess else {
            isApplied = false
            statusError = "Grant Full Disk Access to update macOS's Menu Bar allowlist."
            return
        }
        guard !isApplying, forceRestart || !isFlipping else { return }
        isApplying = true

        let domain = controlCenterDomainPath
        let target = targetBundleID
        let key = statusItemKey
        let canRestart = !restartPending && (forceRestart ||
            (Self.automaticRestartsRemaining > 0 && uptime >= pacing.restartAfter))
        let trusted = AXIsProcessTrusted()

        // Escalation: the live allowed->disallowed flip can go unnoticed by MenuBarAgent (seen right
        // after login, while other login items are still registering status items). The prefs on disk
        // are correct, so nothing above would restart MenuBarAgent and the icon stays forever. Once the
        // flip has failed, restart MenuBarAgent (what Reapply does) so it re-reads isAllowed=false.
        // This spends the restart budget; once it's empty only the flip (with backoff) is retried.
        let inLaunchWindow = Date() < launchWindowEnds
        let mayEscalate = !forceRestart
            && Self.automaticRestartsRemaining > 0
            && consecutiveFlipFailures >= Self.flipsBeforeRestart
            && AXIsProcessTrusted()
            && canRestart
        // While the icon is (or was just) showing, look on every check, even during a long wait,
        // so a hide is noticed and the episode closes even if Disbar isn't attempting anything.
        LoginTrace.write("decision allowRestart=\(canRestart) escalate=\(mayEscalate) remaining=\(Self.automaticRestartsRemaining) restartAfter=\(pacing.restartAfter) flipAfter=\(pacing.flipAfter) failures=\(consecutiveFlipFailures)")
        let watchIcon = !forceRestart && AXIsProcessTrusted() && Self.episodeActive

        workQueue.async { [weak self] in
            // Re-check on screen right before escalating so a stale flag never triggers a restart.
            var escalate = false
            var confirmedHidden = false
            if mayEscalate || watchIcon {
                if Self.findVisibleAXVisualSupportIconFrame() != nil {
                    Self.noteIconVisible(inLaunchWindow: inLaunchWindow)
                    escalate = mayEscalate
                } else {
                    confirmedHidden = Self.noteIconAbsent()
                }
            }
            let result = Self.applyIfNeeded(
                domainPath: domain,
                targetBundleID: target,
                statusItemKey: key
            )
            let requested = forceRestart || escalate

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isApplying = false
                if confirmedHidden {
                    // Icon has stayed gone: the episode is over, start fresh next time.
                    self.resetEpisodePacing()
                    self.iconCurrentlyVisible = false
                }
                LoginTrace.write("apply result=\(result)")
                switch result {
                case .alreadyApplied, .applied:
                    self.isApplied = true
                    self.statusError = nil
                    // With AX access, try a live flip even when the preference needed repair.
                    if canRestart && (requested || (!trusted && result.changed)) {
                        self.requestRestart(manual: forceRestart)
                    } else if !forceRestart {
                        self.removeIconIfVisible(manual: false)
                    }
                case .failed(let message):
                    self.isApplied = false
                    self.statusError = message
                }
            }
        }
    }

    // MARK: - Automated Cmd-Drag Icon Removal

    private var consecutiveFlipFailures = 0
    /// Automatic MenuBarAgent restarts are budgeted per "episode" (the icon showing until Disbar
    /// sees it hidden again):
    ///   - Launch: up to 3 restarts, each after a failed live flip when AX is available.
    ///   - Any later episode: 1 restart, then only flips with backoff.
    ///   - The budget re-arms (to 1) only after the icon was visible and then stays hidden for
    ///     `confirmHiddenAfter` (a brief gap while MenuBarAgent restarts doesn't count), so the menu
    ///     bar is never restarted twice without a real successful hide in between (launch excepted).
    /// All bookkeeping is under one lock and the restart is taken right before `killall`.
    private struct RestartBudget {
        var remaining = 3
        var episodeActive = false
        /// The current episode began during the launch window (1 flip between restarts, not 2).
        var launchEpisode = false
        /// When the icon was first seen missing in the current run of "not visible" observations.
        var hiddenSince: Date?
    }
    private nonisolated static let confirmHiddenAfter: TimeInterval = 60
    private nonisolated static let budget = OSAllocatedUnfairLock(initialState: RestartBudget())
    private nonisolated static let launchWindow: TimeInterval = 120

    private nonisolated static let log = Logger(subsystem: "com.stuible.Disbar", category: "menubar")

    nonisolated static var automaticRestartsRemaining: Int { budget.withLock { $0.remaining } }
    nonisolated static var episodeActive: Bool { budget.withLock { $0.episodeActive } }

    /// Failed flips allowed before the next restart: 1 at launch, 2 later. Once restarts are used
    /// up, flips stop after 2 failures and resume on the long cooldown.
    nonisolated static var flipsBeforeRestart: Int {
        budget.withLock { ($0.launchEpisode && $0.remaining > 0) ? 1 : 2 }
    }

    /// The icon is on screen. Starting a new episode outside the launch window caps the budget at 1.
    private nonisolated static func noteIconVisible(inLaunchWindow: Bool) {
        budget.withLock { b in
            b.hiddenSince = nil
            guard !b.episodeActive else { return }
            b.episodeActive = true
            b.launchEpisode = inLaunchWindow
            if !inLaunchWindow { b.remaining = min(b.remaining, 1) }
        }
    }

    /// The icon isn't on screen. Once it has stayed missing for `confirmHiddenAfter` after an
    /// episode, that's a success: close the episode and re-arm one restart. Returns true then.
    private nonisolated static func noteIconAbsent() -> Bool {
        let now = Date()
        let rearmed = budget.withLock { b -> Bool in
            if b.hiddenSince == nil { b.hiddenSince = now }
            guard b.episodeActive, let since = b.hiddenSince,
                  now.timeIntervalSince(since) >= confirmHiddenAfter else { return false }
            b.episodeActive = false
            b.remaining = 1
            return true
        }
        if rearmed { log.notice("Icon stayed hidden; automatic restart budget re-armed (1)") }
        return rearmed
    }

    private nonisolated static func takeAutomaticRestart() -> Bool {
        let left = budget.withLock { b -> Int? in
            guard b.remaining > 0 else { return nil }
            b.remaining -= 1
            return b.remaining
        }
        if let left {
            log.notice("Automatic MenuBarAgent restart (\(left) left until the icon is hidden)")
        } else {
            log.notice("Skipped MenuBarAgent restart: no automatic restarts left until the icon is hidden")
        }
        return left != nil
    }

    /// After two failed flips, wait 2m, 4m, 8m ... (max 30m) before trying the flip again.
    private var flipCooldownRounds = 0
    private var flipCooldown: TimeInterval { min(120 * pow(2, Double(flipCooldownRounds)), 30 * 60) }

    private func resetEpisodePacing() {
        pacing = MenuBarPacing()
        consecutiveFlipFailures = 0
        flipCooldownRounds = 0
    }

    private var didStartOnce = false
    private var launchWindowEnds: Date = .distantPast

    /// The icon must stay on screen this long before an automatic attempt, so we don't race
    /// MenuBarAgent while it is still registering status items (e.g. right after login).
    private let iconSettleDelay: TimeInterval = 3

    private let loginSettleDelay: TimeInterval = 1.5
    private var restartPending = false
    private var connectedAgent: pid_t?
    private var replacementRetry: Task<Void, Never>?

    /// The log event can arrive before the process monitor reports the new PID.
    /// Wait briefly for it, then fall back to the PID if the log is missing.
    private func retryAfterReplacement(oldPID: pid_t) {
        replacementRetry?.cancel()
        replacementRetry = Task { @MainActor [weak self] in
            guard let self else { return }
            let deadline = self.uptime + 3
            while !Task.isCancelled && self.isRunning {
                let current = NSRunningApplication.runningApplications(
                    withBundleIdentifier: "com.apple.MenuBarAgent").first?.processIdentifier
                if let pid = current, pid != oldPID,
                   self.connectedAgent == pid || self.uptime >= deadline,
                   !self.isApplying && !self.isFlipping {
                    guard self.pacing.replacementReady(at: self.uptime) else { return }
                    LoginTrace.write("replacement retry agent=\(pid) scene=\(self.connectedAgent == pid)")
                    self.removeIconIfVisible(manual: false)
                    return
                }
                if self.uptime >= deadline + 2 { return }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
    }

    private func requestRestart(manual: Bool) {
        guard !restartPending, isRunning || manual,
              let oldPID = NSRunningApplication.runningApplications(
                withBundleIdentifier: "com.apple.MenuBarAgent").first?.processIdentifier,
              manual || Self.takeAutomaticRestart() else { return }
        replacementRetry?.cancel()
        connectedAgent = nil
        restartPending = true
        consecutiveFlipFailures = 0
        pacing.restarted(at: uptime)
        let domain = controlCenterDomainPath
        LoginTrace.write("restart requested manual=\(manual) old=\(oldPID)")
        Task { @MainActor [weak self] in
            LoginTrace.preferences(domain, "before restart")
            let command = Process()
            command.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            command.arguments = ["MenuBarAgent"]
            command.standardError = FileHandle.nullDevice
            let replaced = await RestartMonitor.observe(command: command, oldPID: oldPID) {
                NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent")
                    .first?.processIdentifier
            }
            guard let self else { return }
            self.restartPending = false
            LoginTrace.preferences(domain, "after restart")
            LoginTrace.write("restart finished replaced=\(replaced)")
            guard self.isRunning || manual else { return }
            if manual {
                self.removeIconIfVisible(manual: true)
            } else if replaced && Date() < self.launchWindowEnds {
                self.retryAfterReplacement(oldPID: oldPID)
            } else {
                self.ensureHidden()
            }
        }
    }

    /// Flip the live allowlist only after repeated AX hits on the target icon.
    private func removeIconIfVisible(manual: Bool) {
        LoginTrace.write("remove manual=\(manual) busy=\(isFlipping) flipDue=\(uptime >= pacing.flipAfter) failures=\(consecutiveFlipFailures) limit=\(Self.flipsBeforeRestart) cooldown=\(flipCooldown) sinceAttempt=\(Date().timeIntervalSince(lastFlipAttempt))")
        guard isRunning || manual else { return }
        guard AXIsProcessTrusted() else { return }
        guard !isFlipping else { return }
        if manual {
            consecutiveFlipFailures = 0
        } else if consecutiveFlipFailures >= 2,
                  Self.automaticRestartsRemaining == 0,
                  Date().timeIntervalSince(lastFlipAttempt) > flipCooldown {
            // Out of restarts: retry the flip on a long backoff (2m, 4m ... 30m).
            consecutiveFlipFailures = 0
            flipCooldownRounds += 1
        }
        // While a restart is pending or cooling down, keep trying live writes
        // on their own schedule. Exhausted budgets retain the long cooldown.
        guard manual || pacing.canFlip(at: uptime, pending: restartPending,
            remaining: Self.automaticRestartsRemaining, failures: consecutiveFlipFailures,
            limit: Self.flipsBeforeRestart) else { return }

        isFlipping = true
        let domain = controlCenterDomainPath
        let target = targetBundleID
        let inLaunchWindow = Date() < launchWindowEnds
        let firstLoginFlip = !manual && inLaunchWindow && lastFlipAttempt == .distantPast
        let settle = manual ? 0 : (inLaunchWindow ? loginSettleDelay : iconSettleDelay)

        workQueue.async { [weak self] in
            // Wait for the icon to be visible and settled: same position on 3 consecutive samples,
            // and continuously on screen for `settle` seconds (automatic attempts only).
            var stable: CGRect?
            var prev: CGRect?
            var count = 0
            var firstSeen: Date?
            let deadline = Date().addingTimeInterval((manual ? 6 : 1) + settle)
            while Date() < deadline {
                if let f = Self.findVisibleAXVisualSupportIconFrame() {
                    if firstSeen == nil { firstSeen = Date() }
                    if let p = prev, abs(p.midX - f.midX) < 1, abs(p.midY - f.midY) < 1 {
                        count += 1
                        if count >= 2, let firstSeen, Date().timeIntervalSince(firstSeen) >= settle {
                            stable = f; break
                        }
                    } else { count = 0 }
                    prev = f
                } else { prev = nil; count = 0; firstSeen = nil }
                Thread.sleep(forTimeInterval: 0.15)
            }

            var confirmedHidden = false
            if stable != nil {
                Self.noteIconVisible(inLaunchWindow: inLaunchWindow)
            } else if firstSeen == nil {
                // Not on screen at any point while we watched.
                confirmedHidden = Self.noteIconAbsent()
            }

            LoginTrace.write("settled=\(stable != nil)")
            var removed = false
            let attempted = stable != nil
            if attempted {
                LoginTrace.preferences(domain, "before flip")
                LoginTrace.write("flip start")
                // Live allowed -> disallowed transition. MenuBarAgent only unregisters the
                // icon's scene when it observes this change while running (no restart, no mouse).
                let wroteAllowed = Self.writeTrackedEntry(domainPath: domain, targetBundleID: target, allowed: true)
                LoginTrace.preferences(domain, "write true ok=\(wroteAllowed)")
                Thread.sleep(forTimeInterval: 1.5)
                let wroteDisallowed = Self.writeTrackedEntry(domainPath: domain, targetBundleID: target, allowed: false)
                LoginTrace.preferences(domain, "write false ok=\(wroteDisallowed)")
                // Verify the icon actually went away.
                let verification: TimeInterval = firstLoginFlip ? 1.2 : 3
                LoginTrace.write("verify window=\(verification)")
                let verifyDeadline = Date().addingTimeInterval(verification)
                while Date() < verifyDeadline {
                    Thread.sleep(forTimeInterval: 0.3)
                    if Self.findVisibleAXVisualSupportIconFrame() == nil { removed = true; break }
                }
            }

            // A removal starts the hidden clock; it only counts once the icon stays away.
            if removed { confirmedHidden = Self.noteIconAbsent() }
            if attempted { LoginTrace.preferences(domain, "after verification") }
            LoginTrace.write("attempted=\(attempted) removed=\(removed) confirmed=\(confirmedHidden)")
            let sawHidden = confirmedHidden

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isFlipping = false
                if sawHidden {
                    self.resetEpisodePacing()
                } else if attempted && !manual {
                    self.pacing.flipped(at: self.uptime)
                }
                if attempted {
                    self.lastFlipAttempt = Date()
                    // A restart starts a fresh pair of flips; a success clears everything.
                    self.consecutiveFlipFailures = removed ? 0 : self.consecutiveFlipFailures + 1
                    if removed { self.flipCooldownRounds = 0 }
                }
                self.iconCurrentlyVisible = attempted && !removed
                // Recheck before escalating instead of waiting for the 15-second timer.
                if attempted && !removed && !manual && inLaunchWindow && !self.restartPending &&
                    Self.automaticRestartsRemaining > 0 && self.uptime >= self.pacing.restartAfter {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                        self?.ensureHidden()
                    }
                }
            }
        }
    }

    /// Finds AXVisualSupportAgent's menu bar icon and verifies the menu bar is rendered at that coordinate.
    private nonisolated static func findVisibleAXVisualSupportIconFrame(source: String = "hider") -> CGRect? {
        func trace(_ detail: @autoclosure () -> String) {
            LoginTrace.write("\(source) \(detail())")
        }
        guard let app = NSRunningApplication.runningApplications(
            withBundleIdentifier: "com.apple.accessibility.AXVisualSupportAgent"
        ).first else {
            trace("no AX agent")
            return nil
        }

        let axPID = app.processIdentifier
        let appEl = AXUIElementCreateApplication(axPID)
        AXUIElementSetMessagingTimeout(appEl, 0.2)

        var extrasRef: CFTypeRef?
        let extrasStatus = AXUIElementCopyAttributeValue(appEl, "AXExtrasMenuBar" as CFString, &extrasRef)
        guard extrasStatus == .success,
              let extrasRef,
              CFGetTypeID(extrasRef) == AXUIElementGetTypeID() else {
            trace("extras unavailable status=\(extrasStatus.rawValue)")
            return nil
        }
        let extrasEl = extrasRef as! AXUIElement

        var childrenRef: CFTypeRef?
        let childrenStatus = AXUIElementCopyAttributeValue(extrasEl, kAXChildrenAttribute as CFString, &childrenRef)
        guard childrenStatus == .success,
              let children = childrenRef as? [AXUIElement] else {
            trace("children unavailable status=\(childrenStatus.rawValue)")
            return nil
        }

        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.2)

        if children.isEmpty { trace("empty extras") }
        for child in children {
            guard let rect = axElementFrame(child), rect.width > 4, rect.height > 4 else {
                trace("invalid frame")
                continue
            }

            // Confirm the menu bar (MenuBarAgent or AXVisualSupportAgent) is actually hit-testable there.
            var hitEl: AXUIElement?
            let err = AXUIElementCopyElementAtPosition(
                systemWide,
                Float(rect.midX),
                Float(rect.midY),
                &hitEl
            )
            if err == .success, let hitEl {
                var hitPID: pid_t = 0
                if AXUIElementGetPid(hitEl, &hitPID) == .success,
                   hitPID == axPID {
                    trace("visible \(rect)")
                    return rect
                }
                trace("hit pid=\(hitPID) frame=\(rect)")
            } else {
                trace("hit unavailable status=\(err.rawValue) frame=\(rect)")
            }
        }
        return nil
    }

    private nonisolated static func axElementFrame(_ element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef, let sizeRef,
              CFGetTypeID(posRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID() else {
            return nil
        }
        var pos = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(posRef as! AXValue, .cgPoint, &pos)
        AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
        return CGRect(origin: pos, size: size)
    }

    // MARK: - Observers

    private func installObservers() {
        removeObservers()
        let nc = NSWorkspace.shared.notificationCenter

        workspaceObservers.append(
            nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        self?.ensureHidden(forceRestart: false)
                    }
                }
            }
        )

        workspaceObservers.append(
            nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let bid = app?.bundleIdentifier ?? ""
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if bid == "com.apple.MenuBarAgent" || bid == self.targetBundleID {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                            self.ensureHidden(forceRestart: false)
                        }
                    }
                    ProtectionOverrideManager.hideAllInBackground()
                }
            }
        )
    }

    private func removeObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers {
            nc.removeObserver(obs)
        }
        workspaceObservers.removeAll()
    }

    // MARK: - Plist Manipulation (background queue)

    private enum ApplyResult {
        case alreadyApplied
        case applied
        var changed: Bool {
            if case .applied = self { return true }
            return false
        }
        case failed(String)
    }

    private nonisolated static func applyIfNeeded(
        domainPath: String,
        targetBundleID: String,
        statusItemKey: String
    ) -> ApplyResult {
        var didChange = false

        // Step 1: Ensure NSStatusItem VisibleCC Item-0 is false
        let currentVisible = runProcessOutput(
            "/usr/bin/defaults",
            arguments: ["-currentHost", "read", targetBundleID, statusItemKey]
        )?.trimmingCharacters(in: .whitespacesAndNewlines)

        LoginTrace.write("defaults currentHost visible=\(currentVisible ?? "missing")")
        if currentVisible != "0" {
            let defaults = UserDefaults.standard
            if defaults.object(forKey: visibleBackup) == nil {
                defaults.set(currentVisible ?? "missing", forKey: visibleBackup)
            }
            let status = runProcess(
                "/usr/bin/defaults",
                arguments: ["-currentHost", "write", targetBundleID, statusItemKey, "-bool", "false"]
            )
            if status != 0 {
                return .failed("Failed to write AXVisualSupportAgent preference (exit \(status)).")
            }
            didChange = true
        }

        // Step 2: Export group.com.apple.controlcenter and inspect trackedApplications
        guard let outerData = runProcessData("/usr/bin/defaults", arguments: ["export", domainPath, "-"]),
              !outerData.isEmpty else {
            return .failed("Could not read group.com.apple.controlcenter (check Full Disk Access).")
        }

        guard let outerObj = try? PropertyListSerialization.propertyList(from: outerData, options: [], format: nil),
              let outerDict = outerObj as? [String: Any] else {
            return .failed("Could not parse group.com.apple.controlcenter plist.")
        }

        var trackedArray: [Any] = []
        if let raw = outerDict["trackedApplications"] {
            guard let trackedData = raw as? Data else { return .failed("Invalid trackedApplications data.") }
            if let innerObj = try? PropertyListSerialization.propertyList(from: trackedData, options: [], format: nil),
               let arr = innerObj as? [Any], arr.count.isMultiple(of: 2) {
                trackedArray = arr
            } else {
                return .failed("Could not parse trackedApplications binary plist.")
            }
        }

        // Check if targetBundleID is already present with isAllowed == false
        var alreadyDisallowed = false
        var existingIndex: Int?
        var i = 0
        while i + 1 < trackedArray.count {
            if bundleID(fromKey: trackedArray[i]) == targetBundleID {
                existingIndex = i
                if let valDict = trackedArray[i + 1] as? [String: Any],
                   let allowed = valDict["isAllowed"] as? Bool,
                   allowed == false {
                    alreadyDisallowed = true
                }
                break
            }
            i += 2
        }

        LoginTrace.write("defaults hasEntry=\(existingIndex != nil) disallowed=\(alreadyDisallowed)")
        LoginTrace.preferences(domainPath, "apply")
        if !alreadyDisallowed {
            saveTrackedEntry(trackedArray, target: targetBundleID)
            if let idx = existingIndex {
                trackedArray.remove(at: idx + 1)
                trackedArray.remove(at: idx)
            }

            let keyDict: [String: Any] = ["bundle": ["_0": targetBundleID]]
            let valDict: [String: Any] = [
                "isAllowed": false,
                "location": keyDict,
                "menuItemLocations": [keyDict]
            ]

            trackedArray.insert(valDict, at: 0)
            trackedArray.insert(keyDict, at: 0)

            guard let newTrackedData = try? PropertyListSerialization.data(
                fromPropertyList: trackedArray,
                format: .binary,
                options: 0
            ) else {
                return .failed("Failed to serialize updated trackedApplications plist.")
            }

            let hexString = newTrackedData.map { String(format: "%02x", $0) }.joined()
            let writeStatus = runProcess(
                "/usr/bin/defaults",
                arguments: ["write", domainPath, "trackedApplications", "-data", hexString]
            )
            if writeStatus != 0 {
                return .failed("Failed to write trackedApplications (exit \(writeStatus)).")
            }
            didChange = true
        }

        return didChange ? .applied : .alreadyApplied
    }

    private nonisolated static func readTrackedArray(domainPath: String) -> [Any]? {
        guard let outerData = runProcessData("/usr/bin/defaults", arguments: ["export", domainPath, "-"]),
              let outerDict = (try? PropertyListSerialization.propertyList(from: outerData, options: [], format: nil)) as? [String: Any] else {
            return nil
        }
        guard let raw = outerDict["trackedApplications"] else { return [] }
        guard let data = raw as? Data,
              let entries = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [Any],
              entries.count.isMultiple(of: 2) else { return nil }
        return entries
    }

    private nonisolated static func readTrackedAllowed(domainPath: String, targetBundleID: String) -> Bool? {
        guard let arr = readTrackedArray(domainPath: domainPath) else { return nil }
        var i = 0
        while i + 1 < arr.count {
            if bundleID(fromKey: arr[i]) == targetBundleID {
                return (arr[i + 1] as? [String: Any])?["isAllowed"] as? Bool
            }
            i += 2
        }
        return nil
    }

    /// Writes (replacing any existing) the trackedApplications entry for the target with the given isAllowed.
    private nonisolated static func writeTrackedEntry(domainPath: String, targetBundleID: String, allowed: Bool) -> Bool {
        guard var arr = readTrackedArray(domainPath: domainPath) else { return false }
        saveTrackedEntry(arr, target: targetBundleID)
        var i = 0
        while i + 1 < arr.count {
            if bundleID(fromKey: arr[i]) == targetBundleID {
                arr.remove(at: i + 1); arr.remove(at: i)
                break
            }
            i += 2
        }
        let keyDict: [String: Any] = ["bundle": ["_0": targetBundleID]]
        arr.insert(["isAllowed": allowed, "location": keyDict, "menuItemLocations": [keyDict]] as [String: Any], at: 0)
        arr.insert(keyDict, at: 0)
        guard let data = try? PropertyListSerialization.data(fromPropertyList: arr, format: .binary, options: 0) else { return false }
        let hex = data.map { String(format: "%02x", $0) }.joined()
        return runProcess("/usr/bin/defaults", arguments: ["write", domainPath, "trackedApplications", "-data", hex]) == 0
    }

    private nonisolated static let visibleBackup = "originalMenuVisibility"
    private nonisolated static let trackedBackup = "originalTrackedEntry"

    // Preserve the whole key/value pair, including fields unknown to Disbar.
    private nonisolated static func saveTrackedEntry(_ entries: [Any], target: String) {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: trackedBackup) == nil else { return }
        let index = stride(from: 0, to: entries.count - 1, by: 2).first { bundleID(fromKey: entries[$0]) == target }
        let pair: [Any] = index.map { [entries[$0], entries[$0 + 1]] } ?? []
        defaults.set(pair, forKey: trackedBackup)
    }

    private nonisolated static func restoreMenu(domain: String, target: String, key: String) -> Bool {
        let defaults = UserDefaults.standard
        let pair = defaults.array(forKey: trackedBackup)
        let visibility = defaults.string(forKey: visibleBackup)
        guard pair != nil || visibility != nil else { return true }
        if let pair {
            guard var entries = readTrackedArray(domainPath: domain), entries.count.isMultiple(of: 2),
                  pair.isEmpty || pair.count == 2 else { return false }
            if let index = stride(from: 0, to: entries.count, by: 2).first(where: { bundleID(fromKey: entries[$0]) == target }) {
                entries.removeSubrange(index..<(index + 2))
            }
            entries.insert(contentsOf: pair, at: 0)
            guard let data = try? PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0),
                  runProcess("/usr/bin/defaults", arguments: ["write", domain, "trackedApplications", "-data",
                      data.map { String(format: "%02x", $0) }.joined()]) == 0 else { return false }
        }
        if let visibility {
            let args = visibility == "missing"
                ? ["delete", target, key]
                : ["write", target, key, "-bool", visibility == "1" ? "true" : "false"]
            if runProcess("/usr/bin/defaults", arguments: ["-currentHost"] + args) != 0 {
                guard visibility == "missing", runProcessOutput("/usr/bin/defaults",
                    arguments: ["-currentHost", "read", target, key]) == nil else { return false }
            }
        }
        defaults.removeObject(forKey: trackedBackup)
        defaults.removeObject(forKey: visibleBackup)
        return true
    }

    private nonisolated static func bundleID(fromKey key: Any) -> String? {
        guard let dict = key as? [String: Any],
              let bundle = dict["bundle"] as? [String: Any],
              let id = bundle["_0"] as? String else {
            return nil
        }
        return id
    }

    // MARK: - Subprocess Helpers

    @discardableResult
    private nonisolated static func runProcess(_ path: String, arguments: [String]) -> Int32 {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = arguments
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus
        } catch {
            return -1
        }
    }

    private nonisolated static func runProcessData(_ path: String, arguments: [String]) -> Data? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = arguments
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return proc.terminationStatus == 0 ? data : nil
        } catch {
            return nil
        }
    }

    private nonisolated static func runProcessOutput(_ path: String, arguments: [String]) -> String? {
        guard let data = runProcessData(path, arguments: arguments) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

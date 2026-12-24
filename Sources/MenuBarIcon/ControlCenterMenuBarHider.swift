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
    /// Bumped whenever watchers stop or menu bar hiding is disabled, so work started earlier
    /// (e.g. a manual Reapply or in-flight flip) can't re-hide the icon after preferences are restored.
    private let session = OSAllocatedUnfairLock(initialState: 0)
    private nonisolated var currentSession: Int { session.withLock { $0 } }
    private func bumpSession() { session.withLock { $0 += 1 } }
    /// Flips between their two writes and restores that haven't been written yet. Quitting waits for
    /// these, so nothing between `enter` and `leave` may need the main thread.
    private let pendingWrites = DispatchGroup()
    private var isApplying = false
    private var isFlipping = false
    private var pacing = MenuBarPacing()
    private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var lastFlipAttempt: Date = .distantPast
    private var workspaceObservers: [NSObjectProtocol] = []
    private var verifyTimer: Timer?
    private var logWatcher: LiveActivityLogWatcher?
    /// Hides a new icon before it's drawn. The flips below are for an icon that's already showing.
    private let interceptor: IconInterceptor
    private var clientWatcher: LiveActivityClientWatcher?
    private var pendingEventWork: [DispatchWorkItem] = []

    /// Without Protection Override Disbar can't look at the menu bar, so it flips the allowlist
    /// blindly at moments when macOS is likely to show the icon, and asks the unified log whether
    /// MenuBarAgent dropped it. These are the moments.
    private enum BlindFlipTrigger: Int, Comparable {
        /// Pacing already waited; try again.
        case retry
        case launch
        /// MenuBarAgent or AXVisualSupportAgent started.
        case agentRestart
        case wake
        /// The icon is on its way (a Live Activity was just hidden, a setting changed).
        case expected
        /// The log reported the icon (or a scene for it) appearing.
        case logSignal

        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

        /// Let MenuBarAgent finish registering status items before flipping.
        func settle(manual: Bool) -> TimeInterval {
            switch self {
            case .retry: 0
            case .logSignal, .expected: 1.5
            case .wake: 2.5
            case .launch, .agentRestart: manual ? 1.5 : 4
            }
        }
    }

    /// What a fallback flip learned from the log.
    private enum FallbackOutcome: Equatable {
        /// MenuBarAgent unregistered the icon's scenes after the flip.
        case removed
        /// Nothing was unregistered although the icon was expected.
        case failed
        /// The log wasn't attached, so a missing unregister proves nothing.
        case unknown
        /// There was no icon to remove.
        case noIcon
        /// Disbar stopped or restored the icon meanwhile.
        case cancelled
    }

    /// Every reason for the next flip, so dropping one can't lose another that arrived with it.
    private var blindFlipTriggers: Set<BlindFlipTrigger> = []
    /// The most specific reason for the next flip.
    private var blindFlipPending: BlindFlipTrigger? {
        get { blindFlipTriggers.max() }
        set { blindFlipTriggers = newValue.map { [$0] } ?? [] }
    }
    private var blindFlipWork: DispatchWorkItem?
    /// A flip is waiting for MenuBarAgent to settle: new triggers are covered by it.
    private var flipSettling = false
    private var flipSawLogSignal = false
    /// When the log last reported the icon as a reason to flip.
    private var lastLogSignal: Date = .distantPast
    private var lastBlindFlipFinished: Date = .distantPast
    /// When Disbar last changed the preferences on disk, which can itself make MenuBarAgent drop the icon.
    private var lastPrefApply: Date = .distantPast
    private var lastConnectedAgent: pid_t?

    private(set) var statusError: LocalizedStringResource?
    /// macOS stores the menu bar list in a format Disbar doesn't understand (a newer macOS, #12).
    private(set) var isUnsupported = false
    /// False while the menu bar icon is shown: the watchers then only keep Live Activities hidden.
    var hidesIcon = true {
        didSet {
            // It's also false for a moment while Disbar checks who's in control. New icons are still caught
            // then; showing the icon goes through `restorePreferences`, which ends that.
            if isRunning, hidesIcon, !oldValue { startIntercepting() }
        }
    }
    /// Called when macOS reports Protection Override activity, so the menu bar icon for untrusted
    /// apps can be re-evaluated.
    var onClientActivity: (@MainActor (_ hold: Bool) -> Void)?
    private(set) var isApplied: Bool = false
    private(set) var iconCurrentlyVisible: Bool = false

    private nonisolated static var controlCenterPrefsDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/group.com.apple.controlcenter/Library/Preferences")
    }

    private nonisolated static var controlCenterDomainPath: String {
        controlCenterPrefsDir
            .appendingPathComponent("group.com.apple.controlcenter")
            .path
    }

    private var controlCenterPlistURL: URL {
        Self.controlCenterPrefsDir
            .appendingPathComponent("group.com.apple.controlcenter.plist")
    }

    /// Control Center's allowlist. Tests use one of their own.
    private let domainPath: String
    /// Whether an app is using Protection Override with its Live Activity hidden, so there's an icon.
    private let hasActiveClient: @Sendable () -> Bool
    private let isAtLogin: () -> Bool

    private init(domainPath: String = controlCenterDomainPath,
                 hasActiveClient: @escaping @Sendable () -> Bool = { ProtectionOverrideManager.hasRecentlyUsedHiddenClient() },
                 isAtLogin: @escaping () -> Bool = { ProcessInfo.processInfo.systemUptime < 300 }) {
        self.domainPath = domainPath
        self.hasActiveClient = hasActiveClient
        self.isAtLogin = isAtLogin
        let domain = domainPath, target = targetBundleID
        interceptor = IconInterceptor(prepareDisallow: {
            ControlCenterAllowlist.prepareDisallow(domainPath: domain, targetBundleID: target)
        }) { allowed in
            ControlCenterAllowlist.writeTrackedEntry(domainPath: domain, targetBundleID: target, allowed: allowed)
        }
    }

    /// Checks whether this process can read (scoped access or Full Disk Access) the Control Center group container.
    var hasFullDiskAccess: Bool { Self.fullDiskAccessGranted() }

    /// Safe to call from any thread.
    nonisolated static func fullDiskAccessGranted() -> Bool {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/group.com.apple.controlcenter/Library/Preferences")
        if FileManager.default.isReadableFile(atPath: dir.appendingPathComponent("group.com.apple.controlcenter.plist").path) {
            return true
        }
        return (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) != nil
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
        if hidesIcon || forceRestart { statusError = nil }

        installObservers()

        // The log watcher comes first so the first pass can already confirm hides through it.
        lastConnectedAgent = NSRunningApplication.runningApplications(
            withBundleIdentifier: "com.apple.MenuBarAgent").first?.processIdentifier
        if hidesIcon { interceptor.start() }
        logWatcher = LiveActivityLogWatcher(interceptor: interceptor, onReady: { [weak self] in
            self?.interceptFirstIcon()
        }, onReattached: { [weak self] in
            // An icon can have appeared unnoticed. AXVisualSupportAgent then made it visible in its own
            // settings, so this check finds that and removes the icon, and otherwise doesn't touch it.
            self?.ensureHidden()
        }, onConnection: { [weak self] pid in
            self?.handleAgentConnection(pid)
        }) { [weak self] event in
            self?.handleLogEvent(event)
        }
        logWatcher?.start()
        if !forceRestart { scheduleBlindFlip(.launch) }
        ensureHidden(forceRestart: forceRestart)

        clientWatcher = LiveActivityClientWatcher(
            onClientStateChanged: { [weak self] in
                self?.onClientActivity?(true)
                ProtectionOverrideManager.applyInBackground()
            },
            onEventTapAdded: { [weak self] in
                self?.onClientActivity?(true)
                ProtectionOverrideManager.hideActiveTapOwnersInBackground { [weak self] in
                    guard let self, self.isRunning, self.hidesIcon else { return }
                    self.expectIcon()
                    self.ensureHidden()
                }
                ProtectionOverrideManager.applyInBackground()
            }
        )
        clientWatcher?.start()

        verifyTimer?.invalidate()
        verifyTimer = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.onClientActivity?(false)
                self?.ensureHidden(forceRestart: false)
            }
        }
        verifyTimer?.tolerance = 3.0
    }

    private func startIntercepting() {
        interceptor.start()
        if logWatcher?.signals.isStreamReady == true { interceptFirstIcon() }
    }

    /// Catches the next icon even if Disbar hasn't seen one go away, as long as there's none now.
    private nonisolated func interceptFirstIcon() {
        workQueue.async { [interceptor] in interceptor.arm(ifAbsent: Self.isIconKnownAbsent) }
    }

    /// Stops background watchers without reverting the Control Center preference.
    func stopWatchers() {
        bumpSession()
        guard isRunning else { return }
        isRunning = false
        expectation.withLock { $0.cancel() }
        pendingEventWork.forEach { $0.cancel() }
        verifyTimer?.invalidate()
        verifyTimer = nil
        replacementRetry?.cancel()
        cancelBlindFlips()
        connectedAgent = nil
        lastConnectedAgent = nil
        interceptor.stop()
        logWatcher?.stop()
        logWatcher = nil
        clientWatcher?.stop()
        clientWatcher = nil
        removeObservers()
    }

    /// Quitting: lets a flip or restore finish its writes so the icon isn't left allowed, then stops.
    func stopForTermination() {
        // The log is still attached, so a flip can finish normally.
        _ = pendingWrites.wait(timeout: .now() + 1.5)
        // No flip can start after this, and one still waiting writes "disallowed" within 0.5 s.
        stopWatchers()
        _ = pendingWrites.wait(timeout: .now() + 1)
    }

    /// Calls `body` on main once every preference change queued so far has finished.
    func afterPendingWrites(_ body: @escaping @MainActor @Sendable () -> Void) {
        workQueue.async { DispatchQueue.main.async(execute: body) }
    }

    /// The menu bar icon switch was turned on: put macOS's settings back, restarting MenuBarAgent only
    /// if the icon doesn't come back by itself. Keeps Live Activity watchers running if they're active.
    func disableAndRestore(then completion: @escaping @MainActor () -> Void = {}) {
        restorePreferences(restartMenuBar: false, stopAllWatchers: false) { [weak self] ok in
            if !ok { self?.statusError = "Could not restore menu bar settings. Check Disbar’s access to its settings files." }
            completion()
        }
    }

    /// `restartMenuBar`: always restart MenuBarAgent after a change (uninstall, where reliability
    /// matters most), or only when the icon doesn't reappear on its own.
    /// `stopAllWatchers`: stops Live Activity watchers too (uninstall); false cancels only menu bar work.
    func restorePreferences(restartMenuBar: Bool = true, stopAllWatchers: Bool = true, completion: @escaping @MainActor (Bool) -> Void) {
        restoresInFlight += 1
        let completion: @MainActor (Bool) -> Void = { [weak self] ok in
            self?.restoresInFlight -= 1
            completion(ok)
        }
        interceptor.abandon()
        if stopAllWatchers {
            stopWatchers()
        } else {
            bumpSession()
            expectation.withLock { $0.cancel() }
            replacementRetry?.cancel()
            cancelBlindFlips()
        }
        isApplied = false
        iconCurrentlyVisible = false
        statusError = nil
        let domain = domainPath
        let target = targetBundleID
        let key = statusItemKey
        let signals = logWatcher?.signals
        queueRestore(domain: domain, target: target, key: key) { ok, changed in
            if ok && changed && (restartMenuBar || !Self.iconReturnsWithoutRestart(signals: signals)) {
                Self.runProcess("/usr/bin/killall", arguments: ["MenuBarAgent"])
            }
            DispatchQueue.main.async { completion(ok) }
        }
    }

    /// Quitting waits for the restore's writes from the moment it's queued, but not for `afterWrites`.
    private func queueRestore(domain: String, target: String, key: String,
                              afterWrites: @escaping @Sendable (_ ok: Bool, _ changed: Bool) -> Void) {
        pendingWrites.enter()
        workQueue.async { [pendingWrites, interceptor] in
            interceptor.finishWrites()
            let changed = ControlCenterAllowlist.hasSavedOriginals
            let ok = ControlCenterAllowlist.restore(domain: domain, target: target, key: key)
            pendingWrites.leave()
            afterWrites(ok, changed)
        }
    }

    /// After the settings are restored, waits for MenuBarAgent and AXVisualSupportAgent to notice and
    /// show the icon again. True when that's confirmed, so no restart is needed.
    /// Without Protection Override it watches MenuBarAgent's log for the icon's scenes registering
    /// again instead of looking at the menu bar.
    private nonisolated static func iconReturnsWithoutRestart(signals: WakeSignals?) -> Bool {
        let trusted = AXIsProcessTrusted()
        guard trusted || signals?.isStreamReady == true else {
            log.notice("Menu bar icon restored; can't check it (no Protection Override, no log stream), restarting MenuBarAgent")
            return false
        }
        let start = Date()
        let inUse = ProtectionOverrideManager.hasRecentlyUsedHiddenClient()
        guard inUse else {
            // macOS shows the icon only while an app uses Protection Override with its Live Activity
            // hidden, so there's nothing to check now. Restart so it's sure to appear next time.
            log.notice("Menu bar icon restored; nothing to check it against now, restarting MenuBarAgent")
            return false
        }
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            let back: Bool
            if trusted {
                if case .visible = iconState() { back = true } else { back = false }
            } else {
                back = signals?.statusItemRegistered(since: start) == true
            }
            if back {
                log.notice("Menu bar icon restored and shown again without restarting MenuBarAgent")
                return true
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        log.notice("Menu bar icon restored but didn't reappear within 3 s, restarting MenuBarAgent")
        return false
    }

    /// The icon should be hidden, but Disbar is out of automatic attempts for now: no restarts left
    /// and live flips waiting out their long backoff (2 to 30 minutes).
    /// Restores of macOS's menu bar settings still running (each may restart MenuBarAgent).
    private(set) var restoresInFlight = 0
    var isRestoring: Bool { restoresInFlight > 0 }

    var hasGivenUpOnIcon: Bool {
        hidesIcon && Self.automaticRestartsRemaining == 0 && consecutiveFlipFailures >= 2
            && !isApplying && !isFlipping && !restartPending
    }

    /// Keep the log evidence from the same session as the accessibility check.
    var visibilitySignals: WakeSignals? { logWatcher?.signals }

    nonisolated static func isIconVisibleNow(signals: WakeSignals?) -> Bool? {
        guard AXIsProcessTrusted() else { return nil }
        return iconState(signals: signals).visible
    }

    private func handleLogEvent(_ event: LogEvent) {
        guard isRunning else { return }
        switch event {
        case .liveActivityActive:
            handleActivity()
        case .menuExtraShown:
            // Comes back whenever the screen is unlocked, as after display sleep, which posts no
            // `didWakeNotification`. Its scenes can be logged before this runs on main.
            expectIcon(since: Date().addingTimeInterval(-1), schedulesFlip: false)
            if consecutiveFlipFailures == 0 { pacing.iconReplaced(at: uptime) }
            if hidesIcon, !AXIsProcessTrusted() {
                Self.interruptAbsence()
                scheduleBlindFlip(.logSignal)
            }
            handleActivity()
        case .statusItemRegistered(let isSnapshot):
            guard hidesIcon, !AXIsProcessTrusted() else { return }
            // Our own flip allows the icon for a moment, which registers its snapshot scenes again.
            if isSnapshot && (isFlipping || Date().timeIntervalSince(lastBlindFlipFinished) < 2) { return }
            Self.interruptAbsence()
            scheduleBlindFlip(.logSignal)
        case .menuExtraRemoved, .statusItemUnregistered, .trackedPreferencesChanged:
            break // The interceptor and WakeSignals read these on the log thread.
        }
    }

    /// MenuBarAgent restarted (not by Disbar): macOS shows the icon again once it's up.
    private func handleAgentConnection(_ pid: pid_t) {
        connectedAgent = pid
        let restarted = lastConnectedAgent != nil && lastConnectedAgent != pid
        lastConnectedAgent = pid
        if restarted, !restartPending { scheduleBlindFlip(.agentRestart) }
    }

    /// A Live Activity started or the fallback icon was re-shown: hide immediately, then re-check
    /// shortly after (macOS registers the new client in DisplayInUseState a moment later).
    private func handleActivity() {
        onClientActivity?(true)
        ProtectionOverrideManager.hideActiveTapOwnersInBackground { [weak self] in
            guard let self, self.isRunning, self.hidesIcon else { return }
            self.expectIcon()
            self.ensureHidden()
        }
        if expectation.withLock({ $0.isActive(at: Date()) }) {
            ensureHidden()
        }
        // A new event restarts the schedule, so a burst of events runs it once.
        pendingEventWork.forEach { $0.cancel() }
        pendingEventWork = [
            (0.25, DispatchWorkItem { [weak self] in self?.ensureHidden(forceRestart: false) }),
            (1.25, DispatchWorkItem { [weak self] in
                ProtectionOverrideManager.applyInBackground()
                self?.onClientActivity?(true)
            }),
            (2.75, DispatchWorkItem { [weak self] in self?.ensureHidden(forceRestart: false) }),
        ].map { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            return work
        }
    }

    /// macOS is about to show the icon (the Mac woke, the screen was unlocked, or the user just hid a
    /// Live Activity): remove it as soon as MenuBarAgent registers it instead of waiting for it to stay
    /// on screen for 3 s. Scenes registered from `since` on belong to that icon.
    func expectIcon(since: Date = Date(), schedulesFlip: Bool = true) {
        expectation.withLock { $0.note(since: since, at: Date()) }
        quickFlipMissed = false
        if schedulesFlip { scheduleBlindFlip(.expected) }
    }

    func ensureHidden(forceRestart: Bool = false) {
        guard isRunning || forceRestart else { return }

        ProtectionOverrideManager.applyInBackground()
        guard hidesIcon else { return }

        guard hasFullDiskAccess else {
            isApplied = false
            statusError = "Allow access to the menu bar settings so Disbar can update them."
            return
        }
        guard !isApplying, forceRestart || !isFlipping else { return }
        isApplying = true

        let domain = domainPath
        let target = targetBundleID
        let key = statusItemKey
        let canRestart = !restartPending && (forceRestart ||
            (Self.automaticRestartsRemaining > 0 && uptime >= pacing.restartAfter))
        let trusted = AXIsProcessTrusted()
        let applyStart = Date()

        // Escalation: the live allowed->disallowed flip can go unnoticed by MenuBarAgent (seen right
        // after login, while other login items are still registering status items). The prefs on disk
        // are correct, so nothing above would restart MenuBarAgent and the icon stays forever. Once the
        // flip has failed, restart MenuBarAgent (what Reapply does) so it re-reads isAllowed=false.
        // This spends the restart budget; once it's empty only the flip (with backoff) is retried.
        let inLaunchWindow = Date() < launchWindowEnds
        let mayEscalate = !forceRestart
            && Self.automaticRestartsRemaining > 0
            && consecutiveFlipFailures >= Self.flipsBeforeRestart
            && (trusted || (Self.episodeActive && !Self.isAbsenceClockRunning))
            && canRestart
        // While the icon is (or was just) showing, look on every check, even during a long wait,
        // so a hide is noticed and the episode closes even if Disbar isn't attempting anything.
        let watchIcon = !forceRestart && trusted && Self.episodeActive
        // Without Protection Override a confirmed removal (see `removeIconViaLogFallback`) starts the
        // hidden clock. If no new icon interrupts it, the episode ends after `confirmHiddenAfter`.
        let confirmsQuietly = !forceRestart && !trusted && Self.episodeActive && Self.isAbsenceClockRunning
        let startedSession = currentSession

        workQueue.async { [weak self, interceptor] in
            // Re-check on screen right before escalating so a stale flag never triggers a restart.
            var escalate = false
            var confirmedHidden = false
            if trusted {
                if mayEscalate || watchIcon {
                    switch Self.iconState() {
                    case .visible:
                        Self.noteIconVisible(inLaunchWindow: inLaunchWindow)
                        escalate = mayEscalate
                    case .unavailable:
                        Self.interruptAbsence()
                    case .hidden:
                        confirmedHidden = Self.noteIconAbsent()
                    }
                }
            } else if mayEscalate {
                // Disbar can't look, but the flips since the icon was last reported weren't confirmed.
                escalate = true
            } else if confirmsQuietly {
                confirmedHidden = Self.noteIconAbsent()
            }
            let result = ControlCenterAllowlist.applyIfNeeded(
                domainPath: domain,
                targetBundleID: target,
                statusItemKey: key,
                leavesAllowed: { interceptor.isArmed }
            )
            // It can get ready for the next icon between the check above and the write.
            if result.changed { interceptor.entryDisallowed(wasArmed: false) }
            let requested = forceRestart || escalate

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isApplying = false
                guard self.currentSession == startedSession else { return }
                if confirmedHidden {
                    // Icon has stayed gone: the episode is over, start fresh next time.
                    self.resetEpisodePacing()
                    self.iconCurrentlyVisible = false
                }
                switch result {
                case .alreadyApplied, .applied:
                    self.isApplied = true
                    self.statusError = nil
                    self.isUnsupported = false
                    if result.changed { self.lastPrefApply = applyStart }
                    if canRestart && requested {
                        self.requestRestart(manual: forceRestart)
                    } else if !forceRestart {
                        // Try the live flip first, even when the preference needed repair; a restart
                        // is for when the flip fails.
                        if !trusted && result.changed && self.blindFlipPending == nil {
                            self.blindFlipPending = .expected
                        }
                        self.removeIconIfVisible(manual: false)
                    }
                case .failed(let message), .unsupported(let message):
                    self.isApplied = false
                    self.statusError = message
                    if case .unsupported = result { self.isUnsupported = true }
                }
            }
        }
    }

    // MARK: - Automatic icon removal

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
    /// The icon was seen (or confirmed) gone and nothing has brought it back since.
    nonisolated static var isAbsenceClockRunning: Bool { budget.withLock { $0.hiddenSince != nil } }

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
    /// Read by a check while it runs: one that began before the icon was expected must speed up too,
    /// because no other check starts until it ends.
    private let expectation = OSAllocatedUnfairLock(initialState: IconExpectation())
    /// MenuBarAgent missed the quick flip of an expected icon, so the next flip holds for longer.
    private var quickFlipMissed = false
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
                    if !AXIsProcessTrusted() { self.blindFlipPending = .agentRestart }
                    self.removeIconIfVisible(manual: false)
                    return
                }
                if self.uptime >= deadline + 2 { return }
                try? await Task.sleep(for: .milliseconds(100))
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
        let startedSession = currentSession
        Task { @MainActor [weak self] in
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
            guard self.currentSession == startedSession, self.isRunning || manual else { return }
            let trusted = AXIsProcessTrusted()
            if manual {
                if !trusted { self.blindFlipPending = .agentRestart }
                self.removeIconIfVisible(manual: true)
            } else if replaced && (Date() < self.launchWindowEnds || !trusted) {
                self.retryAfterReplacement(oldPID: oldPID)
            } else {
                if !trusted { self.blindFlipPending = .agentRestart }
                self.ensureHidden()
            }
        }
    }

    /// Allows the icon, waits for `confirm`, then disallows it again, even if Disbar stopped meanwhile.
    /// False if the session had already ended, in which case nothing is written.
    private nonisolated func flipEntry(session started: Int, domain: String, target: String,
                                       confirm: () -> Void, beforeDisallow: () -> Void = {}) -> Bool {
        // Entering under the session's lock means a flip either starts before `bumpSession()`, where
        // quitting waits for it, or not at all.
        let began = session.withLock { current in
            guard current == started else { return false }
            pendingWrites.enter()
            return true
        }
        guard began else { return false }
        defer { pendingWrites.leave() }
        let wasArmed = interceptor.isArmed
        if ControlCenterAllowlist.writeTrackedEntry(domainPath: domain, targetBundleID: target, allowed: true) {
            confirm()
        }
        beforeDisallow()
        _ = ControlCenterAllowlist.writeTrackedEntry(domainPath: domain, targetBundleID: target, allowed: false)
        interceptor.entryDisallowed(wasArmed: wasArmed)
        return true
    }

    /// How long a flip leaves the icon allowed when the log can't tell whether MenuBarAgent noticed.
    private nonisolated static let blindConfirmTimeout: TimeInterval = 1.5
    /// A busy MenuBarAgent can take several seconds to notice, as right after login. If the entry is
    /// disallowed again before then, it can miss the change and keep the icon.
    private nonisolated static let busyConfirmTimeout: TimeInterval = 10

    /// Waits for `changed`, MenuBarAgent's log message about the allowed write. True if it came.
    /// Ends early when cancelled, or once the log detaches (but not before `blindConfirmTimeout`).
    private nonisolated static func waitForConfirmation(_ changed: DispatchSemaphore, timeout: TimeInterval,
                                                        isAttached: () -> Bool, cancelled: () -> Bool) -> Bool {
        let start = ProcessInfo.processInfo.systemUptime
        while true {
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            let done = elapsed >= timeout || cancelled() || (elapsed >= blindConfirmTimeout && !isAttached())
            let slice = done ? 0 : min(timeout - elapsed, 0.25)
            if changed.wait(timeout: .now() + slice) == .success { return true }
            if done { return false }
        }
    }

    /// Flip the live allowlist only after repeated AX hits on the target icon.
    private func removeIconIfVisible(manual: Bool) {
        guard isRunning || manual, hidesIcon else {
            // A trigger from while the icon was meant to show is stale once it should hide again.
            blindFlipPending = nil
            return
        }
        guard AXIsProcessTrusted() else {
            removeIconViaLogFallback(manual: manual)
            return
        }
        blindFlipPending = nil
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
        let domain = domainPath
        let target = targetBundleID
        let inLaunchWindow = Date() < launchWindowEnds
        let firstLoginFlip = !manual && inLaunchWindow && lastFlipAttempt == .distantPast
        // Shorten the first flip only. Failed attempts retain normal pacing.
        let logSignals = !manual && consecutiveFlipFailures == 0 && !quickFlipMissed ? logWatcher?.signals : nil
        let visibilitySignals = self.visibilitySignals
        let normalSettle = inLaunchWindow ? loginSettleDelay : iconSettleDelay
        let startedSession = currentSession

        workQueue.async { [weak self, expectation, interceptor] in
            // A fresh registration plus an AX hit is enough for an expected icon. Otherwise require
            // 3 stable samples, and continuously on screen for `settle` seconds (automatic attempts only).
            var checked = false
            var lastState = IconState.unavailable
            var stable: CGRect?
            var prev: CGRect?
            var count = 0
            var firstSeen: Date?
            var armedSince: Date?
            var signals: WakeSignals?
            let start = Date()
            while true {
                let now = Date()
                let expected = expectation.withLock { $0 }
                let waking = !manual && expected.isActive(at: now)
                let settle = manual ? 0 : expected.settle(at: now, normally: normalSettle)
                let deadline = manual ? start.addingTimeInterval(6)
                    : expected.deadline(start: start, at: now, normalSettle: normalSettle)
                signals = waking ? logSignals : nil
                guard now < deadline, self?.currentSession == startedSession else { break }
                if !manual, interceptor.isSettling(at: now) {
                    Thread.sleep(forTimeInterval: 0.1)
                    continue
                }
                checked = true
                lastState = Self.iconState(signals: visibilitySignals)
                if case .unavailable = lastState { Self.interruptAbsence() }
                if case .visible(let f) = lastState {
                    if !manual, interceptor.isArmed {
                        // Accessibility sees the icon slightly before MenuBarAgent creates its item. If the
                        // log doesn't report that, one change still hides the icon.
                        let since = armedSince ?? now
                        armedSince = since
                        if now.timeIntervalSince(since) > 0.6 { interceptor.iconCreated() }
                        Thread.sleep(forTimeInterval: 0.1)
                        continue
                    }
                    // Accessibility can lag behind an icon that was caught, so that takes several samples.
                    if signals?.registered(since: expected.since) == true, interceptor.caughtAt < expected.since {
                        stable = f
                        break
                    }
                    if firstSeen == nil { firstSeen = Date() }
                    if let p = prev, abs(p.midX - f.midX) < 1, abs(p.midY - f.midY) < 1 {
                        count += 1
                        if count >= 2, let firstSeen, Date().timeIntervalSince(firstSeen) >= settle {
                            stable = f; break
                        }
                    } else { count = 0 }
                    prev = f
                } else {
                    prev = nil; count = 0; firstSeen = nil; armedSince = nil
                    // Steady-state check: outside the launch window, an icon that's already
                    // hidden doesn't need the full settle window.
                    if !waking && !manual && !inLaunchWindow, case .hidden = lastState { break }
                }
                Thread.sleep(forTimeInterval: waking ? 0.1 : 0.15)
            }

            if self?.currentSession != startedSession {
                Task { @MainActor [weak self] in self?.isFlipping = false }
                return
            }

            var confirmedHidden = false
            if signals != nil || stable != nil {
                let state = lastState.visible.map { $0 ? "visible" : "hidden" } ?? "unavailable"
                let hasFrame = stable != nil
                Self.log.notice("Menu bar icon check: \(state, privacy: .public), stable frame: \(hasFrame)")
            }
            if stable != nil {
                Self.noteIconVisible(inLaunchWindow: inLaunchWindow)
            } else if case .hidden = lastState {
                confirmedHidden = Self.noteIconAbsent()
            } else {
                Self.interruptAbsence()
            }

            var removed = false
            var attempted = false
            if stable != nil {
                // Live allowed -> disallowed transition. MenuBarAgent only unregisters the
                // icon's scene when it observes this change while running (no restart, no mouse).
                let waiter = signals?.arm()
                attempted = self?.flipEntry(session: startedSession, domain: domain, target: target, confirm: {
                    if let waiter {
                        // This event covers the whole allowlist. Always verify removal via AX.
                        _ = waiter.wait(timeout: .now() + 0.5)
                    } else {
                        // Nothing signals this one: it's a sleep that ends early when Disbar stops.
                        _ = Self.waitForConfirmation(DispatchSemaphore(value: 0), timeout: Self.blindConfirmTimeout,
                                                     isAttached: { false },
                                                     cancelled: { self?.currentSession != startedSession })
                    }
                }) ?? false
            }
            if attempted {
                // Verify the icon actually went away.
                let verification: TimeInterval = firstLoginFlip ? 1.2 : 3
                let verifyDeadline = Date().addingTimeInterval(verification)
                while Date() < verifyDeadline {
                    guard self?.currentSession == startedSession else { break }
                    Thread.sleep(forTimeInterval: 0.3)
                    lastState = Self.iconState()
                    if case .hidden = lastState { removed = true; break }
                }
            }

            // A removal starts the hidden clock; it only counts once the icon stays away.
            if removed { confirmedHidden = Self.noteIconAbsent() }
            let inconclusive = checked && lastState.visible == nil
            let observedVisibility = lastState.visible
            let sawHidden = confirmedHidden
            // A busy MenuBarAgent can read both writes of a quick flip at once and miss the change. Follow
            // it with a normal flip right away: only that one counts as a failure and starts the backoff.
            let missedQuickFlip = attempted && !removed && signals != nil && !inLaunchWindow

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isFlipping = false
                guard self.currentSession == startedSession else { return }
                // An AX error alone does not mean an icon exists. Only recover on fresh
                // evidence and never feed our own allow/disallow notifications back into a flip.
                if !attempted, inconclusive, self.isRunning, self.hidesIcon,
                   !self.restartPending, !self.interceptor.isArmed,
                   visibilitySignals?.hasRecentSnapshot(after: max(self.lastFlipAttempt, self.lastBlindFlipFinished)) == true {
                    Self.log.notice("Icon check inconclusive with recent snapshot; verifying removal through MenuBarAgent")
                    self.blindFlipPending = .logSignal
                    self.removeIconViaLogFallback(manual: false, requiresSnapshot: true)
                    return
                }
                if sawHidden {
                    self.resetEpisodePacing()
                } else if attempted && !manual && !missedQuickFlip {
                    self.pacing.flipped(at: self.uptime)
                }
                if missedQuickFlip {
                    self.quickFlipMissed = true
                } else if attempted {
                    self.lastFlipAttempt = Date()
                    // Only a confirmed absence clears the failure count.
                    self.consecutiveFlipFailures = removed ? 0 : self.consecutiveFlipFailures + 1
                    if removed { self.flipCooldownRounds = 0 }
                }
                if let observedVisibility { self.iconCurrentlyVisible = observedVisibility }
                if missedQuickFlip { self.removeIconIfVisible(manual: false) }
                // Recheck before escalating instead of waiting for the 15-second timer.
                if attempted && !removed && !manual && inLaunchWindow && !self.restartPending &&
                    Self.automaticRestartsRemaining > 0 && self.uptime >= self.pacing.restartAfter {
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .seconds(1))
                        guard let self, self.currentSession == startedSession else { return }
                        self.ensureHidden()
                    }
                }
            }
        }
    }

    // MARK: - Hiding without Protection Override

    /// True while the log-based fallback is working on removing the icon, so the window can say so.
    var isFallbackHiding: Bool {
        guard hidesIcon, !AXIsProcessTrusted() else { return false }
        if isFlipping || restartPending || blindFlipPending != nil { return true }
        return Self.episodeActive && !Self.isAbsenceClockRunning && !hasGivenUpOnIcon
    }

    private func cancelBlindFlips() {
        blindFlipWork?.cancel()
        blindFlipWork = nil
        blindFlipPending = nil
        flipSettling = false
    }

    /// Asks for a blind flip soon. Triggers that arrive together run one flip, using the most
    /// specific reason.
    private func scheduleBlindFlip(_ trigger: BlindFlipTrigger) {
        guard isRunning, hidesIcon, !AXIsProcessTrusted() else { return }
        if trigger == .logSignal { lastLogSignal = Date() }
        if flipSettling {
            // The flip that is waiting to start will happen after this event anyway.
            if trigger == .logSignal { flipSawLogSignal = true }
            return
        }
        blindFlipTriggers.insert(trigger)
        blindFlipWork?.cancel()
        // A registration arrives as a burst of scenes. Let it finish.
        let work = DispatchWorkItem { [weak self] in self?.removeIconIfVisible(manual: false) }
        blindFlipWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    /// A fallback flip only runs for a reason, never on the 15 s check, so the icon doesn't flash.
    private nonisolated static func shouldTryFallbackFlip(manual: Bool, pending: BlindFlipTrigger?,
                                                         episodeActive: Bool, absenceClockRunning: Bool) -> Bool {
        manual || pending != nil || (episodeActive && !absenceClockRunning)
    }

    /// Without AX, a missing unregister only counts against the flip if the icon was expected, the
    /// log was attached to report it, and this macOS version has logged an unregister for one of our
    /// flips before. Until then the log wording is unproven, so a miss can't be called a failure
    /// (and spend MenuBarAgent restarts).
    private nonisolated static func fallbackOutcome(removed: Bool, streamAttached: Bool, iconExpected: Bool,
                                                    unregisterProven: Bool) -> FallbackOutcome {
        if removed { return .removed }
        if !streamAttached { return .unknown }
        if !iconExpected { return .noIcon }
        return unregisterProven ? .failed : .unknown
    }

    /// A trigger that fires whether or not the icon is showing. Flipping then would briefly show it.
    private nonisolated static func isLifecycleTrigger(_ trigger: BlindFlipTrigger) -> Bool {
        trigger == .launch || trigger == .wake || trigger == .agentRestart
    }

    /// Why a fallback flip thinks there's an icon to remove.
    private enum IconEvidence {
        case none
        /// Disbar just started at login. An icon from before the log attached may be showing, or not.
        case loginGuess
        case expected
    }

    /// Whether to flip when nothing in the log has shown the icon yet. Lifecycle triggers need an app
    /// that's using Protection Override right now. At login macOS records that app up to ~10 s late, so
    /// Disbar flips once without it.
    private nonisolated static func fallbackEvidence(trigger: BlindFlipTrigger, manual: Bool, sawLogSignal: Bool,
                                                     episodeActive: Bool, hasActiveClient: Bool,
                                                     mayGuess: Bool) -> IconEvidence {
        if manual || sawLogSignal || hasActiveClient { return .expected }
        if isLifecycleTrigger(trigger) { return trigger == .launch && mayGuess ? .loginGuess : .none }
        return episodeActive ? .expected : .none
    }

    /// At login Disbar flips once without knowing whether there's an icon.
    private var hasGuessedAtLogin = false

    /// The guess removed nothing. If macOS has recorded an app by now, there was an icon after all, unless
    /// a flip has dealt with one since: flipping again would show it. True if it asked for a flip.
    @discardableResult
    private func recheckAfterLoginGuess(delay: Duration = .seconds(10)) -> Task<Bool, Never> {
        Task { @MainActor [weak self, currentSession, lastFlipAttempt] in
            try? await Task.sleep(for: delay)
            while self?.isFlipping == true { try? await Task.sleep(for: .milliseconds(250)) }
            guard let self, self.currentSession == currentSession,
                  self.lastFlipAttempt == lastFlipAttempt else { return false }
            self.scheduleBlindFlip(.launch)
            return true
        }
    }

    /// MenuBarAgent log messages Disbar relies on. A macOS update can change their wording, so each
    /// counts as proven only on the macOS version where one of our flips has produced it.
    private enum LogProof: String {
        case unregister = "FallbackUnregisterProvenOS"
        case preferenceChange = "FallbackPreferenceChangeProvenOS"
        /// The icon's snapshot scenes, which MenuBarAgent registers when it draws the icon.
        case snapshot = "FallbackSnapshotProvenOS"

        var isProven: Bool {
            UserDefaults.standard.string(forKey: rawValue) == ProcessInfo.processInfo.operatingSystemVersionString
        }
        func note() {
            UserDefaults.standard.set(ProcessInfo.processInfo.operatingSystemVersionString, forKey: rawValue)
        }
    }

    /// Allowing an entry that's already allowed changes nothing, so there's no message to wait for.
    private nonisolated static func confirmTimeout(streamAttached: Bool, preferenceChangeProven: Bool,
                                                   alreadyAllowed: Bool) -> TimeInterval {
        streamAttached && preferenceChangeProven && !alreadyAllowed ? busyConfirmTimeout : blindConfirmTimeout
    }

    /// A flip removed the icon. If the log reported that icon while the flip ran, flipping again for it
    /// would only show it again. Other triggers stay: they can mean an icon that's still to come.
    private func dropRemovedLogSignal(disallowedAt: Date) {
        if lastLogSignal < disallowedAt { blindFlipTriggers.remove(.logSignal) }
    }

    /// What MenuBarAgent's log said about a flip.
    private struct LoggedFlip {
        var confirmed = false
        /// MenuBarAgent unregistered the icon's scenes after the entry was disallowed.
        var removed = false
        /// The log was attached throughout, so a missing line means it wasn't logged.
        var streamAttached = false
        /// The entry was allowed again, which registered snapshot scenes for an icon.
        var sawSnapshot = false
        var disallowedAt = Date.distantPast
    }

    /// Flips the entry, waiting for MenuBarAgent to log that it noticed and then that it dropped the
    /// icon. Nil if Disbar stopped meanwhile.
    private nonisolated func flipWatchingLog(session started: Int, domain: String, target: String,
                                             signals: WakeSignals?) -> LoggedFlip? {
        let cancelled: () -> Bool = { self.currentSession != started }
        var flip = LoggedFlip()
        let start = Date()
        let attachedAtStart = signals?.isStreamReady == true
        let timeout = Self.confirmTimeout(
            streamAttached: attachedAtStart, preferenceChangeProven: LogProof.preferenceChange.isProven,
            alreadyAllowed: ControlCenterAllowlist.isAllowed(domainPath: domain, targetBundleID: target) == true)
        // Without a log nothing signals this, so the flip waits out the short timeout.
        let preferenceChanged = signals?.arm() ?? DispatchSemaphore(value: 0)
        var unregistered: DispatchSemaphore?
        let flipped = flipEntry(session: started, domain: domain, target: target, confirm: {
            flip.confirmed = Self.waitForConfirmation(preferenceChanged, timeout: timeout,
                                                      isAttached: { signals?.isStreamReady == true },
                                                      cancelled: cancelled)
        }, beforeDisallow: {
            unregistered = signals?.armUnregister()
            flip.disallowedAt = Date()
        })
        if flip.confirmed { LogProof.preferenceChange.note() }
        guard flipped else { return nil }

        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline, !cancelled() {
            if let unregistered {
                flip.removed = unregistered.wait(timeout: .now() + 0.25) == .success
            } else {
                Thread.sleep(forTimeInterval: 0.25)
            }
            if flip.removed || signals?.unregistered(since: flip.disallowedAt) == true {
                flip.removed = true
                break
            }
        }
        guard !cancelled() else { return nil }
        flip.streamAttached = attachedAtStart && signals?.stayedAttached(since: start) == true
        flip.sawSnapshot = signals?.snapshotRegistered(since: start) == true
        return flip
    }

    /// The same live allowed -> disallowed flip as with Protection Override, but confirmed by
    /// MenuBarAgent's own log (it unregisters the icon's scenes) instead of by looking at the menu bar.
    private func removeIconViaLogFallback(manual: Bool, requiresSnapshot: Bool = false) {
        if !manual, interceptor.isArmed {
            // No icon, or it's about to be caught. A flip would only count as a failure, or show it.
            let trigger = blindFlipPending
            blindFlipPending = nil
            guard trigger == .logSignal else { return }
            Task { @MainActor [weak self, currentSession] in
                // Once it's caught, check whether it was drawn. A busy MenuBarAgent can take a while.
                for delay in [1.0, 5] {
                    try? await Task.sleep(for: .seconds(delay))
                    guard let self, self.currentSession == currentSession else { return }
                    guard self.interceptor.isArmed else {
                        self.scheduleBlindFlip(.logSignal)
                        return
                    }
                }
            }
            return
        }
        guard !isFlipping, !restartPending,
              Self.shouldTryFallbackFlip(manual: manual, pending: blindFlipPending,
                                         episodeActive: Self.episodeActive,
                                         absenceClockRunning: Self.isAbsenceClockRunning) else { return }
        if manual {
            consecutiveFlipFailures = 0
        } else if consecutiveFlipFailures >= 2,
                  Self.automaticRestartsRemaining == 0,
                  Date().timeIntervalSince(lastFlipAttempt) > flipCooldown {
            consecutiveFlipFailures = 0
            flipCooldownRounds += 1
        }
        guard manual || pacing.canFlip(at: uptime, pending: restartPending,
            remaining: Self.automaticRestartsRemaining, failures: consecutiveFlipFailures,
            limit: Self.flipsBeforeRestart) else { return }

        let trigger = blindFlipPending ?? .retry
        blindFlipPending = nil
        blindFlipWork?.cancel()
        blindFlipWork = nil
        isFlipping = true
        flipSettling = true
        flipSawLogSignal = false

        let domain = domainPath
        let target = targetBundleID
        let inLaunchWindow = Date() < launchWindowEnds
        let episodeActive = Self.episodeActive
        let appliedAt = lastPrefApply
        let signals = logWatcher?.signals
        let settle = trigger.settle(manual: manual)
        let startedSession = currentSession
        let previousAttempt = max(lastFlipAttempt, lastBlindFlipFinished)
        let mayGuess = !hasGuessedAtLogin && isAtLogin()

        Task { @MainActor [weak self, hasActiveClient] in
            // Settle, and give `log stream` a moment to attach so it can't miss what the flip causes.
            let began = ProcessInfo.processInfo.systemUptime
            while true {
                guard let self, self.currentSession == startedSession else {
                    self?.isFlipping = false
                    self?.flipSettling = false
                    return
                }
                let elapsed = ProcessInfo.processInfo.systemUptime - began
                if elapsed >= settle && (signals?.isStreamReady == true || elapsed >= 1.5) { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard let self else { return }
            self.flipSettling = false
            let sawLogSignal = trigger == .logSignal || self.flipSawLogSignal

            self.workQueue.async { [weak self, interceptor] in
                let cancelled: () -> Bool = { self?.currentSession != startedSession }
                let evidence = Self.fallbackEvidence(
                    trigger: trigger, manual: manual, sawLogSignal: sawLogSignal, episodeActive: episodeActive,
                    hasActiveClient: hasActiveClient(), mayGuess: mayGuess)
                var outcome = FallbackOutcome.noIcon
                var caught = false
                // It can get ready for the next icon while this settles. A flip would call that off.
                let isWaiting = !manual && interceptor.isArmed
                var disallowedAt = Date.distantPast

                if cancelled() {
                    outcome = .cancelled
                } else if requiresSnapshot && signals?.hasRecentSnapshot(after: previousAttempt) != true {
                    outcome = .cancelled
                } else if evidence == .none {
                    // Nothing is using a hidden Live Activity, so there's no icon to remove.
                    Self.log.debug("Fallback flip skipped: no icon expected")
                } else if isWaiting {
                    Self.log.debug("Fallback flip skipped: waiting for the next icon")
                } else if !manual, signals?.isStreamReady == true, LogProof.snapshot.isProven,
                          Date().timeIntervalSince(interceptor.caughtAt) < 15, signals?.isIconDrawn == false {
                    // The icon that asked for this flip was caught before it was drawn. A flip would draw it.
                    caught = true
                    outcome = .removed
                } else if trigger == .expected, Date().timeIntervalSince(appliedAt) < 10,
                          signals?.unregistered(since: appliedAt) == true {
                    // Writing the preference already made MenuBarAgent drop the icon.
                    outcome = .removed
                } else if let flip = self?.flipWatchingLog(session: startedSession, domain: domain, target: target,
                                                           signals: signals) {
                    disallowedAt = flip.disallowedAt
                    if flip.removed && flip.sawSnapshot { LogProof.snapshot.note() }
                    // A guess that removed nothing isn't a failure, unless an app was recorded meanwhile.
                    let iconExpected = evidence == .expected || flip.sawSnapshot || hasActiveClient()
                    outcome = Self.fallbackOutcome(
                        removed: flip.removed, streamAttached: flip.streamAttached,
                        iconExpected: iconExpected, unregisterProven: LogProof.unregister.isProven)
                } else {
                    outcome = .cancelled
                }

                switch outcome {
                case .removed:
                    if !caught { LogProof.unregister.note() }
                    Self.noteIconVisible(inLaunchWindow: inLaunchWindow)
                    _ = Self.noteIconAbsent() // starts the hidden clock; it counts once the icon stays away
                    Self.log.notice("\(caught ? "Caught icon was never drawn: no flip needed" : "Menu bar icon scenes unregistered after the live flip", privacy: .public)")
                case .failed:
                    Self.noteIconVisible(inLaunchWindow: inLaunchWindow)
                    Self.log.notice("Fallback flip saw no menu bar icon scene unregister within 3 s")
                case .unknown:
                    Self.interruptAbsence()
                    Self.log.notice("Fallback flip not confirmed (log stream not attached, or unregister not yet seen on this macOS)")
                case .noIcon:
                    Self.log.debug("Fallback flip saw no menu bar icon scene")
                case .cancelled:
                    break
                }

                Task { @MainActor [weak self, outcome, caught, isWaiting, disallowedAt] in
                    guard let self else { return }
                    self.isFlipping = false
                    // Only a real flip registers scenes of its own. After a catch, they'd mean the icon was drawn.
                    if !caught && !isWaiting { self.lastBlindFlipFinished = Date() }
                    guard self.currentSession == startedSession else { return }
                    switch outcome {
                    case .removed:
                        self.lastFlipAttempt = Date()
                        self.consecutiveFlipFailures = 0
                        self.flipCooldownRounds = 0
                        self.dropRemovedLogSignal(disallowedAt: disallowedAt)
                    case .failed:
                        if !manual { self.pacing.flipped(at: self.uptime) }
                        self.lastFlipAttempt = Date()
                        self.consecutiveFlipFailures += 1
                        // Recheck before escalating instead of waiting for the 15-second timer.
                        if !manual && inLaunchWindow && !self.restartPending &&
                            Self.automaticRestartsRemaining > 0 && self.uptime >= self.pacing.restartAfter {
                            Task { @MainActor [weak self] in
                                try? await Task.sleep(for: .seconds(1))
                                guard let self, self.currentSession == startedSession else { return }
                                self.ensureHidden()
                            }
                        }
                    case .unknown:
                        // Unconfirmed flips back off too, so a detached log stream or new log wording
                        // can't flash the icon on every 15 s check.
                        if !manual { self.pacing.flipped(at: self.uptime) }
                    case .noIcon, .cancelled:
                        break
                    }
                    if evidence == .loginGuess, !isWaiting {
                        self.hasGuessedAtLogin = true
                        if outcome == .noIcon || outcome == .unknown { self.recheckAfterLoginGuess() }
                    }
                    // Something new showed up while this flip ran.
                    if self.blindFlipPending != nil { self.removeIconIfVisible(manual: false) }
                }
            }
        }
    }

    /// Whether AXVisualSupportAgent certainly has no menu bar icon, hidden or not.
    private nonisolated static func isIconKnownAbsent() -> Bool {
        guard let app = NSRunningApplication.runningApplications(
            withBundleIdentifier: "com.apple.accessibility.AXVisualSupportAgent").first else { return true }
        guard AXIsProcessTrusted() else { return false }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.2)
        var extras: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, "AXExtrasMenuBar" as CFString, &extras) == .noValue
    }

    private enum IconState {
        case unavailable, hidden, visible(CGRect)

        var visible: Bool? {
            switch self {
            case .visible: return true
            case .hidden: return false
            case .unavailable: return nil
            }
        }
    }

    private nonisolated static func interruptAbsence() {
        budget.withLock { $0.hiddenSince = nil }
    }

    private nonisolated static let lastDiagnostic = OSAllocatedUnfairLock(initialState: ("", Date.distantPast))

    private nonisolated static func iconState(signals: WakeSignals? = nil) -> IconState {
        func report(_ stage: String, _ error: AXError = .success, _ frame: CGRect? = nil, _ pid: pid_t = 0) {
            guard signals != nil else { return }
            let now = Date()
            let drawn = signals?.hasRecentSnapshot(after: .distantPast) == true
            let detail = "AX icon: \(stage), error=\(error.rawValue), frame=\(frame?.debugDescription ?? "none"), pid=\(pid), snapshot=\(drawn)"
            let shouldLog = lastDiagnostic.withLock { last in
                guard last.0 != detail || now.timeIntervalSince(last.1) >= 30 else { return false }
                last = (detail, now)
                return true
            }
            if shouldLog { log.notice("\(detail, privacy: .public)") }
        }
        guard let app = NSRunningApplication.runningApplications(
            withBundleIdentifier: "com.apple.accessibility.AXVisualSupportAgent"
        ).first else {
            report("agent missing")
            return .unavailable
        }

        let axPID = app.processIdentifier
        let appEl = AXUIElementCreateApplication(axPID)
        AXUIElementSetMessagingTimeout(appEl, 0.2)

        var extrasRef: CFTypeRef?
        let extrasStatus = AXUIElementCopyAttributeValue(appEl, "AXExtrasMenuBar" as CFString, &extrasRef)
        // AX returns noValue for a normally absent item. A recent snapshot contradicts that answer.
        if extrasStatus == .noValue, let signals, !signals.hasOutstandingSnapshot {
            report("no extras", extrasStatus, nil, axPID)
            return .hidden
        }
        guard extrasStatus == .success,
              let extrasRef,
              CFGetTypeID(extrasRef) == AXUIElementGetTypeID() else {
            report("extras", extrasStatus, nil, axPID)
            return .unavailable
        }
        let extrasEl = extrasRef as! AXUIElement

        var childrenRef: CFTypeRef?
        let childrenStatus = AXUIElementCopyAttributeValue(extrasEl, kAXChildrenAttribute as CFString, &childrenRef)
        guard childrenStatus == .success,
              let children = childrenRef as? [AXUIElement] else {
            report("children", childrenStatus, nil, axPID)
            return .unavailable
        }

        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.2)

        if children.isEmpty { report("empty children", childrenStatus, nil, axPID) }
        var uncertain = false
        for child in children {
            let (frame, error) = axElementFrame(child)
            guard let rect = frame, rect.width > 4, rect.height > 4 else {
                report("frame", error, frame, axPID)
                uncertain = true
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
                let pidStatus = AXUIElementGetPid(hitEl, &hitPID)
                guard pidStatus == .success, hitPID > 0 else {
                    report("hit PID", pidStatus, rect)
                    uncertain = true
                    continue
                }
                report(hitPID == axPID ? "visible" : "different owner", err, rect, hitPID)
                if hitPID == axPID {
                    return .visible(rect)
                }
            } else {
                report("hit test", err, rect)
                uncertain = true
            }
        }
        // A hit on another process can be a covered icon or a stale frame. Don't
        // report success while the current stream still has a snapshot for it.
        return uncertain || signals?.hasOutstandingSnapshot == true ? .unavailable : .hidden
    }

    private nonisolated static func axElementFrame(_ element: AXUIElement) -> (CGRect?, AXError) {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        let position = AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef)
        guard position == .success else { return (nil, position) }
        let dimensions = AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef)
        guard dimensions == .success else { return (nil, dimensions) }
        guard let posRef, let sizeRef,
              CFGetTypeID(posRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID() else {
            return (nil, .failure)
        }
        var pos = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posRef as! AXValue, .cgPoint, &pos),
              AXValueGetValue(sizeRef as! AXValue, .cgSize, &size) else { return (nil, .failure) }
        return (CGRect(origin: pos, size: size), .success)
    }

    // MARK: - Observers

    private func installObservers() {
        removeObservers()
        let nc = NSWorkspace.shared.notificationCenter

        workspaceObservers.append(
            nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isRunning else { return }
                    self.expectIcon(schedulesFlip: false)
                    self.scheduleBlindFlip(.wake)
                    self.ensureHidden()
                    let startedSession = self.currentSession
                    try? await Task.sleep(for: .seconds(5))
                    guard self.currentSession == startedSession else { return }
                    self.ensureHidden()
                }
            }
        )

        workspaceObservers.append(
            nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let bid = app?.bundleIdentifier ?? ""
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    ProtectionOverrideManager.applyInBackground()
                    if bid == "com.apple.MenuBarAgent" || bid == self.targetBundleID {
                        self.scheduleBlindFlip(.agentRestart)
                        try? await Task.sleep(for: .seconds(1))
                        self.ensureHidden(forceRestart: false)
                    }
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

    #if DISBAR_TEST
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
    #endif
}

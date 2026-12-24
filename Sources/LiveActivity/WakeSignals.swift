import Foundation
import os

// Log delivery is advisory. If Accessibility is inconclusive, a fresh snapshot can
// trigger a recovery attempt, but it cannot confirm what is on screen.
final class WakeSignals: Sendable {
    private let registration = OSAllocatedUnfairLock(initialState: Date.distantPast)
    private let lastSnapshotRegistration = OSAllocatedUnfairLock(initialState: (date: Date.distantPast, pid: pid_t(0)))
    private let lastUnregister = OSAllocatedUnfairLock(initialState: Date.distantPast)
    private let pending = OSAllocatedUnfairLock<DispatchSemaphore?>(initialState: nil)
    private let unregisterWaiter = OSAllocatedUnfairLock<DispatchSemaphore?>(initialState: nil)
    private let icon = OSAllocatedUnfairLock(initialState: IconItem())
    private let streamReady = OSAllocatedUnfairLock(initialState: false)
    private let lastStreamStop = OSAllocatedUnfairLock(initialState: Date.distantPast)

    /// MenuBarAgent's item for the fallback icon. Its log doesn't say whose item it creates, but
    /// that's the icon's right after registering the icon's first scene. More scenes of the same icon follow.
    private struct IconItem {
        var scene: Substring?
        var isExpected = false
    }

    /// The icon's UUID, which its scenes share: "status-items:<UUID>" and "status-items:<UUID>-Variant[…]".
    private static func sceneID(in line: String) -> Substring? {
        guard let range = line.range(of: "com.apple.appkit.status-items:") else { return nil }
        return line[range.upperBound...].prefix(36)
    }

    /// Whether MenuBarAgent has drawn the icon and not dropped it since. It registers snapshot scenes for
    /// an icon it draws, and none for one that was disallowed in time.
    var isIconDrawn: Bool {
        lastSnapshotRegistration.withLock { $0.date } > lastUnregister.withLock { $0 }
    }

    /// Only use an outstanding snapshot from this stream. A reconnect could have missed its removal.
    var hasOutstandingSnapshot: Bool {
        let snapshot = lastSnapshotRegistration.withLock { $0.date }
        return snapshot > lastUnregister.withLock { $0 } && stayedAttached(since: snapshot)
    }

    /// An old snapshot may inform the status, but must never trigger a new write.
    func hasRecentSnapshot(after attempt: Date, now: Date = Date()) -> Bool {
        let snapshot = lastSnapshotRegistration.withLock { $0.date }
        return snapshot > attempt && snapshot > lastUnregister.withLock { $0 }
            && (0...30).contains(now.timeIntervalSince(snapshot)) && stayedAttached(since: snapshot)
    }

    /// A departing MenuBarAgent may never unregister its scenes. Handle this on
    /// the log thread so a delayed main-actor callback cannot clear a new snapshot.
    func agentConnected(_ pid: pid_t) {
        lastSnapshotRegistration.withLock {
            if $0.pid != pid { $0 = (.distantPast, pid) }
        }
    }

    /// The replacement can be observed before (or without) its connection log.
    /// A snapshot from the new process may already have arrived.
    func discardSnapshot(from oldPID: pid_t) {
        lastSnapshotRegistration.withLock {
            if $0.pid == oldPID { $0 = (.distantPast, 0) }
        }
    }

    /// True if the line says MenuBarAgent created the icon's item. That's when it reads whether the icon
    /// is allowed, and from then on it obeys a change.
    @discardableResult
    func observe(_ line: String) -> Bool {
        guard line.contains(" MenuBarAgent[") else { return false }
        let agent = line.contains("com.apple.accessibility.AXVisualSupportAgent")
            && line.contains("com.apple.appkit.status-items:")
        if agent, line.contains("Registered new scene:") {
            let now = Date()
            registration.withLock { $0 = now }
            let scene = Self.sceneID(in: line)
            icon.withLock { icon in
                guard icon.scene != scene else { return }
                icon.scene = scene
                icon.isExpected = true
            }
            if line.contains("Snapshot-") {
                let pid = LiveActivityLogWatcher.agentPID(in: line) ?? 0
                lastSnapshotRegistration.withLock { $0 = (now, pid) }
            }
        } else if agent, line.contains("Unregistering scene:") {
            lastUnregister.withLock { $0 = Date() }
            unregisterWaiter.withLock { waiter in
                waiter?.signal()
                waiter = nil
            }
        } else if line.contains("Creating status item ") {
            return icon.withLock { icon in
                guard icon.isExpected else { return false }
                icon.isExpected = false
                return true
            }
        } else if line.contains("Preferences: changed 'trackedApplications'") {
            pending.withLock { waiter in
                waiter?.signal()
                waiter = nil
            }
        }
        return false
    }

    func registered(since wake: Date) -> Bool {
        registration.withLock { $0 >= wake && Date().timeIntervalSince($0) < 3 }
    }

    /// Any status-item scene of the fallback icon registered (no freshness limit, unlike `registered`).
    func statusItemRegistered(since date: Date) -> Bool {
        registration.withLock { $0 >= date }
    }

    /// A Snapshot scene of the fallback icon registered, as happens when it is allowed again.
    func snapshotRegistered(since date: Date) -> Bool {
        lastSnapshotRegistration.withLock { $0.date >= date }
    }

    func unregistered(since date: Date) -> Bool {
        lastUnregister.withLock { $0 >= date }
    }

    func arm() -> DispatchSemaphore {
        let waiter = DispatchSemaphore(value: 0)
        pending.withLock { $0 = waiter }
        return waiter
    }

    /// Armed right before the allowlist change that should make MenuBarAgent drop the icon.
    func armUnregister() -> DispatchSemaphore {
        let waiter = DispatchSemaphore(value: 0)
        unregisterWaiter.withLock { $0 = waiter }
        return waiter
    }

    /// True once `log stream` has printed its header, so lines that follow won't be missed.
    var isStreamReady: Bool { streamReady.withLock { $0 } }
    func markStreamReady() { streamReady.withLock { $0 = true } }
    func markStreamStopped() {
        lastStreamStop.withLock { $0 = Date() }
        streamReady.withLock { $0 = false }
    }

    /// True if the stream has stopped at least once, so some lines may have been missed.
    var hasStopped: Bool { lastStreamStop.withLock { $0 > .distantPast } }

    /// True if the stream is attached and hasn't stopped since `date`, not even to restart, so nothing
    /// logged since then was missed.
    func stayedAttached(since date: Date) -> Bool {
        isStreamReady && lastStreamStop.withLock { $0 < date }
    }
}

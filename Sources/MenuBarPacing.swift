import Foundation

/// An allowlist write never moves the deadline for the next menu bar restart.
struct MenuBarPacing {
    private(set) var restartAfter: TimeInterval = 0
    private(set) var flipAfter: TimeInterval = 0
    private var restarts = 0
    private var flips = 0

    func canFlip(at now: TimeInterval, pending: Bool, remaining: Int, failures: Int, limit: Int) -> Bool {
        let waiting = remaining > 0 && (pending || now < restartAfter)
        return now >= flipAfter && (waiting || failures < limit)
    }

    mutating func restarted(at now: TimeInterval) {
        restarts += 1
        restartAfter = now + (restarts == 1 ? 30 : 90)
        flips = 0
        flipAfter = now + 10
    }

    // Only advance the first flip after a restart. Preserve backoff if a
    // regular retry already ran while the replacement was starting.
    mutating func replacementReady(at now: TimeInterval) -> Bool {
        guard restarts > 0, flips == 0, now < restartAfter else { return false }
        flipAfter = min(flipAfter, now)
        return true
    }

    mutating func flipped(at now: TimeInterval) {
        flipAfter = now + min(10 * pow(2, Double(flips)), 300)
        flips += 1
    }
}

/// Observe the command and its target independently. A slow command must not
/// occupy the serial queue used for preference writes and AX verification.
enum RestartMonitor {
    static func observe(command: Process, oldPID: pid_t, replacement: () -> pid_t?,
                        timeout: TimeInterval = 90) async -> Bool {
        let start = ProcessInfo.processInfo.systemUptime
        let exit = DispatchSource.makeProcessSource(identifier: oldPID, eventMask: .exit, queue: .global())
        exit.setEventHandler { LoginTrace.write("old agent exited pid=\(oldPID)") }
        exit.resume()
        defer { exit.cancel() }
        do {
            try command.run()
        } catch {
            LoginTrace.write("restart command launch failed: \(error)")
            return false
        }
        LoginTrace.write("restart command launched pid=\(command.processIdentifier) old=\(oldPID)")
        var status: Int32?
        var newPID: pid_t?
        while true {
            if status == nil && !command.isRunning {
                status = command.terminationStatus
                LoginTrace.write("restart command exited status=\(command.terminationStatus)")
            }
            if newPID == nil, let pid = replacement(), pid != oldPID {
                newPID = pid
                LoginTrace.write("replacement observed pid=\(pid)")
            }
            if let status, status != 0 || newPID != nil { return newPID != nil }
            if ProcessInfo.processInfo.systemUptime - start >= timeout {
                LoginTrace.write("restart timeout commandRunning=\(command.isRunning) replacement=\(newPID ?? -1)")
                if command.isRunning { command.terminate() }
                return newPID != nil
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }
}

import Foundation
import os

/// Streams the public unified log so Disbar reacts the moment macOS starts a Protection Override
/// Live Activity or re-shows its fallback menu bar icon, instead of waiting for a timer.
@MainActor
final class LiveActivityLogWatcher {
    private var process: Process?
    private let onConnection: @MainActor (pid_t) -> Void
    private let onEvent: @MainActor () -> Void
    private var shouldRun = false

    init(onConnection: @escaping @MainActor (pid_t) -> Void, onEvent: @escaping @MainActor () -> Void) {
        self.onConnection = onConnection
        self.onEvent = onEvent
    }

    // The PID in the message belongs to the client. Use the emitting process
    // from the compact log prefix to match the replacement MenuBarAgent.
    nonisolated static func connectedAgent(in line: String) -> pid_t? {
        guard line.contains("SceneWorkspace clientDidConnectWith:"),
              line.contains(#""com.apple.accessibility.AXVisualSupportAgent""#),
              let prefix = line.range(of: " MenuBarAgent["),
              let end = line[prefix.upperBound...].firstIndex(of: ":"),
              let pid = pid_t(line[prefix.upperBound..<end]), pid > 0 else { return nil }
        return pid
    }

    func start() {
        shouldRun = true
        guard process == nil else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        p.arguments = [
            "stream", "--style", "compact", "--level", "default", "--predicate",
            #"(process == "MenuBarAgent" AND category == "liveActivities" AND eventMessage CONTAINS "active") OR (process == "MenuBarAgent" AND category == "scenes" AND eventMessage CONTAINS "clientDidConnectWith" AND eventMessage CONTAINS "AXVisualSupportAgent") OR (process == "AXVisualSupportAgent" AND eventMessage CONTAINS "Showing the menu extra")"#
        ]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        let onConnection = onConnection
        let onEvent = onEvent
        // One buffer per process. The handler runs serially; the lock just makes that checkable.
        let buffer = OSAllocatedUnfairLock(initialState: Data())
        pipe.fileHandleForReading.readabilityHandler = { h in
            let data = h.availableData
            guard !data.isEmpty else {
                h.readabilityHandler = nil
                return
            }
            let lines = buffer.withLock { buffer in
                buffer.append(data)
                var lines: [String] = []
                while let nl = buffer.firstIndex(of: 0x0A) {
                    lines.append(String(decoding: buffer[..<nl], as: UTF8.self))
                    buffer.removeSubrange(...nl)
                }
                return lines
            }
            for line in lines {
                // Ignore the stream header (it echoes the predicate, including "Showing the menu
                // extra") and "dismissed" states.
                if line.hasPrefix("Filtering the log data") { continue }
                if let pid = Self.connectedAgent(in: line) {
                    Task { @MainActor in onConnection(pid) }
                } else if line.contains(": active") || line.contains("Showing the menu extra") {
                    Task { @MainActor in onEvent() }
                }
            }
        }
        p.terminationHandler = { [weak self] ended in
            Task { @MainActor [weak self] in
                pipe.fileHandleForReading.readabilityHandler = nil
                // A stop()/start() may already have replaced this process; leave the new one alone.
                // The strong reference is scoped to this closure so the backoff doesn't keep the watcher alive.
                let restart: Bool = {
                    guard let self, self.process === ended else { return false }
                    self.process = nil
                    return self.shouldRun
                }()
                guard restart else { return }
                try? await Task.sleep(for: .seconds(2))
                if let self, self.shouldRun { self.start() }
            }
        }
        do { try p.run(); process = p } catch { process = nil }
    }

    func stop() {
        shouldRun = false
        if let process, process.isRunning { process.terminate() }
        (process?.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        process = nil
    }

    isolated deinit { stop() }
}

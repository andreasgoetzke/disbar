import Foundation

/// Streams the public unified log so Disbar reacts the moment macOS starts a Protection Override
/// Live Activity or re-shows its fallback menu bar icon, instead of waiting for a timer.
final class LiveActivityLogWatcher {
    private var process: Process?
    private let onConnection: (pid_t) -> Void
    private let onEvent: () -> Void
    private var shouldRun = false

    init(onConnection: @escaping (pid_t) -> Void, onEvent: @escaping () -> Void) {
        self.onConnection = onConnection
        self.onEvent = onEvent
    }

    // The PID in the message belongs to the client. Use the emitting process
    // from the compact log prefix to match the replacement MenuBarAgent.
    static func connectedAgent(in line: String) -> pid_t? {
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
        // One buffer per process, touched only by its serial readability handler.
        var buffer = Data()
        pipe.fileHandleForReading.readabilityHandler = { h in
            let data = h.availableData
            guard !data.isEmpty else {
                h.readabilityHandler = nil
                return
            }
            buffer.append(data)
            while let nl = buffer.firstIndex(of: 0x0A) {
                let line = String(decoding: buffer[..<nl], as: UTF8.self)
                buffer.removeSubrange(...nl)
                // Ignore the stream header (it echoes the predicate, including "Showing the menu
                // extra") and "dismissed" states.
                if line.hasPrefix("Filtering the log data") { continue }
                if let pid = Self.connectedAgent(in: line) {
                    onConnection(pid)
                } else if line.contains(": active") || line.contains("Showing the menu extra") {
                    onEvent()
                }
            }
        }
        p.terminationHandler = { [weak self] ended in
            DispatchQueue.main.async {
                pipe.fileHandleForReading.readabilityHandler = nil
                // A stop()/start() may already have replaced this process; leave the new one alone.
                guard let self, self.process === ended else { return }
                self.process = nil
                if self.shouldRun {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                        if let self, self.shouldRun { self.start() }
                    }
                }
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

    deinit { stop() }
}

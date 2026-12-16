import Foundation
import notify
import os

/// Streams the public unified log so Disbar reacts the moment macOS starts a Protection Override
/// Live Activity or re-shows its fallback menu bar icon, instead of waiting for a timer.
final class LiveActivityLogWatcher {
    private var process: Process?
    private var buffer = Data()
    private let onConnection: (pid_t) -> Void
    private let onEvent: () -> Void
    private var shouldRun = false
    private var eventTapToken: Int32 = NOTIFY_TOKEN_INVALID
    private static let log = Logger(subsystem: "com.stuible.Disbar", category: "watcher")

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
        startEventTapNotification()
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
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard let self, !data.isEmpty else { return }
            self.buffer.append(data)
            while let nl = self.buffer.firstIndex(of: 0x0A) {
                let line = String(decoding: self.buffer[..<nl], as: UTF8.self)
                self.buffer.removeSubrange(...nl)
                // Ignore the stream header (it echoes the predicate, including "Showing the menu
                // extra") and "dismissed" states.
                if line.hasPrefix("Filtering the log data") { continue }
                if let pid = Self.connectedAgent(in: line) {
                    LoginTrace.write("scene connected agent=\(pid)")
                    self.onConnection(pid)
                } else if line.contains(": active") || line.contains("Showing the menu extra") {
                    Self.log.notice("log stream event: \(line.contains(": active") ? "live activity active" : "menu extra shown", privacy: .public)")
                    LoginTrace.write(line.contains(": active") ? "live activity active" : "menu extra shown")
                    self.onEvent()
                }
            }
        }
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.process = nil
                if self.shouldRun {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if self.shouldRun { self.start() } }
                }
            }
        }
        do { try p.run(); process = p } catch { process = nil }
    }

    /// Experimental second trigger: macOS posts this Darwin notification whenever an app installs a
    /// CGEvent tap, which is what starts a Protection Override Live Activity. Cheaper than the log
    /// stream; kept alongside it while we confirm it fires for every app. Credit: NoLive
    /// (https://github.com/syscl/NoLive).
    private func startEventTapNotification() {
        guard eventTapToken == NOTIFY_TOKEN_INVALID else { return }
        let status = notify_register_dispatch("com.apple.coregraphics.eventTapAdded", &eventTapToken, .main) { [weak self] _ in
            Self.log.notice("eventTapAdded notification received")
            LoginTrace.write("eventTapAdded")
            self?.onEvent()
        }
        if status != NOTIFY_STATUS_OK {
            eventTapToken = NOTIFY_TOKEN_INVALID
            Self.log.error("Couldn't register for eventTapAdded (status \(status))")
        }
    }

    func stop() {
        if eventTapToken != NOTIFY_TOKEN_INVALID {
            notify_cancel(eventTapToken)
            eventTapToken = NOTIFY_TOKEN_INVALID
        }
        shouldRun = false
        process?.terminate()
        process = nil
    }
}

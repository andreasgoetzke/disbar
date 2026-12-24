import Foundation
import os

/// Streams the public unified log so Disbar reacts the moment macOS starts a Protection Override
/// Live Activity or re-shows its fallback menu bar icon, instead of waiting for a timer.
@MainActor
final class LiveActivityLogWatcher {
    nonisolated let signals = WakeSignals()
    private let interceptor: IconInterceptor
    private var process: Process?
    private var reader: DispatchSourceRead?
    /// `readabilityHandler` runs at default priority, which can wait half a second right after an unlock.
    private let readQueue = DispatchQueue(label: "com.stuible.Disbar.LogReader", qos: .userInteractive)
    /// Called on the log thread each time the stream attaches.
    private let onReady: @Sendable () -> Void
    /// Called when the stream attaches again after it stopped. What was logged in between is lost.
    private let onReattached: @MainActor () -> Void
    private let onConnection: @MainActor (pid_t) -> Void
    private let onEvent: @MainActor (LogEvent) -> Void
    private var shouldRun = false

    init(interceptor: IconInterceptor, onReady: @escaping @Sendable () -> Void = {},
         onReattached: @escaping @MainActor () -> Void = {},
         onConnection: @escaping @MainActor (pid_t) -> Void, onEvent: @escaping @MainActor (LogEvent) -> Void) {
        self.interceptor = interceptor
        self.onReady = onReady
        self.onReattached = onReattached
        self.onConnection = onConnection
        self.onEvent = onEvent
    }

    // The PID in the message belongs to the client. Use the emitting process
    // from the compact log prefix to match the replacement MenuBarAgent.
    nonisolated static func connectedAgent(in line: String) -> pid_t? {
        guard line.contains("SceneWorkspace clientDidConnectWith:"),
              line.contains(#""com.apple.accessibility.AXVisualSupportAgent""#) else { return nil }
        return agentPID(in: line)
    }

    nonisolated static func agentPID(in line: String) -> pid_t? {
        guard let prefix = line.range(of: " MenuBarAgent["),
              let end = line[prefix.upperBound...].firstIndex(of: ":"),
              let pid = pid_t(line[prefix.upperBound..<end]), pid > 0 else { return nil }
        return pid
    }

    /// The status item of the fallback icon is the only `AXVisualSupportAgent` scene that counts:
    /// its Live Activity scenes (`liveactivity-…`) come and go whenever Disbar hides one.
    nonisolated static func classify(line: String) -> LogEvent? {
        if line.hasPrefix("Filtering the log data") { return nil }
        if line.contains(" MenuBarAgent["),
           line.contains("com.apple.accessibility.AXVisualSupportAgent"),
           line.contains("com.apple.appkit.status-items:") {
            if line.contains("Registered new scene:") {
                return .statusItemRegistered(isSnapshot: line.contains("Snapshot-"))
            }
            if line.contains("Unregistering scene:") { return .statusItemUnregistered }
        }
        if line.contains(" MenuBarAgent["), line.contains("Preferences: changed 'trackedApplications'") {
            return .trackedPreferencesChanged
        }
        if line.contains(" AXVisualSupportAgent["), line.contains("Showing the menu extra") {
            return .menuExtraShown
        }
        if line.contains(" AXVisualSupportAgent["), line.contains("Removed the menu extra") {
            return .menuExtraRemoved
        }
        if line.contains(": active") { return .liveActivityActive }
        return nil
    }

    func start() {
        shouldRun = true
        guard process == nil else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        p.arguments = [
            "stream", "--style", "compact", "--level", "default", "--predicate",
            #"(process == "MenuBarAgent" AND ((category == "SystemItemMenuBarPreferences" AND eventMessage CONTAINS "trackedApplications") OR (category == "ProcessWorkspace" AND eventMessage CONTAINS "AXVisualSupportAgent" AND eventMessage CONTAINS "com.apple.appkit.status-items:" AND (eventMessage CONTAINS "Registered new scene" OR eventMessage CONTAINS "Unregistering scene")))) OR (process == "MenuBarAgent" AND category == "liveActivities" AND eventMessage CONTAINS "active") OR (process == "MenuBarAgent" AND category == "scenes" AND eventMessage CONTAINS "clientDidConnectWith" AND eventMessage CONTAINS "AXVisualSupportAgent") OR (process == "MenuBarAgent" AND category == "statusItems" AND eventMessage CONTAINS "Creating status item") OR (process == "AXVisualSupportAgent" AND (eventMessage CONTAINS "Showing the menu extra" OR eventMessage CONTAINS "Removed the menu extra"))"#
        ]
        // A new icon has to be caught within a quarter of a second, while the Mac is busy waking.
        p.qualityOfService = .userInteractive
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        let signals = signals
        let interceptor = interceptor
        let onReady = onReady
        let onReattached = onReattached
        let onConnection = onConnection
        let onEvent = onEvent
        // One buffer per process. The handler runs serially; the lock just makes that checkable.
        let buffer = OSAllocatedUnfairLock(initialState: Data())
        let output = pipe.fileHandleForReading
        let reader = DispatchSource.makeReadSource(fileDescriptor: output.fileDescriptor, queue: readQueue)
        reader.setEventHandler { @Sendable [weak reader] in
            let data = output.availableData
            guard !data.isEmpty else {
                reader?.cancel()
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
                // The stream header echoes the predicate, including "Showing the menu extra", so it
                // never counts as an event. It does tell us the stream is attached.
                if line.hasPrefix("Filtering the log data") {
                    signals.markStreamReady()
                    onReady()
                    if signals.hasStopped { Task { @MainActor in onReattached() } }
                    continue
                }
                // Straight from this thread: main may be busy for longer than the icon takes to draw.
                if signals.observe(line) { interceptor.iconCreated() }
                if let pid = Self.connectedAgent(in: line) {
                    signals.agentConnected(pid)
                    Task { @MainActor in onConnection(pid) }
                } else if let event = Self.classify(line: line) {
                    // In the order they were logged. Main can get to one after a later one.
                    if case .menuExtraShown = event { interceptor.iconShown() }
                    if case .statusItemRegistered = event { interceptor.iconRegistered() }
                    switch event {
                    case .menuExtraRemoved:
                        interceptor.iconRemoved()
                    case .trackedPreferencesChanged:
                        interceptor.allowlistChanged()
                    case .statusItemUnregistered:
                        break // `signals` already handled these on this thread.
                    default:
                        Task { @MainActor in onEvent(event) }
                    }
                }
            }
        }
        p.terminationHandler = { [weak self] ended in
            signals.markStreamStopped()
            interceptor.disarm()
            Task { @MainActor [weak self] in
                reader.cancel()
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
        // Closes the pipe only once nothing reads it anymore.
        reader.setCancelHandler { @Sendable in try? output.close() }
        reader.activate()
        do {
            try p.run()
            process = p
            self.reader = reader
        } catch {
            reader.cancel()
            process = nil
        }
    }

    func stop() {
        shouldRun = false
        signals.markStreamStopped()
        if let process, process.isRunning { process.terminate() }
        reader?.cancel()
        reader = nil
        process = nil
    }

    isolated deinit { stop() }
}

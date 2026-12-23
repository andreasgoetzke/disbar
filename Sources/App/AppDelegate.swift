import AppKit
import os

/// Disbar's life outside its window: launching (invisibly at login), reopening and quitting.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let log = Logger(subsystem: "com.stuible.Disbar", category: "launch")
    let window = WindowModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let backgroundFlag = CommandLine.arguments.contains("--background")
        let loginItem = LoginItemManager.wasLaunchedAtLogin
        let background = backgroundFlag || loginItem
        if background && Self.hasEarlierInstance {
            // Exit before registering observers or touching the running instance's settings.
            exit(0)
        }
        let forceReapply = CommandLine.arguments.contains("--reapply")

        if AppMover.moveToApplicationsIfNeeded() { return }
        installTerminationSignalHandler()
        LoginItemManager.migrateLegacyLaunchAgent()
        _ = UpdaterManager.shared
        FileAccess.restoreBookmarks()

        MenuBarHidingManager.shared.migrateIndicatorSettings()
        MenuBarHidingManager.shared.startIfActive(forceReapply: forceReapply)

        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification,
                                                          object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AccessRelauncher.disarm() }
        }

        log.notice("Launch: login item=\(loginItem), --background=\(backgroundFlag)")
        if !background { window.open() }
    }

    // Concurrent background launches must agree on which process stays alive.
    private static var hasEarlierInstance: Bool {
        let current = NSRunningApplication.current
        guard let id = current.bundleIdentifier else { return false }
        return NSRunningApplication.runningApplications(withBundleIdentifier: id).contains { app in
            guard !app.isTerminated, app.processIdentifier != current.processIdentifier else { return false }
            if let start = app.launchDate, let ours = current.launchDate, start != ours {
                return start < ours
            }
            return app.processIdentifier < current.processIdentifier
        }
    }

    private var terminationSource: DispatchSourceSignal?

    /// `kill`/launchd send SIGTERM, which skips applicationWillTerminate and would orphan the
    /// `log stream` child. Stop watchers first, then exit.
    private func installTerminationSignalHandler() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            MenuBarHidingManager.shared.handleApplicationWillTerminate()
            exit(0)
        }
        source.resume()
        terminationSource = source
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        log.notice("Reopen requested: visible windows=\(flag)")
        window.open()
        return false
    }

    /// `WindowModel.didClose()` decides, since Disbar usually keeps running without its window.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        AccessRelauncher.handleTermination()
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        MenuBarHidingManager.shared.handleApplicationWillTerminate()
    }
}

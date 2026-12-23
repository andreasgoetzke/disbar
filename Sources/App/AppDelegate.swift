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
        let forceReapply = CommandLine.arguments.contains("--reapply")

        if AppMover.moveToApplicationsIfNeeded() { return }
        if background && !claimBackgroundInstance() { exit(0) }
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

    // Serialize background starts. The running-app list alone can miss a
    // simultaneous launch that hasn't finished registering with macOS yet.
    private func claimBackgroundInstance() -> Bool {
        guard let id = Bundle.main.bundleIdentifier else { return true }
        let url = URL.applicationSupportDirectory.appendingPathComponent("\(id).lock")
        let flags = O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW
        let descriptor = open(url.path, flags, S_IRUSR | S_IWUSR)
        // Keep the descriptor open until process exit. Child processes must not inherit it.
        if descriptor < 0 {
            let error = errno
            if error == EWOULDBLOCK { return false }
            log.error("Could not lock the app instance (errno \(error))")
        }

        // An ordinary foreground launch, including AppMover's replacement,
        // doesn't own the background lock. Leave its window and workers alone.
        return !NSRunningApplication.runningApplications(withBundleIdentifier: id).contains {
            $0 != .current && $0.isFinishedLaunching && !$0.isTerminated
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

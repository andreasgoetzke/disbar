import AppKit
import ApplicationServices
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let isBackgroundLaunch = CommandLine.arguments.contains("--background") || LoginItemManager.wasLaunchedAtLogin
        let forceReapply = CommandLine.arguments.contains("--reapply")

        if AppMover.moveToApplicationsIfNeeded() { return }
        installTerminationSignalHandler()
        LoginItemManager.migrateLegacyLaunchAgent()
        _ = UpdaterManager.shared

        MenuBarHidingManager.shared.startIfEnabled(forceReapply: forceReapply)

        if !isBackgroundLaunch {
            showSettingsWindow()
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

    func applicationWillTerminate(_ notification: Notification) {
        MenuBarHidingManager.shared.handleApplicationWillTerminate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettingsWindow()
        return true
    }

    func showSettingsWindow() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
            NSApp.mainMenu = Self.makeMainMenu()
        }
        if let window = settingsWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let contentView = RootView()
        let hosting = NSHostingController(rootView: contentView)
        let window = NSWindow(contentViewController: hosting)
        window.title = "Disbar"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.settingsWindow = window

        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        if !MenuBarHidingManager.shared.isEnabled {
            NSApp.terminate(nil)
            return
        }
        // Back to invisible: no Dock icon, no menu bar.
        NSApp.setActivationPolicy(.accessory)
    }

    @objc func checkForUpdates(_ sender: Any?) { UpdaterManager.shared.checkForUpdates() }
    @objc func uninstall(_ sender: Any?) { Uninstaller.confirmAndUninstall() }
    @objc func showSettings(_ sender: Any?) {
        showSettingsWindow()
        NotificationCenter.default.post(name: .disbarShowSettings, object: nil)
    }

    @objc func openHelp(_ sender: Any?) { Self.open("https://github.com/stuible/disbar#readme") }
    @objc func openReleaseNotes(_ sender: Any?) { Self.open("https://github.com/stuible/disbar/releases/latest") }
    @objc func reportIssue(_ sender: Any?) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let body = "**Disbar:** \(version)\n**macOS:** \(os)\n\n**What happened?**\n\n**What did you expect?**\n"
        var c = URLComponents(string: "https://github.com/stuible/disbar/issues/new")!
        c.queryItems = [URLQueryItem(name: "body", value: body)]
        if let url = c.url { NSWorkspace.shared.open(url) }
    }
    private static func open(_ s: String) { if let u = URL(string: s) { NSWorkspace.shared.open(u) } }

    @objc func showPermissions(_ sender: Any?) {
        showSettingsWindow()
        NotificationCenter.default.post(name: .disbarShowPermissions, object: nil)
    }

    private static func makeMainMenu() -> NSMenu {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let app = NSMenu(title: "Disbar")
        appItem.submenu = app
        app.addItem(withTitle: "About Disbar", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(withTitle: "Check for Updates…", action: #selector(AppDelegate.checkForUpdates(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Settings…", action: #selector(AppDelegate.showSettings(_:)), keyEquivalent: ",")
        app.addItem(withTitle: "Permissions…", action: #selector(AppDelegate.showPermissions(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Uninstall Disbar…", action: #selector(AppDelegate.uninstall(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Disbar", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit Disbar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let window = NSMenu(title: "Window")
        windowItem.submenu = window
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        NSApp.windowsMenu = window

        let helpItem = NSMenuItem()
        main.addItem(helpItem)
        let help = NSMenu(title: "Help")
        helpItem.submenu = help
        help.addItem(withTitle: "Disbar Help", action: #selector(AppDelegate.openHelp(_:)), keyEquivalent: "?")
        help.addItem(withTitle: "Release Notes", action: #selector(AppDelegate.openReleaseNotes(_:)), keyEquivalent: "")
        help.addItem(.separator())
        help.addItem(withTitle: "Report an Issue…", action: #selector(AppDelegate.reportIssue(_:)), keyEquivalent: "")
        NSApp.helpMenu = help
        return main
    }
}

extension Notification.Name {
    static let disbarShowPermissions = Notification.Name("DisbarShowPermissions")
    static let disbarShowSettings = Notification.Name("DisbarShowSettings")
}

@main
struct DisbarMain {
    @MainActor static func main() {
        if CommandLine.arguments.dropFirst().first == "--restore" {
            Task { @MainActor in
                let ok = await Uninstaller.restore()
                // The app is being removed either way; don't leave a Login Item pointing at it.
                LoginItemManager.setEnabled(false)
                exit(ok ? 0 : 1)
            }
            dispatchMain()
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

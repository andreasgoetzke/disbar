import SwiftUI

/// Stands in for Disbar's own `DisbarMain` in the throwaway build that scripts/screenshots.sh makes.
/// It shows the real main window with a fixed state, captures it in Light and Dark, and quits.
/// It isn't part of the app: build.sh compiles only Sources/.
@main
enum ScreenshotMain {
    @MainActor static func main() {
        let arguments = CommandLine.arguments
        if let flag = arguments.firstIndex(of: "--locale-for"), flag + 1 < arguments.count {
            // The language's most likely region, so the clock looks right: zh-Hant gives zh-Hant_TW.
            let language = arguments[flag + 1]
            let maximal = Locale.Language(identifier: Locale.Language(identifier: language).maximalIdentifier)
            print([language, maximal.region?.identifier].compactMap { $0 }.joined(separator: "_"))
            return
        }
        ScreenshotApp.main()
    }
}

struct ScreenshotApp: App {
    @NSApplicationDelegateAdaptor private var delegate: ScreenshotDelegate
    @State private var model = AppModel()

    var body: some Scene {
        // The same window as DisbarApp, without its menus and background work.
        Window("Disbar", id: "main") {
            MainView(model: model)
                .windowFullScreenBehavior(.disabled)
        }
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)
    }
}

@MainActor
final class ScreenshotDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let environment = ProcessInfo.processInfo.environment
        guard let light = environment["SCREENSHOT_LIGHT"], let dark = environment["SCREENSHOT_DARK"] else {
            Self.fail("run scripts/screenshots.sh instead")
        }
        let previousApp = NSWorkspace.shared.frontmostApplication
        NSApp.setActivationPolicy(.regular)
        Task {
            await Self.capture(.aqua, to: light)
            await Self.capture(.darkAqua, to: dark)
            previousApp?.activate()
            exit(0)
        }
    }

    private static func capture(_ appearance: NSAppearance.Name, to path: String) async {
        NSApp.appearance = NSAppearance(named: appearance)
        // An inactive window has gray buttons and a gray switch, so wait until it's in front.
        for _ in 0..<40 {
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(100))
            if NSApp.isActive, window?.isKeyWindow == true { break }
        }
        window?.makeFirstResponder(nil)
        // Let the appearance change and the button colors finish animating.
        try? await Task.sleep(for: .seconds(1))
        guard let window, NSApp.isActive, window.isKeyWindow else { fail("the window didn't come to the front") }
        guard window.backingScaleFactor == 2 else { fail("the window has to be on a Retina display") }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-l\(window.windowNumber)", path]
        do { try process.run() } catch { fail("\(error)") }
        process.waitUntilExit()
        guard process.terminationStatus == 0, FileManager.default.fileExists(atPath: path) else {
            fail("screencapture couldn't capture the window")
        }
    }

    private static var window: NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.title == "Disbar" }
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("error: \(message)\n".utf8))
        exit(1)
    }
}

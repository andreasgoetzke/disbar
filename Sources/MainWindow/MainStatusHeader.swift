import SwiftUI

/// The main window's status header: what Disbar is doing, chosen from the model's state.
/// Titles say only whether Disbar is enabled or disabled; the message carries the details.
struct MainStatusHeader: View {
    let model: AppModel

    var body: StatusHeader {
        let warning = "exclamationmark.triangle.fill"
        if model.isUnsupported {
            let version = ProcessInfo.processInfo.operatingSystemVersion
            return StatusHeader(
                title: "macOS \(version.majorVersion).\(version.minorVersion) isn't supported yet",
                message: "Disbar can't hide the menu bar icon here. An update is on the way.",
                symbol: warning, color: .orange,
                action: .init(title: "Check for Updates…") { UpdaterManager.shared.checkForUpdates() })
        }
        if !ProtectionOverrideManager.isPrivateAPIAvailable {
            // Early macOS 27.3 betas don't have it (#33). The indicator picker is off for the same reason.
            return StatusHeader(title: "The Live Activity can't be hidden",
                                message: "Disbar doesn't support this version of macOS. Updating macOS or Disbar may fix this.",
                                symbol: warning, color: .orange,
                                action: .init(title: "Check for Updates…") { UpdaterManager.shared.checkForUpdates() })
        }
        let allowAccess = StatusHeader.Action(title: "Allow Access…", prominent: true) {
            model.allowAccess()
        }
        switch model.access {
        case .none:
            return StatusHeader(title: "Disbar needs attention",
                                message: "Disbar lost access to its settings files, so the icon may come back.",
                                symbol: warning, color: .orange, action: allowAccess)
        case .partial where !model.preferencesAccess && model.hidesLiveActivity:
            return StatusHeader(title: "The Live Activity can't be hidden",
                                message: "Allow access to the Live Activity settings so Disbar can save this.",
                                symbol: warning, color: .orange, action: allowAccess)
        case .partial where !model.controlCenterAccess && !model.showsMenuBarIcon:
            return StatusHeader(title: "The menu bar icon can't be hidden",
                                message: "Allow access to the menu bar settings so Disbar can change it.",
                                symbol: warning, color: .orange, action: allowAccess)
        case .partial:
            // The indicator picker needs both files, so it stays disabled until both are allowed.
            return StatusHeader(title: "Disbar needs access",
                                message: "Allow access to both settings files to change what you see.",
                                symbol: warning, color: .orange, action: allowAccess)
        default:
            break
        }
        if let error = model.menuBarError {
            // Hiding or restoring the icon failed: try the same change again.
            return StatusHeader(title: "Disbar needs attention", message: error, symbol: warning, color: .orange,
                                action: .init(title: "Try Again") {
                                    model.retryMenuBarAction()
                                })
        }
        if model.isApplyingChange {
            return StatusHeader(title: model.wantsAnyHiding ? "Disbar enabled" : "Disbar disabled",
                                message: "Applying your change…",
                                symbol: nil, color: .secondary, inProgress: true)
        }
        switch model.iconCheck {
        case .unverified:
            return StatusHeader(title: "Disbar enabled",
                                message: "Disbar can’t confirm whether the menu bar icon is hidden.",
                                symbol: "questionmark.circle", color: .secondary)
        case .hiding:
            return StatusHeader(title: "Disbar enabled",
                                message: model.protectionOverrideAllowed
                                    ? "Hiding the menu bar icon… macOS is showing it right now."
                                    : "Hiding the menu bar icon in the background…",
                                symbol: nil, color: .secondary, inProgress: true)
        case .failed where !model.protectionOverrideAllowed:
            // Disbar tried, but macOS never reported the icon going away, and there's no way to look.
            return StatusHeader(title: "Disbar needs attention",
                                message: "Disbar tried removing the menu bar icon, but macOS never reported it gone. Allow Protection Override so Disbar can check the menu bar directly.",
                                symbol: warning, color: .orange,
                                action: .init(title: "Allow Protection Override…") {
                                    SystemSettingsLinks.openProtectionOverride()
                                })
        case .failed:
            return StatusHeader(title: "Disbar needs attention",
                                message: "The menu bar icon is still showing. Disbar couldn't remove it and will keep trying every few minutes.",
                                symbol: warning, color: .orange,
                                action: .init(title: "Try Again") { model.retryMenuBarAction() })
        case .matches:
            break
        }
        if model.loginNeedsApproval {
            return StatusHeader(title: "Open at login needs approval",
                                message: "Allow Disbar in Login Items so it keeps working after a restart.",
                                symbol: warning, color: .orange,
                                action: .init(title: "Open Login Items…") { LoginItemManager.openLoginItemsSettings() })
        }
        guard model.wantsAnyHiding else {
            return StatusHeader(title: "Disbar disabled", message: "macOS shows the Live Activity for every app.",
                                symbol: "checkmark.circle.fill", color: .green)
        }
        if !model.protectionOverrideAllowed && !model.showsMenuBarIcon && model.untrustedInControl.isEmpty {
            // Without Protection Override Disbar can't read the menu bar, so it can't confirm the icon.
            // It still removes it, using what macOS writes to the log.
            let allow = StatusHeader.Action(title: "Allow Protection Override…") {
                SystemSettingsLinks.openProtectionOverride()
            }
            return StatusHeader(title: "Disbar enabled",
                                message: "Disbar hides the menu bar icon automatically, but can't confirm it's gone without Protection Override.",
                                symbol: "questionmark.circle.fill", color: .secondary, action: allow)
        }
        if let app = model.untrustedInControl.first {
            return StatusHeader(title: "Disbar enabled",
                                message: untrustedMessage(app.displayName, others: model.untrustedInControl.count - 1),
                                symbol: "info.circle.fill", color: .blue)
        }
        return StatusHeader(title: "Disbar enabled", message: onMessage, symbol: "checkmark.circle.fill", color: .green)
    }

    /// Whole sentences, so each language can order the words and form plurals its own way.
    private func untrustedMessage(_ name: String, others: Int) -> LocalizedStringResource {
        switch (model.indicator == .liveActivity, others) {
        case (true, 0): "\(name) isn't trusted, so the Live Activity is showing."
        case (true, _): "\(name) and \(others) more aren't trusted, so the Live Activity is showing."
        case (false, 0): "\(name) isn't trusted, so the menu bar icon is showing."
        case (false, _): "\(name) and \(others) more aren't trusted, so the menu bar icon is showing."
        }
    }

    private var onMessage: LocalizedStringResource {
        switch (model.indicator, model.audience) {
        case (.none, _): "Live Activities and the menu bar icon are hidden."
        case (.menuBarIcon, .allApps): "Live Activities are hidden. Apps show the menu bar icon instead."
        case (.menuBarIcon, .untrustedApps): "Trusted apps stay quiet. Other apps show the menu bar icon."
        case (.liveActivity, .untrustedApps): "Trusted apps stay quiet. Other apps show the Live Activity."
        case (.liveActivity, .allApps): "macOS shows the Live Activity for every app."
        }
    }
}

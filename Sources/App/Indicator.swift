import Foundation

/// What macOS shows while an app uses Protection Override, as chosen in the window's picture picker.
/// Stored as the underlying Live Activity mode and menu bar icon settings (see `AppModel.apply`).
enum Indicator: String, CaseIterable, Identifiable, Sendable {
    /// Both the Live Activity and its fallback menu bar icon are hidden.
    case none
    /// Live Activities are hidden, so macOS shows the menu bar icon instead.
    case menuBarIcon
    /// The Live Activity, as macOS shows it by default.
    case liveActivity

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .none: "None"
        case .menuBarIcon: "Menu Bar Icon"
        case .liveActivity: "Live Activity"
        }
    }
}

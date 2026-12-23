import Foundation

/// Which apps show the indicator: all of them, or only apps that aren't in the Trusted Apps list.
enum IndicatorAudience: String, CaseIterable, Identifiable, Sendable {
    case allApps
    case untrustedApps

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .allApps: "All Apps"
        case .untrustedApps: "Untrusted Apps"
        }
    }

    private static let key = "indicatorShowFor"

    /// The last choice, kept while the indicator is None (when "Show it for" is hidden).
    static var saved: IndicatorAudience {
        get { UserDefaults.standard.string(forKey: key).flatMap(Self.init) ?? .untrustedApps }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
}

import SwiftUI

/// A Form row's label: an optional icon, a title, and an optional secondary subtitle.
struct FormRowLabel<Icon: View>: View {
    private let title: Text
    private let subtitle: LocalizedStringResource?
    private let icon: Icon

    init(title: LocalizedStringResource, subtitle: LocalizedStringResource? = nil, @ViewBuilder icon: () -> Icon) {
        self.title = Text(title)
        self.subtitle = subtitle
        self.icon = icon()
    }

    /// For a title that's never translated, such as an app's name.
    init(verbatim title: String, subtitle: LocalizedStringResource? = nil, @ViewBuilder icon: () -> Icon) {
        self.title = Text(verbatim: title)
        self.subtitle = subtitle
        self.icon = icon()
    }

    var body: some View {
        HStack(spacing: 8) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                title
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

extension FormRowLabel where Icon == EmptyView {
    init(title: LocalizedStringResource, subtitle: LocalizedStringResource? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

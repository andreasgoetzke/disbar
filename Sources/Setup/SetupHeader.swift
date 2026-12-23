import SwiftUI

/// The centered title and subtitle at the top of each setup step.
struct SetupHeader: View {
    let title: LocalizedStringResource
    let subtitle: LocalizedStringResource
    var iconSize: CGFloat?

    var body: some View {
        VStack(spacing: 8) {
            if let iconSize {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: iconSize, height: iconSize)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.title.bold())
            Text(subtitle)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 10)
    }
}

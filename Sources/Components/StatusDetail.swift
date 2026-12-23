import SwiftUI

/// A status value shown on the trailing side of a row, like "✓ Allowed".
struct StatusDetail: View {
    let text: LocalizedStringResource
    let symbol: String
    let color: Color

    static func allowed(_ allowed: Bool, otherwise: LocalizedStringResource = "Off") -> StatusDetail {
        allowed
            ? StatusDetail(text: "Allowed", symbol: "checkmark.circle.fill", color: .green)
            : StatusDetail(text: otherwise, symbol: "exclamationmark.triangle.fill", color: .orange)
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(.secondary)
        }
    }
}

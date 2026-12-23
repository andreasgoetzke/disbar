import SwiftUI

/// One icon-only button in an `AddRemoveBar`.
struct AddRemoveBarButton: View {
    let title: LocalizedStringResource
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(title, systemImage: systemImage, action: action)
            .labelStyle(.iconOnly)
            .font(.system(size: 13, weight: .medium))
            .frame(width: 28, height: 24)
            .contentShape(.rect)
            .buttonStyle(.borderless)
    }
}

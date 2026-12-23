import AppKit
import SwiftUI

/// The top of the Disbar window: the app icon, whether Disbar is working, and at most one action,
/// placed under the text.
struct StatusHeader: View {
    struct Action {
        let title: LocalizedStringResource
        var prominent = false
        let perform: () -> Void
    }

    let title: LocalizedStringResource
    let message: LocalizedStringResource
    /// Nil when everything is as it should be, so the message stands alone.
    let symbol: String?
    let color: Color
    var action: Action?
    /// Shows a spinner instead of the symbol, while Disbar is working on something.
    var inProgress = false

    var body: some View {
        HStack(alignment: action == nil ? .center : .top, spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.title2.bold())
                Label {
                    Text(message)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    if inProgress {
                        // Sized and aligned by an invisible checkmark, so the text doesn't move
                        // when the spinner turns into a symbol or back.
                        Image(systemName: "checkmark.circle.fill")
                            .hidden()
                            .overlay {
                                ProgressView()
                                    .controlSize(.mini)
                            }
                    } else if let symbol {
                        Image(systemName: symbol)
                            .foregroundStyle(color)
                    }
                }
                .font(.subheadline)
                .labelStyle(StatusLineLabelStyle())
                if let action {
                    StatusHeaderButton(action: action)
                        .padding(.top, 7)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(4)
        .accessibilityElement(children: .contain)
    }
}

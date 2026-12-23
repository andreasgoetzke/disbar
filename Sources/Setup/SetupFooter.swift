import SwiftUI

/// "Step N of 3" (or a waiting message) on the left, Back and the primary button on the right.
struct SetupFooter: View {
    /// nil hides "Step N of 3", as when the Permissions… menu item shows one step on its own.
    let step: SetupView.Step?
    var waiting: LocalizedStringResource?
    var primary: LocalizedStringResource = "Continue"
    var primaryEnabled = true
    var onBack: (() -> Void)?
    let onPrimary: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if let waiting {
                ProgressView()
                    .controlSize(.small)
                Text(waiting)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if let step {
                Text("Step \(step.rawValue) of 3")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            if let onBack {
                Button("Back", action: onBack)
            }
            Button(primary, action: onPrimary)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!primaryEnabled)
        }
    }
}

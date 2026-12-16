import AppKit
import ApplicationServices
import SwiftUI

struct PermissionStepCard: View {
    let stepNumber: Int
    let title: String
    let badgeText: String
    let badgeColor: Color
    let isGranted: Bool
    let whyText: String
    let steps: [String]
    let buttonTitle: String
    let action: () -> Void

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: isGranted ? "checkmark.circle.fill" : "\(stepNumber).circle.fill")
                        .font(.title3)
                        .foregroundStyle(isGranted ? .green : .accentColor)

                    Text(title)
                        .font(.body.weight(.semibold))

                    Spacer()

                    Text(badgeText)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(badgeColor.opacity(0.15))
                        .foregroundStyle(badgeColor)
                        .clipShape(Capsule())
                }

                Text(whyText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !isGranted {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(steps.enumerated()), id: \.offset) { idx, step in
                            HStack(alignment: .top, spacing: 6) {
                                Text("\(idx + 1).")
                                    .font(.caption.monospacedDigit().weight(.medium))
                                    .foregroundStyle(.secondary)
                                Text(step)
                                    .font(.caption)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.vertical, 2)

                    HStack {
                        Spacer()
                        Button(buttonTitle, action: action)
                            .controlSize(.small)
                    }
                }
            }
            .padding(4)
        }
    }
}

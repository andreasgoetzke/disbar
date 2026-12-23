import SwiftUI

/// Short numbered instructions shown under a row, in the subheadline style of the Form.
struct NumberedSteps: View {
    let steps: [LocalizedStringResource]
    init(_ steps: [LocalizedStringResource]) { self.steps = steps }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: "\(index + 1).")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Text(step)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

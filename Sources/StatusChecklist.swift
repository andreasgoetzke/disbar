import AppKit
import ApplicationServices
import SwiftUI

struct StatusChecklist: View {
    struct Item {
        enum Level { case good, warn, bad }
        let level: Level
        let text: String
        let fixable: Bool
        init(_ level: Level, _ text: String, fixable: Bool = false) {
            self.level = level; self.text = text; self.fixable = fixable
        }
    }

    let liveActivities: Item
    let icon: Item
    let loginItem: Item
    let onFix: () -> Void

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                row(liveActivities)
                row(icon)
                row(loginItem)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }

    @ViewBuilder
    private func row(_ item: Item) -> some View {
        HStack(spacing: 6) {
            Image(systemName: item.level == .good ? "checkmark.circle.fill"
                  : item.level == .warn ? "exclamationmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(item.level == .good ? Color.green : item.level == .warn ? Color.orange : Color.red)
            Text(item.text).font(.caption)
            Spacer()
            if item.fixable {
                Button("Fix…", action: onFix).controlSize(.mini)
            }
        }
    }
}

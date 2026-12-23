import SwiftUI

/// Setup step 3: what appears while an app uses Protection Override. Applied when Done is clicked.
struct ChooseStep: View {
    @Bindable var model: AppModel
    let onBack: () -> Void
    let onDone: () -> Void

    @State private var indicator = Indicator.none
    @State private var audience = IndicatorAudience.untrustedApps
    @State private var openAtLogin = true

    var body: some View {
        VStack(spacing: 0) {
            SetupHeader(title: "Choose What You See", subtitle: "You can change this any time from the Disbar window.")
                .padding(.horizontal, 24)
            Form {
                Section {
                    IndicatorPicker(selection: indicator) { indicator = $0 }
                    if indicator != .none {
                        Picker(selection: $audience) {
                            ForEach(IndicatorAudience.allCases) { Text($0.title).tag($0) }
                        } label: {
                            FormRowLabel(title: "Show it for", subtitle: audienceSubtitle)
                        }
                        .pickerStyle(.menu)
                    }
                } header: {
                    Text("Protection Override Indicator")
                } footer: {
                    Text(footer)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Section {
                    Toggle(isOn: $openAtLogin) {
                        FormRowLabel(title: "Open at login", subtitle: "Keeps your choice in place after you restart.") {
                            IconTile("power", color: .gray)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)
            SetupFooter(step: .choose, primary: "Done", onBack: onBack) {
                model.setOpenAtLogin(openAtLogin)
                // Saved before onboarding completes (which starts background work), so nothing runs
                // with the defaults first.
                model.apply(indicator, audience)
                MenuBarHidingManager.shared.hasCompletedOnboarding = true
                onDone()
            }
            .padding(.horizontal, 24)
        }
        .padding(.top, 8)
        .padding(.bottom, 20)
    }

    private var audienceSubtitle: LocalizedStringResource? {
        audience == .untrustedApps ? "Apps you trust stay quiet." : nil
    }

    private var footer: LocalizedStringResource {
        switch (indicator, audience) {
        case (.none, _):
            "Nothing appears when an app uses Protection Override. Recommended."
        case (_, .untrustedApps):
            "Apps show up in the Disbar window once they use Protection Override. Turn them on there to trust them."
        case (.menuBarIcon, .allApps):
            "Live Activities stay hidden, and the menu bar icon appears for every app."
        case (.liveActivity, .allApps):
            "Disbar leaves the Live Activity as macOS shows it."
        }
    }
}

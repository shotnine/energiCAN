import SwiftUI

/// The quick way to make the app's battery % match the bike's dash: step the number to what the dash shows.
/// Opened by tapping the battery bar, or from Settings → Battery.
struct MatchDashView: View {
    @EnvironmentObject var signals: SignalStore
    @AppStorage(SignalStore.socOffsetKey) private var offset = 0
    @AppStorage(SignalStore.socReserveKey) private var reserve = 0

    static func label(_ v: Int) -> String { v == 0 ? "None" : v > 0 ? "+\(v) %" : "\(v) %" }

    var body: some View {
        let raw = signals.rawValue(for: .soc).map { Int($0.rounded()) }
        let shown = raw.map { Int(SignalStore.adjustedSOC(Double($0))) }
        Form {
            Section {
                VStack(spacing: 14) {
                    Text("What does your dash show?").font(.headline)
                    if let shown {
                        HStack(spacing: 24) {
                            step("minus", "Lower", by: -1, enabled: offset > -10 && shown > 0)
                            Text("\(shown) %")
                                .font(.system(size: 52, weight: .heavy, design: .rounded).monospacedDigit())
                                .lineLimit(1).minimumScaleFactor(0.6)
                                .frame(maxWidth: .infinity)
                            step("plus", "Higher", by: 1, enabled: offset < 10 && shown < 100)
                        }
                        Text("Press − or + until it matches. It's saved as you go.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    } else {
                        Text("Connect to the bike first, so there's a battery % to match.")
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            Section {
                if let raw { LabeledContent("Battery sends", value: "\(raw) %") }
                LabeledContent("Correction", value: Self.label(offset))
                if reserve > 0 { LabeledContent("Hidden reserve (experimental)", value: "\(reserve) %") }
                if offset != 0 { Button("Remove correction") { offset = 0 } }
                if abs(offset) == 10 {
                    Text("10 % is the most the app can correct.").font(.footnote).foregroundStyle(.orange)
                }
            } footer: {
                Text("The battery and the dash can differ by a few percent. The correction is used everywhere in the app. ABRP gets the battery's own number unless you change that in ABRP settings.")
            }

            Section {
                NavigationLink("Compare at several charge levels") { BatteryCheckView() }
            } footer: {
                Text("If it matches now but is off again at another charge level, save a few readings here.")
            }
        }
        .navigationTitle("Match your dash")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ icon: String, _ name: String, by delta: Int, enabled: Bool) -> some View {
        Button { offset = min(max(offset + delta, -10), 10) } label: {
            Image(systemName: icon).font(.title2.weight(.bold)).frame(width: 60, height: 60)
                .background(Color.primary.opacity(0.1), in: Circle())
        }
        .buttonStyle(.borderless)   // keeps each button's own tap area inside the form row
        .disabled(!enabled)
        .accessibilityLabel(name)
    }
}

/// The match screen as a sheet, for the battery bar.
struct MatchDashSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            MatchDashView()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

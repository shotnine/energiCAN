import SwiftUI

/// One side-by-side reading: what the battery (BMS) sent and what the bike's dash showed.
struct SOCCheck: Codable, Identifiable, Equatable {
    var id = UUID()
    var date: Date
    var bms: Int
    var dash: Int
    var gap: Int { dash - bms }
}

enum SOCCheckLog {
    static let key = "soc.checks"

    static func load() -> [SOCCheck] {
        guard let d = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([SOCCheck].self, from: d)) ?? []
    }

    static func save(_ list: [SOCCheck]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: key)
    }
}

/// Settings → Battery %: compare the app's state of charge with the dash and set the offset.
struct BatteryCheckView: View {
    @EnvironmentObject var signals: SignalStore
    @AppStorage(SignalStore.socOffsetKey) private var offset = 0
    @State private var dash = 50
    @State private var dashTouched = false
    @State private var checks = SOCCheckLog.load()

    private var raw: Int? { signals.rawValue(for: .soc).map { Int($0.rounded()) } }

    private var stale: Bool {
        guard let def = signals.definition(for: .soc), let r = signals.readings[def.id] else { return true }
        return Date().timeIntervalSince1970 - r.time > 20
    }

    private var averageGap: Int? {
        guard !checks.isEmpty else { return nil }
        return Int((Double(checks.map(\.gap).reduce(0, +)) / Double(checks.count)).rounded())
    }

    /// The gap moves with charge level (more than 1 % apart over a 30 %+ spread of readings).
    private var gapVaries: Bool {
        guard checks.count >= 3 else { return false }
        let socs = checks.map(\.bms), gaps = checks.map(\.gap)
        return (socs.max()! - socs.min()!) >= 30 && (gaps.max()! - gaps.min()!) >= 2
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("From the battery (BMS)", value: raw.map { "\($0) %" } ?? "–")
                LabeledContent("App shows", value: raw.map { "\(Int(SignalStore.adjustedSOC(Double($0)))) %" } ?? "–")
                if raw == nil {
                    Text("No state of charge yet. Connect the dongle and go live (or start a demo), then come back.")
                        .font(.footnote).foregroundStyle(.orange)
                } else if stale {
                    Text("The reading is more than 20 s old.").font(.footnote).foregroundStyle(.orange)
                }
            } header: {
                Text("Now")
            } footer: {
                Text("The battery sends whole percents in frame 0x200. The app adds the correction below to every state of charge it shows and uses: battery bar, Live Activity, alerts, charge estimates and ride stats. ABRP gets it only if Send corrected battery % is on in ABRP settings.")
            }

            Section {
                Stepper("Dash shows \(dash) %", value: Binding(get: { dash }, set: { dash = $0; dashTouched = true }), in: 0...100)
                if let raw {
                    LabeledContent("Gap (dash − battery)", value: signed(dash - raw))
                }
                Button {
                    guard let raw else { return }
                    checks.insert(SOCCheck(date: Date(), bms: raw, dash: dash), at: 0)
                    SOCCheckLog.save(checks)
                } label: {
                    Label("Save this reading", systemImage: "square.and.arrow.down")
                }
                .disabled(raw == nil)
                if let raw, dash - raw != offset {
                    Button("Set correction to \(signed(dash - raw))") { offset = dash - raw }
                }
            } header: {
                Text("Compare with the dash")
            } footer: {
                Text("With the bike on, set the number to what the dash shows. Wait for the dash and the app to settle (a few seconds after riding or plugging in). Save readings at a few charge levels, e.g. 90, 50 and 20 %, to see if the gap stays the same.")
            }

            Section {
                Stepper("Correction: \(signed(offset))", value: $offset, in: -10...10)
            } footer: {
                Text("Negative lowers the app's percentage. 0 shows exactly what the battery sends.")
            }

            if !checks.isEmpty {
                Section {
                    ForEach(checks) { c in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Battery \(c.bms) % · Dash \(c.dash) %").font(.subheadline.monospacedDigit())
                                Text(c.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(signed(c.gap)).font(.headline.monospacedDigit())
                                .foregroundStyle(c.gap == 0 ? Color.secondary : Color.orange)
                        }
                    }
                    .onDelete { checks.remove(atOffsets: $0); SOCCheckLog.save(checks) }
                    if let avg = averageGap {
                        let gaps = checks.map(\.gap)
                        LabeledContent("Gap", value: gaps.min() == gaps.max() ? signed(avg) : "\(signed(gaps.min()!)) to \(signed(gaps.max()!)), avg \(signed(avg))")
                        if avg != offset {
                            Button("Use average gap as correction (\(signed(avg)))") { offset = avg }
                        }
                    }
                    if gapVaries {
                        Text("The gap changes with charge level, so the dash is probably rescaling rather than subtracting a fixed amount. A single correction will match it only around one level.")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    Button("Clear readings", role: .destructive) { checks = []; SOCCheckLog.save(checks) }
                } header: {
                    Text("Saved readings")
                } footer: {
                    Text("Swipe left to delete one.")
                }
            }
        }
        .navigationTitle("Compare readings")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // Start the dash number at what the app shows now.
            if !dashTouched, let raw { dash = Int(SignalStore.adjustedSOC(Double(raw))) }
        }
    }

    private func signed(_ v: Int) -> String { v > 0 ? "+\(v) %" : "\(v) %" }
}

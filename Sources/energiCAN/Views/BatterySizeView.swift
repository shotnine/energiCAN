import SwiftUI

/// The packs Energica has sold, by the maximum (gross) figure on the spec sheet.
struct BatteryPack: Identifiable {
    let name: String
    let kWh: Double
    var id: Double { kWh }

    static let key = "planner.capacity"
    static let defaultKWh = 21.5
    static var capacityKWh: Double { UserDefaults.standard.object(forKey: key) as? Double ?? defaultKWh }

    static let all = [
        BatteryPack(name: "Experia", kWh: 22.5),
        BatteryPack(name: "Ego+, EsseEsse9+, Ribelle and RS", kWh: 21.5),
        BatteryPack(name: "Ego, EsseEsse9 (small pack)", kWh: 13.4),
    ]

    /// The charging figures were measured on the 21.5 kWh pack; other packs scale with size.
    var chargeKWh: Double { (ChargePlanner.defaultChargeKWh * kWh / Self.defaultKWh * 10).rounded() / 10 }
    var bikeEtaWh: Double { (ChargeController.defaultBikeEtaWh * kWh / Self.defaultKWh).rounded() }
}

/// Settings → Battery size: the pack's capacity, picked by bike or set by hand.
struct BatterySizeView: View {
    @EnvironmentObject var signals: SignalStore
    @AppStorage(BatteryPack.key) private var capacity = BatteryPack.defaultKWh
    @AppStorage(ChargePlanner.chargeEnergyKey) private var chargeKWh = ChargePlanner.defaultChargeKWh
    @AppStorage(ChargeController.bikeEtaWhKey) private var bikeEtaWh = ChargeController.defaultBikeEtaWh

    private var bikeEstimate: Double? {
        guard let e = signals.value(for: .residualEnergy), e > 0,
              let soc = signals.rawValue(for: .soc), soc >= 10 else { return nil }
        return (e / (soc / 100) * 10).rounded() / 10
    }

    private func tenths(_ v: Binding<Double>) -> Binding<Double> {
        Binding(get: { v.wrappedValue }, set: { v.wrappedValue = ($0 * 10).rounded() / 10 })
    }

    var body: some View {
        Form {
            Section {
                ForEach(BatteryPack.all) { pack in
                    Button {
                        capacity = pack.kWh
                        chargeKWh = pack.chargeKWh
                        bikeEtaWh = pack.bikeEtaWh
                    } label: {
                        HStack {
                            Text(pack.name).foregroundStyle(Color.primary)
                            Spacer()
                            Text(String(format: "%.1f kWh", pack.kWh)).foregroundStyle(.secondary)
                            Image(systemName: "checkmark").opacity(abs(pack.kWh - capacity) < 0.05 ? 1 : 0)
                        }
                    }
                }
            } header: {
                Text("Your bike")
            } footer: {
                Text("Picking a bike sets the capacity and the charging figures below, replacing any you changed or matched to the dash. The charging figures were measured on the 21.5 kWh pack and are scaled for the others.")
            }

            Section {
                Stepper(value: tenths($capacity), in: 5...40, step: 0.1) {
                    LabeledContent("Battery capacity", value: String(format: "%.1f kWh", capacity))
                }
                Stepper(value: tenths($chargeKWh), in: 5...40, step: 0.1) {
                    LabeledContent("Charge energy (0–100 %)", value: String(format: "%.1f kWh", chargeKWh))
                }
                LabeledContent("Bike's charge estimate", value: String(format: "%.0f Wh per %%", bikeEtaWh))
                if let est = bikeEstimate {
                    LabeledContent("Full pack from the bike's energy left", value: String(format: "%.1f kWh", est))
                }
            } header: {
                Text("Set by hand")
            } footer: {
                Text("Capacity is sent to ABRP, and gives the energy left and range when the bike doesn't send its own energy figure. Charge energy sets the charge times. The bike's figure is usable energy, so it normally reads below the capacity on the spec sheet.")
            }

            Section {
                NavigationLink("Match the battery % to the dash") { BatteryCheckView() }
            } footer: {
                Text("Battery size doesn't change the battery %: the bike sends that itself. If it differs from the dash, set an offset here.")
            }
        }
        .navigationTitle("Battery size")
        .navigationBarTitleDisplayMode(.inline)
    }
}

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

    @AppStorage("bike.model") private var bikeModel = ""
    @AppStorage("bike.year") private var bikeYear = 0
    @State private var vinText = ""
    @State private var found: BikeVIN?
    @State private var vinProblem: String?
    @State private var confirmPack: BatteryPack?

    private func use(_ pack: BatteryPack) {
        capacity = pack.kWh
        chargeKWh = pack.chargeKWh
        bikeEtaWh = pack.bikeEtaWh
    }

    /// Only the model and year are kept; the VIN itself is cleared once it's been understood.
    private func decode() {
        do {
            let v = try BikeVIN(vinText)
            found = v; vinProblem = nil; vinText = ""
            bikeModel = v.model ?? ""; bikeYear = v.year ?? 0
        } catch {
            found = nil
            vinProblem = (error as? BikeVIN.Problem)?.text
        }
    }

    private var vinSection: some View {
        Section {
            HStack {
                TextField("VIN (17 characters)", text: $vinText)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    .font(.body.monospaced())
                    .submitLabel(.done).onSubmit(decode)
                Button("Check", action: decode).disabled(vinText.isEmpty).buttonStyle(.borderless)
            }
            if let vinProblem { Text(vinProblem).font(.footnote).foregroundStyle(.orange) }
            if !bikeModel.isEmpty {
                LabeledContent("Your bike", value: bikeModel + (bikeYear > 0 ? " · " + String(bikeYear) : ""))
            }
            if let found {
                if let pack = BatteryPack.all.first(where: { $0.kWh == found.kWh }) {
                    if abs(pack.kWh - capacity) < 0.05 {
                        Text("Battery size already matches this bike.").font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Button(String(format: "Use %.1f kWh", pack.kWh)) { confirmPack = pack }
                            .confirmationDialog("Change the battery size?", isPresented: Binding(get: { confirmPack != nil }, set: { if !$0 { confirmPack = nil } }),
                                                titleVisibility: .visible, presenting: confirmPack) { pack in
                                Button(String(format: "Use %.1f kWh", pack.kWh)) { use(pack) }
                            } message: { _ in
                                Text("This also replaces the charging figures, including any you matched to the dash.")
                            }
                    }
                } else {
                    Text(found.model == nil ? "This is an Energica, but the app doesn't know the model. Pick the size below."
                         : "The app doesn't have a confirmed battery size for this model. Pick it below.")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
        } header: {
            Text("Find it from your VIN")
        } footer: {
            Text("The VIN is on the frame and in your registration papers. It stays on this phone: the app keeps only the model and year.")
        }
    }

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
            vinSection
            Section {
                ForEach(BatteryPack.all) { pack in
                    Button { use(pack) } label: {
                        HStack {
                            Text(pack.name).foregroundStyle(Color.primary)
                            Spacer()
                            Text(String(format: "%.1f kWh", pack.kWh)).foregroundStyle(.secondary)
                            Image(systemName: "checkmark").opacity(abs(pack.kWh - capacity) < 0.05 ? 1 : 0)
                        }
                    }
                }
            } header: {
                Text("Pick your bike")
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
                NavigationLink("Match the battery % to the dash") { MatchDashView() }
            } footer: {
                Text("Battery size doesn't change the battery %: the bike sends that itself. If it differs from the dash, match it here.")
            }
        }
        .navigationTitle("Battery size")
        .navigationBarTitleDisplayMode(.inline)
    }
}

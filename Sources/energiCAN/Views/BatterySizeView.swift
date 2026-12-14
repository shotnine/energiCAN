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

/// Settings → Your bike: what the VIN says, and the pack's capacity, picked by bike or set by hand.
struct BatterySizeView: View {
    /// Reads the VIN from the bike as soon as the screen opens (first-connection setup).
    var autoRead = false

    @EnvironmentObject var signals: SignalStore
    @EnvironmentObject var diag: Diagnostics
    @EnvironmentObject var transport: BLETransport
    @AppStorage(BatteryPack.key) private var capacity = BatteryPack.defaultKWh
    @AppStorage(ChargePlanner.chargeEnergyKey) private var chargeKWh = ChargePlanner.defaultChargeKWh
    @AppStorage(ChargeController.bikeEtaWhKey) private var bikeEtaWh = ChargeController.defaultBikeEtaWh

    @AppStorage(BikeProfile.modelKey) private var bikeModel = ""
    @AppStorage(BikeProfile.yearKey) private var bikeYear = 0
    @AppStorage(BikeProfile.packKey) private var bikePack = 0.0
    @AppStorage(BikeProfile.keepVINKey) private var keepVIN = false
    @AppStorage(BikeProfile.vinKey) private var savedVIN = ""
    @State private var showVIN = false
    @State private var autoReadDone = false
    @State private var vinText = ""
    @State private var found: BikeVIN?
    @State private var vinProblem: String?
    @State private var confirmPack: BatteryPack?
    @State private var reading = false

    private func readFromBike() async {
        reading = true
        defer { reading = false }
        do {
            vinText = try await diag.readVIN()
            decode()
        } catch {
            found = nil
            vinProblem = error.localizedDescription
        }
    }

    private func use(_ pack: BatteryPack) {
        capacity = pack.kWh
        chargeKWh = pack.chargeKWh
        bikeEtaWh = pack.bikeEtaWh
    }

    /// The model, year and pack are kept; the VIN itself only if the rider turned that on.
    private func decode() {
        do {
            let v = try BikeVIN(vinText)
            found = v; vinProblem = nil; vinText = ""
            BikeProfile.remember(v)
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
            Button {
                Task { await readFromBike() }
            } label: {
                HStack {
                    Label("Read from the bike", systemImage: "antenna.radiowaves.left.and.right")
                    if reading { Spacer(); ProgressView() }
                }
            }
            .disabled(!transport.isReady || reading || diag.running)
            if let vinProblem { Text(vinProblem).font(.footnote).foregroundStyle(.orange) }
            Toggle("Keep the VIN in energiCAN", isOn: $keepVIN)
                .onChange(of: keepVIN) { _, on in
                    if !on { savedVIN = "" } else if let found { savedVIN = found.vin }
                }
            if let found {
                if let pack = BatteryPack.all.first(where: { $0.kWh == found.kWh }) {
                    if abs(pack.kWh - capacity) < 0.05 {
                        Text("Battery size already matches this bike.").font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Button(String(format: "Use %.1f kWh", pack.kWh)) { confirmPack = pack }
                    }
                } else {
                    Text(found.model == nil ? "This is an Energica, but the app doesn't know the model. Pick it under Model and year, or the battery under Battery pack."
                         : "The app doesn't have a confirmed battery size for this model. Pick it under Battery pack, or set it by hand.")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
        } header: {
            Text("Find it from your VIN")
        } footer: {
            Text("Read it from the bike over the dongle (key on), or type it: it's on the frame and in your registration papers. Reading pauses the live data for a few seconds. The app keeps the model, year and battery size; the VIN itself only if you turn on Keep the VIN, and then only on this phone.")
        }
    }

    @ViewBuilder private var bikeSection: some View {
        if !bikeModel.isEmpty || bikeYear > 0 || !savedVIN.isEmpty {
            Section {
                LabeledContent("Maker", value: "Energica (Italy)")
                LabeledContent("Model", value: bikeModel.isEmpty ? "Not known" : bikeModel)
                if bikeYear > 0 { LabeledContent("Model year", value: String(bikeYear)) }
                if bikePack > 0 { LabeledContent("Battery on the spec sheet", value: String(format: "%.1f kWh", bikePack)) }
                LabeledContent("Battery size the app uses", value: String(format: "%.1f kWh", capacity))
                if !savedVIN.isEmpty {
                    Button { withAnimation { showVIN.toggle() } } label: {
                        LabeledContent("VIN") {
                            Text(showVIN ? savedVIN : "Tap to show")
                                .font(showVIN ? .body.monospaced() : .body)
                                .foregroundStyle(showVIN ? .primary : .secondary)
                        }
                    }
                    .tint(.primary)
                    Button("Copy VIN", systemImage: "doc.on.doc") { UIPasteboard.general.string = savedVIN }
                    Button("Forget the VIN", role: .destructive) { savedVIN = ""; keepVIN = false }
                }
            } header: {
                Text("Your bike")
            } footer: {
                Text(bikePack > 0 && abs(bikePack - capacity) >= 0.05
                     ? "The battery size the app uses differs from this model's spec sheet. Pick your model or battery pack below if that's a mistake."
                     : "From the VIN: maker, model and year. Energica hasn't published what the other VIN characters mean, so options and equipment can't be read from it.")
            }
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

    private var modelSection: some View {
        Section {
            BikeModelPickers(model: Binding(get: { bikeModel }, set: { m in
                bikeModel = m == "other" ? "" : m
                bikePack = BikeModels.kWh(for: m) ?? 0
                if let k = BikeModels.kWh(for: m), abs(k - capacity) >= 0.05 { confirmPack = BatteryPack(name: m, kWh: k) }
            }), year: $bikeYear)
        } header: {
            Text("Model and year")
        } footer: {
            Text("Picking a model offers its battery size. If yours isn't listed, set the size by hand below.")
        }
    }

    var body: some View {
        Form {
            bikeSection
            if autoRead { vinSection }
            modelSection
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
                Text("Battery pack")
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

            if !autoRead { vinSection }
            Section {
                NavigationLink("Match the battery % to the dash") { MatchDashView() }
            } footer: {
                Text("Battery size doesn't change the battery %: the bike sends that itself. If it differs from the dash, match it here.")
            }
        }
        .confirmationDialog("Change the battery size?", isPresented: Binding(get: { confirmPack != nil }, set: { if !$0 { confirmPack = nil } }),
                            titleVisibility: .visible, presenting: confirmPack) { pack in
            Button(String(format: "Use %.1f kWh", pack.kWh)) { use(pack) }
        } message: { _ in
            Text("This also replaces the charging figures, including any you matched to the dash.")
        }
        .task {
            guard autoRead, !autoReadDone else { return }
            autoReadDone = true
            await readFromBike()
        }
        .navigationTitle("Your bike")
        .navigationBarTitleDisplayMode(.inline)
    }
}

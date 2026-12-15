import SwiftUI

/// Settings → Your bike: the bike turning slowly in 3D, what the app knows about it, and the VIN
/// (if the rider chose to keep it) hidden until tapped. Hold the VIN to copy it.
struct YourBikeView: View {
    @EnvironmentObject private var signals: SignalStore
    @AppStorage(BikeProfile.modelKey) private var bikeModel = ""
    @AppStorage(BikeProfile.yearKey) private var bikeYear = 0
    @AppStorage(BikeProfile.packKey) private var specPack = 0.0
    @AppStorage(BikeProfile.vinKey) private var savedVIN = ""
    @AppStorage(BikeProfile.fromVINKey) private var fromVIN = false
    @AppStorage(BatteryPack.key) private var capacity = BatteryPack.defaultKWh
    @AppStorage(ChargePlanner.chargeEnergyKey) private var chargeKWh = ChargePlanner.defaultChargeKWh
    @AppStorage(ChargeController.bikeEtaWhKey) private var bikeEtaWh = ChargeController.defaultBikeEtaWh
    @AppStorage("useMiles") private var useMiles = false

    @State private var showVIN = false
    @State private var copied = false
    @State private var readVIN = false
    @State private var start = Date()

    var body: some View {
        List {
            Section {
                TimelineView(.animation) { tl in
                    let t = tl.date.timeIntervalSince(start)
                    Bike3DView(roll: 0, pitch: 0, yaw: 35 + t * 18)
                }
                .frame(height: 220)
                .listRowBackground(Color.clear)
                .accessibilityHidden(true)
                VStack(spacing: 4) {
                    Text(bikeModel.isEmpty ? "Energica" : bikeModel).font(.title.bold())
                    if bikeYear > 0 { Text(String(bikeYear)).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }

            Section("Specs") {
                LabeledContent("Model", value: bikeModel.isEmpty ? "Not set" : bikeModel)
                LabeledContent("Model year", value: bikeYear > 0 ? String(bikeYear) : "Not set")
                if specPack > 0 {
                    LabeledContent("Battery (spec sheet)", value: String(format: "%.1f kWh", specPack))
                }
                LabeledContent("Battery used by the app", value: String(format: "%.1f kWh", capacity))
                LabeledContent("Charge energy (0–100 %)", value: String(format: "%.1f kWh", chargeKWh))
                LabeledContent("Bike's charge estimate", value: String(format: "%.0f Wh per %%", bikeEtaWh))
                if let km = signals.value(for: .odometer), km > 0 {
                    LabeledContent("Odometer", value: useMiles
                                   ? String(format: "%.0f mi", km / 1.609344) : String(format: "%.0f km", km))
                }
                LabeledContent("Set from", value: fromVIN ? "VIN" : (bikeModel.isEmpty ? "—" : "Picked by hand"))
            }

            Section {
                if savedVIN.isEmpty {
                    Button("Read the VIN from the bike", systemImage: "antenna.radiowaves.left.and.right") { readVIN = true }
                } else {
                    LabeledContent("VIN") {
                        Text(copied ? "Copied" : (showVIN ? savedVIN : "Tap to show"))
                            .font(showVIN && !copied ? .body.monospaced() : .body)
                            .foregroundStyle(copied ? Color.green : (showVIN ? Color.primary : Color.secondary))
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation { showVIN.toggle() } }
                    .onLongPressGesture { copy() }
                    .sensoryFeedback(.success, trigger: copied) { _, now in now }
                    .accessibilityAction(named: "Copy VIN") { copy() }
                }
            } header: {
                Text("VIN")
            } footer: {
                Text(savedVIN.isEmpty
                     ? "The VIN is kept only if you turn on \"Keep the VIN in energiCAN\" under Battery and VIN."
                     : "Tap to show or hide. Hold to copy.")
            }

            Section {
                NavigationLink("Battery and VIN") { BatterySizeView() }
                NavigationLink("Service history") { ServiceHistoryView() }
            }
        }
        .navigationTitle("Your bike")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $readVIN) {
            VINReadSheet { readVIN = false }.presentationDetents([.medium, .large])
        }
    }

    private func copy() {
        UIPasteboard.general.string = savedVIN
        withAnimation { copied = true }
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            withAnimation { copied = false }
        }
    }
}

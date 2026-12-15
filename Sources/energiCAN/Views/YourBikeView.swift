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
    @State private var pickColors = false
    @AppStorage(BikeLook.key) private var lookStored = ""
    @AppStorage("bike3D.followBike") private var followBike = true
    @AppStorage("bike3D.lamps") private var showLamps = true
    private var look: BikeLook { BikeLook(stored: lookStored) ?? .standard }

    var body: some View {
        List {
            Section {
                TimelineView(.animation) { tl in
                    let t = tl.date.timeIntervalSince(start)
                    let model = AppModel.shared
                    let tilt = followBike ? model.freshTilt : nil
                    Bike3DView(roll: tilt?.roll ?? 0, pitch: tilt?.pitch ?? 0, yaw: 35 + t * 18,
                               look: look, lamps: showLamps ? model.lamps : .off)
                }
                .frame(height: 220)
                .contentShape(Rectangle())
                .onLongPressGesture { pickColors = true }
                .sensoryFeedback(.impact, trigger: pickColors) { _, now in now }
                .listRowBackground(Color.clear)
                .accessibilityElement()
                .accessibilityLabel("Your bike in 3D")
                .accessibilityAction(named: "Change colours") { pickColors = true }
                VStack(spacing: 4) {
                    Text(bikeModel.isEmpty ? "Energica" : bikeModel).font(.title.bold())
                    if bikeYear > 0 { Text(String(bikeYear)).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }

            Section {
                Toggle("Lean and pitch with the bike", isOn: $followBike)
                Toggle("Show lights and turn signals", isOn: $showLamps)
                Button("Colours…", systemImage: "paintpalette") { pickColors = true }
            } header: {
                Text("3D view")
            } footer: {
                Text("Hold the bike to change its colours. Lean and pitch come from the bike's tilt sensor while it's live. Turn signals and hazards flash as on the dash; the headlight and tail light show with the key on, and the brake light from the front brake pressure (not yet confirmed, and read only every few seconds).")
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
        .sheet(isPresented: $pickColors) {
            BikeColorsView(lookStored: $lookStored).presentationDetents([.large])
        }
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

/// Pick the bike's colours: Energica's factory colours, or your own for bodywork, frame and wheels.
struct BikeColorsView: View {
    @Binding var lookStored: String
    @Environment(\.dismiss) private var dismiss
    @State private var start = Date()

    private var look: BikeLook { BikeLook(stored: lookStored) ?? .standard }

    private func binding(_ key: WritableKeyPath<BikeLook, BikeLook.V>) -> Binding<Color> {
        Binding(
            get: { let c = look[keyPath: key]; return Color(red: c.x, green: c.y, blue: c.z) },
            set: { color in
                let r = UIColor(color).cgColor.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components ?? [0, 0, 0]
                var l = look
                l[keyPath: key] = BikeLook.V(Double(r[0]), Double(r.count > 1 ? r[1] : r[0]), Double(r.count > 2 ? r[2] : r[0]))
                lookStored = l.stored
            })
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TimelineView(.animation) { tl in
                        Bike3DView(roll: 0, pitch: 0, yaw: 35 + tl.date.timeIntervalSince(start) * 18, look: look)
                    }
                    .frame(height: 200)
                    .listRowBackground(Color.clear)
                    .accessibilityHidden(true)
                }
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 12)], spacing: 14) {
                        ForEach(BikePaints.presets, id: \.name) { p in
                            let selected = p.look.stored == look.stored
                            Button {
                                lookStored = p.look.stored
                            } label: {
                                VStack(spacing: 6) {
                                    Circle()
                                        .fill(Color(red: p.look.paint.x, green: p.look.paint.y, blue: p.look.paint.z))
                                        .overlay(Circle().stroke(.white.opacity(0.25), lineWidth: 1))
                                        .overlay(Circle().stroke(Color.green, lineWidth: selected ? 3 : 0).padding(-4))
                                        .frame(width: 44, height: 44)
                                    Text(p.name).font(.caption).multilineTextAlignment(.center).foregroundStyle(.primary)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 6)
                } header: {
                    Text("Energica colours")
                } footer: {
                    Text("Colour names Energica has offered across its models. The shades here are close matches, not paint codes.")
                }
                Section("Your own") {
                    ColorPicker("Bodywork", selection: binding(\.paint), supportsOpacity: false)
                    ColorPicker("Frame", selection: binding(\.frame), supportsOpacity: false)
                    ColorPicker("Wheels", selection: binding(\.wheels), supportsOpacity: false)
                }
                Section {
                    Button("Back to the standard colours") { lookStored = "" }
                }
            }
            .navigationTitle("Bike colours")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

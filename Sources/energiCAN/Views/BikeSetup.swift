import SwiftUI

/// The rider's bike: what the VIN says, kept so battery size and charge times are right.
/// Settings → Your bike shows it; first launch and the first connection offer to fill it in.
enum BikeProfile {
    /// "" = not asked yet, "pending" = read the VIN when the bike is next live, "done".
    static let setupKey = "bike.setup"
    static let keepVINKey = "bike.keepVIN"
    static let vinKey = "bike.vin"
    static let modelKey = "bike.model"
    static let yearKey = "bike.year"
    /// The pack size the VIN's model has on the spec sheet (0 = not known).
    static let packKey = "bike.packKWh"

    /// Stores what a VIN says. The VIN itself is kept only if the rider asked for that.
    static func remember(_ v: BikeVIN) {
        let d = UserDefaults.standard
        d.set(v.model ?? "", forKey: modelKey)
        d.set(v.year ?? 0, forKey: yearKey)
        d.set(v.kWh ?? 0, forKey: packKey)
        if d.bool(forKey: keepVINKey) { d.set(v.vin, forKey: vinKey) } else { d.removeObject(forKey: vinKey) }
        d.set("done", forKey: setupKey)
    }

    /// Riders who set up their bike or battery before this step existed aren't asked again.
    static var alreadySetUp: Bool {
        let d = UserDefaults.standard
        return !(d.string(forKey: modelKey) ?? "").isEmpty || d.object(forKey: BatteryPack.key) != nil
    }
}

/// First launch: pick the model and year (the battery size follows), or enter the capacity,
/// or read the VIN later, so battery size is right from the start.
struct BikeWelcome: View {
    let done: () -> Void
    @AppStorage(BikeProfile.setupKey) private var setup = ""
    @State private var model = ""
    @State private var year = 0
    @State private var ownSize = false
    @State private var kWh = BatteryPack.defaultKWh
    @State private var typeVIN = false

    private var known: Double? { BikeModels.kWh(for: model) }
    /// The size to save: the model's, unless the rider enters it or the model's isn't known.
    private var size: Double? { ownSize || (model != "" && known == nil) ? kWh : known }

    var body: some View {
        NavigationStack {
            if typeVIN {
                BatterySizeView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { setup = "done"; done() } } }
            } else {
                form.navigationTitle("Your bike")
            }
        }
    }

    private var form: some View {
        Form {
            Section {
                BikeModelPickers(model: $model, year: $year)
            } footer: {
                Text("energiCAN needs the battery size for charge times, range and ABRP. Pick your model and the battery size follows.")
            }
            Section {
                if let known, !ownSize {
                    LabeledContent("Battery", value: String(format: "%.1f kWh", known))
                }
                Toggle("Enter the battery size myself", isOn: $ownSize)
                if size != nil, ownSize || known == nil {
                    Stepper(value: $kWh, in: 5...40, step: 0.1) {
                        LabeledContent("Battery size", value: String(format: "%.1f kWh", kWh))
                    }
                }
            } footer: {
                if model != "", known == nil, !ownSize {
                    Text("The app doesn't have a confirmed battery size for this model: set it from your spec sheet.")
                }
            }
            Section {
                Button {
                    BikeModels.apply(model: model == "other" ? "" : model, year: year, kWh: (size.map { ($0 * 10).rounded() / 10 })!)
                    done()
                } label: {
                    Text("Continue").font(.headline).frame(maxWidth: .infinity)
                }
                .disabled(size == nil)
            }
            Section {
                Button("Read the VIN from the bike when I connect") { setup = "pending"; done() }
                Button("Type the VIN") { typeVIN = true }
                Button("Skip for now") { setup = "done"; done() }.foregroundStyle(.secondary)
            } header: {
                Text("Or")
            } footer: {
                Text("You can change all of this later in Settings → Your bike.")
            }
        }
    }
}

/// When the bike first goes live after the rider chose "read it from the bike", offer to read the VIN.
struct BikeSetupPrompt: ViewModifier {
    @EnvironmentObject private var model: AppModel
    @AppStorage(BikeProfile.setupKey) private var setup = ""
    @State private var ask = false
    @State private var askedThisLaunch = false
    @State private var showBike = false

    private func check() {
        guard setup == "pending", !askedThisLaunch, model.dashboardStreaming, model.demo == nil else { return }
        askedThisLaunch = true
        ask = true
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: model.dashboardStreaming) { _, _ in check() }
            .onAppear(perform: check)
            .alert("Set up your bike?", isPresented: $ask) {
                Button("Read the VIN") { setup = "done"; showBike = true }
                Button("Not now", role: .cancel) {}
                Button("Don't ask again") { setup = "done" }
            } message: {
                Text("energiCAN can read the VIN from the bike to get the battery size, charge times and range right. Live data pauses for a few seconds.")
            }
            .sheet(isPresented: $showBike) {
                NavigationStack {
                    BatterySizeView(autoRead: true)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showBike = false } } }
                }
            }
    }
}

/// Energica models and the battery each shipped with (gross figure on the spec sheet; nil = not confirmed).
enum BikeModels {
    static let all: [(name: String, kWh: Double?)] = [
        ("Ego", 13.4), ("Ego+", 21.5), ("Ego+ RS", 21.5),
        ("Eva", 13.4), ("Eva EsseEsse9", 13.4), ("EsseEsse9+", 21.5), ("EsseEsse9+ RS", 21.5),
        ("Eva Ribelle", 21.5), ("Eva Ribelle RS", 21.5),
        ("Experia", 22.5), ("Experia 2", nil),
    ]

    static func kWh(for model: String) -> Double? { all.first { $0.name == model }?.kWh ?? nil }

    static var years: [Int] { Array((2014...(Calendar.current.component(.year, from: Date()) + 1)).reversed()) }

    /// Saves the bike and sets the battery size (and the charging figures scaled to it).
    @MainActor static func apply(model: String, year: Int, kWh: Double) {
        let d = UserDefaults.standard
        let pack = BatteryPack(name: model, kWh: kWh)
        d.set(model, forKey: BikeProfile.modelKey)
        d.set(year, forKey: BikeProfile.yearKey)
        d.set(Self.kWh(for: model) ?? 0, forKey: BikeProfile.packKey)
        d.set(pack.kWh, forKey: BatteryPack.key)
        d.set(pack.chargeKWh, forKey: ChargePlanner.chargeEnergyKey)
        d.set(pack.bikeEtaWh, forKey: ChargeController.bikeEtaWhKey)
        d.set("done", forKey: BikeProfile.setupKey)
    }
}

/// Model and year pickers, shared by first launch and Settings → Your bike.
struct BikeModelPickers: View {
    @Binding var model: String
    @Binding var year: Int

    var body: some View {
        Picker("Model", selection: $model) {
            Text("Choose").tag("")
            ForEach(BikeModels.all, id: \.name) { Text($0.name).tag($0.name) }
            Text("Not listed").tag("other")
        }
        Picker("Model year", selection: $year) {
            Text("Not sure").tag(0)
            ForEach(BikeModels.years, id: \.self) { Text(String($0)).tag($0) }
        }
    }
}

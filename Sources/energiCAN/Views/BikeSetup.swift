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
        d.set(true, forKey: fromVINKey)
    }

    /// Set once the model has come from a VIN, so the first-connection offer isn't shown again.
    static let fromVINKey = "bike.fromVIN"
    /// Set once the rider has been offered a VIN read on a live connection.
    static let vinOfferedKey = "bike.vinOffered"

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
    @State private var readingVIN = false
    @EnvironmentObject private var transport: BLETransport
    @EnvironmentObject private var elm: ELM327
    @EnvironmentObject private var appModel: AppModel

    /// The dongle is connected and set up, so a VIN read can go.
    private var bikeReady: Bool {
        transport.isReady && (appModel.dashboardStreaming || (elm.mode == .idle && !elm.adapterInfo.isEmpty))
    }

    private var known: Double? { BikeModels.kWh(for: model) }
    /// The size to save: the model's, unless the rider enters it or the model's isn't known.
    private var size: Double? { ownSize || (model != "" && known == nil) ? kWh : known }

    var body: some View {
        if readingVIN {
            // Closing without saving goes back to this screen; saving finishes setup.
            VINReadSheet {
                readingVIN = false
                if setup == "done" { done() }
            }
        } else {
            welcome
                .onAppear { if !transport.isReady { transport.startScan() } }
                .onDisappear { if !transport.isReady { transport.stopScan() } }
                .onChange(of: bikeReady) { _, ready in if ready, appModel.demo == nil { readingVIN = true } }
        }
    }

    private var welcome: some View {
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
                if transport.isReady {
                    HStack {
                        ProgressView()
                        Text("Connected to \(transport.connectedName ?? "the dongle"). Getting ready to read the VIN…")
                    }
                    if bikeReady { Button("Read the VIN") { readingVIN = true } }
                } else {
                    let devices = transport.discovered
                    if devices.isEmpty {
                        HStack { ProgressView(); Text("Looking for your dongle…").foregroundStyle(.secondary) }
                    }
                    ForEach(devices) { d in
                        Button {
                            transport.connect(d.id)
                        } label: {
                            HStack {
                                Image(systemName: d.looksLikeOBD ? "car.side" : "antenna.radiowaves.left.and.right")
                                    .foregroundStyle(d.looksLikeOBD ? Color.green : Color.secondary)
                                Text(d.name).foregroundStyle(.primary)
                                Spacer()
                                if transport.state == .connecting || transport.state == .discovering { ProgressView() }
                            }
                        }
                    }
                }
                if let e = transport.lastError { Text(e).font(.footnote).foregroundStyle(.orange) }
                Button("Type the VIN instead") { typeVIN = true }
                Button("Read it later, when I connect") { setup = "pending"; done() }
            } header: {
                Text("Connect and read the VIN")
            } footer: {
                Text("Turn the key on so the dongle has power, then tap it here. energiCAN reads the VIN to get your model and battery size for charge times, range and ABRP. Don't pair the dongle in iOS Settings.")
            }
            Section {
                BikeModelPickers(model: $model, year: $year)
            } header: {
                Text("Or pick your model")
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
                Button("Skip for now") { setup = "done"; done() }.foregroundStyle(.secondary)
            } footer: {
                Text("You can change all of this later in Settings → Your bike.")
            }
        }
    }
}

/// The first time the bike goes live, offer to read the VIN. Reads it, shows what it says,
/// offers to show the VIN itself, and saves only once the rider confirms it.
struct BikeSetupPrompt: ViewModifier {
    @EnvironmentObject private var model: AppModel
    @AppStorage(BikeProfile.setupKey) private var setup = ""
    @AppStorage(BikeProfile.vinOfferedKey) private var offered = false
    @AppStorage(BikeProfile.fromVINKey) private var fromVIN = false
    @State private var ask = false
    @State private var askedThisLaunch = false
    @State private var showRead = false

    private func check() {
        // A brand-new rider is still on the welcome screen, which reads the VIN itself.
        guard !(setup.isEmpty && !BikeProfile.alreadySetUp) else { return }
        guard !askedThisLaunch, model.dashboardStreaming, model.demo == nil, !fromVIN,
              setup == "pending" || !offered else { return }
        askedThisLaunch = true
        ask = true
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: model.dashboardStreaming) { _, _ in check() }
            .onAppear(perform: check)
            .alert("Read your bike's VIN?", isPresented: $ask) {
                Button("Read the VIN") { offered = true; showRead = true }
                Button("Not now", role: .cancel) {}
                Button("Don't ask again") { offered = true; if setup == "pending" { setup = "done" } }
            } message: {
                Text("energiCAN can read the VIN from the bike to get the model, battery size, charge times and range right. Live data pauses for a few seconds.")
            }
            .sheet(isPresented: $showRead) {
                VINReadSheet { showRead = false }
                    .presentationDetents([.medium, .large])
            }
    }
}

/// Reads the VIN, then: result → "Show the VIN?" → "Is this your VIN?" → saved.
struct VINReadSheet: View {
    let close: () -> Void

    @EnvironmentObject private var diag: Diagnostics
    @AppStorage(BikeProfile.keepVINKey) private var keepVIN = false
    @AppStorage(BikeProfile.vinKey) private var savedVIN = ""

    private enum Step { case reading, failed(String), found(BikeVIN), showing(BikeVIN), typing, saved(BikeVIN) }
    @State private var step = Step.reading
    @State private var typed = ""
    @State private var typedProblem: String?
    @State private var setBattery = true

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                content
                Spacer(minLength: 0)
            }
            .padding()
            .frame(maxWidth: .infinity)
            .navigationTitle("Your bike")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", action: close) } }
        }
        .task { await read() }
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .reading:
            ProgressView()
            Text("Reading the VIN…").font(.headline)
            Text("Keep the key on. Live data pauses for a few seconds.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        case .failed(let why):
            Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
            Text(why).multilineTextAlignment(.center)
            Button("Try again") { Task { await read() } }.buttonStyle(.borderedProminent)
            Button("Type the VIN") { step = .typing }
        case .found(let v):
            summary(v)
            Text("Show the VIN?").font(.headline)
            Button("Show VIN") { step = .showing(v) }.buttonStyle(.borderedProminent)
            Button("Save without showing") { save(v) }
        case .showing(let v):
            summary(v)
            Text(v.vin).font(.title3.monospaced().bold()).textSelection(.enabled)
            Text("Is this the VIN on your bike's frame?").font(.headline)
            Button("Yes, that's my VIN") { save(v) }.buttonStyle(.borderedProminent)
            Button("No, type it") { step = .typing }
        case .typing:
            TextField("VIN (17 characters)", text: $typed)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
                .font(.body.monospaced()).textFieldStyle(.roundedBorder)
                .submitLabel(.done).onSubmit(checkTyped)
            if let typedProblem { Text(typedProblem).font(.footnote).foregroundStyle(.orange) }
            Button("Check", action: checkTyped).buttonStyle(.borderedProminent).disabled(typed.isEmpty)
        case .saved(let v):
            Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.green)
            summary(v)
            Text("Saved. You can change it in Settings → Your bike.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Done", action: close).buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder private func summary(_ v: BikeVIN) -> some View {
        VStack(spacing: 4) {
            Text(v.model ?? "Model not recognised").font(.title2.bold())
            Text([v.year.map(String.init), v.kWh.map { String(format: "%.1f kWh", $0) }]
                .compactMap { $0 }.joined(separator: " · "))
                .foregroundStyle(.secondary)
        }
        if case .saved = step {} else {
            if let k = v.kWh, abs(k - BatteryPack.capacityKWh) > 0.05 {
                Toggle(String(format: "Set battery size to %.1f kWh (now %.1f)", k, BatteryPack.capacityKWh), isOn: $setBattery)
                    .font(.footnote)
            }
            if case .showing = step { Toggle("Keep the VIN in energiCAN", isOn: $keepVIN).font(.footnote) }
        }
    }

    private func read() async {
        step = .reading
        do {
            let text = try await diag.readVIN()
            do { step = .found(try BikeVIN(text)) }
            catch { step = .failed((error as? BikeVIN.Problem)?.text ?? error.localizedDescription) }
        } catch {
            step = .failed(error.localizedDescription)
        }
    }

    private func checkTyped() {
        do {
            let v = try BikeVIN(typed)
            typedProblem = nil
            save(v)
        } catch {
            typedProblem = (error as? BikeVIN.Problem)?.text
        }
    }

    private func save(_ v: BikeVIN) {
        if setBattery, let k = v.kWh, abs(k - BatteryPack.capacityKWh) > 0.05, let name = v.model {
            BikeModels.apply(model: name, year: v.year ?? 0, kWh: k)
        }
        BikeProfile.remember(v)
        if keepVIN { savedVIN = v.vin }
        step = .saved(v)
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

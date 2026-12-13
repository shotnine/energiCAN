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

/// First launch: how to fill in the bike, so battery size is right from the start.
struct BikeWelcome: View {
    let done: () -> Void
    @AppStorage(BikeProfile.setupKey) private var setup = ""
    @State private var manual = false

    var body: some View {
        if manual {
            NavigationStack {
                BatterySizeView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { setup = "done"; done() } } }
            }
        } else {
            VStack(spacing: 22) {
                Spacer()
                Image(systemName: "motorcycle").font(.system(size: 44)).foregroundStyle(.green)
                Text("Your bike").font(.title.bold())
                Text("energiCAN needs your bike's battery size for charge times, range and ABRP. It can read the VIN from the bike the first time you connect, or you can enter the details yourself.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Spacer()
                Button {
                    setup = "pending"; done()
                } label: {
                    Text("Read it from the bike when I connect").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                Button {
                    manual = true
                } label: {
                    Text("Enter the details myself").frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                Button("Skip for now") { setup = "done"; done() }
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(28)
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

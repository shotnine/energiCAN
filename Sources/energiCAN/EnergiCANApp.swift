import SwiftUI
import UserNotifications

@main
struct EnergiCANApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel.shared

    init() {
        UNUserNotificationCenter.current().delegate = NotificationPresenter.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.transport)
                .environmentObject(model.elm)
                .environmentObject(model.frames)
                .environmentObject(model.signals)
                .environmentObject(model.recorder)
                .environmentObject(model.rides)
                .environmentObject(model.diagnostics)
                .environmentObject(model.charging)
                .environmentObject(model.modes)
                .environmentObject(model.counters)
                .environmentObject(model.batteryAlerts)
                .environmentObject(model.spreadLog)
                .environmentObject(model.abrp)
                .preferredColorScheme(.dark)
                .tint(.green)
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    /// Builds the model (and with it the Bluetooth manager) at launch, so a background relaunch by
    /// Bluetooth state restoration reconnects and streams even before any window exists.
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        _ = AppModel.shared
        return true
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        ScreenOrientation.mask
    }
}

/// Settings → Screen: portrait only (default), turn with the phone, or landscape only.
enum ScreenOrientation {
    static let key = "screen.orientation"

    static var mask: UIInterfaceOrientationMask {
        switch UserDefaults.standard.string(forKey: key) ?? "portrait" {
        case "auto": .allButUpsideDown
        case "landscape": .landscape
        default: .portrait
        }
    }

    /// Re-reads the setting and rotates the screen now if it has to.
    @MainActor static func apply() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for w in scene.windows { w.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
        }
    }
}

struct RootView: View {
    @AppStorage("unitsChosen") private var unitsChosen = false
    @AppStorage("riskAccepted") private var riskAccepted = false
    @AppStorage("riskNoticeEveryLaunch") private var everyLaunch = true
    /// Shown once per app launch, every launch until the user turns that off on the notice.
    @State private var noticeDoneThisLaunch = false
    @AppStorage(BikeProfile.setupKey) private var bikeSetup = ""
    @State private var hadBike = BikeProfile.alreadySetUp
    private var needsBike: Bool { bikeSetup.isEmpty && !hadBike }

    private var needsNotice: Bool { !noticeDoneThisLaunch && (!riskAccepted || everyLaunch) }

    var body: some View {
        tabs
            .modifier(BikeSetupPrompt())
            .sheet(isPresented: Binding(get: { needsNotice || !unitsChosen || needsBike }, set: { _ in })) {
                Group {
                    if needsNotice {
                        RiskNotice { riskAccepted = true; noticeDoneThisLaunch = true }
                    } else if !unitsChosen {
                        UnitsWelcome { unitsChosen = true }
                    } else {
                        BikeWelcome { if bikeSetup.isEmpty { bikeSetup = "done" } }
                    }
                }
                .interactiveDismissDisabled()
            }
    }

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var charging: ChargeController
    @AppStorage("tabs.shown") private var tabsShown = AppTab.defaultShown
    @AppStorage("autoChargeView") private var autoCharge = true
    @State private var selection = AppTab.dash
    @State private var followPending = false

    /// Follow the bike between the Dash and Charge tabs when Charge has its own tab, but not while
    /// All signals is open: that waits until it's closed.
    private func follow(_ s: ChargeController.Session) {
        guard autoCharge, AppTab.shown(tabsShown).contains(.charge) else { return }
        guard !model.detailOpen else { followPending = true; return }
        let plugged = s == .ac || s == .dc
        if plugged, selection == .dash { selection = .charge }
        if !plugged, selection == .charge { selection = .dash }
    }

    private var tabs: some View {
        let shown = AppTab.shown(tabsShown)
        return TabView(selection: $selection) {
            DashboardView(fixedMode: shown.contains(.charge) ? .ride : nil, tab: $selection)
                .tabItem { Label("Dash", systemImage: "gauge.with.dots.needle.67percent") }
                .tag(AppTab.dash)
            if shown.contains(.charge) {
                DashboardView(fixedMode: .charge, tab: $selection)
                    .tabItem { Label("Charge", systemImage: "bolt.batteryblock") }
                    .tag(AppTab.charge)
            }
            if shown.contains(.sniffer) {
                SnifferView()
                    .tabItem { Label("Sniffer", systemImage: "waveform.path.ecg") }
                    .tag(AppTab.sniffer)
            }
            if shown.contains(.rides) {
                RideView()
                    .tabItem { Label("Rides", systemImage: "road.lanes") }
                    .tag(AppTab.rides)
            }
            if shown.contains(.diagnostics) {
                DiagnosticsView()
                    .tabItem { Label("Diagnostics", systemImage: "stethoscope") }
                    .tag(AppTab.diagnostics)
            }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        .onChange(of: charging.state.session) { _, s in follow(s) }
        .onChange(of: model.detailOpen) { _, open in
            if !open, followPending { followPending = false; follow(charging.state.session) }
        }
        .onChange(of: tabsShown) { _, _ in
            if !AppTab.shown(tabsShown).contains(selection) { selection = .settings }
        }
    }
}

/// The bottom tabs. Dash and Settings are always there; the rest can move into Settings.
enum AppTab: String, CaseIterable, Identifiable {
    case dash, charge, sniffer, rides, diagnostics, settings
    var id: String { rawValue }

    static let optional: [AppTab] = [.charge, .sniffer, .rides, .diagnostics]
    static let defaultShown = "charge,rides,diagnostics"

    static func shown(_ stored: String) -> Set<AppTab> {
        Set(stored.split(separator: ",").compactMap { AppTab(rawValue: String($0)) }).union([.dash, .settings])
    }

    var title: String {
        switch self {
        case .dash: "Dash"
        case .charge: "Charge"
        case .sniffer: "Sniffer"
        case .rides: "Rides"
        case .diagnostics: "Diagnostics"
        case .settings: "Settings"
        }
    }

    var icon: String {
        switch self {
        case .dash: "gauge.with.dots.needle.67percent"
        case .charge: "bolt.batteryblock"
        case .sniffer: "waveform.path.ecg"
        case .rides: "road.lanes"
        case .diagnostics: "stethoscope"
        case .settings: "gearshape"
        }
    }
}

/// A NavigationStack, unless the screen is being pushed inside another one.
struct NavRoot<Content: View>: View {
    var embedded: Bool
    @ViewBuilder var content: Content

    var body: some View {
        if embedded { content } else { NavigationStack { content } }
    }
}

/// The safety notice: on first launch, and on every launch only if the rider turns that on.
struct RiskNotice: View {
    var onAccept: (() -> Void)? = nil
    @AppStorage("riskNoticeEveryLaunch") private var everyLaunch = true

    static let text = """
    energiCAN is an unofficial app. It is not made, endorsed or supported by Energica.

    It can send commands to your motorcycle that change charging, ride mode, regen and the clock. \
    These are based on community research, not official documentation, and may behave \
    differently on your bike.

    Use it at your own risk. You are responsible for your bike, your safety and anyone around you. \
    The authors accept no liability for damage, injury or warranty issues.

    Don't operate the app while riding.
    """

    var body: some View {
        VStack(spacing: 22) {
            Spacer(minLength: 0)
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 48)).foregroundStyle(.yellow)
            Text("Use at your own risk").font(.title.bold())
            ScrollView {
                Text(Self.text).font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 320)
            if let onAccept {
                Toggle("Show this every time the app opens", isOn: $everyLaunch)
                    .font(.subheadline)
                Button(action: onAccept) {
                    Text("I understand").font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent)
            }
            Spacer(minLength: 0)
        }
        .padding(28)
    }
}

/// First launch: pick distance and temperature units (pre-selected from the phone's region).
struct UnitsWelcome: View {
    let done: () -> Void
    @AppStorage("useMiles") private var useMiles = false
    @AppStorage("useFahrenheit") private var useFahrenheit = false

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            Image(systemName: "ruler").font(.system(size: 44)).foregroundStyle(.green)
            Text("Choose your units").font(.title.bold())
            Text("You can change these any time in Settings, or by tapping a range, odometer or temperature reading.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            VStack(alignment: .leading, spacing: 10) {
                Text("Speed and distance").font(.headline)
                Picker("Speed and distance", selection: $useMiles) {
                    Text("km/h · km").tag(false)
                    Text("mph · miles").tag(true)
                }
                .pickerStyle(.segmented)
                Text("Temperature").font(.headline).padding(.top, 8)
                Picker("Temperature", selection: $useFahrenheit) {
                    Text("°C").tag(false)
                    Text("°F").tag(true)
                }
                .pickerStyle(.segmented)
            }
            Spacer()
            Button(action: done) {
                Text("Continue").font(.headline).frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(28)
        .onAppear {
            // Suggest from the region, unless the user already picked something.
            let d = UserDefaults.standard
            if d.object(forKey: "useMiles") == nil {
                let m = Locale.current.measurementSystem
                useMiles = m == .us || m == .uk
            }
            if d.object(forKey: "useFahrenheit") == nil {
                useFahrenheit = Locale.current.measurementSystem == .us
            }
        }
    }
}

/// Toolbar button showing the dongle link state; tap to connect.
struct ConnectionButton: View {
    @EnvironmentObject var transport: BLETransport
    @EnvironmentObject var elm: ELM327
    @EnvironmentObject var model: AppModel
    @State private var showSheet = false

    var body: some View {
        Button {
            showSheet = true
        } label: {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 9, height: 9)
                Text(label).font(.footnote.weight(.medium))
            }
        }
        .sheet(isPresented: $showSheet) {
            ConnectSheet()
        }
    }

    private var color: Color {
        switch transport.state {
        case .ready: model.dashboardStreaming || elm.isMonitoring ? .green : .mint
        case .connecting, .discovering, .scanning: .yellow
        default: .red
        }
    }

    private var label: String {
        switch transport.state {
        case .ready: model.dashboardStreaming || elm.isMonitoring ? "Live" : "Connected"
        case .connecting, .discovering: "Connecting…"
        case .scanning: "Scanning…"
        case .poweredOff: "Bluetooth off"
        case .unauthorized: "No permission"
        default: "Connect"
        }
    }
}

struct ConnectSheet: View {
    @EnvironmentObject var transport: BLETransport
    @EnvironmentObject var elm: ELM327
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if transport.isReady {
                    Section("Connected") {
                        LabeledContent("Dongle", value: transport.connectedName ?? "Unknown")
                        if !elm.adapterInfo.isEmpty {
                            LabeledContent("Adapter", value: elm.adapterInfo)
                        }
                        if let err = elm.initError {
                            Text(err).foregroundStyle(.orange)
                        }
                        Button("Re-run adapter setup") { Task { await elm.initialize() } }
                        Button("Disconnect", role: .destructive) { transport.disconnect() }
                    }
                }
                Section {
                    ExitAppButton()
                } footer: {
                    Text("Disconnects, ends the Lock Screen Live Activity and closes the app.")
                }
                Section {
                    ForEach(transport.discovered) { d in
                        Button {
                            transport.connect(d.id)
                        } label: {
                            HStack {
                                Image(systemName: d.looksLikeOBD ? "car.side" : "antenna.radiowaves.left.and.right")
                                    .foregroundStyle(d.looksLikeOBD ? Color.green : Color.secondary)
                                Text(d.name).foregroundStyle(.primary)
                                Spacer()
                                Text("\(d.rssi) dBm").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Nearby devices")
                } footer: {
                    Text("Turn the ignition on so the dongle is powered. Don't pair it in iOS Settings; connect from here.")
                }
                if let e = transport.lastError {
                    Section { Text(e).foregroundStyle(.orange) }
                }
                Section {
                    if let demo = model.demo {
                        LabeledContent("Running", value: demo.label)
                    }
                    if !transport.isReady || model.demo != nil {
                        ForEach(DemoBus.Scenario.allCases) { sc in
                            Button {
                                Task { await model.startDemo(sc) }
                                dismiss()
                            } label: {
                                Label(sc.label, systemImage: "play.rectangle")
                            }
                            .disabled(model.demo == sc)
                        }
                    }
                    if model.demo != nil {
                        Button("End demo", role: .destructive) { model.stopDemo() }
                    }
                } header: {
                    Text("Demo")
                } footer: {
                    Text("No bike nearby? A demo plays made-up data through the whole app.")
                }
            }
            .navigationTitle("OBD dongle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) {
                    if transport.state == .scanning { ProgressView() }
                }
            }
            .onAppear { if !transport.isReady { transport.startScan() } }
            .onDisappear { transport.stopScan() }
            .onChange(of: transport.state) { _, s in
                if s == .ready { dismiss() }
            }
        }
    }
}

// MARK: - Shared helpers

enum Units {
    static func speed(_ kmh: Double, miles: Bool) -> String {
        miles ? String(format: "%.0f mph", kmh / 1.609344) : String(format: "%.0f km/h", kmh)
    }

    static func distance(_ km: Double, miles: Bool) -> String {
        miles ? String(format: "%.1f mi", km / 1.609344) : String(format: "%.1f km", km)
    }

    static func temperature(_ c: Double, fahrenheit: Bool) -> String {
        fahrenheit ? String(format: "%.0f °F", c * 9 / 5 + 32) : String(format: "%.0f °C", c)
    }

    static func efficiency(_ whPerKm: Double, miles: Bool) -> String {
        miles ? String(format: "%.0f Wh/mi", whPerKm * 1.609344) : String(format: "%.0f Wh/km", whPerKm)
    }
}

extension Array where Element == UInt8 {
    var hexString: String { map { String(format: "%02X", $0) }.joined(separator: " ") }
}

/// Quits the app after a confirmation: disconnects, ends the Live Activity, exits.
struct ExitAppButton: View {
    @EnvironmentObject var model: AppModel
    @State private var confirm = false

    var body: some View {
        Button(role: .destructive) { confirm = true } label: {
            Label("Exit energiCAN", systemImage: "power")
        }
        .confirmationDialog("Exit energiCAN?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Exit", role: .destructive) { Task { await model.quit() } }
        } message: {
            Text("This disconnects from the bike and ends the Live Activity. Charging on the bike isn't affected.")
        }
    }
}

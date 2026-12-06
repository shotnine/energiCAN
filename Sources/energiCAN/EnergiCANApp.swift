import SwiftUI
import UserNotifications

@main
struct EnergiCANApp: App {
    @StateObject private var model = AppModel()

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
                .preferredColorScheme(.dark)
                .tint(.green)
        }
    }
}

struct RootView: View {
    @AppStorage("unitsChosen") private var unitsChosen = false
    @AppStorage("riskAccepted") private var riskAccepted = false
    @AppStorage("riskNoticeEveryLaunch") private var everyLaunch = false
    /// Shown once per app launch at most, and only every launch if the user asks for that.
    @State private var noticeDoneThisLaunch = false

    private var needsNotice: Bool { !noticeDoneThisLaunch && (!riskAccepted || everyLaunch) }

    var body: some View {
        tabs
            .sheet(isPresented: Binding(get: { needsNotice || !unitsChosen }, set: { _ in })) {
                Group {
                    if needsNotice {
                        RiskNotice { riskAccepted = true; noticeDoneThisLaunch = true }
                    } else {
                        UnitsWelcome { unitsChosen = true }
                    }
                }
                .interactiveDismissDisabled()
            }
    }

    private var tabs: some View {
        TabView {
            DashboardView()
                .tabItem { Label("Dash", systemImage: "gauge.with.dots.needle.67percent") }
            SnifferView()
                .tabItem { Label("Sniffer", systemImage: "waveform.path.ecg") }
            RideView()
                .tabItem { Label("Rides", systemImage: "road.lanes") }
            DiagnosticsView()
                .tabItem { Label("Diagnostics", systemImage: "stethoscope") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}

/// The safety notice: on first launch, and on every launch only if the rider turns that on.
struct RiskNotice: View {
    var onAccept: (() -> Void)? = nil
    @AppStorage("riskNoticeEveryLaunch") private var everyLaunch = false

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

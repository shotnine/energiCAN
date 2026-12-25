import SwiftUI

// MARK: - Dashboard shell

struct DashboardView: View {
    enum Mode: Hashable { case ride, charge }

    /// Set when Ride and Charge have their own tabs, so this screen shows only one.
    var fixedMode: Mode? = nil
    /// The open tab, switched from the slim landscape bar (where the tab bar is hidden).
    @Binding var tab: AppTab

    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @AppStorage("tabs.shown") private var tabsShown = AppTab.defaultShown
    /// The ride screen's page, by id ("speed" is the dashboard). Starts on the page chosen in
    /// Settings → Ride screen → Open on ("last" = the page open when the app was last used).
    @State private var ridePage = RideLayout.startPage()
    /// The edge the next page slides in from.
    @State private var ridePageEdge: Edge = .trailing
    /// A phone held sideways: one slim bar replaces the title and tab bars.
    private var landscape: Bool { verticalSizeClass == .compact }

    @EnvironmentObject var model: AppModel
    @EnvironmentObject var transport: BLETransport
    @EnvironmentObject var elm: ELM327
    @EnvironmentObject var signals: SignalStore
    @EnvironmentObject var charging: ChargeController
    @State private var mode: Mode = .ride
    @State private var userPickedMode = false
    @AppStorage("autoChargeView") private var autoCharge = true
    @AppStorage("dash.compactHeader") private var compactHeader = false
    @AppStorage("dash.autoHideHeader") private var autoHideHeader = false
    @AppStorage("dash.autoHideSeconds") private var autoHideSeconds = 5.0
    @AppStorage("abrp.enabled") private var abrpEnabled = false
    @AppStorage("abrp.token") private var abrpToken = ""
    @AppStorage("abrp.apiKey") private var abrpKey = ""
    @AppStorage("abrp.button") private var abrpButton = true
    @AppStorage("abrp.sendDemo") private var abrpSendDemo = false

    /// The ABRP button shows once live data is set up (on, with a token and a key); in a demo only
    /// if demo data is sent too.
    private var showABRP: Bool {
        let key = abrpKey.trimmingCharacters(in: .whitespaces).isEmpty ? ABRPUploader.builtInAPIKey : abrpKey
        return abrpButton && abrpEnabled && !abrpToken.trimmingCharacters(in: .whitespaces).isEmpty
            && !key.isEmpty && (model.demo == nil || abrpSendDemo)
    }
    @State private var headerHidden = false
    @State private var reveals = 0
    @State private var error: String?

    private var current: Mode { fixedMode ?? mode }
    private var active: Bool { model.demo != nil || model.dashboardStreaming }

    var body: some View {
        NavigationStack {
            Group {
                if landscape {
                    VStack(spacing: 6) {
                        slimBar
                        if current == .ride, !signals.signals.isEmpty {
                            RideDash(page: $ridePage, edge: $ridePageEdge, landscape: .init(top: AnyView(demoControls), bottom: AnyView(footer)))
                        } else {
                            ScrollView { VStack(spacing: 16) { screen }.padding(.bottom) }
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, 6)
                } else {
                    ScrollView { VStack(spacing: 22) { screen }.padding() }
                }
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle(current == .ride ? "Ride" : "Charge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(landscape ? .hidden : .visible, for: .navigationBar)
            .toolbar(landscape ? .hidden : .visible, for: .tabBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 14) {
                        if headerHidden {
                            Button {
                                withAnimation { headerHidden = false }
                                reveals += 1
                            } label: {
                                Image(systemName: "chevron.down.circle")
                            }
                            .accessibilityLabel("Show the top controls")
                        }
                        if showABRP {
                            Button { ABRPUploader.openApp() } label: {
                                Label("ABRP", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                                    .labelStyle(.titleAndIcon)
                                    .font(.footnote.weight(.medium))
                            }
                            .accessibilityLabel("Open A Better Route Planner")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) { ConnectionButton() }
            }
            .task(id: "\(autoHideHeader)-\(active)-\(reveals)-\(signals.signals.isEmpty)") {
                // Tuck the controls away a few seconds after going live or starting a demo.
                guard autoHideHeader, active, !signals.signals.isEmpty else {
                    if headerHidden { withAnimation { headerHidden = false } }
                    return
                }
                try? await Task.sleep(for: .seconds(max(2, autoHideSeconds)))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.3)) { headerHidden = true }
            }
            .onChange(of: charging.state.session) { _, s in
                // Follow the bike: plugged in → Charge view, unplugged → Ride. A new plug-in
                // or unplug overrides an earlier manual pick.
                guard autoCharge, fixedMode == nil else { return }
                userPickedMode = false
                mode = (s == .ac || s == .dc) ? .charge : .ride
            }
            .onChange(of: ridePage) { _, p in UserDefaults.standard.set(p, forKey: RideLayout.lastPageKey) }
            .onAppear {
                guard autoCharge, fixedMode == nil, !userPickedMode else { return }
                let s = charging.state.session
                if s == .ac || s == .dc { mode = .charge }
            }
        }
    }

    /// Everything on the screen, top to bottom (portrait, and the charge screen in landscape).
    @ViewBuilder private var screen: some View {
        if signals.signals.isEmpty {
            EmptyMapCard()
            errorText
        } else {
            if !headerHidden && !landscape {
                Group {
                    if compactHeader {
                        compactRow
                    } else {
                        if fixedMode == nil { modePicker }
                        streamControl
                    }
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                // Touching the controls restarts the hide timer, so a menu isn't pulled away mid-choice.
                .simultaneousGesture(TapGesture().onEnded { reveals += 1 })
            }
            if current == .ride {
                demoControls
                RideDash(page: $ridePage, edge: $ridePageEdge)
            } else {
                ChargeDash()
            }
            footer
        }
    }

    @ViewBuilder private var demoControls: some View {
        if model.demo == .riding, let bus = model.demoBus {
            DemoRiderControls(bus: bus, showHint: !headerHidden)
        }
    }

    @ViewBuilder private var footer: some View {
        NavigationLink {
            AllSignalsView()
                .onAppear { model.detailOpen = true }
                .onDisappear { model.detailOpen = false }
        } label: {
            Label("All signals", systemImage: "square.grid.2x2")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        errorText
    }

    @ViewBuilder private var errorText: some View {
        if let error {
            Text(error).font(.footnote).foregroundStyle(.orange)
        }
    }

    // MARK: Landscape bar

    /// Tabs and live controls in one menu, page dots in the middle, the link state on the right.
    private var slimBar: some View {
        ZStack {
            if current == .ride, !signals.signals.isEmpty { RidePageDots(page: $ridePage, edge: $ridePageEdge, large: true) }
            HStack(spacing: 10) {
                slimMenu
                Spacer()
                if showABRP {
                    Button { ABRPUploader.openApp() } label: {
                        Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                            .frame(width: 40, height: 34).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Open A Better Route Planner")
                }
                if model.demo == nil, !model.dashboardStreaming, transport.isReady, !signals.signals.isEmpty {
                    Button("Go live", action: goLive)
                        .buttonStyle(.borderedProminent).controlSize(.small)
                        .disabled(elm.mode == .busy)
                }
                ConnectionButton()
                    .padding(.horizontal, 12).frame(height: 34)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }
        }
        .frame(height: 34)
    }

    private var slimMenu: some View {
        Menu {
            Section {
                ForEach(AppTab.allCases.filter { AppTab.shown(tabsShown).contains($0) && $0 != tab }) { t in
                    Button { tab = t } label: { Label(t.title, systemImage: t.icon) }
                }
            }
            if fixedMode == nil {
                Section {
                    Button {
                        mode = mode == .ride ? .charge : .ride
                        userPickedMode = true
                    } label: {
                        Label(mode == .ride ? "Charge view" : "Ride view", systemImage: mode == .ride ? "bolt.batteryblock" : "gauge.with.needle")
                    }
                }
            }
            if !signals.signals.isEmpty {
                Section {
                    if model.demo != nil {
                        Menu("Switch demo") { demoMenu }
                        Button("End demo", role: .destructive) { model.stopDemo() }
                    } else if model.dashboardStreaming {
                        Button(role: .destructive) { Task { await model.stopStreaming() } } label: {
                            Label("Stop live data", systemImage: "stop.circle")
                        }
                    } else if !transport.isReady {
                        Menu("Demo") { demoMenu }
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal")
                Text(model.demo != nil ? "Demo" : current == .ride ? "Ride" : "Charge")
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(model.demo != nil ? Color.yellow : Color.white)
            .padding(.horizontal, 12).frame(height: 34)
            .background(Color.white.opacity(0.08), in: Capsule())
            .contentShape(Capsule())
        }
        .accessibilityLabel("Menu")
    }

    private var modePicker: some View {
        Picker("View", selection: Binding(
            get: { mode },
            set: { mode = $0; userPickedMode = true; reveals += 1 }
        )) {
            Text("Ride").tag(Mode.ride)
            Text("Charge").tag(Mode.charge)
        }
        .pickerStyle(.segmented)
    }

    private var demoMenu: some View {
        ForEach(DemoBus.Scenario.allCases) { sc in
            Button(sc.label) { Task { await model.startDemo(sc) } }
        }
    }

    private func goLive() {
        Task {
            do { try await model.startDashboardStream(); error = nil }
            catch { self.error = error.localizedDescription }
        }
    }

    /// Ride/Charge and the live or demo control on one line.
    private var compactRow: some View {
        HStack(spacing: 10) {
            if fixedMode == nil { modePicker.frame(maxWidth: 200) }
            Spacer(minLength: 0)
            if let demo = model.demo {
                Menu {
                    Section("Switch demo") { demoMenu }
                    Button("End demo", role: .destructive) { model.stopDemo() }
                } label: {
                    Label("Demo · \(demo.label)", systemImage: "play.rectangle")
                        .font(.footnote.weight(.semibold)).foregroundStyle(.yellow)
                        .lineLimit(1)
                }
            } else if model.dashboardStreaming {
                LiveIndicator()
                Button("Stop") { Task { await model.stopStreaming() } }
                    .buttonStyle(.bordered)
            } else if transport.isReady {
                Button("Go live", action: goLive)
                    .buttonStyle(.borderedProminent)
                    .disabled(elm.mode == .busy)
            } else {
                Menu("Demo") { demoMenu }
                    .buttonStyle(.bordered)
            }
        }
    }

    private var streamControl: some View {
        HStack {
            if let demo = model.demo {
                Label("Demo · \(demo.label)", systemImage: "play.rectangle")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.yellow)
                Spacer()
                Menu("Switch") { demoMenu }
                Button("End demo") { model.stopDemo() }
                    .buttonStyle(.bordered)
            } else if model.dashboardStreaming {
                LiveIndicator()
                Spacer()
                Button("Stop") { Task { await model.stopStreaming() } }
                    .buttonStyle(.bordered)
            } else {
                Text(transport.isReady ? "Dongle connected" : "Dongle not connected")
                    .font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Button("Go live", action: goLive)
                .buttonStyle(.borderedProminent)
                .disabled(!transport.isReady || elm.mode == .busy)
                if !transport.isReady {
                    Menu("Demo") { demoMenu }
                        .buttonStyle(.bordered)
                }
            }
        }
    }
}

/// The demo's virtual throttle, brake and hazards. Signals are tapped beside the speed,
/// and the bike is leaned by dragging it on the tilt page.
private struct DemoRiderControls: View {
    @ObservedObject var bus: DemoBus
    var showHint = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Demo ride", selection: $bus.manual) {
                Text("Scripted ride").tag(false)
                Text("Throttle").tag(true)
            }
            .pickerStyle(.segmented)
            if bus.manual {
                HStack(spacing: 10) {
                    Image(systemName: "bolt.fill").foregroundStyle(Palette.drive)
                    Slider(value: $bus.throttle, in: 0...1)
                        .accessibilityLabel("Throttle")
                    Text(String(format: "%.0f%%", bus.throttle * 100))
                        .font(.callout.monospacedDigit().weight(.semibold))
                        .frame(width: 46, alignment: .trailing)
                }
                HStack(spacing: 10) {
                    Text("Hold to brake")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(bus.braking ? .white : Palette.hot)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Palette.hot.opacity(bus.braking ? 0.9 : 0.18), in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { _ in if !bus.braking { bus.braking = true; bus.throttle = 0 } }
                            .onEnded { _ in bus.braking = false })
                        .accessibilityAddTraits(.isButton)
                    Button("Close") { bus.throttle = 0 }
                        .buttonStyle(.bordered)
                    hazardButton
                }
            } else {
                HStack {
                    Text("The bike rides itself. Switch to Throttle to ride it.")
                        .font(.caption).foregroundStyle(Palette.dim)
                    Spacer()
                    hazardButton
                }
            }
            if showHint {
                Text("Tap beside the speed to signal. Drag the bike on the tilt page to lean it.")
                    .font(.caption2).foregroundStyle(Palette.dim)
            }
        }
        .padding(12)
        .background(Color.yellow.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
    }

    private var hazardButton: some View {
        Button { bus.toggleHazards() } label: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(bus.leftSignal && bus.rightSignal ? .orange : Palette.dim)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("Hazard lights")
    }
}

/// "● Live · 312 fps": a steady pulse that doesn't flicker when the adapter switches filters.
private struct LiveIndicator: View {
    @EnvironmentObject var frames: FrameStore
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(Color.green).frame(width: 8, height: 8)
                .opacity(pulse ? 1 : 0.35)
                .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
            Text("Live").font(.footnote.weight(.semibold)).foregroundStyle(.green)
            Text(String(format: "%.0f fps", frames.framesPerSecond))
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .onAppear { pulse = true }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Live data")
    }
}

// MARK: - Shared building blocks

private enum Palette {
    static let drive = Color.green
    static let regen = Color.cyan
    static let low = Color.cyan
    static let high = Color.orange
    static let hot = Color.red
    static let dim = Color.white.opacity(0.45)
}

/// A large number with its unit tucked beside the baseline.
private struct Readout: View {
    let value: String
    let unit: String
    var size: CGFloat = 64
    var color: Color = .white

    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: 6) {
            Text(value)
                .font(.system(size: size, weight: .heavy, design: .rounded).monospacedDigit())
                .foregroundStyle(color)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(unit)
                .font(.system(size: max(14, size * 0.28), weight: .semibold, design: .rounded))
                .foregroundStyle(Palette.dim)
        }
    }
}

private struct Stat: View {
    let title: String
    let value: String
    var color: Color = .white
    /// Tapping runs this (used to flip units).
    var onTap: (() -> Void)? = nil

    var body: some View {
        if let onTap {
            content.contentShape(Rectangle()).onTapGesture(perform: onTap)
                .accessibilityAddTraits(.isButton).accessibilityHint("Switches what it shows")
        } else {
            content
        }
    }

    private var content: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(.title3, design: .rounded).weight(.bold).monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(title).font(.caption).foregroundStyle(Palette.dim)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Horizontal battery with the percentage inside.
private struct BatteryBar: View {
    let soc: Double?
    var height: CGFloat = 80

    var body: some View {
        let f = min(max((soc ?? 0) / 100, 0), 1)
        let fill: Color = (soc ?? 100) < 15 ? .red : (soc ?? 100) < 30 ? .orange : Palette.drive
        HStack(spacing: 4) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.3), lineWidth: 3)
                    RoundedRectangle(cornerRadius: 10)
                        .fill(fill.gradient)
                        .frame(width: max(0, (geo.size.width - 12) * f))
                        .padding(6)
                        .animation(.easeOut(duration: 0.4), value: f)
                    Text(soc.map { String(format: "%.0f%%", $0) } ?? "–")
                        .font(.system(size: height * 0.5, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.5), radius: 3)
                        .frame(maxWidth: .infinity)
                }
            }
            RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.3)).frame(width: 8, height: height * 0.375)
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Battery \(soc.map { String(format: "%.0f percent", $0) } ?? "unknown")")
    }
}

/// The battery bar, tapped to match it to the dash. A hint says so until it's been opened or dismissed once.
private struct BatteryBlock: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var signals: SignalStore
    var height: CGFloat = 80
    @AppStorage("soc.matchHintDone") private var hintDone = false
    @State private var matching = false

    var body: some View {
        let soc = signals.value(for: .soc)
        VStack(spacing: 6) {
            BatteryBar(soc: soc, height: height)
                .contentShape(Rectangle())
                .onTapGesture(perform: open)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Match it to the bike's dash")
            if !hintDone, soc != nil {
                HStack(spacing: 4) {
                    Button("Doesn't match your dash? Tap the battery.", action: open)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { withAnimation { hintDone = true } } label: {
                        Image(systemName: "xmark").frame(width: 36, height: 28).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Dismiss hint")
                }
                .buttonStyle(.plain)
                .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .sheet(isPresented: $matching) { MatchDashSheet() }
    }

    private func open() {
        // A stray touch while riding shouldn't cover the dash.
        guard model.demo != nil || (model.currentSpeedKmh ?? 0) < 5 else { return }
        hintDone = true
        matching = true
    }
}

/// Power from regen (left, cyan) to drive (right, green), centred on zero.
private struct PowerBar: View {
    let kw: Double?
    var maxDrive: Double = 110
    var maxRegen: Double = 40

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let zero = w * maxRegen / (maxDrive + maxRegen)
            let p = kw ?? 0
            let len = p >= 0 ? (w - zero) * min(p / maxDrive, 1) : zero * min(-p / maxRegen, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.1))
                Rectangle()
                    .fill(p >= 0 ? Palette.drive : Palette.regen)
                    .frame(width: len)
                    .offset(x: p >= 0 ? zero : zero - len)
                    .animation(.easeOut(duration: 0.2), value: p)
                Rectangle().fill(Color.white.opacity(0.6)).frame(width: 2).offset(x: zero - 1)
            }
            .clipShape(Capsule())
        }
        .frame(height: 10)
    }
}

/// Cell balance: the spread, which cells are lowest/highest, and pack temperatures.
private struct CellPanel: View {
    @AppStorage("useFahrenheit") private var useFahrenheit = false
    @EnvironmentObject var signals: SignalStore

    var body: some View {
        let lo = signals.value(for: .cellMin)
        let hi = signals.value(for: .cellMax)
        let spread: Double? = (lo != nil && hi != nil) ? (hi! - lo!) * 1000 : nil
        VStack(spacing: 14) {
            HStack(alignment: .center, spacing: 16) {
                VStack(spacing: 0) {
                    Readout(value: spread.map { String(format: "%.0f", $0) } ?? "–", unit: "mV", size: 52,
                            color: spreadColor(spread))
                    Text("cell spread").font(.caption).foregroundStyle(Palette.dim)
                }
                VStack(alignment: .leading, spacing: 6) {
                    cellLine("Low", index: signals.value(for: .cellMinIndex), volts: lo, color: Palette.low)
                    cellLine("High", index: signals.value(for: .cellMaxIndex), volts: hi, color: Palette.high)
                    if let avg = signals.value(for: .cellAvg) {
                        Text(String(format: "Avg %.3f V", avg))
                            .font(.footnote.monospacedDigit()).foregroundStyle(Palette.dim)
                    }
                }
            }
            HStack {
                Stat(title: "Battery low", value: temp(signals.value(for: .batteryTempLow)), color: Palette.low,
                     onTap: { useFahrenheit.toggle() })
                Stat(title: "Battery high", value: temp(signals.value(for: .batteryTemp)), color: Palette.high,
                     onTap: { useFahrenheit.toggle() })
                Stat(title: "Motor", value: temp(signals.value(for: .motorTemp)), onTap: { useFahrenheit.toggle() })
            }
        }
        .padding()
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
    }

    private func cellLine(_ title: String, index: Double?, volts: Double?, color: Color) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.caption).foregroundStyle(Palette.dim).frame(width: 32, alignment: .leading)
            Text(index.map { String(format: "#%.0f", $0) } ?? "#–")
                .font(.callout.monospacedDigit()).foregroundStyle(Palette.dim)
            Text(volts.map { String(format: "%.3f V", $0) } ?? "–")
                .font(.system(.title3, design: .rounded).weight(.bold).monospacedDigit())
                .foregroundStyle(color)
        }
    }

    private func spreadColor(_ mv: Double?) -> Color {
        guard let mv else { return .white }
        return mv < 20 ? Palette.drive : mv < 50 ? .yellow : Palette.high
    }

    private func temp(_ c: Double?) -> String {
        c.map { Units.temperature($0, fahrenheit: useFahrenheit) } ?? "–"
    }
}

private struct RangeRow: View {
    @EnvironmentObject var signals: SignalStore
    @EnvironmentObject var model: AppModel
    @AppStorage("useMiles") private var useMiles = false
    @AppStorage("range.conservative") private var conservative = false
    @AppStorage("range.basis") private var basis = "recent"
    @AppStorage("range.speedKmh") private var fixedKmh = 110.0
    @AppStorage("range.reserve") private var reserve = 10.0

    var body: some View {
        HStack {
            if conservative {
                Stat(title: "Range (safe)", value: conservativeKm.map(km) ?? "–", onTap: { useMiles.toggle() })
            } else {
                Stat(title: "Range", value: signals.value(for: .range).map(km) ?? "–", onTap: { useMiles.toggle() })
            }
            Stat(title: "Consumption", value: consumption, color: Palette.regen)
            Stat(title: "Odometer", value: signals.value(for: .odometer).map {
                useMiles ? String(format: "%.0f mi", $0 / 1.609344) : String(format: "%.0f km", $0)
            } ?? "–", onTap: { useMiles.toggle() })
        }
    }

    private func km(_ v: Double) -> String {
        useMiles ? String(format: "%.0f mi", v / 1.609344) : String(format: "%.0f km", v)
    }

    private var conservativeKm: Double? {
        guard let e = model.remainingKWh else { return nil }
        let speed = basis == "fixed" ? fixedKmh : (model.recent.avgMovingSpeedKmh ?? fixedKmh)
        return RangeEstimator.estimate(.init(energyKWh: e, speedKmh: speed,
                                             measuredWhPerKm: model.recent.whPerKm,
                                             reservePct: reserve))?.km
    }

    private var consumption: String {
        // The bike saturates this (~65) when stopped or coasting; hide that.
        guard let c = signals.value(for: .consumption), c > 0, c < 60 else { return "–" }
        return useMiles ? String(format: "%.0f Wh/mi", c * 10 * 1.609344) : String(format: "%.1f kWh/100", c)
    }
}

/// "Range at 60 · 90 · 120": how far the energy left goes at steady speeds (optional).
private struct RangeAtSpeeds: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var signals: SignalStore
    @AppStorage("useMiles") private var useMiles = false
    @AppStorage("range.atSpeeds") private var enabled = false
    @AppStorage("range.atSpeed1") private var s1 = 60.0
    @AppStorage("range.atSpeed2") private var s2 = 90.0
    @AppStorage("range.atSpeed3") private var s3 = 120.0

    var body: some View {
        if enabled {
            let _ = signals.readings.count   // refresh with new data
            HStack {
                ForEach(Array(Set([s1, s2, s3])).sorted(), id: \.self) { v in
                    Stat(title: "at " + (useMiles ? String(format: "%.0f mph", v / 1.609344) : String(format: "%.0f km/h", v)),
                         value: model.rangeKm(atSpeedKmh: v).map {
                             useMiles ? String(format: "%.0f mi", $0 / 1.609344) : String(format: "%.0f km", $0)
                         } ?? "–",
                         onTap: { useMiles.toggle() })
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Range at set speeds")
        }
    }
}

// MARK: - Ride view

/// The ride screen's swipe pages: the speed, then the optional ones in the rider's order.
private struct RidePageDots: View {
    @Binding var page: String
    @Binding var edge: Edge
    /// Bigger touch targets, for the landscape bar.
    var large = false
    @AppStorage("ride.tripPage") private var tripPage = true
    @AppStorage("ride.tiltPage") private var tiltPage = true
    @AppStorage("ride.countersPage") private var countersPage = true
    @AppStorage("ride.pageOrder") private var pageOrder = ""

    var body: some View {
        let list = RideLayout.visiblePages(order: pageOrder, trip: tripPage, counters: countersPage, tilt: tiltPage)
        let count = list.count
        let current = list.firstIndex(of: page) ?? list.firstIndex(of: "speed") ?? 0
        if count > 1 {
            HStack(spacing: large ? 0 : 8) {
                ForEach(0..<count, id: \.self) { i in
                    Capsule().fill(i == current ? Color.white : Palette.dim.opacity(0.5))
                        .frame(width: i == current ? 22 : 8, height: 8)
                        .padding(.horizontal, large ? 10 : 0)
                        .frame(height: large ? 34 : 8)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            guard i != current else { return }
                            RidePager.go(to: list[i], forward: i > current, page: $page, edge: $edge)
                        }
                }
            }
            .accessibilityElement().accessibilityLabel("Page \(current + 1) of \(count)")
        }
    }
}

private struct RideDash: View {
    /// Landscape only: what goes above and below the scrolling blocks.
    struct Extras { let top: AnyView; let bottom: AnyView }

    @Binding var page: String
    @Binding var edge: Edge
    /// How far the current page has been dragged sideways, and whether this drag is a page swipe.
    @State private var dragX: CGFloat = 0
    /// Set when the phone is sideways: this view then fills the screen and scrolls by itself.
    var landscape: Extras? = nil

    @EnvironmentObject var model: AppModel
    @EnvironmentObject var signals: SignalStore
    @EnvironmentObject var rides: RideTracker
    @EnvironmentObject var charging: ChargeController
    @AppStorage("useMiles") private var useMiles = false
    @AppStorage("ride.showStand") private var showStand = true
    @AppStorage("ride.showParkAssist") private var showParkAssist = true
    @AppStorage("ride.showAge") private var showAge = true
    @AppStorage("ride.showGo") private var showGo = true
    @AppStorage("ride.lockReminder") private var lockReminder = false
    @AppStorage("ride.regenGreen") private var regenGreen = true
    @AppStorage("ride.drawWarm") private var drawWarm = true
    @AppStorage("ride.tripPage") private var tripPage = true
    @AppStorage("ride.tiltPage") private var tiltPage = true
    @AppStorage("ride.throttleCorner") private var throttleCorner = "topTrailing"
    @AppStorage("ride.rpmCorner") private var rpmCorner = "off"
    @AppStorage("ride.showBlinkers") private var showBlinkers = true
    @AppStorage("ride.countersPage") private var countersPage = true
    @AppStorage("ride.layout") private var layoutOrder = ""
    @AppStorage("ride.layoutHidden") private var layoutHidden = ""
    @AppStorage(LandscapeLayout.key) private var landStored = ""
    @AppStorage(LandscapeLayout.hiddenKey) private var landHidden = LandscapeLayout.sameAsPortrait
    @AppStorage("ride.pageOrder") private var pageOrder = ""
    @AppStorage("speedSource") private var speedSource = "dash"
    @AppStorage("ride.showSpeedSource") private var showSpeedSource = true
    @AppStorage("ride.pinned") private var pinnedRaw = ""
    @AppStorage("ride.sigWidths") private var sigWidths = ""
    @AppStorage("blinker.edge") private var blinkEdge = false
    @State private var editingLayout = false
    @State private var showSOCCheck = false
    @AppStorage("landscape.columns") private var landscapeColumns = 2
    @EnvironmentObject var counters: CounterStore
    @EnvironmentObject var batteryAlerts: BatteryAlertStore

    /// Landscape with columns has its own layout; one column uses the portrait one.
    private var sideways: Bool { landscape != nil && landscapeColumns > 1 }

    private var land: LandscapeLayout {
        LandscapeLayout(stored: landStored, portrait: RideLayout.items(order: layoutOrder, pinned: pinnedRaw))
    }

    private var hiddenBlocks: Set<String> {
        sideways ? LandscapeLayout.hidden(landHidden, portrait: layoutHidden) : Set(layoutHidden.split(separator: ",").map(String.init))
    }

    private func changeLand(_ change: (inout LandscapeLayout) -> Void) {
        var l = land
        change(&l)
        withAnimation { landStored = l.stored }
    }

    private var pages: [String] {
        RideLayout.visiblePages(order: pageOrder, trip: tripPage, counters: countersPage, tilt: tiltPage)
    }

    var body: some View {
        let list = pages
        let current = list.contains(page) ? page : "speed"
        let index = list.firstIndex(of: current) ?? 0
        VStack(spacing: 10) {
            if landscape == nil { RidePageDots(page: $page, edge: $edge) }
            Group {
                switch current {
                case "trip": scrolling { TripPage() }
                case "tilt": scrolling { TiltPage() }
                case "counters": scrolling { CountersPage() }
                default:
                    if !sideways { scrolling { speedPage } }
                    else if editingLayout { landscapeEditor }
                    else { landscapeSpeedPage }
                }
            }
            .offset(x: dragX)
            .id(current)
            .transition(RidePager.transition(edge))
        }
        .overlay(alignment: .top) {
            if let msg = batteryAlerts.message ?? counters.dueMessage {
                Button {
                    withAnimation {
                        if batteryAlerts.message != nil { batteryAlerts.message = nil } else { counters.dueMessage = nil }
                    }
                } label: {
                    Label(msg, systemImage: "bell.badge.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(Color.yellow, in: Capsule())
                }
                .buttonStyle(.plain)
                .transition(.move(edge: .top).combined(with: .opacity))
                .accessibilityHint("Dismisses the reminder")
            }
        }
        .contentShape(Rectangle())
        .modifier(PageSwipe(enabled: !editingLayout && list.count > 1,
                            changed: { dx in
                                let atEnd = (dx > 0 && index == 0) || (dx < 0 && index == list.count - 1)
                                // Past the first or last page the page resists, like the system's.
                                dragX = atEnd ? dx / (1 + abs(dx) / 60) : dx
                            },
                            ended: { dx, flung in
                                let goNext = (dx < -80 || flung < -220) && index < list.count - 1
                                let goBack = (dx > 80 || flung > 220) && index > 0
                                if goNext || goBack {
                                    RidePager.go(to: list[index + (goNext ? 1 : -1)], forward: goNext, page: $page, edge: $edge) {
                                        dragX = 0
                                    }
                                } else {
                                    withAnimation(RidePager.spring) { dragX = 0 }
                                }
                            }))
    }

    /// In landscape each page scrolls by itself; in portrait the whole screen already does.
    @ViewBuilder
    private func scrolling<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        if let landscape {
            ScrollView {
                VStack(spacing: 16) { landscape.top; content(); landscape.bottom }.padding(.bottom)
            }
        } else {
            content()
        }
    }

    /// Landscape: the left side stays put, its speed sized to fit the height; the right side scrolls.
    /// A battery at the bottom right stays in view below the scrolling part.
    private var landscapeSpeedPage: some View {
        let power = model.currentPowerKW
        let hidden = hiddenBlocks, layout = land
        let left = RideLayout.rows(layout.left.filter { !hidden.contains($0) }, widths: sigWidths)
        var rest = layout.right.filter { !hidden.contains($0) }
        let batteryLast = rest.last == "battery"
        if batteryLast { rest.removeLast() }
        let right = LandscapeLayout.columns(RideLayout.rows(rest, widths: sigWidths), count: landscapeColumns - 1)
        return ColumnSplit(units: (left.isEmpty ? [] : [1]) + [right.count]) {
            if !left.isEmpty {
                // The biggest speed that fits; if nothing does (many blocks), the column scrolls.
                ViewThatFits(in: .vertical) {
                    cockpit(left, power: power, speedSize: 150)
                    cockpit(left, power: power, speedSize: 125)
                    cockpit(left, power: power, speedSize: 100)
                    ScrollView { cockpit(left, power: power, speedSize: 100) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            VStack(spacing: 10) {
                ScrollView {
                    VStack(spacing: 14) {
                        landscape?.top
                        HStack(alignment: .top, spacing: 20) {
                            ForEach(right.indices, id: \.self) { c in
                                VStack(spacing: 14) {
                                    ForEach(right[c], id: \.self) { rowView($0, power: power, speedSize: 100, batteryHeight: 52) }
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                        landscape?.bottom
                    }
                    .padding(.bottom, batteryLast ? 0 : 16)
                }
                .scrollIndicators(.hidden)
                if batteryLast { rowView(["battery"], power: power, batteryHeight: 52).padding(.bottom, 6) }
            }
        }
        .sheet(isPresented: $showSOCCheck) { MatchDashSheet() }
    }

    /// Rearranging in landscape: the two sides next to each other, as they'll appear.
    private var landscapeEditor: some View {
        let power = model.currentPowerKW
        let hidden = hiddenBlocks, layout = land
        return ScrollView {
            VStack(spacing: 12) {
                HStack(spacing: 16) {
                    Label("Landscape layout. Drag blocks, or use the arrows.", systemImage: "hand.draw")
                        .font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset") { withAnimation { landStored = ""; landHidden = LandscapeLayout.sameAsPortrait } }
                        .font(.footnote)
                    Button("Done") { withAnimation { editingLayout = false } }
                        .buttonStyle(.borderedProminent)
                }
                HStack(alignment: .top, spacing: 20) {
                    editorSide("Left: stays put", layout.left, hidden: hidden, power: power)
                    editorSide(layout.right.last == "battery" ? "Right: scrolls, battery stays at the bottom" : "Right: scrolls",
                               layout.right, hidden: hidden, power: power)
                }
            }
            .padding(.bottom)
        }
    }

    private func editorSide(_ title: String, _ items: [String], hidden: Set<String>, power: Double?) -> some View {
        VStack(spacing: 10) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(items, id: \.self) { editableBlock($0, items: items, hidden: hidden.contains($0), power: power) }
        }
        .frame(maxWidth: .infinity)
    }

    private func cockpit(_ rows: [[String]], power: Double?, speedSize: CGFloat) -> some View {
        VStack(spacing: 10) {
            ForEach(rows, id: \.self) { row in
                if row == ["speed"] {
                    // Takes the spare height, so the speed sits centred between the blocks around it.
                    VStack(spacing: 0) { rowView(row, power: power, speedSize: speedSize) }
                        .frame(maxHeight: .infinity)
                } else {
                    rowView(row, power: power, batteryHeight: 52)
                }
            }
        }
        .padding(.bottom, 6)
    }

    private var speedPage: some View {
        let power = model.currentPowerKW
        let items = RideLayout.items(order: layoutOrder, pinned: pinnedRaw)
        let hidden = Set(layoutHidden.split(separator: ",").map(String.init))
        return VStack(spacing: 16) {
            if editingLayout {
                HStack {
                    Label(landscape == nil ? "Portrait layout. Drag blocks, or use the arrows." : "Drag blocks, or use the arrows", systemImage: "hand.draw")
                        .font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button("Done") { withAnimation { editingLayout = false } }
                        .buttonStyle(.borderedProminent)
                }
                ForEach(items, id: \.self) { id in
                    editableBlock(id, items: items, hidden: hidden.contains(id), power: power)
                }
                Button("Reset layout") { withAnimation { layoutOrder = ""; layoutHidden = "" } }
                    .font(.footnote)
            } else {
                // Consecutive pinned signals share rows according to their widths.
                let rows = RideLayout.rows(items.filter { !hidden.contains($0) }, widths: sigWidths)
                ForEach(rows, id: \.self) { rowView($0, power: power) }
            }
        }
        .sheet(isPresented: $showSOCCheck) { MatchDashSheet() }
    }

    @ViewBuilder
    private func rowView(_ row: [String], power: Double?, speedSize: CGFloat = 150, batteryHeight: CGFloat = 80) -> some View {
        if row.count == 1 && !row[0].hasPrefix("sig:") {
            section(row[0], power: power, speedSize: speedSize, batteryHeight: batteryHeight)
                .contextMenu { blockMenu(row[0]) }
        } else {
            FractionRow(fractions: row.map { 1 / CGFloat(RideLayout.width(of: $0, in: sigWidths)) }) {
                ForEach(row, id: \.self) { id in
                    section(id, power: power)
                        .contextMenu { blockMenu(id) }
                }
            }
        }
    }

    /// The hold menu on a block (the system menu keeps scrolling smooth).
    @ViewBuilder
    private func blockMenu(_ id: String) -> some View {
        Button { withAnimation { editingLayout = true } } label: {
            Label("Rearrange screen", systemImage: "rectangle.3.group")
        }
        if id == "battery" {
            Button { showSOCCheck = true } label: { Label("Match battery % to the dash", systemImage: "battery.75percent") }
        }
        if id == "speed" {
            Picker("Speed from", selection: $speedSource) {
                ForEach(AppModel.speedSources, id: \.id) { Text($0.name).tag($0.id) }
            }
        }
        if id.hasPrefix("sig:") {
            widthPicker(id)
            if sideways { Button { toggleHidden(id) } label: { Label("Hide in landscape", systemImage: "eye.slash") } }
            Button(role: .destructive) { unpin(id) } label: { Label("Remove from ride screen", systemImage: "pin.slash") }
        } else {
            Button { toggleHidden(id) } label: { Label(sideways ? "Hide in landscape" : "Hide", systemImage: "eye.slash") }
        }
    }

    private func widthPicker(_ id: String) -> some View {
        Picker("Width", selection: Binding(
            get: { RideLayout.width(of: id, in: sigWidths) },
            set: { sigWidths = RideLayout.setWidth($0, of: id, in: sigWidths) }
        )) {
            Text("Full width").tag(1)
            Text("Half").tag(2)
            Text("Third").tag(3)
            Text("Quarter").tag(4)
        }
    }

    private func unpin(_ id: String) {
        guard let u = UUID(uuidString: String(id.dropFirst(4))) else { return }
        withAnimation {
            RideLayout.setPinned(RideLayout.pinned().filter { $0 != u })
            pinnedRaw = UserDefaults.standard.string(forKey: "ride.pinned") ?? ""
        }
    }

    private func toggleHidden(_ id: String) {
        withAnimation {
            let h = hiddenBlocks.symmetricDifference([id]).sorted().joined(separator: ",")
            if sideways { landHidden = h } else { layoutHidden = h }
        }
    }

    /// A block in layout-editing mode: name bar with move / hide controls, draggable.
    private func editableBlock(_ id: String, items: [String], hidden: Bool, power: Double?) -> some View {
        let i = items.firstIndex(of: id) ?? 0
        let isSignal = id.hasPrefix("sig:")
        return VStack(spacing: 8) {
            HStack(spacing: 14) {
                Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                Text(blockName(id)).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer()
                if id == "speed" {
                    Menu {
                        Picker("Speed from", selection: $speedSource) {
                            ForEach(AppModel.speedSources, id: \.id) { Text($0.name).tag($0.id) }
                        }
                    } label: { Image(systemName: "gauge.with.needle") }
                    .accessibilityLabel("Speed source")
                }
                if isSignal {
                    Menu { widthPicker(id) } label: { Image(systemName: "arrow.left.and.right.square") }
                        .accessibilityLabel("Width")
                }
                Button { move(id, by: -1, items: items) } label: { Image(systemName: "arrow.up") }
                    .disabled(i == 0).accessibilityLabel("Move up")
                Button { move(id, by: 1, items: items) } label: { Image(systemName: "arrow.down") }
                    .disabled(i == items.count - 1).accessibilityLabel("Move down")
                if sideways {
                    let onLeft = land.left.contains(id)
                    Button { changeLand { $0.switchSide(id) } } label: { Image(systemName: onLeft ? "arrow.right" : "arrow.left") }
                        .accessibilityLabel(onLeft ? "Move to the right side" : "Move to the left side")
                }
                Button {
                    if isSignal && !sideways { unpin(id) } else { toggleHidden(id) }
                } label: {
                    Image(systemName: isSignal && !sideways ? "xmark.circle" : hidden ? "eye.slash" : "eye")
                }
                .accessibilityLabel(isSignal && !sideways ? "Remove from ride screen" : hidden ? "Show" : "Hide")
            }
            .buttonStyle(.borderless)
            section(id, power: power, speedSize: sideways ? 70 : 150, batteryHeight: sideways ? 52 : 80)
                .frame(minHeight: 24)
                .allowsHitTesting(false)
                .opacity(hidden ? 0.25 : 0.8)
        }
        .padding(10)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.green.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        .draggable(id) { Text(blockName(id)).padding(8).background(.thinMaterial, in: Capsule()) }
        .dropDestination(for: String.self) { dropped, _ in
            if sideways, let from = dropped.first, from != id {
                changeLand { $0.drop(from, onto: id) }
                return true
            }
            guard let from = dropped.first, from != id, items.contains(from) else { return false }
            let fromIndex = items.firstIndex(of: from) ?? 0
            let toIndex = items.firstIndex(of: id) ?? 0
            var list = items
            list.removeAll { $0 == from }
            let target = list.firstIndex(of: id) ?? list.count
            // Dropped onto a lower block: goes after it; onto a higher one: before it.
            list.insert(from, at: fromIndex < toIndex ? target + 1 : target)
            withAnimation { layoutOrder = list.joined(separator: ",") }
            return true
        }
    }

    private func move(_ id: String, by delta: Int, items: [String]) {
        if sideways { changeLand { $0.move(id, by: delta) }; return }
        var list = items
        guard let i = list.firstIndex(of: id) else { return }
        let j = min(max(i + delta, 0), list.count - 1)
        list.swapAt(i, j)
        withAnimation { layoutOrder = list.joined(separator: ",") }
    }

    private func blockName(_ id: String) -> String {
        if id.hasPrefix("sig:"), let u = UUID(uuidString: String(id.dropFirst(4))) {
            return signals.signals.first { $0.id == u }?.name ?? "Signal"
        }
        return RideLayout.name(id)
    }

    @ViewBuilder
    /// A charge cable is in (or a charge session is running). The ride-state frames aren't read
    /// while charging, and the bike changes them on plug-in, so the ride screen says so instead.
    private var pluggedIn: Bool {
        let s = charging.state
        return s.session == .ac || s.session == .dc
    }

    private var indicatorBlock: some View {
        VStack(spacing: 0) {
            if pluggedIn {
                let s = charging.state
                indicator(s.session == .dc ? "PLUGGED IN · DC CHARGING" : "PLUGGED IN · AC CHARGING",
                          icon: "powerplug.fill", color: Palette.drive, since: Date().timeIntervalSince1970, age: false)
                    .accessibilityLabel("Charge cable plugged in")
            } else {
                if showParkAssist && model.parkAssist != .off {
                    let rev = model.parkAssist == .reverse
                    indicator(rev ? "REVERSE" : "CREEP FORWARD",
                              icon: rev ? "arrow.uturn.backward.circle.fill" : "tortoise.fill",
                              color: rev ? .orange : .yellow, since: model.substateTime)
                        .accessibilityLabel(rev ? "Reverse mode" : "Creep forward mode")
                }
                if showGo && model.inGo && model.parkAssist == .off && !model.standDown {
                    indicator("GO", icon: "checkmark.circle.fill", color: .green, since: model.standTime)
                        .accessibilityLabel("Bike is in Go mode")
                }
                if showStand && model.standDown {
                    indicator("KICKSTAND DOWN", icon: "exclamationmark.triangle.fill",
                              color: .orange, since: model.standTime)
                }
            }
        }
    }

    @ViewBuilder
    private func speedBlock(size: CGFloat) -> some View {
            if lockReminder && model.needsLockCheck {
                Button {
                    withAnimation { model.needsLockCheck = false }
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "lock.trianglebadge.exclamationmark")
                            .font(.system(size: 64, weight: .bold))
                            .symbolRenderingMode(.multicolor)
                        Text("Disc lock removed?").font(.title2.weight(.heavy))
                        Text("Tap to confirm").font(.footnote).foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.yellow)
                    .frame(maxWidth: .infinity, minHeight: 150)
                    .background(Color.yellow.opacity(0.12), in: RoundedRectangle(cornerRadius: 20))
                    .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.yellow.opacity(0.5), lineWidth: 2))
                }
                .buttonStyle(.plain)
                .padding(.vertical, 6)
                .accessibilityLabel("Disc lock removed? Tap to confirm")
            } else if model.idleExpired || model.idleCountdown != nil {
                IdleCountdown()
            } else {
                Readout(value: speedText, unit: useMiles ? "mph" : "km/h", size: size)
                    .frame(maxWidth: .infinity)
                    .background { if showBlinkers && blinkEdge { EdgeFlash() } }
                    .overlay {
                        if showBlinkers { BlinkerArrows() }
                    }
                    .overlay(alignment: .topLeading) { cornerReadouts("topLeading") }
                    .overlay(alignment: .topTrailing) { cornerReadouts("topTrailing") }
                    .overlay(alignment: .bottomLeading) { cornerReadouts("bottomLeading") }
                    .overlay(alignment: .bottomTrailing) { cornerReadouts("bottomTrailing") }
                    .contentShape(Rectangle())
                    .onTapGesture { useMiles.toggle() }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Tap to switch between km/h and mph. Hold to rearrange the screen.")
                if showSpeedSource {
                    Text(AppModel.speedSources.first { $0.id == speedSource }?.name.lowercased() ?? "")
                        .font(.caption2).foregroundStyle(Palette.dim)
                        .padding(.top, -6)
                }
            }
    }

    /// One rearrangeable block of the speed page (Settings → Arrange ride screen).
    @ViewBuilder
    private func section(_ id: String, power: Double?, speedSize: CGFloat = 150, batteryHeight: CGFloat = 80) -> some View {
        switch id {
        case "modes": ModeStrip()
        case "indicators": indicatorBlock
        case "speed": speedBlock(size: speedSize)
        case "power":
            HStack(alignment: .lastTextBaseline, spacing: 0) {
                powerReadout(power: power).frame(maxWidth: .infinity)
                consumptionReadout(power: power).frame(maxWidth: .infinity)
            }
        case "powerBar":
            PowerBar(kw: power).padding(.horizontal, 8)
        case "peaks":
            HStack {
                Stat(title: "Peak", value: String(format: "%.0f kW", model.peakPowerKW), color: Palette.high)
                Stat(title: "Peak regen", value: String(format: "%.0f kW", model.peakRegenKW), color: Palette.regen)
                Button { model.resetPeaks() } label: {
                    Image(systemName: "arrow.counterclockwise").foregroundStyle(Palette.dim)
                }
                .accessibilityLabel("Reset peaks")
            }
        case "range": RangeRow()
        case "rangeAtSpeeds": RangeAtSpeeds()
        case "battery": BatteryBlock(height: batteryHeight)
        case "cells": CellPanel()
        case let sig where sig.hasPrefix("sig:"):
            if let u = UUID(uuidString: String(sig.dropFirst(4))), let def = signals.signals.first(where: { $0.id == u }) {
                SignalTile(def: def)
            }
        case "spreadLog": SpreadRecordCard()
        default: EmptyView()
        }
    }

    private func powerReadout(power: Double?) -> some View {
        Readout(value: power.map { String(format: "%.0f", abs($0)) } ?? "–",
                unit: pluggedIn && (power ?? 0) < 0 ? "kW charging" : (power ?? 0) < -0.5 ? "kW regen" : "kW",
                size: 44,
                color: pluggedIn ? Palette.drive : colour(forDraw: power))
    }

    private func consumptionReadout(power: Double?) -> some View {
        let wh = instantWhPerKm(power: power)
        return Readout(value: wh.map { String(format: "%.0f", abs(useMiles ? $0 * 1.609344 : $0)) } ?? "–",
                       unit: useMiles ? "Wh/mi" : "Wh/km",
                       size: 44,
                       color: colour(forDraw: wh.map { $0 / 150 * 50 }))  // 150 Wh/km counts as "hot"
    }

    /// A status pill, with an optional "(2 s)" showing how fresh the reading is.
    private func indicator(_ text: String, icon: String, color: Color, since: TimeInterval, age showsAge: Bool = true) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
            Text(text)
            if showAge && showsAge {
                let age = max(0, Date().timeIntervalSince1970 - since)
                Text(age < 60 ? "(\(Int(age)) s)" : "(\(Int(age / 60)) min)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .opacity(0.7)
            }
        }
        .font(.subheadline.weight(.heavy))
        .foregroundStyle(.black)
        .padding(.horizontal, 14).padding(.vertical, 7)
        .background(color, in: Capsule())
        .padding(.top, 6)
    }

    /// Wh per km right now, from power and speed; negative while regenerating.
    private func instantWhPerKm(power: Double?) -> Double? {
        guard let p = power, let v = model.currentSpeedKmh, v > 5 else { return nil }
        return p * 1000 / v
    }

    /// Regen green, draw orange (red when hard), each optional. Input is kW-equivalent.
    private func colour(forDraw kw: Double?) -> Color {
        guard let kw else { return .white }
        if kw < -0.5 { return regenGreen ? Palette.drive : .white }
        if kw > 0.5 && drawWarm { return kw >= 50 ? Palette.hot : Palette.high }
        return .white
    }

    /// The small throttle and rpm readouts sharing a corner of the speed.
    @ViewBuilder
    private func cornerReadouts(_ corner: String) -> some View {
        let throttle = throttleCorner == corner, rpm = rpmCorner == corner
        if throttle || rpm {
            VStack(alignment: corner.hasSuffix("Leading") ? .leading : .trailing, spacing: 4) {
                if throttle {
                    cornerReadout(model.throttlePct.map { String(format: "%.0f%%", $0) } ?? "–", label: "throttle")
                        .accessibilityLabel("Throttle \(Int(model.throttlePct ?? 0)) percent")
                }
                if rpm {
                    cornerReadout(model.motorRpm.map { String(format: "%.0f", $0) } ?? "–", label: "rpm")
                        .accessibilityLabel("Motor \(Int(model.motorRpm ?? 0)) rpm")
                }
            }
            .padding(6)
        }
    }

    private func cornerReadout(_ value: String, label: String) -> some View {
        VStack(spacing: 0) {
            Text(value).font(.system(.title3, design: .rounded).weight(.bold).monospacedDigit())
            Text(label).font(.caption2).foregroundStyle(Palette.dim)
        }
        .accessibilityElement(children: .ignore)
    }

    private var speedText: String {
        guard let kmh = model.currentSpeedKmh else { return "–" }
        return String(format: "%.0f", useMiles ? kmh / 1.609344 : kmh)
    }
}

/// A glow down the side of the screen on the signalling side, for peripheral vision.
private struct EdgeFlash: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("blinker.flash") private var flash = true

    var body: some View {
        let b = model.blinker
        let on = b != .off && (model.blinkLit || !flash)
        let color: Color = b == .hazard || model.blinkerAlerts.nagging ? .orange : .green
        HStack {
            glow(color, from: .leading).opacity(on && (b == .left || b == .hazard) ? 0.55 : 0)
            Spacer()
            glow(color, from: .trailing).opacity(on && (b == .right || b == .hazard) ? 0.55 : 0)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func glow(_ c: Color, from edge: UnitPoint) -> some View {
        LinearGradient(colors: [c, c.opacity(0)], startPoint: edge, endPoint: edge == .leading ? .trailing : .leading)
            .frame(width: 44)
    }
}

/// Turn-signal arrows either side of the speed, flashing in step with the click sound.
/// They turn orange and grow when the signal looks forgotten (see Turn signals in Settings).
private struct BlinkerArrows: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("blinker.flash") private var flash = true

    var body: some View {
        let b = model.blinker
        let lit = model.blinkLit || !flash
        let forgotten = b != .hazard && model.blinkerAlerts.nagging && model.blinkerAlerts.nagVisual
        let color: Color = b == .hazard || forgotten ? .orange : .green
        HStack {
            tappable(left: true) {
                arrow("arrowtriangle.left.fill", on: b == .left || b == .hazard, color: color, big: forgotten, lit: lit)
            }
            Spacer()
            tappable(left: false) {
                arrow("arrowtriangle.right.fill", on: b == .right || b == .hazard, color: color, big: forgotten, lit: lit)
            }
        }
        .padding(.horizontal, 2)
        .accessibilityElement()
        .accessibilityLabel(b == .hazard ? "Hazard lights on" : b == .left ? "Left signal on" : b == .right ? "Right signal on" : "")
        .accessibilityHidden(b == .off)
    }

    private var demoBus: DemoBus? { model.demo == .riding ? model.demoBus : nil }

    /// In the riding demo, each side is a button that works the bike's signal switch.
    @ViewBuilder
    private func tappable<Content: View>(left: Bool, @ViewBuilder _ content: () -> Content) -> some View {
        if let bus = demoBus {
            Button { bus.toggleSignal(left: left) } label: {
                content().frame(width: 56, height: 110).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(left ? "Left signal" : "Right signal")
        } else {
            content()
        }
    }

    private func arrow(_ name: String, on: Bool, color: Color, big: Bool, lit: Bool) -> some View {
        Image(systemName: name)
            .font(.system(size: big ? 44 : 32, weight: .bold))
            .foregroundStyle(on ? color : .white)
            .opacity(on ? (lit ? 1 : 0.15) : demoBus != nil ? 0.12 : 0)
    }
}

/// The dash's trip page, rebuilt from the bus: consumption graph, now/average, torque,
/// power, and the app's own trip counters.
private struct TripPage: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var signals: SignalStore
    @AppStorage("useMiles") private var useMiles = false
    @State private var confirmReset = false

    var body: some View {
        let odo = signals.value(for: .odometer)
        let t = model.trip
        VStack(spacing: 18) {
            HStack {
                Text(Date.now.formatted(date: .omitted, time: .shortened))
                    .font(.system(.title2, design: .rounded).weight(.bold).monospacedDigit())
                Spacer()
                Text(signals.value(for: .soc).map { String(format: "%.0f %%", $0) } ?? "–")
                    .font(.system(.title2, design: .rounded).weight(.bold).monospacedDigit())
                    .foregroundStyle(Palette.drive)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(consUnit).font(.caption).foregroundStyle(Palette.dim)
                ConsumptionGraph(points: t.graph.map { useMiles ? $0 * 1.609344 : $0 })
                    .frame(height: 90)
            }
            .padding(12)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))

            HStack {
                Stat(title: "Now", value: cons(instant))
                Stat(title: "Average", value: cons(t.avgKWhPer100(odo)), color: Palette.drive)
            }
            HStack {
                Stat(title: "Torque", value: torque, onTap: { useMiles.toggle() })
                Stat(title: "Power", value: model.currentPowerKW.map { String(format: "%.0f kW", $0) } ?? "–")
                Stat(title: "Throttle", value: model.throttlePct.map { String(format: "%.0f %%", $0) } ?? "–")
            }
            HStack {
                Stat(title: "Since charge", value: dist(t.sinceCharge(odo)), onTap: { useMiles.toggle() })
                Stat(title: "This ride", value: dist(t.thisRide(odo)), onTap: { useMiles.toggle() })
                Stat(title: "Last ride", value: dist(t.lastRideKm), onTap: { useMiles.toggle() })
            }
            HStack {
                Stat(title: "Trip  ↺", value: dist(t.trip(odo), decimals: 1))
                    .onLongPressGesture { confirmReset = true }
                    .accessibilityHint("Long-press to reset")
                Stat(title: "Odometer", value: dist(odo), onTap: { useMiles.toggle() })
            }
            Text("Long-press Trip to reset it. These are the app's own counters, kept from the odometer, so they only count while the app is connected.")
                .font(.caption2).foregroundStyle(Palette.dim).multilineTextAlignment(.center)
        }
        .padding()
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 18))
        .confirmationDialog("Reset trip?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset trip", role: .destructive) { model.resetTrip() }
        }
    }

    private var instant: Double? {
        guard let p = model.currentPowerKW, let v = model.currentSpeedKmh, v > 5 else { return nil }
        return p * 1000 / v / 10   // kWh/100 km
    }

    private var consUnit: String { useMiles ? "kWh/100 mi" : "kWh/100 km" }

    private func cons(_ v: Double?) -> String {
        guard let v else { return "–" }
        return String(format: "%.1f", useMiles ? v * 1.609344 : v) + (useMiles ? " /100mi" : " /100km")
    }

    private var torque: String {
        guard let nm = model.torqueNm else { return "–" }
        return useMiles ? String(format: "%.0f lb·ft", nm * 0.737562) : String(format: "%.0f Nm", nm)
    }

    private func dist(_ km: Double?, decimals: Int = 0) -> String {
        guard let km else { return "–" }
        let v = useMiles ? km / 1.609344 : km
        return String(format: "%.\(decimals)f ", v) + (useMiles ? "mi" : "km")
    }
}

/// Consumption per stretch of road, newest on the right, like the dash's graph.
private struct ConsumptionGraph: View {
    let points: [Double]

    var body: some View {
        GeometryReader { g in
            let top = max(10, (points.max() ?? 10) * 1.1)
            let bottom = min(0, points.min() ?? 0)
            let span = top - bottom
            let step = g.size.width / CGFloat(max(points.count - 1, 1))
            let y: (Double) -> CGFloat = { g.size.height * CGFloat(1 - ($0 - bottom) / span) }
            ZStack(alignment: .topLeading) {
                if bottom < 0 {
                    Path { p in p.move(to: CGPoint(x: 0, y: y(0))); p.addLine(to: CGPoint(x: g.size.width, y: y(0))) }
                        .stroke(Palette.dim.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }
                if points.count > 1 {
                    Path { p in
                        for (i, v) in points.enumerated() {
                            let pt = CGPoint(x: CGFloat(i) * step, y: y(v))
                            i == 0 ? p.move(to: pt) : p.addLine(to: pt)
                        }
                    }
                    .stroke(Palette.drive, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                } else {
                    Text("Builds up as you ride").font(.caption).foregroundStyle(Palette.dim)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }
}

/// Roll and pitch from the bike's accelerometer.
private struct TiltPage: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("ride.tilt3D") private var tilt3D = true
    @State private var maxLeft = 0.0
    @State private var maxRight = 0.0
    @State private var yaw = 150.0   // from behind and a little to the left: lean right shows as right
    @State private var dragYaw: Double?
    @State private var held: (roll: Double, pitch: Double)?
    @AppStorage(BikeLook.key) private var lookStored = ""
    @AppStorage("bike3D.lamps") private var showLamps = true
    /// The yaw when a two-finger twist began; while set, one-finger lean/pitch is paused.
    @State private var twistYaw: Double?
    @State private var smoother = TiltSmoother()

    var body: some View {
        let roll = model.rollDeg, pitch = model.pitchDeg
        VStack(spacing: 22) {
            if tilt3D {
                bike3D(roll: held?.roll ?? roll ?? 0, pitch: held?.pitch ?? pitch ?? 0)
                HStack(spacing: 16) {
                    gauge(title: "Roll", value: held?.roll ?? roll, label: (held?.roll ?? roll).map { $0 < -0.5 ? "left" : $0 > 0.5 ? "right" : "level" }, compact: true) { EmptyView() }
                    gauge(title: "Pitch", value: held?.pitch ?? pitch, label: (held?.pitch ?? pitch).map { $0 > 0.5 ? "nose down" : $0 < -0.5 ? "nose up" : "level" }, compact: true) { EmptyView() }
                }
            } else {
            HStack(spacing: 16) {
                gauge(title: "Roll", value: roll, label: roll.map { $0 < -0.5 ? "left" : $0 > 0.5 ? "right" : "level" }) {
                    // Bike seen from behind.
                    RoundedRectangle(cornerRadius: 10).fill(Palette.drive)
                        .frame(width: 22, height: 96)
                        .overlay(Circle().fill(.black).frame(width: 12).offset(y: -30))
                        .rotationEffect(.degrees(roll ?? 0))
                }
                gauge(title: "Pitch", value: pitch, label: pitch.map { $0 > 0.5 ? "nose down" : $0 < -0.5 ? "nose up" : "level" }) {
                    // Bike seen from the side.
                    HStack(spacing: 40) {
                        Circle().stroke(Palette.high, lineWidth: 5).frame(width: 30)
                        Circle().stroke(Palette.high, lineWidth: 5).frame(width: 30)
                    }
                    .overlay(Capsule().fill(Palette.high).frame(width: 84, height: 8).offset(y: -14))
                    .rotationEffect(.degrees(pitch ?? 0))
                }
            }
            }
            HStack {
                Stat(title: "Max left", value: String(format: "%.0f°", maxLeft), color: Palette.low)
                Stat(title: "Max right", value: String(format: "%.0f°", maxRight), color: Palette.low)
                Button { maxLeft = 0; maxRight = 0 } label: {
                    Image(systemName: "arrow.counterclockwise").foregroundStyle(Palette.dim)
                }
                .accessibilityLabel("Reset maximums")
            }
            Text("From the bike's accelerometer, not a gyroscope: good for slopes, the side stand and braking or acceleration (pitch), but in a steady corner roll reads close to level because the bike leans into the turn.")
                .font(.caption2).foregroundStyle(Palette.dim).multilineTextAlignment(.center)
        }
        .padding()
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 18))
        .onChange(of: roll ?? 0) { _, r in
            if -r > maxLeft { maxLeft = -r }
            if r > maxRight { maxRight = r }
        }
    }

    private var demoBus: DemoBus? { model.demo == .riding ? model.demoBus : nil }

    /// In the riding demo a drag leans (sideways) and pitches (up and down) the bike;
    /// otherwise it turns the view.
    private func bike3D(roll: Double, pitch: Double) -> some View {
        TimelineView(.animation) { tl in
            let s = smoother.step(roll: roll, pitch: pitch, at: tl.date, instant: held != nil)
            Bike3DView(roll: s.roll, pitch: s.pitch, yaw: yaw,
                       look: BikeLook(stored: lookStored) ?? .standard, lamps: showLamps ? model.lamps : .off)
        }
        .frame(height: 230)
        .contentShape(Rectangle())
        // Demo: the bike takes every drag. Otherwise sideways drags turn the view alongside scrolling.
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                BikeTouch.until = Date().addingTimeInterval(0.5)
                guard let bus = demoBus, twistYaw == nil else { return }
                let r = max(-60, min(60, Double(g.translation.width) / 2.5))
                let p = max(-10, min(10, Double(g.translation.height) / 12))
                held = (r, p)
                bus.leanOverride = r
                bus.pitchOverride = p
            }
            .onEnded { _ in
                BikeTouch.until = Date().addingTimeInterval(0.3)
                demoBus?.leanOverride = nil
                demoBus?.pitchOverride = nil
                held = nil
                twistYaw = nil
            }, including: demoBus != nil ? .all : .subviews)
        // Two fingers twisting turn the view in every mode, without touching lean or pitch.
        .simultaneousGesture(RotateGesture(minimumAngleDelta: .degrees(3))
            .onChanged { g in
                BikeTouch.until = Date().addingTimeInterval(0.5)
                if twistYaw == nil {
                    twistYaw = yaw
                    demoBus?.leanOverride = nil
                    demoBus?.pitchOverride = nil
                    held = nil
                }
                yaw = (twistYaw ?? yaw) - g.rotation.degrees * 1.5
            }
            .onEnded { _ in
                BikeTouch.until = Date().addingTimeInterval(0.3)
                if demoBus == nil { twistYaw = nil }   // in the demo, cleared when the last finger lifts
            })
        .simultaneousGesture(DragGesture(minimumDistance: 8)
            .onChanged { g in
                BikeTouch.until = Date().addingTimeInterval(0.5)
                if dragYaw == nil { dragYaw = yaw }
                yaw = (dragYaw ?? yaw) - g.translation.width / 2
            }
            .onEnded { _ in dragYaw = nil; BikeTouch.until = Date().addingTimeInterval(0.3) }, including: demoBus == nil ? .all : .subviews)
        .overlay(alignment: .bottom) {
            Text(demoBus != nil ? "Drag to lean and pitch · twist two fingers to turn the view" : "Drag or twist two fingers to turn the view")
                .font(.caption2).foregroundStyle(Palette.dim)
                .offset(y: 16)
        }
    }

    private func gauge<Art: View>(title: String, value: Double?, label: String?, compact: Bool = false,
                                  @ViewBuilder art: () -> Art) -> some View {
        VStack(spacing: 10) {
            Text(title).font(.headline).foregroundStyle(Palette.dim)
            if !compact {
                art().frame(height: 120).animation(.easeOut(duration: 0.15), value: value)
            }
            Readout(value: value.map { String(format: "%.1f", abs($0)) } ?? "–", unit: "°", size: 48)
            Text(label ?? " ").font(.caption).foregroundStyle(Palette.dim)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
    }
}

/// Eases the drawn bike toward the latest reading, so ~10 Hz data moves smoothly.
/// Until when a drag on the 3D bike blocks the ride screen's page swipe.
enum BikeTouch {
    static var until = Date.distantPast
}

private final class TiltSmoother {
    private var roll = 0.0, pitch = 0.0
    private var last: Date?

    func step(roll r: Double, pitch p: Double, at now: Date, instant: Bool) -> (roll: Double, pitch: Double) {
        let dt = last.map { min(0.1, now.timeIntervalSince($0)) } ?? 1
        last = now
        let k = instant ? 1 : min(1, dt * 10)
        roll += (r - roll) * k
        pitch += (p - pitch) * k
        return (roll, pitch)
    }
}

/// Ride mode and regen chips from the bike's own broadcast; menus when mode controls are on.
private struct ModeStrip: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var modes: ModeController

    var body: some View {
        let m = model.rideModes
        let stale = Date().timeIntervalSince1970 - m.time > 20
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                if modes.available {
                    Menu {
                        ForEach(RideModes.rideOrder, id: \.self) { i in
                            Button { Task { await modes.setRide(i) } } label: {
                                Label(RideModes(rideMap: i).rideName ?? "",
                                      systemImage: m.rideMap == i ? "checkmark" : RideModes.rideIcon(i))
                            }
                        }
                    } label: { rideChip(m) }
                    Menu {
                        ForEach(0..<4) { i in
                            Button { Task { await modes.setRegen(i) } } label: {
                                let n = RideModes(regenMap: i).regenName ?? ""
                                if m.regenMap == i { Label(n, systemImage: "checkmark") } else { Text(n) }
                            }
                        }
                    } label: { regenChip(m) }
                } else {
                    rideChip(m)
                    regenChip(m)
                }
            }
            .opacity(stale ? 0.4 : 1)
            .disabled(modes.working)
            .overlay(alignment: .trailing) {
                if m.changing || modes.working { ProgressView().offset(x: 24) }
            }
            if let s = modes.status {
                Text(s).font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal)
            }
        }
        .padding(.bottom, 4)
    }

    private func rideChip(_ m: RideModes) -> some View {
        chip(icon: RideModes.rideIcon(m.rideMap), text: m.rideName?.uppercased() ?? "MODE –",
             color: rideColor(m.rideMap), menu: modes.available)
    }

    private func regenChip(_ m: RideModes) -> some View {
        chip(icon: "arrow.triangle.2.circlepath", text: "REGEN " + (m.regenName?.uppercased() ?? "–"),
             color: regenColor(m.regenMap), menu: modes.available)
    }

    private func chip(icon: String, text: String, color: Color, menu: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.title3.weight(.semibold))
            Text(text).font(.headline.weight(.heavy)).lineLimit(1).minimumScaleFactor(0.7)
            if menu { Image(systemName: "chevron.down").font(.caption.weight(.bold)) }
        }
        .foregroundStyle(color)
        .frame(maxWidth: .infinity, minHeight: 52)
        .padding(.horizontal, 10)
        .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(color.opacity(0.35), lineWidth: 1))
        .contentShape(Rectangle())
    }

    private func rideColor(_ m: Int?) -> Color {
        switch m {
        case 2: Color.green                    // Eco
        case 0: Color(white: 0.7)              // Urban
        case 3: Color(red: 0.3, green: 0.6, blue: 1.0)  // Rain
        case 1: Color.red                      // Sport
        default: Palette.dim
        }
    }

    private func regenColor(_ m: Int?) -> Color {
        guard let m, m > 0 else { return Palette.dim }
        return Palette.drive
    }
}

// MARK: - Charge view

private struct ChargeDash: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var signals: SignalStore
    @EnvironmentObject var charging: ChargeController

    /// "battery" = pack V × A (what goes into the cells, used for the ETA);
    /// "charger" = the onboard charger's output, 0x305 V × A (AC only; includes the 12 V load).
    @AppStorage("charge.powerSource") private var powerSource = "battery"

    var body: some View {
        let s = charging.state
        let battery = model.currentPowerKW.map { abs($0) }
        let charger: Double? = {
            guard let v = signals.value(named: "Charger DC voltage"), let a = signals.value(named: "Charger DC current") else { return nil }
            return v * a / 1000
        }()
        let wall: Double? = {
            guard s.session == .ac, let v = signals.value(for: .mainsVoltage), let a = s.mainsA else { return nil }
            return v * a / 1000
        }()
        let power = powerSource == "charger" ? charger : powerSource == "wall" ? wall : battery
        VStack(spacing: 22) {
            BatteryBlock()
            VStack(spacing: 10) {
                HStack {
                    Image(systemName: s.session == .none || s.session == .unknown ? "powerplug" : "bolt.fill")
                        .foregroundStyle(s.session == .ac || s.session == .dc ? Palette.drive : Palette.dim)
                    Text(s.session.label).font(.headline)
                    Spacer()
                }
                if let present = s.inletPresent {
                    HStack(spacing: 6) {
                        Image(systemName: !present ? "cable.connector.slash" : s.inletLocked == true ? "lock.fill" : "lock.open.fill")
                        Text(!present ? "No cable detected" : s.inletLocked == true ? "Cable locked" : "Cable unlocked: OK to unplug")
                        Spacer()
                    }
                    .font(.footnote)
                    .foregroundStyle(present && s.inletLocked != true ? Palette.drive : Palette.dim)
                }
                HStack {
                    Stat(title: powerSource == "charger" ? "Charger" : powerSource == "wall" ? "Wall" : "Battery",
                         value: power.map { String(format: "%.2f kW", $0) } ?? "–", color: Palette.drive) {
                        powerSource = powerSource == "battery" ? "charger" : powerSource == "charger" ? "wall" : "battery"
                    }
                    // The current follows the power choice: into the pack (DC, lower than the wall
                    // setting: 6 A from the wall is ~4.3 A at ~300 V), charger output, or from the wall.
                    let amps: Double? = powerSource == "charger" ? signals.value(named: "Charger DC current")
                        : powerSource == "wall" ? s.mainsA : signals.value(for: .packCurrent).map { abs($0) }
                    Stat(title: powerSource == "charger" ? "Charger A" : powerSource == "wall" ? "Wall A" : "Into battery",
                         value: amps.map { String(format: "%.1f A", $0) } ?? "–") {
                        powerSource = powerSource == "battery" ? "charger" : powerSource == "charger" ? "wall" : "battery"
                    }
                    Stat(title: "Pack", value: signals.value(for: .packVoltage).map { String(format: "%.0f V", $0) } ?? "–")
                }
            }
            .padding()
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))

            ChargeFinishCard()
            PlannerCard()
            if charging.controlsAvailable {
                ChargeControls()
                BalanceAssistCard()
                SpreadRecordCard()
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Charging controls are off", systemImage: "lock").font(.headline)
                    Text("Turn them on in Settings to set the AC/DC charge current, the charge limit, and stop a charge from here.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
            }
            CellPanel()
            RangeRow()
        }
    }
}

/// Estimated charge finish: live while charging, otherwise the last saved estimate
/// (kept across disconnects and relaunches; hold to clear it).
private struct ChargeFinishCard: View {
    @EnvironmentObject var charging: ChargeController
    @EnvironmentObject var signals: SignalStore
    @State private var matching = false
    @State private var dashH = ""
    @State private var dashM = ""
    @State private var matchFailed = false
    /// "current" (smoothed over ~15 s) or "average" (since the session started).
    @AppStorage("charge.etaBasis") private var etaBasis = "current"
    /// Show the last saved estimate when not charging (Settings → Charging). Off by default.
    @AppStorage("charge.showLastEta") private var showLastEta = false

    var body: some View {
        TimelineView(.everyMinute) { _ in content }
    }

    @ViewBuilder private var content: some View {
        if let e = charging.eta {
            card(icon: "clock", title: "Charge finish",
                 value: "\(e.targetPct) % at \(Self.time(e.finish))",
                 detail: liveDetail(e))
                .contentShape(Rectangle())
                .onTapGesture { etaBasis = etaBasis == "average" ? "current" : "average" }
                .accessibilityAddTraits(.isButton)
                .contextMenu {
                    if charging.bikeEtaInputs(signals) != nil {
                        Button("Match the dash…", systemImage: "gauge.with.needle") { dashH = ""; dashM = ""; matching = true }
                    }
                }
                .alert("Match the dash", isPresented: $matching) {
                    TextField("Hours", text: $dashH).keyboardType(.numberPad)
                    TextField("Minutes", text: $dashM).keyboardType(.numberPad)
                    Button("Cancel", role: .cancel) {}
                    Button("Match") {
                        let mins = (Int(dashH) ?? 0) * 60 + (Int(dashM) ?? 0)
                        matchFailed = !charging.matchDash(minutes: mins, signals)
                    }
                } message: {
                    Text("Enter the dash's \"Estimated time left\" as shown now. On AC it must be under 9 h 59 min, the dash's cap.")
                }
                .alert("Couldn't match", isPresented: $matchFailed) { Button("OK") {} } message: {
                    Text("It needs a charge with a current reading, and on AC a dash time under 9 h 59 min.")
                }
        } else if showLastEta, let s = charging.lastEta {
            savedCard(s)
                .contentShape(Rectangle())
                .onTapGesture { etaBasis = etaBasis == "average" ? "current" : "average" }
                .accessibilityAddTraits(.isButton)
                .contextMenu {
                    Button("Clear", systemImage: "trash", role: .destructive) { charging.clearLastEta() }
                }
        }
    }

    /// The saved estimate on the basis picked now (tap flips it, as on the live card), with the
    /// other basis and the bike's own estimate when they were saved too.
    private func savedCard(_ s: ChargeController.SavedETA) -> some View {
        let savedAvg = s.average == true
        let flip = (etaBasis == "average") != savedAvg && s.altFinish != nil && s.altKW != nil
        let finish = flip ? s.altFinish! : s.finish
        let kW = flip ? s.altKW! : s.kW
        let avg = flip ? !savedAvg : savedAvg
        let past = finish <= Date()
        var detail = "Estimated \(Self.time(s.savedAt)) at \(Int(s.socPct)) %, \(s.dc ? "DC" : "AC") \(String(format: "%.1f", kW)) kW"
            + (avg ? " (session average)." : " (current rate).")
            + (past ? "" : " About \(Self.duration(Int(finish.timeIntervalSinceNow / 60))) left.")
        if let other = flip ? s.finish : s.altFinish {
            detail += "\nAt the \(avg ? "current rate" : "average"): \(Self.time(other))."
        }
        if let b = s.bikeFinish, let t = s.bikeTarget {
            detail += "\nBike's estimate to \(t) %: \(Self.time(b))."
        }
        detail += s.altFinish != nil ? "\nTap to show the \(avg ? "current rate" : "average"). Hold to clear." : "\nHold to clear."
        return card(icon: "clock.arrow.circlepath", title: "Last charge estimate",
                    value: "\(s.targetPct) % \(past ? "was due" : "due") \(Self.time(finish))", detail: detail)
    }

    private func liveDetail(_ e: ChargeController.ChargeETA) -> String {
        guard e.minutes > 0 else { return "At target." }
        let since = charging.avgSince.map { " since \(Self.time($0))" } ?? ""
        let kw = { (k: Double) in String(format: "%.1f", k) }
        var detail = e.usesAverage
            ? "In \(Self.duration(e.minutes)) at the average \(kw(e.kW)) kW\(since)."
            : "In \(Self.duration(e.minutes)) at the current \(kw(e.kW)) kW."
        if let altFinish = e.altFinish, let altKW = e.altKW {
            detail += e.usesAverage
                ? "\nAt the current \(kw(altKW)) kW: \(Self.time(altFinish))."
                : "\nAt the average \(kw(altKW)) kW\(since): \(Self.time(altFinish))."
        } else if !e.usesAverage, etaBasis == "average" {
            detail += "\nThe average is ready after 2 minutes of charging."
        }
        if let bike = charging.bikeEta(signals) {
            detail += "\nBike's estimate to \(bike.target) %: \(Self.duration(bike.minutes)) (\(Self.time(Date().addingTimeInterval(Double(bike.minutes) * 60))))"
                + (bike.target == 100 && bike.minutes >= 599 ? ", the dash shows 9 h 59." : ".")
        }
        return detail + "\nTap to use the " + (etaBasis == "average" ? "current rate." : "average.") + " Hold to match the dash."
    }

    private func card(icon: String, title: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon).font(.headline)
            Text(value).font(.title2.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.drive)
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
    }

    /// "14:32", with the weekday when it isn't today.
    static func time(_ d: Date) -> String {
        let t = d.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDateInToday(d) ? t : "\(d.formatted(.dateTime.weekday(.abbreviated))) \(t)"
    }

    static func duration(_ minutes: Int) -> String {
        let m = max(0, minutes)
        return m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min"
    }
}

/// AC / DC current, charge limit, and stop. Sends ask for confirmation unless turned off in Settings.
private struct ChargeControls: View {
    @EnvironmentObject var signals: SignalStore
    @EnvironmentObject var charging: ChargeController
    @EnvironmentObject var transport: BLETransport

    @State private var ac = 10
    @State private var dc = 40
    @State private var soc = 80
    @State private var edited: Set<String> = []
    @State private var pending: Pending?
    @State private var stopArmed = false
    @AppStorage("charge.skipConfirm") private var skipConfirm = false

    /// Asks first, unless the rider turned confirmations off (stopping always asks).
    private func ask(_ p: Pending) {
        if skipConfirm && !p.isStop { Task { await perform(p) } } else { pending = p }
    }

    enum Pending: Identifiable {
        case ac(Int), dc(Int), soc(Int), stop
        var id: String {
            switch self {
            case .ac(let a): "ac\(a)"
            case .dc(let a): "dc\(a)"
            case .soc(let p): "soc\(p)"
            case .stop: "stop"
            }
        }
        var title: String {
            switch self {
            case .ac(let a): "Set AC charge current to \(a) A?"
            case .dc(let a): "Set DC charge current to \(a) A?"
            case .soc(let p): "Set the charge limit to \(p) %?"
            case .stop: "Stop charging now?"
            }
        }
    }

    var body: some View {
        let s = charging.state
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                currentControl(
                    title: "AC", value: $ac, key: "ac", step: 1,
                    range: 1...charging.acCeiling,
                    active: s.session == .ac,
                    detail: acDetail(s)
                ) { ask(.ac(ac)) }
                currentControl(
                    title: "DC", value: $dc, key: "dc", step: 5,
                    range: 5...max(5, charging.dcCeiling ?? 75),
                    active: s.session == .dc && charging.dcCeiling != nil,
                    detail: dcDetail(s)
                ) { ask(.dc(dc)) }
            }

            Divider().overlay(Color.white.opacity(0.15))

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Charge limit").font(.subheadline.weight(.semibold))
                    Text(s.socLimitPct.map { "Bike: \($0) %" } ?? "Bike: tap Read")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                stepper(value: $soc, key: "soc", step: 5, range: 50...100, suffix: "%")
            }
            HStack {
                Button("Read") { Task { await charging.readSocLimit() } }
                    .buttonStyle(.bordered)
                Spacer()
                Button("Apply limit") { ask(.soc(soc)) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSetSocLimit || s.socLimitPct == soc)
            }
            .disabled(charging.busy || !linkUp)

            Button(role: .destructive) {
                if stopArmed {
                    pending = .stop
                    stopArmed = false
                } else {
                    stopArmed = true
                    Task {
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        stopArmed = false
                    }
                }
            } label: {
                Label(stopArmed ? "Tap again to stop" : "Stop charging", systemImage: "stop.circle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .disabled(!(s.session == .ac || s.session == .dc) || charging.busy || !linkUp)

            if charging.busy { ProgressView() }
            if let status = charging.status {
                Text(status).font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding()
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
        .confirmationDialog(pending?.title ?? "", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible, presenting: pending) { action in
            Button(action.isStop ? "Stop charging" : "Send to bike", role: action.isStop ? .destructive : nil) {
                Task { await perform(action) }
            }
        } message: { action in
            Text(action.isStop
                 ? "Sends the same stop the bike's dash sends. Turn the key on first so the bike stays awake to release the cable, and check that it shows \"Cable unlocked\" before unplugging."
                 : "This sends a command to the bike over the OBD port.")
        }
        .onAppear(perform: syncDrafts)
        .onChange(of: charging.state) { _, _ in syncDrafts() }
    }

    private var linkUp: Bool { transport.isReady || charging.demoMode }

    private var canSetSocLimit: Bool {
        let parked = signals.value(for: .speed).map { $0 < 1 } ?? false
        return parked || charging.state.session == .ac || charging.state.session == .dc
    }

    private func perform(_ action: Pending) async {
        switch action {
        case .ac(let a): await charging.setCurrent(dc: false, amps: a); edited.remove("ac")
        case .dc(let a): await charging.setCurrent(dc: true, amps: a); edited.remove("dc")
        case .soc(let p):
            let parked = signals.value(for: .speed).map { $0 < 1 } ?? false
            await charging.setSocLimit(p, stationary: parked)
            edited.remove("soc")
        case .stop: await charging.stopCharging()
        }
    }

    /// Show the bike's current values until the rider starts editing.
    private func syncDrafts() {
        let s = charging.state
        if !edited.contains("ac"), let v = s.acSelectedA ?? s.acCommittedA.map({ Int($0.rounded()) }), v > 0 {
            ac = min(v, charging.acCeiling)
        }
        if !edited.contains("dc"), let v = s.dcSelectedA ?? s.dcTargetA, v > 0 { dc = v }
        if !edited.contains("soc"), let v = s.socLimitPct, v >= 50 { soc = v }
    }

    private func acDetail(_ s: ChargeController.State) -> String {
        var parts: [String] = []
        if let c = s.acCommittedA, c > 0 { parts.append(String(format: "Bike %.0f A", c)) }
        if let sup = s.acSupplyA, sup > 0 { parts.append("Station \(sup) A") }
        parts.append(charging.acCeilingIsFallback ? "Max 15 A (default)" : "Max \(charging.acCeiling) A")
        return parts.joined(separator: " · ")
    }

    private func dcDetail(_ s: ChargeController.State) -> String {
        var parts: [String] = []
        if let t = s.dcTargetA, t > 0 { parts.append("Requesting \(t) A") }
        if let st = s.dcStationA, st > 0 { parts.append("Station \(st) A") }
        if let c = charging.dcCeiling { parts.append("Max \(c) A") } else { parts.append("Max: waiting for bike") }
        return parts.joined(separator: " · ")
    }

    private func currentControl(
        title: String, value: Binding<Int>, key: String, step: Int,
        range: ClosedRange<Int>, active: Bool, detail: String,
        apply: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.dim)
            stepper(value: value, key: key, step: step, range: range, suffix: "A")
            Text(detail).font(.caption2).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).lineLimit(3).frame(minHeight: 32)
            Button("Apply", action: apply)
                .buttonStyle(.borderedProminent)
                .disabled(!active || charging.busy || !linkUp)
        }
        .frame(maxWidth: .infinity)
        .opacity(active ? 1 : 0.55)
    }

    private func stepper(value: Binding<Int>, key: String, step: Int, range: ClosedRange<Int>, suffix: String) -> some View {
        HStack(spacing: 10) {
            Button {
                value.wrappedValue = max(range.lowerBound, value.wrappedValue - step)
                edited.insert(key)
            } label: { Image(systemName: "minus").frame(width: 28, height: 28) }
            .buttonStyle(.bordered)
            Text("\(value.wrappedValue) \(suffix)")
                .font(.system(.title2, design: .rounded).weight(.heavy).monospacedDigit())
                .foregroundStyle(edited.contains(key) ? Palette.high : Palette.drive)
                .frame(minWidth: 70)
            Button {
                value.wrappedValue = min(range.upperBound, value.wrappedValue + step)
                edited.insert(key)
            } label: { Image(systemName: "plus").frame(width: 28, height: 28) }
            .buttonStyle(.bordered)
        }
    }
}

private extension ChargeControls.Pending {
    var isStop: Bool { if case .stop = self { true } else { false } }
}

/// "Charge fast to N %, then drop the current so the pack tops off gently."
private struct BalanceAssistCard: View {
    @EnvironmentObject var charging: ChargeController
    @State private var confirmOn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(
                get: { charging.plan.enabled },
                set: { on in if on { confirmOn = true } else { charging.plan.enabled = false } }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Balance assist").font(.headline)
                    Text("Charge at full current, then slow down near the top.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            row("Slow down at", value: $charging.plan.triggerPct, step: 5, range: 50...95, suffix: "%")
            row("AC current after", value: $charging.plan.acAmps, step: 1,
                range: 1...charging.acCeiling, suffix: "A")
            row("DC current after", value: $charging.plan.dcAmps, step: 5,
                range: 5...max(5, charging.dcCeiling ?? 75), suffix: "A")
            Toggle("Keep screen on while charging", isOn: $charging.plan.keepScreenOn)
                .font(.subheadline)

            if charging.plan.enabled, let st = charging.assistStatus {
                Label(st, systemImage: "battery.75percent")
                    .font(.footnote).foregroundStyle(Palette.drive)
            }

            Divider().overlay(Color.white.opacity(0.15))
            Toggle(isOn: Binding(get: { charging.plan.goalEnabled }, set: { on in
                charging.plan.goalEnabled = on
                if on { CounterStore.askNotificationPermission() }
            })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Cell spread goal").font(.headline)
                    Text("Tells you when the cells are balanced.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if charging.plan.goalEnabled {
                row("Goal", value: $charging.plan.goalMv, step: 5, range: ChargeController.BalancePlan.goalRange, suffix: "mV")
                Toggle("Stop charging at the goal", isOn: $charging.plan.stopAtGoal)
                    .font(.subheadline)
                    .disabled(!charging.controlsAvailable)
                if let st = charging.goalStatus {
                    Label(st, systemImage: "scope").font(.footnote).foregroundStyle(Palette.drive)
                }
                Text("Checked from \(charging.plan.triggerPct) % up, and only counts once the spread has stayed at or under the goal for 2 minutes. The bike's own balancing target can't be changed over OBD (no command for it is known), so this only watches. The goal can be set from 5 to 50 mV: below 5 mV is within the sensor's noise. Balancing mostly happens near full, so a low charge limit may never reach the goal.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Text("Balance assist works while energiCAN is open, live and connected. It sends one current change per charge, and leaves it alone if you change the current afterwards. To stop at a percentage, set the Charge limit above.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding()
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
        .confirmationDialog(
            "Turn on balance assist?",
            isPresented: $confirmOn, titleVisibility: .visible
        ) {
            Button("Turn on") { charging.plan.enabled = true }
        } message: {
            Text("When the battery reaches \(charging.plan.triggerPct) %, energiCAN will send a charge-current command to the bike automatically: \(charging.plan.acAmps) A on AC or \(charging.plan.dcAmps) A on DC.")
        }
    }

    private func row(_ title: String, value: Binding<Int>, step: Int, range: ClosedRange<Int>, suffix: String) -> some View {
        Stepper(value: value, in: range, step: step) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text("\(value.wrappedValue) \(suffix)")
                    .font(.system(.body, design: .rounded).weight(.bold).monospacedDigit())
                    .foregroundStyle(Palette.drive)
            }
        }
    }
}

// MARK: - All signals

private struct AllSignalsView: View {
    @EnvironmentObject var signals: SignalStore
    @EnvironmentObject var model: AppModel
    @AppStorage("ride.pinned") private var pinned = ""
    @State private var snapshotURL: URL?
    @State private var snapshotFailed = false
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(signals.signals) { def in
                    let isPinned = pinned.contains(def.id.uuidString)
                    SignalTile(def: def)
                        .overlay(alignment: .topTrailing) {
                            if isPinned {
                                Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.green).padding(8)
                            }
                        }
                        .contextMenu {
                            Button {
                                var ids = RideLayout.pinned()
                                if isPinned { ids.removeAll { $0 == def.id } } else { ids.append(def.id) }
                                RideLayout.setPinned(ids)
                                pinned = UserDefaults.standard.string(forKey: "ride.pinned") ?? ""
                            } label: {
                                Label(isPinned ? "Remove from ride screen" : "Add to ride screen",
                                      systemImage: isPinned ? "pin.slash" : "pin")
                            }
                        }
                }
            }
            .padding()
            Text("Hold a signal to add it to the ride screen.").font(.footnote).foregroundStyle(.secondary)
        }
        .navigationTitle("All signals")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let status = model.snapshotStatus {
                    HStack(spacing: 6) { ProgressView(); Text(status).font(.caption) }
                } else {
                    Menu {
                        Button("Snapshot with full bus scan (~30 s)", systemImage: "antenna.radiowaves.left.and.right") { snapshot(full: true) }
                            .disabled(!model.transport.isReady || model.demo != nil)
                        Button("Snapshot of current values", systemImage: "list.bullet.rectangle") { snapshot(full: false) }
                    } label: {
                        Label("Export snapshot", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        .sheet(item: $snapshotURL) { url in
            SnapshotShareSheet(url: url)
        }
        .alert("Couldn't write the snapshot", isPresented: $snapshotFailed) { Button("OK") {} }
    }

    private func snapshot(full: Bool) {
        Task {
            if let url = await model.exportSnapshot(fullScan: full) { snapshotURL = url } else { snapshotFailed = true }
        }
    }
}

extension URL: @retroactive Identifiable { public var id: String { absoluteString } }

/// Shown after a snapshot is written: what it holds, and a share button.
private struct SnapshotShareSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Label(url.lastPathComponent, systemImage: "doc.text").font(.headline)
                Text("Every signal's value, the app's charge figures and the latest raw frame of every CAN ID seen, stamped with the date and time. Note what the dash shows at the same moment.")
                    .font(.footnote).foregroundStyle(.secondary)
                ShareLink(item: url) {
                    Label("Share snapshot", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Spacer()
            }
            .padding()
            .navigationTitle("Snapshot saved")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}

struct SignalTile: View {
    @AppStorage("useFahrenheit") private var useFahrenheit = false
    @AppStorage("useMiles") private var useMiles = false
    @EnvironmentObject var signals: SignalStore
    let def: SignalDef

    var body: some View {
        let reading = signals.readings[def.id]
        // Rotating filters refresh non-priority groups every ~12 s.
        let stale = reading.map { Date().timeIntervalSince1970 - $0.time > 20 } ?? true
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(def.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if !def.verified {
                    Image(systemName: "questionmark.circle").font(.caption2).foregroundStyle(.yellow)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                let shown = reading.map { def.display(def.role == .soc ? SignalStore.adjustedSOC($0.value) : $0.value,
                                                      fahrenheit: useFahrenheit, miles: useMiles) }
                Text(shown?.value ?? "–")
                    .font(.title3.monospacedDigit().bold())
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text(shown?.unit ?? def.display(0, fahrenheit: useFahrenheit, miles: useMiles).unit)
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .opacity(stale ? 0.4 : 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        .onTapGesture {
            if def.isTemperature { useFahrenheit.toggle() } else if def.hasSwitchableUnit { useMiles.toggle() }
        }
    }
}

private struct EmptyMapCard: View {
    @EnvironmentObject var signals: SignalStore
    @EnvironmentObject var model: AppModel
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("No signals mapped yet", systemImage: "map").font(.headline)
            Button {
                do { try signals.loadStarterMap() } catch { self.error = error.localizedDescription }
            } label: {
                Label("Load Energica starter map (34 signals)", systemImage: "square.and.arrow.down")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            Button {
                Task { await model.startDemo(.riding) }
            } label: {
                Label("Try the demo (no dongle needed)", systemImage: "play.rectangle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            Text("Battery, cells, energy, speed, temperatures and charging, decoded by the cool-eva project on a 2021 Eva Ribelle. Check each value against your dash, then mark it verified.")
                .font(.footnote).foregroundStyle(.secondary)
            if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
            Divider()
            Text("Or map signals yourself:").font(.subheadline.bold())
            Text("""
            Energica's CAN messages aren't publicly documented, so energiCAN learns them from your bike:

            1. Connect the dongle with the ignition on.
            2. Open **Sniffer** and start monitoring. Bytes that change are highlighted.
            3. Change one thing (twist the throttle, plug in the charger) and watch which bytes follow it.
            4. Tap an ID → **Create signal**, set the bytes and scale, and assign a role such as State of charge.
            5. Compare against the bike's own display, then mark the signal as verified.

            You can also import a signals.json someone else has shared (Settings → Signals).
            """)
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}

/// Order and visibility of the ride screen's blocks and swipe pages, stored as comma lists.
enum RideLayout {
    static let sections = ["modes", "indicators", "speed", "power", "powerBar", "peaks", "range", "rangeAtSpeeds",
                           "battery", "cells", "spreadLog"]
    /// Pages to the right of the speed page, in the rider's order. The tilt page sits to its left.
    static let pages = ["trip", "counters"]

    static func name(_ id: String) -> String {
        switch id {
        case "power": "Power and consumption"
        case "powerBar": "Power bar"
        case "peaks": "Peak power"
        case "range": "Range, consumption, odometer"
        case "rangeAtSpeeds": "Range at set speeds"
        case "battery": "Battery bar"
        case "cells": "Cells and temperatures"
        case "modes": "Ride mode and regen"
        case "indicators": "Go, kickstand, reverse"
        case "speed": "Speed"
        case "spreadLog": "Cell spread records"
        case "trip": "Trip page"
        case "counters": "Trip counters page"
        case "tilt": "Tilt page"
        default: id
        }
    }

    /// Stored order first; anything new goes at the end (the bottom of the screen).
    static func ordered(_ stored: String, all: [String]) -> [String] {
        let s = stored.split(separator: ",").map(String.init).filter(all.contains)
        return s + all.filter { !s.contains($0) }
    }

    /// Every block of the speed page in order, hidden ones included: the built-in blocks
    /// plus one per pinned signal ("sig:<uuid>"). Newly pinned signals land at the bottom.
    static func items(order: String, pinned: String) -> [String] {
        let pins = pinned.split(separator: ",").map { "sig:" + $0 }
        var stored = order.split(separator: ",").map(String.init)
        // Layouts saved before the top blocks were movable: keep those at the top.
        if !stored.isEmpty && !stored.contains("speed") { stored = ["modes", "indicators", "speed"] + stored }
        return ordered(stored.joined(separator: ","), all: sections + pins)
    }

    /// Width of a pinned signal tile as 1/n of the row (1 full, 2 half, 3 third, 4 quarter).
    /// Stored as "sig:<uuid>=n" pairs; new tiles default to half.
    static func width(of id: String, in stored: String) -> Int {
        for pair in stored.split(separator: ",") {
            let kv = pair.split(separator: "=")
            if kv.count == 2, kv[0] == id, let n = Int(kv[1]), (1...4).contains(n) { return n }
        }
        return 2
    }

    static func setWidth(_ n: Int, of id: String, in stored: String) -> String {
        var pairs = stored.split(separator: ",").map(String.init).filter { !$0.hasPrefix(id + "=") }
        pairs.append("\(id)=\(n)")
        return pairs.joined(separator: ",")
    }

    static let startPageKey = "ride.startPage"
    static let lastPageKey = "ride.lastPage"
    /// The choices for Settings → Ride screen → Open on, as (id, name).
    static let startPages = [("speed", "Dashboard"), ("tilt", "Tilt page"), ("trip", "Trip page"),
                             ("counters", "Trip counters page"), ("last", "Last page used")]

    /// The page the ride screen opens on. A page that's turned off falls back to the dashboard
    /// (RideDash shows "speed" for any page not in the list).
    static func startPage() -> String {
        let d = UserDefaults.standard
        let pick = d.string(forKey: startPageKey) ?? "speed"
        return pick == "last" ? (d.string(forKey: lastPageKey) ?? "speed") : pick
    }

    static func visiblePages(order: String, trip: Bool, counters: Bool, tilt: Bool) -> [String] {
        let on = ["trip": trip, "counters": counters]
        return (tilt ? ["tilt"] : []) + ["speed"] + ordered(order, all: pages).filter { on[$0] ?? false }
    }

    /// Groups the visible blocks into rows: each built-in block alone, runs of pinned signals
    /// packed left to right while they fit in one row.
    static func rows(_ items: [String], widths: String) -> [[String]] {
        var out: [[String]] = []
        var row: [String] = []
        var used = 0.0
        for id in items {
            guard id.hasPrefix("sig:") else {
                if !row.isEmpty { out.append(row); row = []; used = 0 }
                out.append([id])
                continue
            }
            let f = 1 / Double(width(of: id, in: widths))
            if used + f > 1.0001 { out.append(row); row = []; used = 0 }
            row.append(id)
            used += f
        }
        if !row.isEmpty { out.append(row) }
        return out
    }

    /// Signals pinned from All signals to the speed page, by id.
    static func pinned() -> [UUID] {
        (UserDefaults.standard.string(forKey: "ride.pinned") ?? "").split(separator: ",").compactMap { UUID(uuidString: String($0)) }
    }

    static func setPinned(_ ids: [UUID]) {
        UserDefaults.standard.set(ids.map(\.uuidString).joined(separator: ","), forKey: "ride.pinned")
    }

}

/// Replaces the speed while parked and idle: a countdown, then a reminder to switch off.
private struct IdleCountdown: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Button { withAnimation { model.cancelIdle() } } label: {
            VStack(spacing: 6) {
                if let c = model.idleCountdown {
                    Text("\(c)")
                        .font(.system(size: 120, weight: .heavy, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText(countsDown: true))
                    Text("Bike idle · tap to keep it on").font(.headline)
                } else {
                    Image(systemName: "power.circle.fill").font(.system(size: 72, weight: .bold))
                    Text("Turn the bike off").font(.title2.weight(.heavy))
                    Text("Parked and idle. Tap to dismiss.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(.orange)
            .frame(maxWidth: .infinity, minHeight: 170)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.idleCountdown.map { "Bike idle, \($0) seconds. Tap to keep it on." } ?? "Turn the bike off. Tap to dismiss.")
    }
}

/// Cell spread on record: highest at rest, under load and today, and (if that log is on) the
/// lowest at rest, ever and today. Tap for the daily history. Hidden when both logs are off.
private struct SpreadRecordCard: View {
    @EnvironmentObject var log: CellSpreadLog
    @AppStorage("spreadLog.max") private var logMax = true
    @AppStorage("spreadLog.min") private var logMin = false
    @State private var showHistory = false

    var body: some View {
        let s = log.store
        if logMax || logMin {
            Button { showHistory = true } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(logMax && logMin ? "Cell spread" : logMax ? "Highest cell spread" : "Lowest cell spread")
                            .font(.headline)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(Palette.dim)
                    }
                    if logMax {
                        if logMin { Text("Highest").font(.caption.weight(.semibold)).foregroundStyle(Palette.dim) }
                        HStack(alignment: .top) {
                            entry("At rest", s.rest)
                            entry("Under load", s.load)
                            entry("Today", log.today)
                        }
                    }
                    if logMin {
                        if logMax { Text("Lowest (at rest)").font(.caption.weight(.semibold)).foregroundStyle(Palette.dim) }
                        HStack(alignment: .top) {
                            entry(logMax ? "Best" : "Best at rest", s.restMin, colour: false)
                            entry("Today", log.todayMin, colour: false)
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                        }
                    }
                }
                .padding()
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $showHistory) { SpreadHistory() }
        }
    }

    private func entry(_ title: String, _ e: CellSpreadLog.Entry?, colour: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(Palette.dim)
            Text(e.map { String(format: "%.0f mV", $0.mv) } ?? "–")
                .font(.system(.title3, design: .rounded).weight(.bold).monospacedDigit())
                .foregroundStyle(colour ? e.map { $0.mv >= 50 ? Palette.hot : $0.mv >= 25 ? Palette.high : Color.white } ?? .white : .white)
            if let e {
                Text(e.date.formatted(.dateTime.day().month(.abbreviated)))
                    .font(.caption2).foregroundStyle(Palette.dim)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SpreadHistory: View {
    @EnvironmentObject var log: CellSpreadLog
    @AppStorage("spreadLog.max") private var logMax = true
    @AppStorage("spreadLog.min") private var logMin = false
    @Environment(\.dismiss) private var dismiss
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            List {
                if logMax {
                    Section {
                        row("At rest", log.store.rest)
                        row("Under load", log.store.load)
                    } header: {
                        Text("Highest")
                    } footer: {
                        Text("At rest means under 2 kW in or out; under load, the spread widens with voltage sag and doesn't mean the pack is out of balance. A reading only counts if it held for two samples in a row.")
                    }
                    Section("Highest each day") {
                        if log.store.daily.isEmpty { Text("Nothing recorded yet.").foregroundStyle(.secondary) }
                        ForEach(log.store.daily) { row($0.date.formatted(date: .abbreviated, time: .omitted), $0) }
                    }
                }
                if logMin {
                    Section {
                        row("Best at rest", log.store.restMin)
                    } header: {
                        Text("Lowest")
                    } footer: {
                        Text("Only counted at rest (under 2 kW in or out), and only if it held for two samples in a row. A low spread after a full charge shows the pack is well balanced.")
                    }
                    Section("Lowest each day (at rest)") {
                        if log.store.dailyMin.isEmpty { Text("Nothing recorded yet.").foregroundStyle(.secondary) }
                        ForEach(log.store.dailyMin) { row($0.date.formatted(date: .abbreviated, time: .omitted), $0) }
                    }
                }
                Section {
                    Button("Reset records", role: .destructive) { confirmReset = true }
                }
            }
            .navigationTitle("Cell spread")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Reset cell spread records?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Reset", role: .destructive) { log.reset() }
            }
        }
    }

    private func row(_ title: String, _ e: CellSpreadLog.Entry?) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let e {
                    Text([e.context,
                          e.soc.map { String(format: "%.0f %%", $0) },
                          e.powerKW.map { String(format: "%.0f kW", $0) },
                          e.date.formatted(date: .omitted, time: .shortened)]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(e.map { String(format: "%.0f mV", $0.mv) } ?? "–").font(.body.monospacedDigit().bold())
        }
    }
}

/// Lays its children out in one row, each taking the given fraction of the width
/// (gaps included, so two halves or four quarters fill the row exactly). Left-aligned.
struct FractionRow: Layout {
    var fractions: [CGFloat]
    var spacing: CGFloat = 12

    private func widths(_ total: CGFloat) -> [CGFloat] {
        fractions.map { max(0, $0 * (total + spacing) - spacing) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let total = proposal.width ?? 320
        let w = widths(total)
        let h = zip(subviews, w).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0
        return CGSize(width: total, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (sv, w) in zip(subviews, widths(bounds.width)) {
            sv.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: w, height: bounds.height))
            x += w + spacing
        }
    }
}

/// Side-by-side panes that all fill the height. A pane of n units is as wide as n columns plus the gaps
/// between them, so every column comes out equally wide.
struct ColumnSplit: Layout {
    var units: [Int]
    var spacing: CGFloat = 20

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 700, height: 320))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let n = CGFloat(max(units.reduce(0, +), 1))
        let column = max(0, (bounds.width - spacing * (n - 1)) / n)
        var x = bounds.minX
        for (sv, u) in zip(subviews, units) {
            let w = column * CGFloat(u) + spacing * CGFloat(max(u - 1, 0))
            sv.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: w, height: bounds.height))
            x += w + spacing
        }
    }
}

/// How the ride screen's pages slide: the new page comes in from the side being swiped toward.
@MainActor
enum RidePager {
    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.88)

    /// `from` is the edge the incoming page enters from; the outgoing page leaves by the other.
    static func transition(_ from: Edge) -> AnyTransition {
        let to: Edge = from == .trailing ? .leading : .trailing
        return .asymmetric(insertion: .move(edge: from).combined(with: .opacity),
                           removal: .move(edge: to).combined(with: .opacity))
    }

    /// Sets the direction first, so the outgoing page picks up the right exit, then changes page.
    static func go(to target: String, forward: Bool, page: Binding<String>, edge: Binding<Edge>,
                   alongside: @escaping () -> Void = {}) {
        edge.wrappedValue = forward ? .trailing : .leading
        DispatchQueue.main.async {
            withAnimation(spring) {
                alongside()
                page.wrappedValue = target
            }
        }
    }
}

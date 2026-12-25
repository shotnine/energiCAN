import SwiftUI
import AppIntents
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var modes: ModeController
    @EnvironmentObject var transport: BLETransport
    @EnvironmentObject var charging: ChargeController
    /// Not observed: AppModel and SignalStore change with every refresh from the bike, which made
    /// this whole list redraw (and scrolling stutter). The few live rows below observe them instead.
    private var model: AppModel { .shared }
    @AppStorage("useMiles") private var useMiles = false
    @AppStorage("useFahrenheit") private var useFahrenheitSetting = false
    @AppStorage("autoGoLive") private var autoGoLive = true
    @AppStorage("charge.showLastEta") private var showLastEta = false
    @AppStorage("spreadLog.max") private var spreadMax = true
    @AppStorage("spreadLog.min") private var spreadMin = false
    @AppStorage("riskNoticeEveryLaunch") private var riskEveryLaunch = false
    @State private var pendingAck: PendingAck?

    struct PendingAck: Identifiable {
        let id = UUID()
        let title: String
        let message: String
        let confirm: () -> Void
    }

    /// A toggle binding that asks for a one-time acknowledgement the first time it's switched on.
    private func guarded(_ base: Binding<Bool>, ack key: String, title: String, message: String) -> Binding<Bool> {
        Binding(
            get: { base.wrappedValue },
            set: { on in
                if on && !UserDefaults.standard.bool(forKey: key) {
                    pendingAck = PendingAck(title: title, message: message) {
                        UserDefaults.standard.set(true, forKey: key)
                        base.wrappedValue = true
                    }
                } else {
                    base.wrappedValue = on
                }
            })
    }
    @AppStorage("clock.sendLocal") private var clockLocal = false
    @AppStorage("clock.offsetMin") private var clockAdjust = 10
    @State private var confirmClock = false
    @State private var clockStatus: String?
    @AppStorage("ride.regenGreen") private var regenGreen = true
    @AppStorage("ride.lockReminder") private var lockReminder = false
    @AppStorage("ride.showStand") private var showStand = true
    @AppStorage("ride.showParkAssist") private var showParkAssist = true
    @AppStorage("ride.showAge") private var showAge = true
    @AppStorage("ride.showGo") private var showGo = true
    @AppStorage("ride.showBlinkers") private var showBlinkers = true
    @AppStorage("ride.tripPage") private var tripPage = true
    @AppStorage("ride.tiltPage") private var tiltPage = true
    @AppStorage(RideLayout.startPageKey) private var startPage = "speed"
    @AppStorage("ride.tilt3D") private var tilt3D = true
    @AppStorage("ride.throttleCorner") private var throttleCorner = "topTrailing"
    @AppStorage("ride.rpmCorner") private var rpmCorner = "off"
    @AppStorage("ride.drawWarm") private var drawWarm = true
    @AppStorage("range.conservative") private var conservative = false
    @AppStorage("range.basis") private var rangeBasis = "recent"
    @AppStorage("range.speedKmh") private var fixedKmh = 110.0
    @AppStorage("range.reserve") private var reserve = 10.0
    @AppStorage("range.atSpeeds") private var atSpeeds = false
    @AppStorage("range.atSpeed1") private var atSpeed1 = 60.0
    @AppStorage("range.atSpeed2") private var atSpeed2 = 90.0
    @AppStorage("range.atSpeed3") private var atSpeed3 = 120.0
    @AppStorage("ride.countersPage") private var countersPage = true
    @AppStorage("speedSource") private var speedSource = "dash"
    @AppStorage("blinker.flash") private var blinkFlash = true
    @AppStorage("blinker.edge") private var blinkEdge = false
    @AppStorage("blinker.click") private var blinkClick = false
    @AppStorage("blinker.clickVolume") private var clickVolume = 0.6
    @AppStorage("blinker.clickDelay") private var clickDelay = 0.0
    @AppStorage("blinker.clickWhen") private var clickWhen = "always"
    @AppStorage("blinker.useLean") private var useLean = true
    @AppStorage("blinker.nagVisual") private var nagVisual = true
    @AppStorage("blinker.nagAudio") private var nagAudio = false
    @AppStorage("blinker.nagSeconds") private var nagSeconds = 20.0
    @AppStorage("blinker.turnAlarm") private var turnAlarm = false
    @AppStorage("blinker.laneAlarm") private var laneAlarm = false
    @AppStorage("blinker.turnSeconds") private var turnSeconds = 3.0
    @AppStorage("charge.skipConfirm") private var skipConfirm = false
    @AppStorage("liveActivity.enabled") private var liveActivity = false
    @AppStorage("liveActivity.energy") private var liveEnergy = true
    @AppStorage("liveActivity.signals") private var liveSignals = true
    @AppStorage("liveActivity.charge") private var liveCharge = true
    @AppStorage("screen.keepOn") private var keepOn = "always"
    @AppStorage(ScreenOrientation.key) private var orientation = "portrait"
    @AppStorage("landscape.columns") private var landscapeColumns = 2
    @AppStorage(SignalStore.socOffsetKey) private var socOffset = 0
    @AppStorage(SignalStore.socReserveKey) private var socReserve = 0
    @AppStorage(BatteryPack.key) private var capacityKWh = BatteryPack.defaultKWh
    @AppStorage(BikeProfile.modelKey) private var bikeModel = ""
    @AppStorage("autoChargeView") private var autoChargeView = true
    @AppStorage("tabs.shown") private var tabsShown = AppTab.defaultShown
    @AppStorage("dash.compactHeader") private var compactHeader = false
    @AppStorage("dash.autoHideHeader") private var autoHideHeader = false
    @AppStorage("dash.autoHideSeconds") private var autoHideSeconds = 5.0
    @AppStorage("ride.showSpeedSource") private var showSpeedSource = true
    @AppStorage("idle.enabled") private var idleEnabled = false
    @AppStorage("idle.minutes") private var idleMinutes = 5.0
    @AppStorage("idle.countdown") private var idleCountdown = 15.0
    @AppStorage("idle.standOnly") private var idleStandOnly = true
    @EnvironmentObject var batteryAlerts: BatteryAlertStore

    @ViewBuilder
    private var cornerOptions: some View {
        Text("Off").tag("off")
        Text("Top left").tag("topLeading")
        Text("Top right").tag("topTrailing")
        Text("Bottom left").tag("bottomLeading")
        Text("Bottom right").tag("bottomTrailing")
    }

    private func speedLabel(_ kmh: Double) -> String {
        useMiles ? String(format: "%.0f mph", kmh / 1.609344) : String(format: "%.0f km/h", kmh)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        YourBikeView()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "motorcycle").font(.title2).foregroundStyle(.green).frame(width: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Your bike").font(.headline)
                                Text((bikeModel.isEmpty ? "Not set up" : bikeModel) + " · " + String(format: "%.1f kWh", capacityKWh))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                let shown = AppTab.shown(tabsShown)
                let tucked = AppTab.optional.filter { !shown.contains($0) && $0 != .charge }
                if !tucked.isEmpty {
                    Section {
                        ForEach(tucked) { tab in
                            NavigationLink {
                                switch tab {
                                case .sniffer: SnifferView(embedded: true)
                                case .rides: RideView(embedded: true)
                                default: DiagnosticsView(embedded: true)
                                }
                            } label: {
                                Label(tab.title, systemImage: tab.icon)
                            }
                        }
                    }
                }
                Section {
                    Toggle("Go live automatically", isOn: $autoGoLive)
                    Toggle("Charge view when plugged in", isOn: $autoChargeView)
                    Picker("Keep screen on", selection: $keepOn) {
                        Text("Always").tag("always")
                        Text("While connected").tag("connected")
                        Text("Off").tag("off")
                    }
                } header: {
                    Text("Connection")
                } footer: {
                    Text("Go live starts the live dashboard as soon as the dongle connects. Charge view switches to Charge when the bike is plugged in and back to Ride when unplugged. Keep screen on stops the phone locking while the app is open.")
                }
                Section {
                    NavigationLink {
                        BatterySizeView()
                    } label: {
                        LabeledContent("Battery and VIN", value: String(format: "%.1f kWh", capacityKWh))
                    }
                    Stepper(value: $socOffset, in: -10...10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Battery % correction: \(MatchDashView.label(socOffset))")
                            LiveSOCText()
                        }
                    }
                    Stepper(value: $socReserve, in: 0...10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Hidden reserve: \(socReserve == 0 ? "Off" : "\(socReserve) %")")
                            Text("Experimental").font(.caption).foregroundStyle(.orange)
                        }
                    }
                } header: {
                    Text("Battery")
                } footer: {
                    Text("If the app's battery % differs from your dash, press − or + until it matches, or tap the battery on the Dash or Charge screen. Battery size is used for charge times, ABRP and range.\n\nHidden reserve (experimental): try this if the gap to your dash grows as the battery empties (for example 1 % apart when full, 3 % at 40 %). Some bikes seem to keep the bottom few percent out of the dash's number; 5 % fits the readings we have. Set it first, then use the correction above for any gap that's left.")
                }
                Section {
                    NavigationLink("Service history") { ServiceHistoryView() }
                } footer: {
                    Text("Optional: keep a record of services, repairs and software updates, and share it as text or a spreadsheet.")
                }
                Section {
                    Toggle("Ride mode and regen controls", isOn: guarded($modes.enabled, ack: "ack.modeControls",
                        title: "Turn on ride mode and regen controls?",
                        message: "The app will be able to change your bike's ride mode and regen level, which changes how it accelerates and slows down. This uses community-researched commands, not an official feature. Use at your own risk."))
                    if modes.enabled {
                        Toggle("Allow changes while moving", isOn: $modes.allowWhileMoving)
                    }
                } header: {
                    Text("Ride modes (experimental)")
                } footer: {
                    Text(modes.allowWhileMoving
                         ? "⚠️ Changes while moving are on. A new ride mode or regen level changes how the bike accelerates and slows the moment it lands, and the app takes a second or two to send it. Only change modes when upright, steady and with the throttle settled, never mid-corner or while braking. You're responsible for using this safely."
                         : "Tap the mode and regen buttons on the Ride screen to change them. Only works while the bike is stopped unless you allow it while moving. The app checks the bike actually switched. Changes are logged with the charge commands.")
                }
                Section {
                    Toggle("Charging controls", isOn: guarded($charging.enabled, ack: "ack.chargeControls",
                        title: "Turn on charging controls?",
                        message: "The app will be able to change the charge current, set the charge limit and stop charging. This uses community-researched commands, not an official feature. Use at your own risk."))
                    if charging.enabled {
                        Toggle("Ask before each send", isOn: Binding(get: { !skipConfirm }, set: { skipConfirm = !$0 }))
                    }
                    Toggle("Show last charge estimate", isOn: $showLastEta)
                    if FileManager.default.fileExists(atPath: ChargeController.auditURL.path()) {
                        ShareLink(item: ChargeController.auditURL) { Label("Charge command log", systemImage: "doc.text") }
                    }
                } header: {
                    Text("Charging")
                } footer: {
                    Text("Lets the Charge view send commands to the bike: set the AC/DC charge current, set the charge limit, and stop a charge. These use the dash's own command frames as captured by the cool-eva project on a 2021 Eva Ribelle; they aren't official Energica tools and may behave differently on other models or firmware. Every send is logged. With \"Ask before each send\" off, current and limit changes go straight to the bike; stopping a charge always asks. Show last charge estimate keeps the last finish time on the Charge screen after unplugging or closing the app (hold it to clear).")
                }
                Section {
                    NavigationLink {
                        SignalsListView()
                    } label: {
                        SignalCountRow()
                    }
                    NavigationLink("Recorded logs") { LogsView() }
                    Toggle("Log highest cell spread", isOn: $spreadMax)
                    Toggle("Log lowest cell spread", isOn: $spreadMin)
                } header: {
                    Text("Data")
                } footer: {
                    Text("Cell spread logs keep records of the gap between the highest and lowest cell (mV), shown in the cell spread card. Highest: at rest, under load and per day. Lowest: at rest only, best and per day.")
                }
                Section {
                    NavigationLink {
                        ABRPView()
                    } label: {
                        LabeledContent("ABRP live data", value: UserDefaults.standard.bool(forKey: "abrp.enabled") ? "On" : "Off")
                    }
                } header: {
                    Text("ABRP")
                } footer: {
                    Text("Sends live data to A Better Route Planner while connected.")
                }
                Section {
                    ForEach(AppTab.optional) { tab in
                        Toggle(isOn: Binding(
                            get: { shown.contains(tab) },
                            set: { on in
                                var list = AppTab.optional.filter { shown.contains($0) }
                                if on { list.append(tab) } else { list.removeAll { $0 == tab } }
                                tabsShown = AppTab.optional.filter { list.contains($0) }.map(\.rawValue).joined(separator: ",")
                            }
                        )) {
                            Label(tab.title, systemImage: tab.icon)
                        }
                    }
                } header: {
                    Text("Tab bar")
                } footer: {
                    Text("Dash and Settings are always in the tab bar. Screens you turn off here are listed at the top of Settings. With Charge off, the Dash tab switches between Ride and Charge.")
                }
                Section {
                    Toggle("One-row header", isOn: $compactHeader)
                    Toggle("Hide header when live", isOn: $autoHideHeader)
                    if autoHideHeader {
                        Stepper("After \(Int(autoHideSeconds)) s", value: $autoHideSeconds, in: 2...30, step: 1)
                    }
                } header: {
                    Text("Dash header")
                } footer: {
                    Text("One-row header puts Ride/Charge and the live or demo button on one line. Hide header tucks those controls away a few seconds after you go live or start a demo, so more of the dash fits; tap the arrow at the top left to bring them back.")
                }
                Section {
                    Picker("Orientation", selection: $orientation) {
                        Text("Portrait").tag("portrait")
                        Text("Turn with phone").tag("auto")
                        Text("Landscape").tag("landscape")
                    }
                    .onChange(of: orientation) { _, _ in ScreenOrientation.apply() }
                    if orientation != "portrait" {
                        Picker("Ride screen columns in landscape", selection: $landscapeColumns) {
                            Text("1").tag(1)
                            Text("2").tag(2)
                            Text("3").tag(3)
                        }
                    }
                } header: {
                    Text("Screen")
                } footer: {
                    Text("In landscape the Dash and Charge screens swap the title and tab bars for one slim bar; its menu at the top left has the other tabs. The ride screen is split into columns (2 by default): the left stays put and the right scrolls, with the battery at the bottom. Landscape keeps its own arrangement: hold any block while in landscape to change it. Turn with phone follows the phone (portrait lock in Control Centre still applies).")
                }
                Section("Units") {
                    Picker("Distance and speed", selection: $useMiles) {
                        Text("Kilometres").tag(false)
                        Text("Miles").tag(true)
                    }
                    Picker("Temperature", selection: $useFahrenheitSetting) {
                        Text("°C").tag(false)
                        Text("°F").tag(true)
                    }
                }
                Section {
                    NavigationLink("Arrange ride screen") { RideLayoutEditor() }
                    Picker("Open on", selection: $startPage) {
                        ForEach(RideLayout.startPages, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    Toggle("Trip page (swipe left)", isOn: $tripPage)
                    Toggle("Tilt page (swipe left)", isOn: $tiltPage)
                    if tiltPage { Toggle("3D bike on the tilt page", isOn: $tilt3D) }
                    Toggle("Trip counters page (swipe left)", isOn: $countersPage)
                    Picker("Speed from", selection: $speedSource) {
                        ForEach(AppModel.speedSources, id: \.id) { Text($0.name).tag($0.id) }
                    }
                    Toggle("Show speed source under speed", isOn: $showSpeedSource)
                    Picker("Throttle % on speed", selection: $throttleCorner) { cornerOptions }
                    Picker("Motor rpm on speed", selection: $rpmCorner) { cornerOptions }
                    Toggle("Disc lock reminder", isOn: $lockReminder)
                    Toggle("Kickstand warning", isOn: $showStand)
                    Toggle("Go indicator", isOn: $showGo)
                    Toggle("Reverse / creep indicator", isOn: $showParkAssist)
                    Toggle("Show how old indicators are", isOn: $showAge)
                        .disabled(!showStand && !showParkAssist && !showGo)
                    Toggle("Regen in green", isOn: $regenGreen)
                    Toggle("Power and consumption in orange/red", isOn: $drawWarm)
                } header: {
                    Text("Ride screen")
                } footer: {
                    Text("Hold any block on the ride screen to rearrange it. Speed: the speedometer is read together with the turn signals, so both update about every 1.5 s; it matches the bike's dash, which reads about 3.5 % above true speed. The wheel sensors are within about 1 % of GPS but update less often. GPS works only while a ride is being recorded (Rides tab). You can also hold the speed on the ride screen to switch. Disc lock reminder: each time the key is turned on, the speed is replaced by a reminder until you tap it or start moving. Indicator age shows when the bike last reported, e.g. (1 s). Red means hard acceleration (50 kW or more, or 150 Wh/km or more).")
                }
                Section {
                    NavigationLink("CarPlay screen") { CarPlaySettingsView() }
                } header: {
                    Text("CarPlay")
                } footer: {
                    Text("Choose the tabs, gauges and numbers CarPlay shows. CarPlay needs the TestFlight or App Store app; sideloaded builds can't use it.")
                }
                Section {
                    ForEach($batteryAlerts.alerts) { $a in
                        VStack(alignment: .leading, spacing: 6) {
                            Stepper("At \(a.pct) %", value: $a.pct, in: 5...95, step: 5)
                            Picker("Ride mode", selection: $a.rideMap) {
                                Text("Don't change").tag(Int?.none)
                                ForEach(RideModes.rideOrder, id: \.self) { i in
                                    Text(RideModes(rideMap: i).rideName ?? "").tag(Int?.some(i))
                                }
                            }
                            Picker("Regen", selection: $a.regenMap) {
                                Text("Don't change").tag(Int?.none)
                                ForEach(0..<4) { i in Text(RideModes(regenMap: i).regenName ?? "").tag(Int?.some(i)) }
                            }
                        }
                    }
                    .onDelete { batteryAlerts.alerts.remove(atOffsets: $0) }
                    Button { batteryAlerts.add() } label: { Label("Add battery alert", systemImage: "plus") }
                } header: {
                    Text("Battery alerts")
                } footer: {
                    Text("A notification when the charge drops to each level (swipe left to delete one). It can also switch ride mode or regen, e.g. to Eco, which needs ride mode controls turned on above. If changes while moving aren't allowed, the switch waits until you stop. Each alert fires once per discharge and resets when you charge.")
                }
                Section {
                    Toggle("Idle reminder", isOn: $idleEnabled)
                    if idleEnabled {
                        Stepper(String(format: "After %.0f min parked", idleMinutes), value: $idleMinutes, in: 1...30)
                        Stepper(String(format: "Countdown: %.0f s", idleCountdown), value: $idleCountdown, in: 5...60, step: 5)
                        Toggle("Only with the side stand down", isOn: $idleStandOnly)
                    }
                } header: {
                    Text("Parked and idle")
                } footer: {
                    Text("When the key is on, the bike is stopped and not charging for the set time, a countdown replaces the speed; tap it to keep going. At zero it sounds the alarm and asks you to turn the bike off. The app can't switch the bike off itself: no OBD command for that is known.")
                }
                Section {
                    if SiriCommands.supported {
                        Text("\"Set the bike to Eco mode\"")
                        Text("\"Set the bike regen to High\"")
                        Text("\"Charge the bike to 80 percent\"")
                        Text("\"Set the bike charging rate\"")
                        ShortcutsLink()
                    } else {
                        Text("Not available in this build").foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Siri")
                } footer: {
                    Text(SiriCommands.supported
                         ? "\"the bike\" can also be \"bike\", \"energiCAN\" or \"Energy Can\". Siri asks for the amps; charge limits go from 50 to 100 % in steps of 5. For your own words, tap the Shortcuts button, make a shortcut from one of these actions and give it any name: saying the name runs it. The same rules apply as for the buttons: the controls must be turned on, the app must be live with the bike, and modes only change while stopped unless you allow it."
                         : "Siri commands only work in the TestFlight version: sideloaded builds can't register them with iOS.")
                }
                Section {
                    Toggle("Turn signal and hazard arrows", isOn: $showBlinkers)
                    if showBlinkers {
                        Toggle("Flash the arrows", isOn: $blinkFlash)
                        Toggle("Flash the screen edge too", isOn: $blinkEdge)
                    }
                    Toggle("Clicking sound", isOn: $blinkClick)
                    if blinkClick {
                        HStack {
                            Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                            Slider(value: $clickVolume, in: 0.1...1) { editing in
                                if !editing { model.blinkerAlerts.preview(.tick) }
                            }
                            Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                        }
                        Picker("Click", selection: $clickWhen) {
                            Text("Whenever it's on").tag("always")
                            Text("Only when left on").tag("forgotten")
                        }
                        if clickWhen == "always" {
                            Stepper(clickDelay == 0 ? "Click: right away" : String(format: "Click: after %.0f s on", clickDelay),
                                    value: $clickDelay, in: 0...60, step: clickDelay < 10 ? 1 : 5)
                        }
                    }
                    Stepper(String(format: "Left on: after %.0f s", nagSeconds), value: $nagSeconds, in: 5...120, step: 5)
                    Toggle("Left on: orange arrows", isOn: $nagVisual)
                    Toggle("Left on: alarm sound", isOn: $nagAudio)
                    Toggle("Alarm when the turn is finished", isOn: $turnAlarm)
                    Toggle("Alarm when the lane change is finished", isOn: $laneAlarm)
                    if turnAlarm || laneAlarm || (blinkClick && clickWhen == "forgotten") {
                        Stepper(String(format: "Straight for %.0f s", turnSeconds), value: $turnSeconds, in: 1...15)
                        Toggle("Use the bike's lean angle", isOn: $useLean)
                    }
                    if nagAudio || turnAlarm || laneAlarm {
                        Button("Play the alarm") { model.blinkerAlerts.preview(.alarm) }
                    }
                } header: {
                    Text("Turn signals")
                } footer: {
                    Text("\"Left on\" counts steady riding above 15 km/h. It starts over when you stop and pauses while you slow down, so waiting to turn doesn't set it off; hazards never do. \"Turn finished\" and \"lane change finished\" use the phone's motion sensors and the bike's speed: after a real turn (45° or more), or after moving over about a lane above 30 km/h, if you've then ridden on for the set time with the signal still on, the alarm sounds. Lane changes are an estimate: a gentle one, or one on a bend, can be missed. The phone needs to be mounted on the bike. \"Use the bike's lean angle\" also counts leaning into a turn (12° or more towards the signal) as a turn, and keeps quiet while the bike is still leaned over. \"Click: only when left on\" keeps the clicks silent until the signal looks forgotten while you ride (left on, turn finished or lane change finished), so the clicking itself is the reminder. Sounds play over music and through a connected helmet headset. The bike only reports its signals in bursts, so sound and arrows can lag the real lamp by up to a second or two.")
                }
                Section {
                    Picker("Range shown", selection: $conservative) {
                        Text("Bike's estimate").tag(false)
                        Text("Conservative").tag(true)
                    }
                    if conservative {
                        Picker("Based on", selection: $rangeBasis) {
                            Text("Recent riding speed").tag("recent")
                            Text("Fixed speed").tag("fixed")
                        }
                        Stepper(useMiles
                                ? String(format: "%@ %.0f mph", rangeBasis == "fixed" ? "Speed" : "Until known:", fixedKmh / 1.609344)
                                : String(format: "%@ %.0f km/h", rangeBasis == "fixed" ? "Speed" : "Until known:", fixedKmh),
                                value: $fixedKmh, in: 40...180, step: useMiles ? 8.04672 : 10)
                        Stepper(String(format: "Keep in reserve: %.0f %%", reserve), value: $reserve, in: 0...30, step: 5)
                    }
                    Toggle("Range at set speeds", isOn: $atSpeeds)
                    if atSpeeds {
                        let step = useMiles ? 8.04672 : 10
                        Stepper("Speed 1: \(speedLabel(atSpeed1))", value: $atSpeed1, in: 30...200, step: step)
                        Stepper("Speed 2: \(speedLabel(atSpeed2))", value: $atSpeed2, in: 30...200, step: step)
                        Stepper("Speed 3: \(speedLabel(atSpeed3))", value: $atSpeed3, in: 30...200, step: step)
                    }
                } header: {
                    Text("Range")
                } footer: {
                    Text((conservative
                         ? "Range from the energy left, minus the reserve, at the chosen speed. Consumption comes from a speed model with 10 % padding, or your last 10 minutes of riding if that was worse. \"Recent riding speed\" uses your average moving speed over the last 10 minutes."
                         : "Shows the range the bike's dash calculates.")
                    + (atSpeeds ? " Range at set speeds shows, under the range, how far you'd get riding steadily at each speed from now: a speed model adjusted to your recent consumption, minus the reserve." : ""))
                }
                if RideLiveActivity.supported {
                    Section {
                        Toggle("Range on Lock Screen", isOn: $liveActivity)
                        if liveActivity {
                            Toggle("Show energy left (kWh)", isOn: $liveEnergy)
                            Toggle("Turn signals in Live Activity", isOn: $liveSignals)
                            Toggle("Charge progress while charging", isOn: $liveCharge)
                        }
                    } header: {
                        Text("Live Activity")
                    } footer: {
                        Text("Shows range and charge on the Lock Screen and in the Dynamic Island while the app is connected. It updates when a number changes, at most every 5 seconds, and goes away 3 minutes after the bike stops reporting. Turn signals show as a glowing arrow (or the hazard triangle) within a second or two; iOS doesn't let Live Activities blink. While charging, Charge progress swaps in the battery %, a bar to the charge limit, the charge power and when it should finish (allowing for Balance assist's slower stage).")
                    }
                    .onChange(of: liveActivity) { _, on in if !on { model.liveActivity.end() } }
                }
                Section {
                    DemoRows()
                } header: {
                    Text("Demo mode")
                } footer: {
                    Text("Runs the whole app on a simulated bike, no dongle needed. Charging runs 60× faster, and charge commands go to the simulator, not the bike.")
                }
                Section {
                    Button {
                        confirmClock = true
                    } label: {
                        Label("Set bike clock to phone time", systemImage: "clock.arrow.2.circlepath")
                    }
                    .disabled(!(transport.isReady || charging.demoMode) || charging.busy)
                    Picker("Time sent", selection: $clockLocal) {
                        Text("UTC (Energica's way)").tag(false)
                        Text("Local time").tag(true)
                    }
                    Stepper(clockAdjust == 0 ? "Clock offset: none" : String(format: "Clock offset: %+d min", clockAdjust),
                            value: $clockAdjust, in: -60...60)
                    if let clockStatus { Text(clockStatus).font(.footnote).foregroundStyle(.secondary) }
                } header: {
                    Text("Bike clock")
                } footer: {
                    Text("Energica's service tool sends UTC and the dash adds its own time zone. If the dash ends up hours off, switch to Local time. The offset is added to the time sent: +10 min is right for the bike this was tested on; set it to whatever makes your dash match.")
                }
                .confirmationDialog("Set the bike's clock?", isPresented: $confirmClock, titleVisibility: .visible) {
                    Button("Set clock") { Task { await syncClock() } }
                } message: {
                    Text("Sends the phone's time to the bike. The bike can't report its time back, so check the dash afterwards.")
                }
                Section("Dongle") {
                    LabeledContent("Status", value: transport.isReady ? "Connected" : "Not connected")
                    AdapterRow()
                    if transport.hasRememberedDevice {
                        Button("Forget dongle", role: .destructive) { transport.forgetDevice() }
                    }
                }
                Section {
                    NavigationLink("Safety notice") { RiskNotice().navigationTitle("Safety notice") }
                    Toggle("Show safety notice at every launch", isOn: $riskEveryLaunch)
                    LabeledContent("Version", value: {
                        let i = Bundle.main.infoDictionary
                        let v = i?["CFBundleShortVersionString"] as? String ?? "?"
                        let b = i?["CFBundleVersion"] as? String ?? "?"
                        return "\(v) (\(b))"
                    }())
                    Text("energiCAN is an unofficial app, not made by or affiliated with Energica. It listens to the bike's data network through an OBD dongle. It only sends commands you ask for: read-only diagnostic requests, and, if you turn them on, charge controls, ride mode and regen changes, and the clock sync. It has no clear-codes functions. (The terminal sends exactly what you type, so use it with care.) Signal meanings come from community research and your own mapping, not official Energica data.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("About")
                }
                Section {
                    ExitAppButton()
                } footer: {
                    Text("Disconnects, ends the Lock Screen Live Activity and closes the app.")
                }
            }
            .navigationTitle("Settings")
            .alert(item: $pendingAck) { a in
                Alert(title: Text(a.title), message: Text(a.message),
                      primaryButton: .destructive(Text("Turn on"), action: a.confirm),
                      secondaryButton: .cancel())
            }
        }
    }

    private func syncClock() async {
        let now = Date().addingTimeInterval(Double(clockAdjust) * 60)
        guard let frame = BikeClock.frame(for: now, timeZone: clockLocal ? .current : TimeZone(identifier: "UTC")!) else {
            clockStatus = "The phone's date is out of range."
            return
        }
        do {
            if try await charging.sendCommand("Set bike clock", [frame]) == nil {
                clockStatus = "Busy with another command; try again."
                return
            }
            clockStatus = "Sent \(now.formatted(date: .omitted, time: .shortened)). Check the bike's dash shows this time."
        } catch {
            clockStatus = "Couldn't send: \(error.localizedDescription)"
        }
    }
}

struct SignalsListView: View {
    @AppStorage("useFahrenheit") private var useFahrenheit = false
    @EnvironmentObject var signals: SignalStore
    @State private var editing: SignalDef?
    @State private var importing = false
    @State private var importError: String?

    var body: some View {
        List {
            ForEach(signals.signals) { def in
                Button {
                    editing = def
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            HStack(spacing: 4) {
                                Text(def.name).foregroundStyle(.primary)
                                if def.verified {
                                    Image(systemName: "checkmark.seal.fill").foregroundStyle(.green).font(.caption)
                                }
                            }
                            Text("\(def.canID) · byte \(def.startByte)+\(def.length) · ×\(def.scale.formatted()) \(def.role == .none ? "" : "· " + def.role.label)")
                                .font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(signals.readings[def.id].map { def.displayString($0.value, fahrenheit: useFahrenheit, miles: UserDefaults.standard.bool(forKey: "useMiles")) } ?? "")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { signals.signals.remove(atOffsets: $0) }
            .onMove { signals.signals.move(fromOffsets: $0, toOffset: $1) }

            if let importError {
                Text(importError).foregroundStyle(.orange)
            }
        }
        .overlay {
            if signals.signals.isEmpty {
                ContentUnavailableView("No signals", systemImage: "map",
                                       description: Text("Add one here or from the Sniffer."))
            }
        }
        .navigationTitle("Signal map")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button("Add Energica starter map") {
                        do { try signals.loadStarterMap(); importError = nil }
                        catch { importError = "Couldn't load starter map: \(error.localizedDescription)" }
                    }
                    Button("Import signals.json…") { importing = true }
                    ShareLink(item: SignalStore.fileURL) { Text("Export / share") }
                } label: { Image(systemName: "square.and.arrow.up.on.square") }
                Button { editing = SignalDef() } label: { Image(systemName: "plus") }
            }
            ToolbarItem(placement: .topBarLeading) { EditButton() }
        }
        .sheet(item: $editing) { SignalEditor(initial: $0) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                try signals.importMap(from: result.get())
                importError = nil
            } catch {
                importError = "Import failed: \(error.localizedDescription)"
            }
        }
    }
}

struct LogsView: View {
    @State private var logs: [URL] = []

    var body: some View {
        List {
            ForEach(logs, id: \.self) { url in
                HStack {
                    VStack(alignment: .leading) {
                        Text(url.lastPathComponent).font(.callout.monospaced())
                        Text(size(of: url)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                        .buttonStyle(.borderless)
                }
            }
            .onDelete { idx in
                for i in idx { try? FileManager.default.removeItem(at: logs[i]) }
                logs = Recorder.allLogs()
            }
        }
        .overlay {
            if logs.isEmpty {
                ContentUnavailableView("No logs", systemImage: "doc.text",
                                       description: Text("Tap the record button in the Sniffer. Logs also appear in the Files app under energiCAN."))
            }
        }
        .navigationTitle("Logs")
        .onAppear { logs = Recorder.allLogs() }
    }

    private func size(of url: URL) -> String {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

/// Drag to reorder the speed page blocks and swipe pages; tick to show or hide blocks.
struct RideLayoutEditor: View {
    @EnvironmentObject var signals: SignalStore
    @AppStorage("ride.pinned") private var pinned = ""
    @AppStorage("ride.layout") private var order = ""
    @AppStorage("ride.layoutHidden") private var hidden = ""
    @AppStorage("ride.pageOrder") private var pageOrder = ""
    @AppStorage(LandscapeLayout.key) private var landStored = ""
    @AppStorage(LandscapeLayout.hiddenKey) private var landHidden = LandscapeLayout.sameAsPortrait
    @State private var sideways = false

    private var land: LandscapeLayout {
        LandscapeLayout(stored: landStored, portrait: RideLayout.items(order: order, pinned: pinned))
    }

    /// One side of the landscape layout. The arrow moves a block across; dragging reorders within the side.
    private func landSide(_ title: String, _ path: WritableKeyPath<LandscapeLayout, [String]>, footer: String) -> some View {
        let off = LandscapeLayout.hidden(landHidden, portrait: hidden)
        return Section {
            ForEach(land[keyPath: path], id: \.self) { id in
                HStack {
                    Button {
                        landHidden = off.symmetricDifference([id]).sorted().joined(separator: ",")
                    } label: {
                        HStack {
                            Image(systemName: off.contains(id) ? "circle" : "checkmark.circle.fill")
                                .foregroundStyle(off.contains(id) ? Color.secondary : Color.green)
                            Text(name(id)).foregroundStyle(Color.primary)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    Button {
                        var l = land
                        l.switchSide(id)
                        withAnimation { landStored = l.stored }
                    } label: { Image(systemName: path == \.left ? "arrow.down" : "arrow.up").padding(6) }
                        .accessibilityLabel(path == \.left ? "Move to the right side" : "Move to the left side")
                }
                .buttonStyle(.borderless)
            }
            .onMove { from, to in
                var l = land
                l[keyPath: path].move(fromOffsets: from, toOffset: to)
                landStored = l.stored
            }
        } header: {
            Text(title)
        } footer: {
            Text(footer)
        }
    }

    var body: some View {
        let hiddenSet = Set(hidden.split(separator: ",").map(String.init))
        List {
            Section {
                Picker("Layout", selection: $sideways) {
                    Text("Portrait").tag(false)
                    Text("Landscape").tag(true)
                }
                .pickerStyle(.segmented)
            }
            if sideways {
                landSide("Left side", \.left, footer: "Stays put while you ride.")
                landSide("Right side", \.right, footer: "Scrolls. The battery bar stays in view when it's last. Tap a block to show or hide it in landscape only; the arrow moves it to the other side. With 1 column in landscape, the portrait layout is used.")
            } else {
            Section {
                ForEach(RideLayout.items(order: order, pinned: pinned), id: \.self) { id in
                    Button {
                        if id.hasPrefix("sig:"), let u = UUID(uuidString: String(id.dropFirst(4))) {
                            RideLayout.setPinned(RideLayout.pinned().filter { $0 != u })
                            pinned = UserDefaults.standard.string(forKey: "ride.pinned") ?? ""
                            return
                        }
                        var h = hiddenSet
                        if h.contains(id) { h.remove(id) } else { h.insert(id) }
                        hidden = h.sorted().joined(separator: ",")
                    } label: {
                        HStack {
                            Image(systemName: id.hasPrefix("sig:") ? "pin.fill"
                                  : hiddenSet.contains(id) ? "circle" : "checkmark.circle.fill")
                                .foregroundStyle(hiddenSet.contains(id) ? Color.secondary : Color.green)
                            Text(name(id)).foregroundStyle(.primary)
                        }
                    }
                }
                .onMove { from, to in
                    var list = RideLayout.items(order: order, pinned: pinned)
                    list.move(fromOffsets: from, toOffset: to)
                    order = list.joined(separator: ",")
                }
            } header: {
                Text("Speed page")
            } footer: {
                Text("Tap to show or hide a block (tapping a pinned signal removes it). You can also hold any block on the ride screen to rearrange it there. Newly added items go to the bottom.")
            }
            }
            Section {
                ForEach(RideLayout.ordered(pageOrder, all: RideLayout.pages), id: \.self) { id in
                    Text(RideLayout.name(id))
                }
                .onMove { from, to in
                    var list = RideLayout.ordered(pageOrder, all: RideLayout.pages)
                    list.move(fromOffsets: from, toOffset: to)
                    pageOrder = list.joined(separator: ",")
                }
            } header: {
                Text("Swipe pages, right of the speed page")
            } footer: {
                Text("The tilt page sits to the left of the speed page. Turn pages on or off in Settings → Ride screen.")
            }
            Section {
                if sideways {
                    Button("Reset landscape layout") { landStored = ""; landHidden = LandscapeLayout.sameAsPortrait }
                } else {
                    Button("Reset to default") { order = ""; hidden = ""; pageOrder = "" }
                }
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Arrange ride screen")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func name(_ id: String) -> String {
        if id.hasPrefix("sig:"), let u = UUID(uuidString: String(id.dropFirst(4))) {
            return signals.signals.first { $0.id == u }?.name ?? "Signal"
        }
        return RideLayout.name(id)
    }
}

// MARK: - Live rows: small views that observe the busy models, so the rest of Settings doesn't

private struct LiveSOCText: View {
    @EnvironmentObject var signals: SignalStore
    var body: some View {
        if let soc = signals.value(for: .soc) {
            Text("App shows \(Int(soc.rounded())) %").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

private struct SignalCountRow: View {
    @EnvironmentObject var signals: SignalStore
    var body: some View { LabeledContent("Signal map", value: "\(signals.signals.count)") }
}

private struct AdapterRow: View {
    @EnvironmentObject var elm: ELM327
    var body: some View {
        if !elm.adapterInfo.isEmpty { LabeledContent("Adapter", value: elm.adapterInfo) }
    }
}

private struct DemoRows: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if let demo = model.demo {
            LabeledContent("Running", value: demo.label)
            Button("End demo", role: .destructive) { model.stopDemo() }
        }
        ForEach(DemoBus.Scenario.allCases) { sc in
            Button {
                Task { await model.startDemo(sc) }
            } label: {
                Label("Demo: \(sc.label)", systemImage: model.demo == sc ? "checkmark.circle.fill" : "play.circle")
            }
        }
    }
}

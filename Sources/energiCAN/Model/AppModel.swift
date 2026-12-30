import Foundation
import Combine
import UIKit

/// Wires the dongle, decoders, recorder and ride tracker together and
/// drives the 5 Hz UI refresh.
@MainActor
final class AppModel: ObservableObject {
    /// The one model, created at launch by the app delegate.
    static let shared = AppModel()

    let transport: BLETransport
    let elm: ELM327
    let frames = FrameStore()
    let signals = SignalStore()
    let recorder = Recorder()
    let rides = RideTracker()
    let diagnostics: Diagnostics
    let charging: ChargeController
    let counters = CounterStore()
    let batteryAlerts = BatteryAlertStore()
    let spreadLog = CellSpreadLog()
    let blinkerAlerts = BlinkerAlerts()
    let liveActivity = RideLiveActivity()
    let abrp = ABRPUploader()
    /// Frames collected during a snapshot's bus scan (latest per ID, with a count); nil otherwise.
    var snapshotFrames: [UInt32: (frame: CANFrame, count: Int)]?
    /// Progress text while a snapshot is being made.
    /// True while All signals is open, so following the bike between Ride and Charge waits.
    @Published var detailOpen = false
    @Published var snapshotStatus: String?

    /// Peak drive power and peak regen since the stream started (kW, both positive).
    @Published private(set) var peakPowerKW: Double = 0
    @Published private(set) var peakRegenKW: Double = 0

    @Published var sniffFilter: CANFilter = {
        if let data = UserDefaults.standard.data(forKey: "sniffFilter"),
           let f = try? JSONDecoder().decode(CANFilter.self, from: data) { return f }
        return CANFilter()
    }() {
        didSet {
            if let data = try? JSONEncoder().encode(sniffFilter) {
                UserDefaults.standard.set(data, forKey: "sniffFilter")
            }
        }
    }

    private var timer: AnyCancellable?
    private var forwarders: [AnyCancellable] = []

    init() {
        transport = BLETransport()
        elm = ELM327(transport: transport)
        diagnostics = Diagnostics(elm: elm, frames: frames)
        charging = ChargeController(elm: elm)

        elm.onFrame = { [unowned self] f in self.ingest(f) }
        charging.isStreaming = { [unowned self] in self.dashboardStreaming }
        modes = ModeController(model: self)
        elm.onInitialized = { [unowned self] in
            self.needsLockCheck = true
            let auto = UserDefaults.standard.object(forKey: "autoGoLive") as? Bool ?? true
            guard auto, self.demo == nil, !self.signals.signals.isEmpty else { return }
            Task { try? await self.startDashboardStream() }
        }
        charging.restartStream = { [unowned self] in
            try? await self.startDashboardStream()
        }

        timer = Timer.publish(every: 0.2, on: .main, in: .common)
            .autoconnect()
            .sink { [unowned self] _ in self.tickIfDue(minGap: 0.15) }

        // A Live Activity from an earlier run can outlive the app: clear it, and end ours if iOS
        // terminates the app (for example when it's swiped away while connected in the background).
        // A background relaunch (Bluetooth state restoration) keeps the one already on the Lock Screen:
        // iOS doesn't let an app start a new Live Activity from the background.
        if inBackground { liveActivity.adoptLeftover() } else { liveActivity.endAllNow() }
        forwarders.append(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)
            .sink { [unowned self] _ in self.liveActivity.endAllNow() })
        forwarders.append(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [unowned self] _ in self.inBackground = true })
        forwarders.append(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [unowned self] _ in self.inBackground = false })

        // Views read model.transport.isReady and model.elm.isMonitoring: re-publish when those
        // flip, not on every change of the link (log lines, filter switches, overflow counts),
        // which redrew every screen several times a second.
        forwarders.append(transport.$state.map { $0 == .ready }.removeDuplicates().dropFirst()
            .sink { [unowned self] _ in self.objectWillChange.send() })
        forwarders.append(elm.$mode.map { $0 == .monitoring }.removeDuplicates().dropFirst()
            .sink { [unowned self] _ in self.objectWillChange.send() })
    }

    private func ingest(_ f: CANFrame) {
        if snapshotFrames != nil {
            snapshotFrames![f.id] = (f, (snapshotFrames![f.id]?.count ?? 0) + 1)
        }
        frames.ingest(f)
        signals.ingest(f)
        defer {
            // In the background iOS runs the app only when the dongle sends data, and the timer
            // may not fire in between: let the data drive the refresh (ABRP, alerts, Live Activity).
            if inBackground { tickIfDue(minGap: 0.2) }
        }
        recorder.record(f)
        charging.ingest(f)
        if f.id == 0x101, let sub = f.data.first {
            substateTime = f.time
            // b0 = VCU substate. Confirmed on the owner's bike: 0x34 reverse, 0x35 creep forward,
            // 0x29 → 0x2A → 0x2B entering Go, 0x3E parked on the stand.
            let mode: ParkAssist = sub == 0x34 ? .reverse : sub == 0x35 ? .creep : .off
            if mode != parkAssist { parkAssist = mode }
        }
        if f.id == 0x102, f.data.count >= 3 {
            // b2 bit 2 / bit 3: left / right blinker LAMP (flashing); b0 bit 4 / bit 3: left / right switch.
            if f.data[2] & 0x04 != 0 || f.data[0] & 0x10 != 0 { leftBlinkTime = f.time }
            if f.data[2] & 0x08 != 0 || f.data[0] & 0x08 != 0 { rightBlinkTime = f.time }
        }
        if f.id == 0x102, f.data.count >= 2 {
            standTime = f.time
            // b1: bit 4 key on, bit 5 kickstand switch (1 = stand up).
            let key = f.data[1] & 0x10 != 0
            let down = key && f.data[1] & 0x20 == 0
            if down != standDown { standDown = down }
            if key && !keyOn { needsLockCheck = true }   // a new key-on: ask again
            if key != keyOn { trip.key(on: key, odo: signals.value(for: .odometer)); saveTrip() }
            if f.data.count >= 8 {
                // b4-5 roll, b6-7 pitch: LE int16 in 0.1°, from the accelerometer (no gyro).
                rollDeg = Double(Int16(bitPattern: UInt16(f.data[4]) | UInt16(f.data[5]) << 8)) / 10
                pitchDeg = Double(Int16(bitPattern: UInt16(f.data[6]) | UInt16(f.data[7]) << 8)) / 10
            }
            if key != keyOn { keyOn = key }
            let go = key && f.data[1] & 0x08 != 0     // b1 bit 3: Go (ready to ride)
            if go != inGo { inGo = go }
        }
        if f.id == 0x0A0, f.data.count >= 6 {
            frontBrakeBar = Double(f.data[5])
            frontBrakeTime = f.time
        }
        if f.id == 0x109, f.data.count >= 2 {
            throttlePct = Double(UInt16(f.data[0]) | UInt16(f.data[1]) << 8) / 10
            throttleTime = f.time
        }
        if f.id == 0x104, f.data.count >= 8 {
            // Bits 47-61: motor rpm / 4.
            let v = UInt32(f.data[5]) | UInt32(f.data[6]) << 8 | UInt32(f.data[7]) << 16
            motorRpm = Double((v >> 7) & 0x7FFF) * 4
        }
        if f.id == 0x02C, f.data.count >= 4 {
            torqueNm = Double(Int16(bitPattern: UInt16(f.data[2]) | UInt16(f.data[3]) << 8)) / 10
        }
        if f.id == 0x109 {
            // Publish only when something shown changes: writing the time into the published
            // value on every 0x109 frame redrew the app dozens of times a second.
            var m = rideModes
            m.ingest(f)
            if m.rideMap != rideModes.rideMap || m.regenMap != rideModes.regenMap
                || m.changing != rideModes.changing || m.tractionEvent != rideModes.tractionEvent {
                rideModes = m
            }
        }
    }

    /// Experimental ride mode / regen switching.
    private(set) var modes: ModeController!

    enum ParkAssist { case off, reverse, creep }
    /// Reverse / creep-forward mode from the VCU substate (0x101 b0).
    @Published private(set) var parkAssist: ParkAssist = .off
    /// When 0x101 / 0x102 last arrived, for the "(2 s)" age on the indicators.
    private(set) var substateTime: TimeInterval = 0
    private(set) var standTime: TimeInterval = 0

    /// Key on and the side stand is down (from 0x102).
    @Published private(set) var standDown = false
    private var keyOn = false
    /// Last time each blinker lamp (or its switch) was seen on. The lamp flashes, and the app
    /// only samples 0x102 in bursts, so "on" means seen within the last 2.5 s.
    private(set) var leftBlinkTime: TimeInterval = 0
    private(set) var rightBlinkTime: TimeInterval = 0
    enum Blinker { case off, left, right, hazard }
    var blinker: Blinker {
        let now = Date().timeIntervalSince1970
        let l = now - leftBlinkTime < 2.5, r = now - rightBlinkTime < 2.5
        return l && r ? .hazard : l ? .left : r ? .right : .off
    }
    private var blinkerSince: TimeInterval?
    /// The app's own flasher (0.4 s on / 0.4 s off), shared by the arrows and the clicks.
    @Published private(set) var blinkLit = true
    private var blinkPhase = 0
    /// Seconds the current signal has been on, for the "still on?" nudge.
    private(set) var blinkerOnFor: TimeInterval = 0

    /// Apparent roll (+ right) and pitch (+ nose down), degrees, from 0x102.
    private(set) var rollDeg: Double?
    private(set) var pitchDeg: Double?
    /// Roll and pitch only while 0x102 is fresh (≤ 3 s), for views that follow the bike.
    var freshTilt: (roll: Double, pitch: Double)? {
        guard Date().timeIntervalSince1970 - standTime < 3, let r = rollDeg, let p = pitchDeg else { return nil }
        return (r, p)
    }
    /// Front brake pressure (0x0A0 b5, bar; not confirmed) and when it last arrived.
    private(set) var frontBrakeBar: Double?
    private(set) var frontBrakeTime: TimeInterval = 0
    /// The lamps as the 3D bike should show them: signals flash with the app's flasher, the
    /// headlight and tail light are on with the key, brake from the front brake pressure.
    var lamps: BikeLamps {
        let now = Date().timeIntervalSince1970
        let b = blinker
        let on = keyOn && now - standTime < 3
        let braking = now - frontBrakeTime < 1.5 && (frontBrakeBar ?? 0) >= 3
        return BikeLamps(left: (b == .left || b == .hazard) && blinkLit,
                         right: (b == .right || b == .hazard) && blinkLit,
                         brake: braking, running: on)
    }
    /// Throttle position (0x109) and delivered motor torque (0x02C).
    private(set) var throttlePct: Double?
    private var throttleTime: TimeInterval = 0
    /// Throttle only while 0x109 is recent. It's read in turn with other groups, so allow 10 s.
    var freshThrottlePct: Double? {
        Date().timeIntervalSince1970 - throttleTime <= 10 ? throttlePct : nil
    }
    /// Motor speed from 0x104.
    private(set) var motorRpm: Double?
    private(set) var torqueNm: Double?

    /// The app's own trip counters, saved between launches.
    @Published var trip: TripStats = AppModel.loadTrip()
    private var lastTripSave: TimeInterval = 0

    func saveTrip() {
        guard demo == nil else { return }   // the demo bike gets a throwaway trip
        if let d = try? JSONEncoder().encode(trip) { UserDefaults.standard.set(d, forKey: "tripStats") }
        lastTripSave = Date().timeIntervalSince1970
    }

    func resetTrip() {
        trip.resetTrip(odo: signals.value(for: .odometer))
        saveTrip()
    }

    /// The bike is in Go (from 0x102 b1 bit 3).
    @Published private(set) var inGo = false

    /// Disc-lock reminder: set at each key-on (and each new connection or demo),
    /// cleared when the rider confirms or the bike starts moving.
    @Published var needsLockCheck = true

    /// Current ride mode and regen level from 0x109.
    @Published private(set) var rideModes = RideModes()

    // MARK: - Demo mode

    @Published private(set) var demo: DemoBus.Scenario?
    /// The running demo, for its rider controls (throttle, signals, lean).
    private(set) var demoBus: DemoBus?

    /// Runs the app on simulated bike data instead of the dongle.
    func startDemo(_ scenario: DemoBus.Scenario) async {
        needsLockCheck = true
        if demo == nil { saveTrip(); trip = TripStats() }
        dashboardStreaming = false
        if elm.isMonitoring { await elm.stopMonitor() }
        stopDemo()
        if signals.signals.isEmpty { try? signals.loadStarterMap() }
        frames.clear()
        resetPeaks()
        let bus = DemoBus(scenario: scenario) { [unowned self] f in self.ingest(f) }
        demoBus = bus
        charging.demoTransmit = { [weak bus] tx in bus?.handle(tx) ?? [] }
        charging.demoMode = true
        demo = scenario
        bus.start()
    }

    func stopDemo() {
        demoBus?.stop()
        demoBus = nil
        charging.demoTransmit = nil
        charging.demoMode = false
        if demo != nil { trip = Self.loadTrip() }
        demo = nil
    }

    private static func loadTrip() -> TripStats {
        if let d = UserDefaults.standard.data(forKey: "tripStats"),
           let t = try? JSONDecoder().decode(TripStats.self, from: d) { return t }
        return TripStats()
    }

    /// When tick last ran, so the timer and incoming data don't both run it at once.
    private var lastTickTime: TimeInterval = 0
    /// True while another app is on screen; kept up to date by the app's lifecycle notifications.
    private(set) var inBackground = UIApplication.shared.applicationState == .background

    private func tickIfDue(minGap: TimeInterval) {
        let now = Date().timeIntervalSince1970
        guard now - lastTickTime >= minGap else { return }
        lastTickTime = now
        tick()
    }

    private func tick() {
        frames.publish(lists: !inBackground)
        signals.publish()
        recorder.flush()
        charging.publish()
        superviseStream()
        UIApplication.shared.isIdleTimerDisabled = charging.wantsScreenOn || keepScreenOn
        do {
            let s = charging.state.session
            batteryAlerts.evaluate(soc: signals.value(for: .soc), charging: s == .ac || s == .dc, model: self)
        }
        if charging.plan.enabled {
            let soc = signals.value(for: .soc)
            Task { await self.charging.evaluateAssist(soc: soc) }
        }
        if let p = currentPowerKW {
            if p > peakPowerKW { peakPowerKW = p }
            if -p > peakRegenKW { peakRegenKW = -p }
        }
        rides.tick(powerKW: currentPowerKW, soc: signals.value(for: .soc), bikeSpeedKmh: bikeSpeedKmh,
                   throttlePct: freshThrottlePct)
        if needsLockCheck, (currentSpeedKmh ?? 0) > 3 { needsLockCheck = false }
        let b = blinker
        var toggled = false
        if b == .off {
            blinkerSince = nil; blinkerOnFor = 0; blinkPhase = 0
            if !blinkLit { blinkLit = true }
        } else {
            let now = Date().timeIntervalSince1970
            if blinkerSince == nil { blinkerSince = now; blinkLit = true; toggled = true }
            blinkerOnFor = now - blinkerSince!
            blinkPhase += 1
            if blinkPhase % 2 == 0 { blinkLit.toggle(); toggled = true }
        }
        // The bike's lean, only while 0x102 is fresh (it's read together with the speed while riding).
        let lean = Date().timeIntervalSince1970 - standTime < 3 ? rollDeg : nil
        blinkerAlerts.update(blinker: b, onFor: blinkerOnFor, speedKmh: currentSpeedKmh, leanDeg: lean,
                             toggled: toggled, lit: blinkLit, dt: 0.2, demo: demo != nil)
        if demo == nil, let odo = signals.value(for: .odometer) { counters.observe(odo: odo) }
        updateIdle()
        do {
            let s = charging.state.session
            let lo = signals.value(for: .cellMin), hi = signals.value(for: .cellMax)
            let chargingNow = s == .ac || s == .dc
            if demo == nil, let lo, let hi, let def = signals.definition(for: .cellMax),
               let t = signals.readings[def.id]?.time {
                spreadLog.observe(low: lo, high: hi, time: t, soc: signals.value(for: .soc), powerKW: currentPowerKW,
                                  context: chargingNow ? "charging" : (currentSpeedKmh ?? 0) > 3 ? "riding" : "parked")
            }
            if chargingNow {
                let spread = (lo != nil && hi != nil) ? (hi! - lo!) * 1000 : nil
                let soc = signals.value(for: .soc)
                Task { await self.charging.evaluateGoal(soc: soc, spreadMv: spread) }
            }
        }
        charging.bikeNow = charging.bikeEta(signals)
        charging.updateEta(soc: signals.value(for: .soc), powerKW: currentPowerKW,
                           packVolts: signals.value(for: .packVoltage), mainsVolts: signals.value(for: .mainsVoltage),
                           capacityKWh: ChargePlanner.chargeKWh)
        liveActivity.update(model: self)
        rides.wantLocation(forABRP: abrp.configured && abrp.sendLocation && demo == nil
                           && (dashboardStreaming || transport.isReady))
        abrp.tick(model: self)
        abrp.autoOpenIfDue(model: self)
        do {
            let chargingNow = charging.state.session == .ac || charging.state.session == .dc
            var t = trip
            t.tick(odo: signals.value(for: .odometer), powerKW: currentPowerKW, speedKmh: currentSpeedKmh,
                   soc: signals.value(for: .soc), charging: chargingNow, dt: 0.2)
            if t != trip { trip = t }   // parked, nothing changes: don't redraw
            if demo == nil, Date().timeIntervalSince1970 - lastTripSave > 15 { saveTrip() }
        }
        recent.add(speedKmh: currentSpeedKmh, powerKW: currentPowerKW)
    }

    /// "always" (default), "connected" (dongle connected or demo running) or "off".
    private var keepScreenOn: Bool {
        switch UserDefaults.standard.string(forKey: "screen.keepOn") ?? "always" {
        case "off": false
        case "connected": transport.isReady || demo != nil
        default: true
        }
    }

    // MARK: - Parked and idle

    /// Seconds left before the "turn the bike off" reminder, shown in place of the speed.
    @Published private(set) var idleCountdown: Int?
    @Published private(set) var idleExpired = false
    private var idleSince: TimeInterval?

    /// Parked = key on, speed 0, not charging (and side stand down, if that option is on).
    private func updateIdle() {
        let d = UserDefaults.standard
        let now = Date().timeIntervalSince1970
        let session = charging.state.session
        let standOnly = d.object(forKey: "idle.standOnly") as? Bool ?? true
        let parked = d.bool(forKey: "idle.enabled") && keyOn && (dashboardStreaming || demo != nil)
            && session != .ac && session != .dc
            && (currentSpeedKmh.map { $0 < 1 } ?? false)
            && (!standOnly || standDown)
        guard parked else {
            idleSince = nil
            if idleCountdown != nil { idleCountdown = nil }
            if idleExpired { idleExpired = false }
            return
        }
        if idleSince == nil { idleSince = now }
        guard !idleExpired else { return }
        let wait = (d.object(forKey: "idle.minutes") as? Double ?? 5) * 60
        let countdown = d.object(forKey: "idle.countdown") as? Double ?? 15
        let left = wait - (now - idleSince!)
        if left <= 0 {
            idleCountdown = nil
            idleExpired = true
            blinkerAlerts.preview(.alarm)
        } else if left <= countdown {
            let c = Int(left.rounded(.up))
            if c != idleCountdown { idleCountdown = c }
        } else if idleCountdown != nil {
            idleCountdown = nil
        }
    }

    /// The rider tapped the countdown: keep the bike on and start timing again.
    func cancelIdle() {
        idleSince = Date().timeIntervalSince1970
        idleCountdown = nil
        idleExpired = false
    }

    /// The last ~10 minutes of riding, for the conservative range estimate.
    private(set) var recent = RecentRiding()

    /// "dash" (the speedometer's own value from 0x104, read together with the turn signals)
    /// or "wheel" (ABS rear wheel, 0x0A0, ~1 % of GPS).
    var speedSource: String { UserDefaults.standard.string(forKey: "speedSource") ?? "dash" }

    static let speedSources: [(id: String, name: String)] = [
        ("dash", "Speedometer"), ("wheel", "Rear wheel"), ("front", "Front wheel"), ("gps", "GPS"),
    ]

    /// Whether the speed comes from 0x104 (read with the turn signals) rather than 0x0A0.
    var speedFromDash: Bool { speedSource == "dash" || speedSource == "gps" }

    /// The bike's own speed (no GPS), only while it's fresh: for ride top speed and moving time.
    /// Follows the chosen wheel source; "dash" and "gps" both use the speedometer value.
    var bikeSpeedKmh: Double? {
        let dash = signals.freshValue(for: .dashSpeed, maxAge: 3), rear = signals.freshValue(for: .speed, maxAge: 3)
        switch speedSource {
        case "wheel": return rear ?? dash
        case "front":
            let front = signals.signals.first { $0.name == "Speed (front wheel)" }
                .flatMap { d in signals.readings[d.id] }
                .flatMap { r in Date().timeIntervalSince1970 - r.time <= 3 ? r.value : nil }
            return front ?? rear ?? dash
        default: return dash ?? rear
        }
    }

    var currentSpeedKmh: Double? {
        let dash = signals.value(for: .dashSpeed), rear = signals.value(for: .speed)
        let gps = rides.active != nil ? rides.currentSpeedKmh : nil
        switch speedSource {
        case "wheel": return rear ?? dash ?? gps
        case "front": return signals.value(named: "Speed (front wheel)") ?? rear ?? dash ?? gps
        case "gps": return gps ?? dash ?? rear       // GPS only while a ride is being recorded
        default: return dash ?? rear ?? gps
        }
    }

    /// The range the dashboard shows: the bike's own figure, or the app's conservative
    /// estimate when that option is on. km.
    var displayRangeKm: Double? {
        let d = UserDefaults.standard
        guard d.bool(forKey: "range.conservative") else { return signals.value(for: .range) }
        guard let e = remainingKWh else { return nil }
        let fixed = d.object(forKey: "range.speedKmh") as? Double ?? 110
        let speed = (d.string(forKey: "range.basis") ?? "recent") == "fixed" ? fixed : (recent.avgMovingSpeedKmh ?? fixed)
        return RangeEstimator.estimate(.init(energyKWh: e, speedKmh: speed, measuredWhPerKm: recent.whPerKm,
                                             reservePct: d.object(forKey: "range.reserve") as? Double ?? 10))?.km
    }

    /// Range if ridden from now at a steady speed: the speed model, scaled to how this
    /// rider and bike have actually been using energy lately (within ±40 %). km.
    func rangeKm(atSpeedKmh v: Double) -> Double? {
        guard let e = remainingKWh, v > 0 else { return nil }
        var factor = 1.0
        if let measured = recent.whPerKm, let avg = recent.avgMovingSpeedKmh, avg > 20 {
            factor = min(1.4, max(0.6, measured / RangeEstimator.modelWhPerKm(speedKmh: avg)))
        }
        let reserve = UserDefaults.standard.object(forKey: "range.reserve") as? Double ?? 10
        let wh = RangeEstimator.modelWhPerKm(speedKmh: v) * factor
        return e * 1000 * max(0, 1 - reserve / 100) / wh
    }

    /// Energy left in the pack: the bike's own figure, or capacity × state of charge.
    var remainingKWh: Double? {
        if let e = signals.value(for: .residualEnergy), e > 0 { return e }
        guard let soc = signals.value(for: .soc) else { return nil }
        let cap = BatteryPack.capacityKWh
        return cap * soc / 100
    }

    /// Power from a mapped power signal, or voltage × current.
    var currentPowerKW: Double? {
        if let p = signals.value(for: .power) { return p }
        if let v = signals.value(for: .packVoltage), let a = signals.value(for: .packCurrent) {
            return v * a / 1000
        }
        return nil
    }

    // MARK: - Actions

    /// Streams just the IDs the dashboard needs, cycling through small filter
    /// groups. Groups carrying the hero numbers (charge, power, speed) are visited
    /// between every other group so they stay fresh.
    ///
    /// While riding, the speedometer (0x104) and turn signals (0x102) share one filter
    /// (it passes 0x100/102/104/106) that is visited between every other group, so speed
    /// and the arrows update together, about every 1.5 s instead of every 4–6 s.
    func startDashboardStream() async throws {
        stopDemo()
        let allIDs = signals.mappedIDs + ChargeController.streamIDs + [0x109, 0x102, 0x101, 0x02C]
        // While charging, keep the charge-session frames fresh instead of speed.
        let chargingNow = charging.state.session == .ac || charging.state.session == .dc
        streamedForCharging = chargingNow
        streamedSpeedSource = speedSource
        streamedPinned = UserDefaults.standard.string(forKey: "ride.pinned") ?? ""
        if !chargingNow {
            let fastIDs: [UInt32] = speedFromDash && signals.definition(for: .dashSpeed) != nil
                ? [0x102, 0x104] : [0x102]
            let fast = CANFilter.covering(ids: fastIDs)
            let groups = CANFilter.groups(for: allIDs.filter { !fast.passes($0) })
            var heroIDs = Set(signals.signals.filter {
                [.soc, .power, .packVoltage, .packCurrent, .speed].contains($0.role)
                    && !(speedFromDash && $0.role == .speed)
            }.compactMap(\.numericID))
            // Signals pinned to the ride screen are refreshed as often as the main numbers.
            let pinned = Set(RideLayout.pinned())
            heroIDs.formUnion(signals.signals.filter { pinned.contains($0.id) }.compactMap(\.numericID))
            if speedSource == "front" { heroIDs.formUnion(signals.signals.filter { $0.name == "Speed (front wheel)" }.compactMap(\.numericID)) }
            heroIDs.insert(0x109)
            let hero = groups.filter { g in heroIDs.contains { g.passes($0) } }
            let other = groups.filter { g in !heroIDs.contains { g.passes($0) } }
            var slow: [(filter: CANFilter, dwell: Double)] = []
            if hero.isEmpty || other.isEmpty {
                slow = groups.map { ($0, 0.7) }
            } else {
                for o in other { slow += hero.map { ($0, 0.5) } + [(o, 0.8)] }
            }
            var schedule: [(filter: CANFilter, dwell: Double)] = []
            for s in slow { schedule += [(fast, 0.7), s] }
            if schedule.isEmpty { schedule = [(fast, 0.7)] }
            // Watch the charge manager (0x610) while stopped: first thing after going live, then
            // every ~6 steps (~5 s), so plugging in is noticed quickly. A full rotation is about a
            // minute, which is how long the charge controls could stay greyed out before. While
            // moving those extra looks are skipped, so riding refreshes are unaffected.
            var probeSteps = Set<Int>()
            if let probe = groups.first(where: { $0.passes(0x610) }) {
                var withProbes: [(filter: CANFilter, dwell: Double)] = [(probe, 1.0)]
                probeSteps.insert(0)
                for (n, step) in schedule.enumerated() {
                    withProbes.append(step)
                    if n % 6 == 5 { probeSteps.insert(withProbes.count); withProbes.append((probe, 0.6)) }
                }
                schedule = withProbes
            }
            try await elm.startMonitor(schedule: schedule) { [weak self] i in
                probeSteps.contains(i) && (self?.currentSpeedKmh ?? 0) > 3
            }
            dashboardStreaming = true
            lastMonitoringSeen = Date().timeIntervalSince1970
            return
        }
        let groups = CANFilter.groups(for: allIDs)
        guard !groups.isEmpty else { return }
        let heroRoles: Set<SignalRole> = chargingNow
            ? [.soc, .power, .packVoltage, .packCurrent]
            : [.soc, .power, .packVoltage, .packCurrent, .speed]
        var heroIDs = Set(signals.signals.filter { heroRoles.contains($0.role) }.compactMap(\.numericID))
        if chargingNow { heroIDs.formUnion([0x610, 0x615, 0x10A, 0x305]) } else { heroIDs.formUnion([0x109, 0x102, 0x101]) }
        let hero = groups.filter { g in heroIDs.contains { g.passes($0) } }
        let other = groups.filter { g in !heroIDs.contains { g.passes($0) } }
        var schedule: [CANFilter] = []
        if other.isEmpty || hero.isEmpty {
            schedule = groups
        } else {
            for o in other { schedule += hero + [o] }
        }
        try await elm.startMonitor(filters: schedule)
        dashboardStreaming = true
        lastMonitoringSeen = Date().timeIntervalSince1970
    }

    /// True from "Go live" until "Stop", even while the adapter briefly pauses to switch
    /// filters. The UI shows this rather than the adapter's moment-to-moment state.
    @Published var dashboardStreaming = false   // set only here and by the snapshot scan
    private var streamedForCharging = false
    private var streamedSpeedSource = ""
    private var streamedPinned = ""
    private var lastMonitoringSeen: TimeInterval = 0
    private var lastAutoRestart: TimeInterval = 0

    /// Keeps the dashboard stream healthy: re-plans it when charging starts/stops,
    /// and restarts it if the adapter dropped out.
    private func superviseStream() {
        guard dashboardStreaming else { return }
        let now = Date().timeIntervalSince1970
        guard transport.isReady else { dashboardStreaming = false; return }
        // A diagnostic read (VIN, fault codes) stops the stream on purpose: wait for it, and
        // give it a few seconds' grace after, instead of restarting the stream mid-read.
        if elm.isMonitoring || diagnostics.running { lastMonitoringSeen = now }
        guard !charging.busy, !diagnostics.running, now - lastAutoRestart > 10 else { return }
        let chargingNow = charging.state.session == .ac || charging.state.session == .dc
        let dropped = now - lastMonitoringSeen > 5
        if chargingNow != streamedForCharging || dropped || (!chargingNow && speedSource != streamedSpeedSource)
            || (!chargingNow && UserDefaults.standard.string(forKey: "ride.pinned") ?? "" != streamedPinned) {
            lastAutoRestart = now
            Task { try? await self.startDashboardStream() }
        }
    }

    func startSniffing() async throws {
        stopDemo()
        dashboardStreaming = false
        try await elm.startMonitor(filter: sniffFilter)
    }

    func resetPeaks() {
        peakPowerKW = 0
        peakRegenKW = 0
    }

    /// "Exit energiCAN": stop streaming and any demo, drop the dongle, end the Live Activity, quit.
    /// The dongle is released first so the bike isn't left mid-command.
    func quit() async {
        stopDemo()
        if dashboardStreaming || elm.isMonitoring { await stopStreaming() }
        transport.disconnect()
        liveActivity.endAllNow()
        try? await Task.sleep(nanoseconds: 300_000_000)
        exit(0)
    }

    func stopStreaming() async {
        dashboardStreaming = false
        await elm.stopMonitor()
    }
}

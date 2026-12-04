import Foundation
import Combine
import UIKit

/// Wires the dongle, decoders, recorder and ride tracker together and
/// drives the 5 Hz UI refresh.
@MainActor
final class AppModel: ObservableObject {
    let transport: BLETransport
    let elm: ELM327
    let frames = FrameStore()
    let signals = SignalStore()
    let recorder = Recorder()
    let rides = RideTracker()
    let diagnostics: Diagnostics
    let charging: ChargeController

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
            .sink { [unowned self] _ in self.tick() }

        // Re-publish child changes so views observing AppModel refresh.
        for child in [transport.objectWillChange, elm.objectWillChange] {
            forwarders.append(child.sink { [unowned self] _ in self.objectWillChange.send() })
        }
    }

    private func ingest(_ f: CANFrame) {
        frames.ingest(f)
        signals.ingest(f)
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
        if f.id == 0x109, f.data.count >= 2 {
            throttlePct = Double(UInt16(f.data[0]) | UInt16(f.data[1]) << 8) / 10
        }
        if f.id == 0x02C, f.data.count >= 4 {
            torqueNm = Double(Int16(bitPattern: UInt16(f.data[2]) | UInt16(f.data[3]) << 8)) / 10
        }
        if f.id == 0x109 {
            var m = rideModes
            m.ingest(f)
            if m.rideMap != rideModes.rideMap || m.regenMap != rideModes.regenMap
                || m.changing != rideModes.changing || f.time - rideModes.time > 2 {
                rideModes = m
            } else {
                rideModes.time = f.time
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
    /// only samples 0x102 in bursts, so "on" means seen within the last 2 s.
    private(set) var leftBlinkTime: TimeInterval = 0
    private(set) var rightBlinkTime: TimeInterval = 0
    enum Blinker { case off, left, right, hazard }
    var blinker: Blinker {
        let now = Date().timeIntervalSince1970
        let l = now - leftBlinkTime < 2, r = now - rightBlinkTime < 2
        return l && r ? .hazard : l ? .left : r ? .right : .off
    }
    private var blinkerSince: TimeInterval?
    /// Seconds the current signal has been on, for the "still on?" nudge.
    private(set) var blinkerOnFor: TimeInterval = 0

    /// Apparent roll (+ right) and pitch (+ nose down), degrees, from 0x102.
    private(set) var rollDeg: Double?
    private(set) var pitchDeg: Double?
    /// Throttle position (0x109) and delivered motor torque (0x02C).
    private(set) var throttlePct: Double?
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
    private var demoBus: DemoBus?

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

    private func tick() {
        frames.publish()
        signals.publish()
        recorder.flush()
        charging.publish()
        superviseStream()
        UIApplication.shared.isIdleTimerDisabled = charging.wantsScreenOn
        if charging.plan.enabled {
            let soc = signals.value(for: .soc)
            Task { await self.charging.evaluateAssist(soc: soc) }
        }
        if let p = currentPowerKW {
            if p > peakPowerKW { peakPowerKW = p }
            if -p > peakRegenKW { peakRegenKW = -p }
        }
        rides.tick(powerKW: currentPowerKW, soc: signals.value(for: .soc))
        if needsLockCheck, (currentSpeedKmh ?? 0) > 3 { needsLockCheck = false }
        if blinker == .off { blinkerSince = nil; blinkerOnFor = 0 } else {
            let now = Date().timeIntervalSince1970
            if blinkerSince == nil { blinkerSince = now }
            blinkerOnFor = now - blinkerSince!
        }
        do {
            let chargingNow = charging.state.session == .ac || charging.state.session == .dc
            trip.tick(odo: signals.value(for: .odometer), powerKW: currentPowerKW, speedKmh: currentSpeedKmh,
                      soc: signals.value(for: .soc), charging: chargingNow, dt: 0.2)
            if demo == nil, Date().timeIntervalSince1970 - lastTripSave > 15 { saveTrip() }
        }
        recent.add(speedKmh: currentSpeedKmh, powerKW: currentPowerKW)
    }

    /// The last ~10 minutes of riding, for the conservative range estimate.
    private(set) var recent = RecentRiding()

    var currentSpeedKmh: Double? {
        signals.value(for: .speed) ?? (rides.active != nil ? rides.currentSpeedKmh : nil)
    }

    /// Energy left in the pack: the bike's own figure, or capacity × state of charge.
    var remainingKWh: Double? {
        if let e = signals.value(for: .residualEnergy), e > 0 { return e }
        guard let soc = signals.value(for: .soc) else { return nil }
        let cap = UserDefaults.standard.object(forKey: "planner.capacity") as? Double ?? 21.5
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
    func startDashboardStream() async throws {
        stopDemo()
        let groups = CANFilter.groups(for: signals.mappedIDs + ChargeController.streamIDs + [0x109, 0x102, 0x101, 0x02C])
        guard !groups.isEmpty else { return }
        // While charging, keep the charge-session frames fresh instead of speed.
        let chargingNow = charging.state.session == .ac || charging.state.session == .dc
        streamedForCharging = chargingNow
        let heroRoles: Set<SignalRole> = chargingNow
            ? [.soc, .power, .packVoltage, .packCurrent]
            : [.soc, .power, .packVoltage, .packCurrent, .speed]
        var heroIDs = Set(signals.signals.filter { heroRoles.contains($0.role) }.compactMap(\.numericID))
        if chargingNow { heroIDs.formUnion([0x610, 0x615, 0x10A]) } else { heroIDs.formUnion([0x109, 0x102, 0x101]) }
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
    @Published private(set) var dashboardStreaming = false
    private var streamedForCharging = false
    private var lastMonitoringSeen: TimeInterval = 0
    private var lastAutoRestart: TimeInterval = 0

    /// Keeps the dashboard stream healthy: re-plans it when charging starts/stops,
    /// and restarts it if the adapter dropped out.
    private func superviseStream() {
        guard dashboardStreaming else { return }
        let now = Date().timeIntervalSince1970
        guard transport.isReady else { dashboardStreaming = false; return }
        if elm.isMonitoring { lastMonitoringSeen = now }
        guard !charging.busy, now - lastAutoRestart > 10 else { return }
        let chargingNow = charging.state.session == .ac || charging.state.session == .dc
        let dropped = now - lastMonitoringSeen > 5
        if chargingNow != streamedForCharging || dropped {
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

    func stopStreaming() async {
        dashboardStreaming = false
        await elm.stopMonitor()
    }
}

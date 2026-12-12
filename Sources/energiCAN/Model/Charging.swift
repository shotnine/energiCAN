import Foundation
import UserNotifications

/// Charge-session telemetry and the charge commands (set AC/DC current, stop, SOC limit).
///
/// Frame layouts are from the cool-eva project's on-bike captures
/// (docs/can-0x121-charge-command.md, docs/dash-command-0x2c-charge-limit.md):
///   0x120 is the dash → VCU request channel; a frame there with bit 7 of b0 set commits.
///   0x121 carries the command / the VCU's answer.
/// These are the only frames energiCAN ever transmits, and only when the user turns on
/// charging controls and confirms each change.
@MainActor
final class ChargeController: ObservableObject {
    enum Session: Equatable {
        case unknown   // no charge-manager frames received yet
        case none
        case ac, dc

        var label: String {
            switch self {
            case .unknown: "Unknown"
            case .none: "Not charging"
            case .ac: "AC charging"
            case .dc: "DC fast charging"
            }
        }
    }

    struct State: Equatable {
        var session: Session = .unknown
        var acCommittedA: Double?   // 0x10A b7 ÷ 7: the VCU's committed AC setpoint
        var acSelectedA: Int?       // last AC value seen on 0x121
        var acCeilingA: Int?        // AC ceiling the dash uses (0x121 0x1A b4)
        var acSupplyA: Int?         // what the AC station offers (0x620 b1)
        var dcTargetA: Int?         // the bike's request to the DC station (0x615 b2)
        var dcSelectedA: Int?       // last DC value seen on 0x121
        var dcCeilingA: Int?        // 0x121 0x18 b4, or the configured max on 0x625 b2
        var dcStationA: Int?        // what the DC station offers (0x620 b0)
        var socLimitPct: Int?       // 0x121 0x2C b2
        var inletPresent: Bool?     // 0x610 b0 bit 3 (CM_INL_STS)
        var inletLocked: Bool?      // 0x610 b0 bit 4 (CM_INL_LKSTS)
        var mainsA: Double?         // 0x305 b1 ÷ 10: measured wall current while AC charging
    }

    /// CAN IDs to include in the dashboard stream.
    static let streamIDs: [UInt32] = [0x10A, 0x121, 0x305, 0x610, 0x615, 0x620, 0x625]

    static let acFallbackCeiling = 15   // the only AC ceiling captured on the reference bike

    @Published private(set) var state = State()
    @Published private(set) var busy = false
    @Published private(set) var status: String?
    @Published var enabled: Bool = UserDefaults.standard.bool(forKey: "chargeControlsEnabled") {
        didSet { UserDefaults.standard.set(enabled, forKey: "chargeControlsEnabled") }
    }

    /// Demo mode: commands go to the simulator instead of the dongle.
    @Published var demoMode = false
    var demoTransmit: (([ELM327.TXFrame]) -> [CANFrame])?

    /// Charging controls are usable when the rider turned them on, or in demo mode.
    var controlsAvailable: Bool { enabled || demoMode }

    private var live = State()
    private var sessionByte: UInt8?
    private var sessionTime: TimeInterval = 0

    private let elm: ELM327
    /// Restarts the dashboard stream after a write, if it was running.
    var restartStream: (() async -> Void)?
    /// Whether the dashboard stream is meant to be running (stable across filter switches).
    var isStreaming: (() -> Bool)?

    init(elm: ELM327) {
        self.elm = elm
    }

    // MARK: - Decoding

    func ingest(_ f: CANFrame) {
        let d = f.data
        guard !f.extended, d.count == 8 else { return }
        switch f.id {
        case 0x610 where d[4] == 0xF1:
            sessionByte = d[7]
            sessionTime = f.time
            live.inletPresent = d[0] & 0x08 != 0
            live.inletLocked = d[0] & 0x10 != 0
        case 0x305:
            live.mainsA = Double(d[1]) / 10
        case 0x10A:
            live.acCommittedA = (Double(d[7]) / 7 * 10).rounded() / 10
        case 0x615 where d[1] == 0x01 && d[4...7].allSatisfy({ $0 == 0 }):
            live.dcTargetA = Int(d[2])
        case 0x620 where d[3] != 0 && d[4...7].allSatisfy({ $0 == 0 }):
            live.dcStationA = Int(d[0])
            live.acSupplyA = Int(d[1])
        case 0x625 where d[1] == 0x01 && d[3] == 0xFF:
            if live.dcCeilingA == nil { live.dcCeilingA = Int(d[2]) }
        case 0x121 where d[1] == 0xFF:
            decodeCommand(d)
        default:
            break
        }
    }

    private func decodeCommand(_ d: [UInt8]) {
        if (d[0] == 0x18 || d[0] == 0x1A), d[3] == 1, d[5...7].allSatisfy({ $0 == 0 }), d[2] >= 1, d[2] <= d[4] {
            if d[0] == 0x1A {
                live.acSelectedA = Int(d[2])
                live.acCeilingA = Int(d[4])
            } else {
                live.dcSelectedA = Int(d[2])
                live.dcCeilingA = Int(d[4])
            }
        } else if d[0] == 0x2C, d[3...7].allSatisfy({ $0 == 0 }), d[2] <= 100 {
            live.socLimitPct = Int(d[2])
        }
    }

    /// While a snapshot's bus scan has the dongle (~25 s), 0x610 isn't streamed; keep the last
    /// session instead of timing it out, which flipped the app to Ride and back mid-scan.
    var holdSession = false {
        didSet { if !holdSession { sessionTime = Date().timeIntervalSince1970 } }
    }

    func publish() {
        var s = live
        if let b = sessionByte {
            // The stream visits 0x610 every second or so while charging, and every ~15 s
            // otherwise; 20 s keeps the controls from flickering off between visits.
            let fresh = holdSession || Date().timeIntervalSince1970 - sessionTime < 20
            s.session = !fresh ? .none : b == 0x02 ? .ac : b == 0x23 ? .dc : .none
        } else {
            s.session = .unknown
        }
        let charging = s.session == .ac || s.session == .dc
        let wasCharging = state.session == .ac || state.session == .dc
        if charging && !wasCharging { resetAssistForNewSession() }
        if s != state { state = s }
    }

    // MARK: - Balance assist

    /// Charge at full current to `triggerPct`, then drop to a low current so the
    /// cells finish (and balance) gently. Sent once per charge session; if the rider
    /// changes the current afterwards, the app leaves it alone.
    struct BalancePlan: Codable, Equatable {
        var enabled = false
        var triggerPct = 80
        var acAmps = 4
        var dcAmps = 20
        var keepScreenOn = true
        /// App-side balance goal: tell the rider (and optionally stop the charge) once the cell
        /// spread has stayed at or under this many mV for 2 minutes above `triggerPct`.
        var goalEnabled = false
        var goalMv = 20
        var stopAtGoal = false

        static let goalRange = 5...50

        init() {}

        // Older saved plans lack the goal fields; fill them in rather than discarding the plan.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
            triggerPct = try c.decodeIfPresent(Int.self, forKey: .triggerPct) ?? 80
            acAmps = try c.decodeIfPresent(Int.self, forKey: .acAmps) ?? 4
            dcAmps = try c.decodeIfPresent(Int.self, forKey: .dcAmps) ?? 20
            keepScreenOn = try c.decodeIfPresent(Bool.self, forKey: .keepScreenOn) ?? true
            goalEnabled = try c.decodeIfPresent(Bool.self, forKey: .goalEnabled) ?? false
            goalMv = try c.decodeIfPresent(Int.self, forKey: .goalMv) ?? 20
            stopAtGoal = try c.decodeIfPresent(Bool.self, forKey: .stopAtGoal) ?? false
        }
    }

    @Published var plan: BalancePlan = {
        if let d = UserDefaults.standard.data(forKey: "balancePlan"),
           let p = try? JSONDecoder().decode(BalancePlan.self, from: d) { return p }
        return BalancePlan()
    }() {
        didSet {
            if let d = try? JSONEncoder().encode(plan) { UserDefaults.standard.set(d, forKey: "balancePlan") }
        }
    }
    @Published private(set) var assistStatus: String?

    private var assistDone = false
    private var assistAttempts = 0
    private var assistLastAttempt: TimeInterval = 0
    private var assistRunning = false

    // MARK: - Balance goal

    @Published private(set) var goalStatus: String?
    private var goalSince: TimeInterval?
    private var goalDone = false

    /// Turns the goal on at `mv` and starts watching afresh, even if this charge already reached one.
    func setGoal(mv: Int) {
        plan.goalMv = mv
        plan.goalEnabled = true
        goalSince = nil
        goalDone = false
        goalStatus = nil
    }

    /// Called from the refresh loop while charging, with the latest SoC and cell spread (mV).
    func evaluateGoal(soc: Double?, spreadMv: Double?) async {
        guard plan.goalEnabled, !goalDone, state.session == .ac || state.session == .dc else { return }
        let goal = Double(min(max(plan.goalMv, BalancePlan.goalRange.lowerBound), BalancePlan.goalRange.upperBound))
        guard let soc, let spreadMv else { goalStatus = "Waiting for cell readings."; return }
        guard soc >= Double(plan.triggerPct) else {
            goalStatus = String(format: "Watching from %d %% (now %.0f %%, spread %.0f mV).", plan.triggerPct, soc, spreadMv)
            goalSince = nil
            return
        }
        let now = Date().timeIntervalSince1970
        guard spreadMv <= goal else {
            goalSince = nil
            goalStatus = String(format: "Spread %.0f mV, goal %.0f mV.", spreadMv, goal)
            return
        }
        if goalSince == nil { goalSince = now }
        let held = now - goalSince!
        guard held >= 120 else {
            goalStatus = String(format: "Spread %.0f mV: at goal, confirming (%.0f s).", spreadMv, 120 - held)
            return
        }
        goalDone = true
        var text = String(format: "Cells balanced to %.0f mV at %.0f %%.", spreadMv, soc)
        if plan.stopAtGoal && controlsAvailable {
            await stopCharging()
            text += " Charging stopped."
        }
        goalStatus = text
        let content = UNMutableNotificationContent()
        content.title = "energiCAN charging"
        content.body = text
        content.sound = .default
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "balance-goal", content: content, trigger: nil))
    }

    // MARK: - ETA

    /// Time to the charge target at the current (smoothed) charge power. When balance assist
    /// will drop the current at its trigger %, the part above it is timed at the slow current.
    struct ChargeETA: Equatable {
        var minutes: Int
        var targetPct: Int
        var kW: Double
        /// minutes / kW use the session average (since the session started or since connecting)
        /// rather than the current rate. The rider picks which ("charge.etaBasis").
        var usesAverage = false
        /// The same estimate on the other basis, when there is one.
        var altMinutes: Int? = nil
        var altKW: Double? = nil
        var finish: Date { Date().addingTimeInterval(Double(minutes) * 60) }
        var altFinish: Date? { altMinutes.map { Date().addingTimeInterval(Double($0) * 60) } }
    }

    @Published private(set) var eta: ChargeETA?
    private var etaKW: Double?

    /// The last estimate made on a real bike, kept across disconnects and relaunches
    /// (UserDefaults "charge.lastEta"), so the finish time is still there after the app is closed.
    struct SavedETA: Codable, Equatable {
        var finish: Date
        var targetPct: Int
        var socPct: Double
        var kW: Double
        var savedAt: Date
        var dc: Bool
        var average: Bool? = nil
        /// The same estimate on the other basis (current rate vs session average), when there was one.
        var altFinish: Date? = nil
        var altKW: Double? = nil
        /// The bike's own (dash) estimate at the time, uncapped.
        var bikeFinish: Date? = nil
        var bikeTarget: Int? = nil
    }

    /// The bike's estimate this tick, set by AppModel before `updateEta` so it's saved with the ETA.
    var bikeNow: (minutes: Int, target: Int)?

    static let lastEtaKey = "charge.lastEta"
    @Published private(set) var lastEta: SavedETA? = UserDefaults.standard.data(forKey: ChargeController.lastEtaKey)
        .flatMap { try? JSONDecoder().decode(SavedETA.self, from: $0) }

    private func saveEta(_ e: ChargeETA, soc: Double, dc: Bool) {
        let minute = { (d: Date) in Date(timeIntervalSince1970: (d.timeIntervalSince1970 / 60).rounded() * 60) }
        let finish = minute(e.finish)
        let alt = e.altFinish.map(minute)
        let bike = bikeNow.map { minute(Date().addingTimeInterval(Double($0.minutes) * 60)) }
        // Write when a shown finish minute, target or SOC moves, not on every tick.
        if let old = lastEta, old.finish == finish, old.targetPct == e.targetPct, Int(old.socPct) == Int(soc), old.dc == dc,
           (old.average ?? false) == e.usesAverage, old.altFinish == alt, old.bikeFinish == bike {
            return
        }
        let saved = SavedETA(finish: finish, targetPct: e.targetPct, socPct: soc, kW: e.kW, savedAt: Date(), dc: dc,
                             average: e.usesAverage, altFinish: alt, altKW: e.altKW,
                             bikeFinish: bike, bikeTarget: bikeNow?.target)
        lastEta = saved
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: Self.lastEtaKey) }
    }

    private func resetAverage() {
        avgEnergyKWh = 0
        avgSeconds = 0
        if avgSince != nil { avgSince = nil }
    }

    // MARK: - The bike's own estimate, uncapped

    /// The dash's "Estimated time left" isn't on the bus, and on AC it's capped at 9 h 59 min.
    /// It is energy ÷ input power: (target − SOC) × ~163 Wh per % ÷ power, where the power is the
    /// wall's (mains V × measured mains A) on AC and the pack's (V × A) on DC, and the target is
    /// 100 % on AC, 80 % on DC. Checked against 3 dash readings taken with snapshots
    /// (5.2/8.4/13.7 A: 320/198/122 min vs the dash's 320/200/123) and one DC reading (~165 Wh/%).
    /// It runs long above ~85 % SOC, where the dash shortens. "Match the dash" refits Wh per %.
    static let bikeEtaWhKey = "charge.bikeEtaWhPerPct"
    nonisolated static let defaultBikeEtaWh = 163.0

    struct BikeEtaInputs { var powerKW: Double; var whPerPct: Double; var target: Int; var dc: Bool }

    /// The power the bike's estimate divides by, or nil when not charging or it isn't known.
    func bikeEtaInputs(_ signals: SignalStore) -> BikeEtaInputs? {
        let wh = UserDefaults.standard.object(forKey: Self.bikeEtaWhKey) as? Double ?? Self.defaultBikeEtaWh
        switch state.session {
        case .ac:
            guard let a = state.mainsA ?? state.acCommittedA, a >= 0.5 else { return nil }
            let v = signals.value(for: .mainsVoltage).flatMap { $0 > 90 ? $0 : nil } ?? 230
            return .init(powerKW: v * a / 1000, whPerPct: wh, target: 100, dc: false)
        case .dc:
            guard let v = signals.value(for: .packVoltage), v > 100 else { return nil }
            let a = signals.value(for: .packCurrent).map(abs).flatMap { $0 >= 1 ? $0 : nil } ?? state.dcTargetA.map(Double.init)
            guard let a, a >= 1 else { return nil }
            return .init(powerKW: v * a / 1000, whPerPct: wh, target: 80, dc: true)
        default:
            return nil
        }
    }

    /// Minutes to the dash's target as the bike would estimate them, without its 9 h 59 min cap.
    func bikeEta(_ signals: SignalStore) -> (minutes: Int, target: Int)? {
        guard let soc = signals.value(for: .soc), let i = bikeEtaInputs(signals), soc.rounded() < Double(i.target) else { return nil }
        let hours = (Double(i.target) - soc.rounded()) * i.whPerPct / 1000 / i.powerKW
        return (Int((hours * 60).rounded()), i.target)
    }

    /// Refits Wh per % from what the dash shows now. Returns false without a reading or a sane value.
    @discardableResult
    func matchDash(minutes: Int, _ signals: SignalStore) -> Bool {
        guard let soc = signals.value(for: .soc), let i = bikeEtaInputs(signals), soc.rounded() < Double(i.target),
              minutes > 0, i.dc || minutes < 599 else { return false }
        let wh = Double(minutes) / 60 * i.powerKW * 1000 / (Double(i.target) - soc.rounded())
        guard wh > 50, wh < 400 else { return false }
        UserDefaults.standard.set(wh.rounded(), forKey: Self.bikeEtaWhKey)
        objectWillChange.send()
        return true
    }

    func clearLastEta() {
        lastEta = nil
        UserDefaults.standard.removeObject(forKey: Self.lastEtaKey)
    }
    private var etaLast: TimeInterval = 0
    private var etaStepCount = 0
    private var avgEnergyKWh = 0.0
    private var avgSeconds = 0.0
    /// When the session average started counting.
    @Published private(set) var avgSince: Date?

    /// Called from the refresh loop. Recomputes about once a second.
    func updateEta(soc: Double?, powerKW: Double?, packVolts: Double?, mainsVolts: Double?, capacityKWh: Double) {
        let session = state.session
        guard session == .ac || session == .dc else {
            if eta != nil { eta = nil }
            etaKW = nil
            resetAverage()
            return
        }
        let now = Date().timeIntervalSince1970
        guard now - etaLast >= 1 else { return }
        let dt = etaLast == 0 ? 0 : now - etaLast
        etaLast = now
        if let p = powerKW.map(abs), p.isFinite {
            if dt > 0, dt < 10 {
                avgEnergyKWh += p * dt / 3600
                avgSeconds += dt
                if avgSince == nil { avgSince = Date() }
            }
            // About 15 s of smoothing, so one noisy sample doesn't move the finish time. When the
            // power has sat more than 15 % away for 3 samples in a row (a current change), jump to it.
            if let k = etaKW, k > 0.05, abs(p - k) / k > 0.15 { etaStepCount += 1 } else { etaStepCount = 0 }
            if etaStepCount >= 3 {
                etaKW = p
                etaStepCount = 0
            } else {
                etaKW = etaKW.map { $0 + (dt / (15 + dt)) * (p - $0) } ?? p
            }
        }
        let target = (state.socLimitPct ?? 0) >= 50 ? state.socLimitPct! : 100
        guard let soc, let kw = etaKW, kw >= 0.05 else { if eta != nil { eta = nil }; return }
        func hoursAt(_ kw: Double) -> Double {
            if soc >= Double(target) { return 0 }
            if plan.enabled, !assistDone, soc < Double(plan.triggerPct), plan.triggerPct < target {
                let dc = session == .dc
                var slow = dc ? plan.dcAmps : min(plan.acAmps, acCeiling)
                if dc, let c = dcCeiling { slow = min(slow, c) }
                let input = ChargePlanner.Input(mode: dc ? .dc : .ac, socPct: soc, capacityKWh: capacityKWh,
                                                mainsVolts: (mainsVolts ?? 0) > 90 ? mainsVolts! : 230,
                                                packVolts: (packVolts ?? 0) > 100 ? packVolts! : 330,
                                                slowAmps: slow, maxAmps: slow, availableHours: 0)
                let slowKW = ChargePlanner.packKW(slow, input)
                let fast = ChargePlanner.energyKWh(from: soc, to: Double(plan.triggerPct), capacity: capacityKWh) / kw
                let rest = ChargePlanner.energyKWh(from: Double(plan.triggerPct), to: Double(target), capacity: capacityKWh)
                return fast + (slowKW > 0 ? rest / slowKW : .infinity)
            }
            return ChargePlanner.energyKWh(from: soc, to: Double(target), capacity: capacityKWh) / kw
        }
        let hours = hoursAt(kw)
        guard hours.isFinite else { if eta != nil { eta = nil }; return }
        // The session average needs two minutes of data before it means anything.
        let avgKW = avgSeconds >= 120 ? avgEnergyKWh / (avgSeconds / 3600) : nil
        let avgHours = avgKW.flatMap { $0 >= 0.05 ? hoursAt($0) : nil }.flatMap { $0.isFinite ? $0 : nil }
        let mins = { (h: Double) in Int((h * 60).rounded()) }
        let tenth = { (k: Double) in (k * 10).rounded() / 10 }
        var next = ChargeETA(minutes: mins(hours), targetPct: target, kW: tenth(kw),
                             altMinutes: avgHours.map(mins), altKW: avgKW.map(tenth))
        if UserDefaults.standard.string(forKey: "charge.etaBasis") == "average", let avgHours, let avgKW {
            next = ChargeETA(minutes: mins(avgHours), targetPct: target, kW: tenth(avgKW), usesAverage: true,
                             altMinutes: mins(hours), altKW: tenth(kw))
        }
        if next != eta { eta = next }
        if !demoMode { saveEta(next, soc: soc, dc: session == .dc) }
    }

    private func resetAssistForNewSession() {
        eta = nil
        etaKW = nil
        etaLast = 0
        etaStepCount = 0
        resetAverage()
        goalDone = false
        goalSince = nil
        goalStatus = nil
        assistDone = false
        assistAttempts = 0
        assistLastAttempt = 0
        assistStatus = plan.enabled ? "Waiting for \(plan.triggerPct) %." : nil
    }

    /// Whether the screen should stay awake (balance assist only works while the app runs).
    var wantsScreenOn: Bool {
        plan.enabled && plan.keepScreenOn && controlsAvailable && (state.session == .ac || state.session == .dc)
    }

    /// Called from the app's refresh loop with the latest state of charge.
    func evaluateAssist(soc: Double?) async {
        guard plan.enabled, controlsAvailable, !assistDone, !assistRunning, !busy,
              let soc, state.session == .ac || state.session == .dc else { return }
        guard soc >= Double(plan.triggerPct) else {
            assistStatus = String(format: "Waiting for %d %% (now %.0f %%).", plan.triggerPct, soc)
            return
        }
        let dc = state.session == .dc
        var target = dc ? plan.dcAmps : plan.acAmps
        if !dc { target = min(target, acCeiling) }
        if dc, let c = dcCeiling { target = min(target, c) }

        // Already at or below the target (the rider or an earlier send got there): done.
        let current = dc ? (state.dcSelectedA ?? state.dcTargetA) : (state.acSelectedA ?? state.acCommittedA.map { Int($0.rounded()) })
        if let current, current > 0, current <= target {
            assistDone = true
            assistStatus = "At \(plan.triggerPct) %: already at \(current) A."
            return
        }

        // Retry an unacknowledged send at most twice, 30 s apart.
        let now = Date().timeIntervalSince1970
        guard assistAttempts < 3, now - assistLastAttempt > 30 else { return }
        assistRunning = true
        assistAttempts += 1
        assistLastAttempt = now
        let ok = await setCurrent(dc: dc, amps: target, automatic: true)
        assistRunning = false
        if ok {
            assistDone = true
            assistStatus = "At \(plan.triggerPct) %: lowered \(dc ? "DC" : "AC") to \(target) A."
        } else {
            assistStatus = assistAttempts < 3
                ? "No acknowledgement for \(target) A yet; will retry."
                : "Couldn't confirm \(target) A after 3 tries. Check the dash."
            if assistAttempts >= 3 { assistDone = true }
        }
    }

    // MARK: - Limits

    var acCeiling: Int { state.acCeilingA ?? Self.acFallbackCeiling }
    var acCeilingIsFallback: Bool { state.acCeilingA == nil }
    var dcCeiling: Int? { state.dcCeilingA }

    // MARK: - Commands

    @discardableResult
    func setCurrent(dc: Bool, amps: Int, automatic: Bool = false) async -> Bool {
        let op: UInt8 = dc ? 0x18 : 0x1A
        let ceiling: Int
        if dc {
            guard state.session == .dc else { fail("Start a DC charge first."); return false }
            guard let c = dcCeiling else {
                fail("The bike hasn't broadcast its DC limit yet. Go live and wait a few seconds.")
                return false
            }
            ceiling = c
        } else {
            guard state.session == .ac else { fail("Start an AC charge first."); return false }
            ceiling = acCeiling
        }
        guard (1...ceiling).contains(amps), ceiling <= 255 else {
            fail("\(amps) A is outside 1–\(ceiling) A.")
            return false
        }
        let a = UInt8(amps)
        let frames = [
            ELM327.TXFrame(id: 0x120, data: [op | 0x80, 0xFF, a, 0, 0, 0, 0, 0]),       // commit
            ELM327.TXFrame(id: 0x121, data: [op, 0xFF, a, 1, UInt8(ceiling), 0, 0, 0]), // command
        ]
        var acked = false
        let title = (automatic ? "Balance assist: set " : "Set ") + "\(dc ? "DC" : "AC") current to \(amps) A"
        await run(title, frames) { replies in
            acked = replies.contains { $0.id == 0x121 && $0.data.count == 8 && $0.data[0] == op && $0.data[2] == a }
            return acked
                ? "The bike acknowledged \(amps) A."
                : "Sent \(amps) A, but no acknowledgement came back. Check the bike's dash."
        }
        return acked
    }

    func stopCharging() async {
        guard state.session == .ac || state.session == .dc else { return fail("No charge session to stop.") }
        // The same pair the dash sends on the second Mode press: 0x120 commits the stop,
        // 0x121 is what the dash shows as "charge interruption" before "disconnect cable".
        let frames = [
            ELM327.TXFrame(id: 0x120, data: [0x96, 0xFF, 0x01, 0, 0, 0, 0, 0]),
            ELM327.TXFrame(id: 0x121, data: [0x16, 0xFF, 0x01, 0, 0, 0, 0, 0]),
        ]
        await run("Stop charging", frames) { _ in
            "Stop sent. The charge should wind down within about 10 seconds; watch the cable lock below."
        }
    }

    func readSocLimit() async {
        // Bit 7 clear = read. Setting it would WRITE b2 (0 = no limit).
        let frames = [ELM327.TXFrame(id: 0x120, data: [0x2C, 0xFF, 0, 0, 0, 0, 0, 0])]
        await run("Read charge limit", frames, audit: false) { replies in
            if let r = replies.first(where: { $0.id == 0x121 && $0.data.count == 8 && $0.data[0] == 0x2C }) {
                return "The bike's charge limit is \(r.data[2]) %."
            }
            return "No reply to the read request."
        }
    }

    func setSocLimit(_ pct: Int, stationary: Bool) async {
        guard stationary || state.session == .ac || state.session == .dc else {
            return fail("Only change the charge limit while the bike is parked.")
        }
        guard (50...100).contains(pct) else { return fail("Pick a limit from 50 to 100 %.") }
        let frames = [ELM327.TXFrame(id: 0x120, data: [0xAC, 0xFF, UInt8(pct), 0, 0, 0, 0, 0])]
        await run("Set charge limit to \(pct) %", frames) { replies in
            if let r = replies.first(where: { $0.id == 0x121 && $0.data.count == 8 && $0.data[0] == 0x2C }) {
                return r.data[2] == UInt8(pct)
                    ? "The bike confirmed a \(pct) % charge limit."
                    : "The bike replied with \(r.data[2]) %, not \(pct) %."
            }
            return "Sent \(pct) %, but no reply came back. Use Read to check."
        }
    }

    // MARK: - Plumbing

    private func fail(_ message: String) {
        status = message
    }

    private func run(
        _ title: String,
        _ frames: [ELM327.TXFrame],
        audit: Bool = true,
        _ evaluate: ([CANFrame]) -> String
    ) async {
        guard controlsAvailable else { return fail("Turn on charging controls in Settings first.") }
        guard !busy else { return }
        busy = true
        status = "\(title)…"
        let wasStreaming = (isStreaming?() ?? elm.isMonitoring) && demoTransmit == nil
        var result: String
        do {
            let replies: [CANFrame]
            if let demoTransmit {
                try await Task.sleep(nanoseconds: 300_000_000)   // feel like a real round trip
                replies = demoTransmit(frames)
            } else {
                replies = try await elm.transmit(frames, listen: 0x121)
            }
            replies.forEach(ingest)
            publish()
            result = evaluate(replies)
        } catch {
            result = "\(title) failed: \(error.localizedDescription)"
        }
        status = result
        if audit && demoTransmit == nil { Self.appendAudit(title: title, frames: frames, result: result) }
        if wasStreaming { await restartStream?() }
        busy = false
    }

    /// Sends frames on the VCU command channel without the charging-controls gate, for
    /// other features (ride modes) that have their own gate. Shares the busy lock,
    /// stream restart and audit log. Returns nil if another command is in progress.
    func sendCommand(_ title: String, _ frames: [ELM327.TXFrame]) async throws -> [CANFrame]? {
        guard !busy else { return nil }
        busy = true
        defer { busy = false }
        let wasStreaming = (isStreaming?() ?? elm.isMonitoring) && demoTransmit == nil
        var replies: [CANFrame] = []
        var failure: Error?
        do {
            if let demoTransmit {
                try await Task.sleep(nanoseconds: 300_000_000)
                replies = demoTransmit(frames)
            } else {
                replies = try await elm.transmit(frames, listen: 0x121)
            }
        } catch { failure = error }
        if demoTransmit == nil {
            Self.appendAudit(title: title, frames: frames,
                             result: failure.map { "failed: \($0.localizedDescription)" } ?? "sent, \(replies.count) replies")
        }
        if wasStreaming { await restartStream?() }
        if let failure { throw failure }
        return replies
    }

    /// Every write is logged to Documents/charge-writes.log.
    static var auditURL: URL { URL.documentsDirectory.appending(path: "charge-writes.log") }

    private static func appendAudit(title: String, frames: [ELM327.TXFrame], result: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let tx = frames.map { String(format: "%03X ", $0.id) + $0.data.hexString }.joined(separator: " | ")
        let line = "\(stamp)\t\(title)\t\(tx)\t\(result)\n"
        if let h = try? FileHandle(forWritingTo: auditURL) {
            h.seekToEndOfFile()
            h.write(Data(line.utf8))
            try? h.close()
        } else {
            try? Data(line.utf8).write(to: auditURL)
        }
    }
}

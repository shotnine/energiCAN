import Foundation

/// A pretend Energica: produces the CAN frames the starter signal map decodes, at
/// ~10 Hz, and answers charge commands the way the bike does. Lets the whole app
/// run without a dongle. Charging runs 60× faster so the battery visibly moves.
@MainActor
final class DemoBus {
    enum Scenario: String, CaseIterable, Identifiable {
        case riding, acCharging, dcCharging
        var id: String { rawValue }
        var label: String {
            switch self {
            case .riding: "Riding"
            case .acCharging: "AC charging"
            case .dcCharging: "DC fast charging"
            }
        }
    }

    let scenario: Scenario
    private let emit: (CANFrame) -> Void
    private var timer: Timer?
    private var t: Double = 0

    // Simulated bike state.
    private let capacityKWh = 21.5
    private let cells = 81
    private var soc: Double
    private var odometerKm = 12_480.0
    private var speedKmh = 0.0
    private var powerKW = 0.0          // + = drawing from the pack
    private var plugged: Bool
    private var acAmps = 12
    private let acCeiling = 15
    private var dcAmps = 40
    private let dcMax = 75
    private var socLimit = 100
    private var spreadMV = 22.0
    private var batteryTemp = 24.0
    private var motorTemp = 31.0
    private var rideMap = 1     // Sport
    private var regenMap = 2    // Medium

    init(scenario: Scenario, emit: @escaping (CANFrame) -> Void) {
        self.scenario = scenario
        self.emit = emit
        plugged = scenario != .riding
        soc = scenario == .riding ? 78 : scenario == .acCharging ? 34 : 18
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step(dt: 0.1) }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - Simulation

    private var packVolts: Double { Double(cells) * (3.45 + 0.70 * soc / 100) }

    private func step(dt: Double) {
        t += dt
        switch scenario {
        case .riding:
            // A rolling ride: speed swings 35–115 km/h, power follows acceleration, regen when slowing.
            let newSpeed = 75 + 40 * sin(t / 9) + 6 * sin(t / 2.3)
            let accel = (newSpeed - speedKmh) / dt
            speedKmh = max(0, newSpeed)
            powerKW = min(95, max(-22, 6 + 0.12 * speedKmh + 2.2 * accel))
            odometerKm += speedKmh * dt / 3600
            soc = max(5, soc - powerKW * dt / 3600 / capacityKWh * 100)
            motorTemp = min(75, motorTemp + max(0, powerKW) * dt * 0.002)
        case .acCharging, .dcCharging:
            speedKmh = 0
            let timeScale = 60.0
            var kw = 0.0
            if plugged && soc < Double(socLimit) {
                kw = scenario == .acCharging
                    ? 230 * Double(acAmps) * 0.90 / 1000
                    : packVolts * Double(dcAmps) * 0.95 / 1000
                if soc > 95 { kw *= max(0.15, (100 - soc) / 5) }   // CV taper at the top
            }
            powerKW = -kw
            soc = min(100, soc + kw * dt * timeScale / 3600 / capacityKWh * 100)
            // Cells drift together when the current is low near the top (balancing).
            let lowCurrent = scenario == .acCharging ? acAmps <= 5 : dcAmps <= 25
            if soc > 75 && lowCurrent { spreadMV = max(6, spreadMV - dt * timeScale * 0.004) }
            batteryTemp = min(38, batteryTemp + kw * dt * 0.0004)
        }
        emitFrames()
    }

    // MARK: - Commands from the app

    /// Mirrors the VCU: a 0x120 commit is answered with a 0x121.
    func handle(_ frames: [ELM327.TXFrame]) -> [CANFrame] {
        var replies: [CANFrame] = []
        let now = Date().timeIntervalSince1970
        for f in frames where f.id == 0x120 && f.data.count == 8 {
            let d = f.data
            switch d[0] {
            case 0x9A where plugged && scenario == .acCharging:
                acAmps = Int(min(d[2], UInt8(acCeiling)))
                replies.append(CANFrame(id: 0x121, extended: false,
                                        data: [0x1A, 0xFF, UInt8(acAmps), 1, UInt8(acCeiling), 0, 0, 0], time: now))
            case 0x98 where plugged && scenario == .dcCharging:
                dcAmps = Int(min(d[2], UInt8(dcMax)))
                replies.append(CANFrame(id: 0x121, extended: false,
                                        data: [0x18, 0xFF, UInt8(dcAmps), 1, UInt8(dcMax), 0, 0, 0], time: now))
            case 0x81 where d[2] <= 3:
                rideMap = Int(d[2])
                replies.append(CANFrame(id: 0x121, extended: false, data: [0x01, 0xFF, d[2], 0, 0, 0, 0, 0], time: now))
            case 0x82 where d[2] <= 3:
                regenMap = Int(d[2])
                replies.append(CANFrame(id: 0x121, extended: false, data: [0x02, 0xFF, d[2], 0, 0, 0, 0, 0], time: now))
            case 0x96:
                plugged = false
            case 0xAC:
                socLimit = Int(min(d[2], 100))
                replies.append(CANFrame(id: 0x121, extended: false,
                                        data: [0x2C, 0xFF, UInt8(socLimit), 0, 0, 0, 0, 0], time: now))
            case 0x2C:
                replies.append(CANFrame(id: 0x121, extended: false,
                                        data: [0x2C, 0xFF, UInt8(socLimit), 0, 0, 0, 0, 0], time: now))
            default:
                break
            }
        }
        return replies
    }

    // MARK: - Frame encoding (matches energica-starter-signals.json)

    private func send(_ id: UInt32, _ data: [UInt8]) {
        emit(CANFrame(id: id, extended: false, data: data, time: Date().timeIntervalSince1970))
    }

    private func be16(_ v: Int) -> [UInt8] {
        let u = UInt16(truncatingIfNeeded: v)
        return [UInt8(u >> 8), UInt8(u & 0xFF)]
    }

    private func le16(_ v: Int) -> [UInt8] {
        let u = UInt16(truncatingIfNeeded: v)
        return [UInt8(u & 0xFF), UInt8(u >> 8)]
    }

    private func emitFrames() {
        let v = packVolts
        // The bike reports pack current as + while charging.
        let packAmps = -powerKW * 1000 / v
        let avgMV = v / Double(cells) * 1000
        let minMV = Int(avgMV - spreadMV * 0.55)
        let maxMV = Int(avgMV + spreadMV * 0.45)

        send(0x200, [UInt8(bitPattern: Int8(batteryTemp - 2)), UInt8(soc.rounded()), 97,
                     UInt8(bitPattern: Int8(batteryTemp))]
             + be16(Int(v * 10)) + be16(Int((packAmps * 10).rounded())))
        send(0x202, [0, 0, 0, 0] + be16(3_800) + be16(1_200))
        send(0x203, be16(Int(avgMV)) + [18, 47] + be16(minMV) + be16(maxMV))
        send(0x205, be16(0) + be16(Int(spreadMV)) + be16(Int(58 * soc / 100 * 10)) + be16(cells))
        send(0x206, be16(118) + [0, 0, 0, 0, 0, 0])

        let residualWh = capacityKWh * 1000 * soc / 100
        send(0x10A, [0, 0, 0] + le16(Int(residualWh / 2) & 0x7FFF) + [0, 0, UInt8(min(255, acAmps * 7))])
        let consumption = speedKmh > 5 ? max(5, min(40, 100 * powerKW / max(speedKmh, 1))) : 65
        send(0x10B, le16(Int(1000 / consumption)) + le16(Int(consumption * 1000)) + [0, 0, 0, 0])
        send(0x412, [0, 0] + le16(Int(residualWh / 1000 / 0.145 * 100 / 100)) + [0, 0, 0, 0])

        let wheel = Int(speedKmh / 0.05625)
        send(0x0A0, le16(wheel) + le16(wheel) + [0, 0, 0, 0])
        let odo10 = UInt64(odometerKm * 10)
        let spd10 = UInt64(speedKmh * 1.035 * 10) & 0x7FFF
        let rpm4 = UInt64(speedKmh * 42 / 4) & 0x7FFF
        let packed = odo10 | (spd10 << 32) | (rpm4 << 47)
        send(0x104, (0..<8).map { UInt8((packed >> (8 * UInt64($0))) & 0xFF) })
        // b6: ride map in bits 1–5 (Sport = 1); b7: regen map (Medium = 2).
        // 0x101 b0: VCU substate, 0x2B riding, 0x3E parked.
        send(0x101, [scenario == .riding ? 0x2B : 0x3E, 0, 0, 0, 0, 0, 0, 0])
        // 0x102 b1: key on (bit 4); kickstand up (bit 5) only while riding.
        // b4-5 roll, b6-7 pitch (0.1°): a gentle weave while riding, leaning left on the stand otherwise.
        let roll = scenario == .riding ? Int(30 * sin(t / 3)) : -105
        let pitch = scenario == .riding ? Int(max(-120, min(120, -powerKW * 1.5))) : -40
        // b2 bit 2: left blinker lamp, flashing for 8 s out of every 40 while riding.
        let blink: UInt8 = scenario == .riding && t.truncatingRemainder(dividingBy: 40) < 8
            && t.truncatingRemainder(dividingBy: 0.8) < 0.4 ? 0x04 : 0
        send(0x102, [0, scenario == .riding ? 0x38 : 0x10, blink, 0] + le16(roll) + le16(pitch))   // riding: key + stand up + Go
        // 0x02C b2-3: delivered torque, 0.1 Nm.
        send(0x02C, [0, 0] + le16(Int(max(-60, min(215, powerKW * 2.3)) * 10)) + [0, 0, 0, 0])
        send(0x109, le16(Int(max(0, powerKW) / 95 * 1000)) + [0, 0, 0, 0, UInt8(rideMap << 1), UInt8(regenMap << 1)])
        send(0x022, [0, 0, 0, 0] + le16(Int(motorTemp * 10)) + [0, 0])
        let igbt = Int((motorTemp + 4) * 10)
        send(0x020, le16(igbt) + le16(igbt) + le16(igbt) + le16(Int(batteryTemp * 10)))
        send(0x501, le16(13_650) + le16(9_030) + le16(4_200) + [0, 0])

        // Charge manager and charger.
        let sessionByte: UInt8 = !plugged ? 0x00 : scenario == .acCharging ? 0x02 : scenario == .dcCharging ? 0x23 : 0x00
        // b0: bit 3 = cable present, bit 4 = locked. After a stop the cable stays in, unlocked.
        send(0x610, [plugged ? 0x19 : 0x08, 0, 0, 0, 0xF1, 0, 0, sessionByte])
        send(0x625, le16(371) + [UInt8(dcMax), 0xFF, 0, 0, 0, 0])
        if plugged {
            send(0x615, [0, 0x01, UInt8(scenario == .dcCharging ? dcAmps : 0), UInt8(soc.rounded()), 0, 0, 0, 0])
            send(0x620, [UInt8(scenario == .dcCharging ? 80 : 0), UInt8(scenario == .acCharging ? 31 : 0), 0, 1, 0, 0, 0, 0])
        }
        if plugged && scenario == .acCharging {
            send(0x305, [0, UInt8(min(255, acAmps * 10))] + [0] + le16(Int(packAmps * 10)) + le16(Int(v * 10)) + [0])
            send(0x306, [0, 0, 230, 0, 0, 0, 0, 0])
        }
    }
}

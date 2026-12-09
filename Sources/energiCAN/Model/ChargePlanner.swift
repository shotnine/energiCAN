import Foundation

/// Works out how to finish a charge by a deadline:
///   stage 1  now → `slowAtPct` at a current the planner picks,
///   stage 2  `slowAtPct` → `finalPct` at the slow (balance-assist) current,
///   optional extra time at the end for the BMS to balance.
/// Pure arithmetic, no I/O.
struct ChargePlanner {
    /// Energy into the pack per 0–100 % while charging, used by the charge ETA and the planner.
    /// About 199 Wh per SOC point was measured across real AC and DC charges (cool-eva's notes),
    /// which matches the dash's own estimate. The 21.5 kWh nameplate is gross and makes the
    /// ETA ~8 % long; the bike's residual-energy figure is discharge-side and makes it short.
    static let chargeEnergyKey = "charge.kWhFull"
    static let defaultChargeKWh = 19.9
    static var chargeKWh: Double {
        UserDefaults.standard.object(forKey: chargeEnergyKey) as? Double ?? defaultChargeKWh
    }

    enum Mode: String, Codable, CaseIterable { case ac, dc }

    struct Input: Equatable {
        var mode: Mode = .ac
        var socPct: Double
        var slowAtPct: Double = 80
        /// Off: one stage straight to `finalPct`, no slow (balance-assist) stage.
        var slowDown: Bool = true
        var finalPct: Double = 100
        /// Energy from 0 to 100 %, in kWh.
        var capacityKWh: Double
        /// AC: mains voltage at the plug. DC: ignored.
        var mainsVolts: Double = 230
        /// Pack voltage (DC current is pack-side).
        var packVolts: Double = 330
        /// Wall/station → pack efficiency.
        var acEfficiency: Double = 0.90
        var dcEfficiency: Double = 0.95
        var slowAmps: Int
        var maxAmps: Int
        var balanceHours: Double = 0
        /// Time available until the charge should be finished.
        var availableHours: Double
    }

    struct Result: Equatable {
        /// Current for stage 1, or nil when the battery is already past `slowAtPct`.
        var fastAmps: Int?
        var fastHours: Double
        var slowHours: Double
        var balanceHours: Double
        var totalHours: Double { fastHours + slowHours + balanceHours }
        /// Fastest possible finish, at the maximum current.
        var earliestHours: Double
        var feasible: Bool
        /// Charge power at the pack in each stage (kW).
        var fastKW: Double
        var slowKW: Double
    }

    /// kW delivered to the pack at `amps` (AC amps are mains-side, DC amps are pack-side).
    static func packKW(_ amps: Int, _ i: Input) -> Double {
        let a = Double(max(amps, 0))
        switch i.mode {
        case .ac: return i.mainsVolts * a * i.acEfficiency / 1000
        case .dc: return i.packVolts * a * i.dcEfficiency / 1000
        }
    }

    static func energyKWh(from a: Double, to b: Double, capacity: Double) -> Double {
        guard b > a else { return 0 }
        return capacity * (min(b, 100) - max(a, 0)) / 100
    }

    static func plan(_ i: Input) -> Result {
        let slowAt = i.slowDown ? min(max(i.slowAtPct, 0), i.finalPct) : i.finalPct
        let slowKW = packKW(i.slowAmps, i)
        let maxKW = packKW(i.maxAmps, i)

        let slowEnergy = energyKWh(from: max(i.socPct, slowAt), to: i.finalPct, capacity: i.capacityKWh)
        let slowHours = slowKW > 0 ? slowEnergy / slowKW : (slowEnergy > 0 ? .infinity : 0)
        let fastEnergy = energyKWh(from: i.socPct, to: slowAt, capacity: i.capacityKWh)
        let earliest = (maxKW > 0 ? fastEnergy / maxKW : .infinity) + slowHours + i.balanceHours

        guard fastEnergy > 0 else {
            return Result(fastAmps: nil, fastHours: 0, slowHours: slowHours, balanceHours: i.balanceHours,
                          earliestHours: earliest, feasible: slowHours + i.balanceHours <= i.availableHours,
                          fastKW: 0, slowKW: slowKW)
        }

        let timeForFast = i.availableHours - slowHours - i.balanceHours
        var amps = i.maxAmps
        var feasible = false
        if timeForFast > 0 {
            let neededKW = fastEnergy / timeForFast
            let perAmp = packKW(1, i)
            let needed = perAmp > 0 ? Int((neededKW / perAmp).rounded(.up)) : i.maxAmps + 1
            feasible = needed <= i.maxAmps
            // Never plan stage 1 below the slow current: balance assist only ever lowers it.
            amps = min(max(needed, i.slowDown ? i.slowAmps : 1, 1), i.maxAmps)
        }
        let fastKW = packKW(amps, i)
        return Result(fastAmps: amps, fastHours: fastEnergy / fastKW, slowHours: slowHours,
                      balanceHours: i.balanceHours, earliestHours: earliest, feasible: feasible,
                      fastKW: fastKW, slowKW: slowKW)
    }

    static func format(hours: Double) -> String {
        guard hours.isFinite else { return "—" }
        let mins = Int((hours * 60).rounded())
        return mins >= 60 ? "\(mins / 60) h \(String(format: "%02d", mins % 60)) min" : "\(mins) min"
    }
}

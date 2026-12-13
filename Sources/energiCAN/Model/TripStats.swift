import Foundation

/// Trip figures the app keeps itself from the odometer, power and charge state, the way
/// the dash does (the dash's own counters aren't broadcast). Distances in km.
struct TripStats: Codable, Equatable {
    var tripStartKm: Double?
    var tripEnergyWh: Double = 0
    var lastChargeKm: Double?
    var keyOnKm: Double?
    var lastRideKm: Double?
    var lastSoc: Double?
    var lastSocKm: Double?

    /// kWh per 100 km for each 0.2 km of riding, newest last (not saved).
    var graph: [Double] = []
    private var segStartKm: Double?
    private var segWh: Double = 0

    enum CodingKeys: String, CodingKey {
        case tripStartKm, tripEnergyWh, lastChargeKm, keyOnKm, lastRideKm, lastSoc, lastSocKm
    }

    func trip(_ odo: Double?) -> Double? { odo.flatMap { o in tripStartKm.map { max(0, o - $0) } } }
    func sinceCharge(_ odo: Double?) -> Double? { odo.flatMap { o in lastChargeKm.map { max(0, o - $0) } } }
    func thisRide(_ odo: Double?) -> Double? { odo.flatMap { o in keyOnKm.map { max(0, o - $0) } } }

    /// Average over the trip, kWh/100 km.
    func avgKWhPer100(_ odo: Double?) -> Double? {
        guard let d = trip(odo), d > 0.5 else { return nil }
        return tripEnergyWh / d / 10
    }

    mutating func resetTrip(odo: Double?) {
        tripStartKm = odo
        tripEnergyWh = 0
        graph = []
        segStartKm = odo
        segWh = 0
    }

    mutating func tick(odo: Double?, powerKW: Double?, speedKmh: Double?, soc: Double?, charging: Bool, dt: Double) {
        guard let odo else { return }
        if tripStartKm == nil { tripStartKm = odo }
        if lastChargeKm == nil { lastChargeKm = odo }
        if charging { lastChargeKm = odo }
        // A charge the app didn't see: battery went up by 3 % or more without riding.
        if let soc {
            if let s0 = lastSoc, let k0 = lastSocKm, soc - s0 >= 3, abs(odo - k0) < 0.5 { lastChargeKm = odo }
            if lastSoc == nil || soc < lastSoc! || abs(odo - (lastSocKm ?? odo)) >= 0.5 || soc - lastSoc! >= 3 {
                lastSoc = soc; lastSocKm = odo
            }
        }
        if let p = powerKW, (speedKmh ?? 0) > 1 {
            let wh = p * 1000 * dt / 3600
            tripEnergyWh += wh
            segWh += wh
        }
        if segStartKm == nil { segStartKm = odo }
        if let s = segStartKm, odo - s >= 0.2 {
            graph.append(segWh / (odo - s) / 10)
            if graph.count > 150 { graph.removeFirst(graph.count - 150) }
            segStartKm = odo
            segWh = 0
        }
    }

    mutating func key(on: Bool, odo: Double?) {
        guard let odo else { return }
        if on {
            keyOnKm = odo
        } else if let k = keyOnKm, odo - k > 0.05 {
            lastRideKm = odo - k
        }
    }
}

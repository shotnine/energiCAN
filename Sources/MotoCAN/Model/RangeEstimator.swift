import Foundation

/// Conservative range from remaining energy and an assumed riding speed.
/// Pure maths so it can be tested on its own.
enum RangeEstimator {
    /// Rough Energica consumption at a steady speed, in Wh/km: rolling losses plus
    /// air drag rising with the square of speed. About 75 Wh/km at 50 km/h,
    /// 125 at 100, 175 at 130.
    static func modelWhPerKm(speedKmh v: Double) -> Double {
        55 + 0.0072 * v * v
    }

    struct Input {
        var energyKWh: Double          // what's left in the pack
        var speedKmh: Double           // speed to assume
        var measuredWhPerKm: Double?   // recent real consumption, if any
        var reservePct: Double         // energy to keep back, 0–30
        var marginPct: Double = 10     // padding on the model
    }

    struct Result {
        var km: Double
        var whPerKm: Double
        var usedMeasured: Bool
    }

    /// Uses whichever is worse: the speed model (with margin) or what you've actually been using.
    static func estimate(_ i: Input) -> Result? {
        guard i.energyKWh > 0, i.speedKmh > 0 else { return nil }
        let modelled = modelWhPerKm(speedKmh: i.speedKmh) * (1 + i.marginPct / 100)
        let measured = i.measuredWhPerKm ?? 0
        let wh = max(modelled, measured)
        let usable = i.energyKWh * 1000 * max(0, 1 - i.reservePct / 100)
        return Result(km: usable / wh, whPerKm: wh, usedMeasured: measured > modelled)
    }
}

/// Rolling record of the last ~10 minutes of riding: average moving speed and Wh/km.
struct RecentRiding {
    private struct Sample { var t: TimeInterval; var kmh: Double; var kw: Double }
    private var samples: [Sample] = []
    private let window: TimeInterval = 600

    mutating func add(speedKmh: Double?, powerKW: Double?, at t: TimeInterval = Date().timeIntervalSince1970) {
        guard let speedKmh else { return }
        if let last = samples.last, t - last.t < 1 { return }
        samples.append(Sample(t: t, kmh: speedKmh, kw: powerKW ?? 0))
        samples.removeAll { t - $0.t > window }
    }

    /// Average speed while moving (above 5 km/h); nil until a minute of riding is recorded.
    var avgMovingSpeedKmh: Double? {
        let moving = samples.filter { $0.kmh > 5 }
        guard moving.count >= 60 else { return nil }
        return moving.map(\.kmh).reduce(0, +) / Double(moving.count)
    }

    /// Net energy per km over the window, regen included; nil until 2 km are covered.
    var whPerKm: Double? {
        guard samples.count > 1 else { return nil }
        var km = 0.0, wh = 0.0
        for (a, b) in zip(samples, samples.dropFirst()) {
            let dt = min(b.t - a.t, 5)
            km += a.kmh * dt / 3600
            wh += a.kw * 1000 * dt / 3600
        }
        guard km >= 2 else { return nil }
        return max(0, wh / km)
    }
}

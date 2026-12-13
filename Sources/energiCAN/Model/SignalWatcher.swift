import Foundation

/// Decides whether a turn signal looks forgotten, from the phone's motion sensors and the bike's speed.
/// Pure logic (no sensors, no clock), mirrored by SignalWatcher.kt.
///
///  - Stopped: everything starts over, so waiting at a light to turn never counts.
///  - Slowing down: the rider is probably about to turn, so the left-on and lane alarms hold off.
///  - Left on: riding steadily for `leftOnSeconds` with the signal on.
///  - Turn finished: ≥ 45° of heading change, then straight for `straightSeconds`.
///  - Lane change finished: the bike moved about a lane's width towards the signal and its heading
///    came back to where it was, then rode on for `straightSeconds`. A plain bend doesn't count,
///    because there the heading doesn't come back.
///  - Lean (the bike's tilt sensor, optional): leaned 12° or more towards the signal for a second
///    also counts as a turn, and while the bike is still leaned over (8° or more either way)
///    nothing counts as forgotten: the rider is still in the turn.
struct SignalWatcher {
    struct Settings {
        var leftOnSeconds = 20.0
        var turn = false
        var lane = false
        var straightSeconds = 3.0
        var useLean = true
    }

    struct Verdict: Equatable {
        var leftOn = false
        var turnDone = false
        var laneDone = false
    }

    private struct Sample { var time, heading, speed, dt: Double }   // s, degrees, m/s, s

    private var last: Double?
    private var leftOnFor = 0.0
    private var heading = 0.0            // degrees since the signal came on (or the last stop), + = left
    private var turned = false
    private var straightSince: Double?
    private var laneAt: Double?
    private var laneHeading = 0.0
    private var track: [Sample] = []
    private var speeds: [(time: Double, kmh: Double)] = []
    private var leanFor = 0.0

    /// `headingDelta`: degrees turned since the previous call (+ = left), nil without a gyro.
    /// `leanDeg`: the bike's roll (+ = right), nil when unknown.
    mutating func update(left: Bool, now: Double, speedKmh: Double?, headingDelta: Double?, leanDeg: Double? = nil,
                         settings: Settings) -> Verdict {
        let dt = min(1, max(0, now - (last ?? now)))
        last = now

        if let v = speedKmh, v < 3 {
            self = SignalWatcher()
            last = now
            return Verdict()
        }

        if let v = speedKmh { speeds.append((now, v)) }
        speeds.removeAll { now - $0.time > 4 }
        let slowing = speedKmh.map { v in (speeds.map(\.kmh).max() ?? v) - v >= 6 } ?? false
        let yaw = headingDelta.flatMap { dt > 0 ? $0 / dt : nil }
        heading += headingDelta ?? 0
        let speed = speedKmh ?? 0

        var out = Verdict()
        let lean = settings.useLean ? leanDeg : nil
        let leaning = lean.map { abs($0) >= 8 } ?? false

        let steady = speed > 15 && !slowing && abs(yaw ?? 0) < 10 && !leaning
        if steady { leftOnFor += dt }
        out.leftOn = steady && leftOnFor > settings.leftOnSeconds

        if settings.turn, yaw != nil || lean != nil {
            if abs(heading) >= 45 { turned = true }
            if let lean, lean * (left ? -1 : 1) >= 12 {
                leanFor += dt
                if leanFor >= 1 { turned = true }
            } else {
                leanFor = 0
            }
            let straight = abs(yaw ?? 0) < 6 && !leaning
            if turned && straight && (speedKmh == nil || speed > 8) {
                if straightSince == nil { straightSince = now }
                out.turnDone = now - straightSince! >= settings.straightSeconds
            } else {
                straightSince = nil
            }
        }

        if settings.lane, let yaw {
            if speed >= 30 {
                track.append(Sample(time: now, heading: heading, speed: speed / 3.6, dt: dt))
                track.removeAll { now - $0.time > 8 }
                if abs(yaw) < 3, changedLane(left: left) {
                    laneAt = now
                    laneHeading = heading
                    track.removeAll()        // a second lane change is then seen on its own
                }
            } else {
                track.removeAll()
            }
            if abs(heading - laneHeading) > 20 { laneAt = nil }   // it was the start of a turn
            if slowing || leaning, laneAt != nil { laneAt = now } // e.g. braking in a turn lane, or still in a bend
            if let laneAt, steady { out.laneDone = now - laneAt >= settings.straightSeconds }
        }
        return out
    }

    /// Looks for a start point in the last 8 s from which the bike shifted 2.2–9 m towards the
    /// signalled side while its heading swung out by at most 25° and came back.
    private func changedLane(left: Bool) -> Bool {
        guard let end = track.last else { return false }
        let side = left ? 1.0 : -1.0
        for (i, start) in track.enumerated() where end.time - start.time >= 1.5 {
            var shift = 0.0, peak = 0.0, opposite = 0.0
            for s in track[(i + 1)...] {
                let h = (s.heading - start.heading) * side
                shift += s.speed * sin(h * .pi / 180) * s.dt
                peak = max(peak, h)
                opposite = min(opposite, h)
            }
            let net = abs(end.heading - start.heading)
            if (2.2...9).contains(shift), (1...25).contains(peak), net <= 0.35 * peak, -opposite <= 0.5 * peak { return true }
        }
        return false
    }
}

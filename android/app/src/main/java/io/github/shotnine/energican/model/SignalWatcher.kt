package io.github.shotnine.energican.model

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/** Decides whether a turn signal looks forgotten; see SignalWatcher.swift for the rules. Pure logic. */
class SignalWatcher {
    data class Settings(val leftOnSeconds: Double = 20.0, val turn: Boolean = false, val lane: Boolean = false, val straightSeconds: Double = 3.0, val useLean: Boolean = true)
    data class Verdict(val leftOn: Boolean = false, val turnDone: Boolean = false, val laneDone: Boolean = false)
    private class Sample(val time: Double, val heading: Double, val speed: Double, val dt: Double)

    private var last: Double? = null
    private var leftOnFor = 0.0
    private var heading = 0.0            // degrees since the signal came on (or the last stop), + = left
    private var turned = false
    private var straightSince: Double? = null
    private var laneAt: Double? = null
    private var laneHeading = 0.0
    private val track = ArrayList<Sample>()
    private val speeds = ArrayList<Pair<Double, Double>>()
    private var leanFor = 0.0

    fun reset() {
        last = null; leftOnFor = 0.0; heading = 0.0; turned = false; straightSince = null
        laneAt = null; laneHeading = 0.0; track.clear(); speeds.clear(); leanFor = 0.0
    }

    /** [headingDelta]: degrees turned since the previous call (+ = left), null without a gyro.
     *  [leanDeg]: the bike's roll (+ = right), null when unknown. */
    fun update(left: Boolean, now: Double, speedKmh: Double?, headingDelta: Double?, settings: Settings, leanDeg: Double? = null): Verdict {
        val dt = min(1.0, max(0.0, now - (last ?: now)))
        last = now
        if (speedKmh != null && speedKmh < 3) {
            reset(); last = now
            return Verdict()
        }
        if (speedKmh != null) speeds.add(now to speedKmh)
        speeds.removeAll { now - it.first > 4 }
        val slowing = speedKmh != null && speeds.maxOf { it.second } - speedKmh >= 6
        val yaw = if (headingDelta != null && dt > 0) headingDelta / dt else null
        heading += headingDelta ?: 0.0
        val speed = speedKmh ?: 0.0

        val lean = if (settings.useLean) leanDeg else null
        val leaning = lean != null && abs(lean) >= 8
        val steady = speed > 15 && !slowing && abs(yaw ?: 0.0) < 10 && !leaning
        if (steady) leftOnFor += dt
        val leftOn = steady && leftOnFor > settings.leftOnSeconds

        var turnDone = false
        if (settings.turn && (yaw != null || lean != null)) {
            if (abs(heading) >= 45) turned = true
            if (lean != null && lean * (if (left) -1 else 1) >= 12) {
                leanFor += dt
                if (leanFor >= 1) turned = true
            } else leanFor = 0.0
            if (turned && abs(yaw ?: 0.0) < 6 && !leaning && (speedKmh == null || speed > 8)) {
                val since = straightSince ?: now.also { straightSince = it }
                turnDone = now - since >= settings.straightSeconds
            } else straightSince = null
        }

        var laneDone = false
        if (settings.lane && yaw != null) {
            if (speed >= 30) {
                track.add(Sample(now, heading, speed / 3.6, dt))
                track.removeAll { now - it.time > 8 }
                if (abs(yaw) < 3 && changedLane(left)) {
                    laneAt = now; laneHeading = heading
                    track.clear()        // a second lane change is then seen on its own
                }
            } else track.clear()
            if (abs(heading - laneHeading) > 20) laneAt = null   // it was the start of a turn
            if ((slowing || leaning) && laneAt != null) laneAt = now  // e.g. braking in a turn lane, or still in a bend
            laneDone = steady && laneAt?.let { now - it >= settings.straightSeconds } == true
        }
        return Verdict(leftOn, turnDone, laneDone)
    }

    private fun changedLane(left: Boolean): Boolean {
        val end = track.lastOrNull() ?: return false
        val side = if (left) 1.0 else -1.0
        for (i in track.indices) {
            val start = track[i]
            if (end.time - start.time < 1.5) break
            var shift = 0.0; var peak = 0.0; var opposite = 0.0
            for (k in i + 1 until track.size) {
                val s = track[k]
                val h = (s.heading - start.heading) * side
                shift += s.speed * sin(h * PI / 180) * s.dt
                peak = max(peak, h); opposite = min(opposite, h)
            }
            val net = abs(end.heading - start.heading)
            if (shift in 2.2..9.0 && peak in 1.0..25.0 && net <= 0.35 * peak && -opposite <= 0.5 * peak) return true
        }
        return false
    }
}

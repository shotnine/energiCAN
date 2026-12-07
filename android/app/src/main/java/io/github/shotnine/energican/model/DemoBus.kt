package io.github.shotnine.energican.model

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import io.github.shotnine.energican.ble.CanFrame
import io.github.shotnine.energican.ble.TxFrame
import io.github.shotnine.energican.ble.nowSec
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin

/** A pretend Energica: emits the frames the starter map decodes at ~10 Hz and answers commands. */
class DemoBus(val scenario: Scenario, private val emit: (CanFrame) -> Unit) {
    enum class Scenario(val label: String) { RIDING("Riding"), AC_CHARGING("AC charging"), DC_CHARGING("DC fast charging") }

    private var job: Job? = null
    private var t = 0.0
    private val capacityKWh = 21.5
    private val cells = 81
    private var soc = when (scenario) { Scenario.RIDING -> 78.0; Scenario.AC_CHARGING -> 34.0; else -> 18.0 }
    private var odometerKm = 12_480.0
    private var speedKmh = 0.0
    private var powerKW = 0.0
    private var plugged = scenario != Scenario.RIDING
    private var acAmps = 12
    private val acCeiling = 15
    private var dcAmps = 40
    private val dcMax = 75
    private var socLimit = 100
    private var spreadMV = 22.0
    private var batteryTemp = 24.0
    private var motorTemp = 31.0
    private var rideMap = 1
    private var regenMap = 2
    private var accel = 0.0      // m/s², for pitch
    private var roll = 0.0       // degrees, + right

    // Rider controls, riding demo only. In auto the ride follows a script.
    /** Manual: speed comes from the virtual throttle and brake through a simple physics model. */
    var manual by mutableStateOf(false)
    var throttle by mutableDoubleStateOf(0.0)     // 0…1
    var braking by mutableStateOf(false)
    /** Set once the user taps a signal; from then on the script's own signalling stops. */
    var leftSignal by mutableStateOf(false); private set
    var rightSignal by mutableStateOf(false); private set
    private var signalsTouched = false
    /** While the user drags the 3D bike: lean (+ right) and pitch (+ nose down), degrees. */
    @Volatile var leanOverride: Double? = null
    @Volatile var pitchOverride: Double? = null

    fun toggleSignal(left: Boolean) {
        signalsTouched = true
        if (left) { leftSignal = !leftSignal; if (leftSignal) rightSignal = false }
        else { rightSignal = !rightSignal; if (rightSignal) leftSignal = false }
    }

    fun toggleHazards() {
        signalsTouched = true
        val on = !(leftSignal && rightSignal)
        leftSignal = on; rightSignal = on
    }

    fun start(scope: CoroutineScope) {
        job = scope.launch { while (isActive) { step(0.1); delay(100) } }
    }

    fun stop() { job?.cancel(); job = null }

    private val packVolts get() = cells * (3.45 + 0.70 * soc / 100)

    private fun step(dt: Double) {
        t += dt
        if (scenario == Scenario.RIDING) {
            if (manual) ridePhysics(dt) else {
                val newSpeed = 75 + 40 * sin(t / 9) + 6 * sin(t / 2.3)
                val a = (newSpeed - speedKmh) / dt
                accel = a / 3.6
                speedKmh = max(0.0, newSpeed)
                powerKW = min(95.0, max(-22.0, 6 + 0.12 * speedKmh + 2.2 * a))
            }
            val lean = leanOverride
            roll = lean ?: (roll + ((if (manual) 0.0 else 3 * sin(t / 3)) - roll) * min(1.0, dt * 6))
            odometerKm += speedKmh * dt / 3600
            soc = max(5.0, soc - powerKW * dt / 3600 / capacityKWh * 100)
            motorTemp = min(75.0, motorTemp + max(0.0, powerKW) * dt * 0.002)
        } else {
            speedKmh = 0.0
            val timeScale = 60.0
            var kw = 0.0
            if (plugged && soc < socLimit) {
                kw = if (scenario == Scenario.AC_CHARGING) 230.0 * acAmps * 0.90 / 1000 else packVolts * dcAmps * 0.95 / 1000
                if (soc > 95) kw *= max(0.15, (100 - soc) / 5)
            }
            powerKW = -kw
            soc = min(100.0, soc + kw * dt * timeScale / 3600 / capacityKWh * 100)
            val lowCurrent = if (scenario == Scenario.AC_CHARGING) acAmps <= 5 else dcAmps <= 25
            if (soc > 75 && lowCurrent) spreadMV = max(6.0, spreadMV - dt * timeScale * 0.004)
            batteryTemp = min(38.0, batteryTemp + kw * dt * 0.0004)
        }
        emitFrames()
    }

    /** Estimates for a ~290 kg bike and rider: power and force caps per ride mode, drag, rolling
     *  resistance, regen per level when the throttle is closed, and the brake. */
    private fun ridePhysics(dt: Double) {
        val mass = 290.0
        val v = speedKmh / 3.6
        // Ride maps: 0 Urban, 1 Sport, 2 Eco, 3 Rain.
        val map = rideMap.coerceIn(0, 3)
        val capKW = doubleArrayOf(80.0, 107.0, 45.0, 55.0)[map]
        val maxForce = doubleArrayOf(2200.0, 2900.0, 1500.0, 1300.0)[map]
        val topKmh = doubleArrayOf(180.0, 240.0, 130.0, 160.0)[map]
        val resistAt = 0.5 * 1.2 * 0.42 * v * v + 0.015 * mass * 9.81
        var drive = if (throttle > 0.01) min(maxForce * throttle, throttle * capKW * 1000 / max(v, 1.0)) else 0.0
        if (speedKmh >= topKmh) drive = min(drive, resistAt)
        val regen = if (throttle <= 0.01 && v > 1) doubleArrayOf(0.0, 250.0, 500.0, 800.0)[regenMap.coerceIn(0, 3)] else 0.0
        val brake = if (braking && v > 0) 4500.0 else 0.0
        val resist = if (v > 0.05) resistAt else 0.0
        val newV = max(0.0, v + (drive - regen - brake - resist) / mass * dt)
        accel = (newV - v) / dt
        speedKmh = newV * 3.6
        powerKW = min(130.0, max(-25.0, (drive * newV / 0.88 - regen * newV * 0.75) / 1000 + 0.25))
    }

    fun handle(frames: List<TxFrame>): List<CanFrame> {
        val replies = ArrayList<CanFrame>()
        val now = nowSec()
        fun reply(vararg b: Int) { replies += CanFrame(0x121, false, b.toList(), now) }
        for (f in frames) {
            if (f.id != 0x120 || f.data.size != 8) continue
            val d = f.data
            when {
                d[0] == 0x9A && plugged && scenario == Scenario.AC_CHARGING -> { acAmps = min(d[2], acCeiling); reply(0x1A, 0xFF, acAmps, 1, acCeiling, 0, 0, 0) }
                d[0] == 0x98 && plugged && scenario == Scenario.DC_CHARGING -> { dcAmps = min(d[2], dcMax); reply(0x18, 0xFF, dcAmps, 1, dcMax, 0, 0, 0) }
                d[0] == 0x81 && d[2] <= 3 -> { rideMap = d[2]; reply(0x01, 0xFF, d[2], 0, 0, 0, 0, 0) }
                d[0] == 0x82 && d[2] <= 3 -> { regenMap = d[2]; reply(0x02, 0xFF, d[2], 0, 0, 0, 0, 0) }
                d[0] == 0x96 -> plugged = false
                d[0] == 0xAC -> { socLimit = min(d[2], 100); reply(0x2C, 0xFF, socLimit, 0, 0, 0, 0, 0) }
                d[0] == 0x2C -> reply(0x2C, 0xFF, socLimit, 0, 0, 0, 0, 0)
            }
        }
        return replies
    }

    private fun send(id: Int, data: List<Int>) = emit(CanFrame(id, false, data.map { it and 0xFF }, nowSec()))
    private fun be16(v: Int) = listOf((v shr 8) and 0xFF, v and 0xFF)
    private fun le16(v: Int) = listOf(v and 0xFF, (v shr 8) and 0xFF)

    private fun emitFrames() {
        val v = packVolts
        val packAmps = -powerKW * 1000 / v
        val avgMV = v / cells * 1000
        val minMV = (avgMV - spreadMV * 0.55).toInt()
        val maxMV = (avgMV + spreadMV * 0.45).toInt()
        send(0x200, listOf((batteryTemp - 2).toInt(), soc.roundToInt(), 97, batteryTemp.toInt()) + be16((v * 10).toInt()) + be16((packAmps * 10).roundToInt()))
        send(0x202, listOf(0, 0, 0, 0) + be16(3_800) + be16(1_200))
        send(0x203, be16(avgMV.toInt()) + listOf(18, 47) + be16(minMV) + be16(maxMV))
        send(0x205, be16(0) + be16(spreadMV.toInt()) + be16((58 * soc / 100 * 10).toInt()) + be16(cells))
        send(0x206, be16(118) + listOf(0, 0, 0, 0, 0, 0))

        val residualWh = capacityKWh * 1000 * soc / 100
        send(0x10A, listOf(0, 0, 0) + le16((residualWh / 2).toInt() and 0x7FFF) + listOf(0, 0, min(255, acAmps * 7)))
        val consumption = if (speedKmh > 5) max(5.0, min(40.0, 100 * powerKW / max(speedKmh, 1.0))) else 65.0
        send(0x10B, le16((1000 / consumption).toInt()) + le16((consumption * 1000).toInt()) + listOf(0, 0, 0, 0))
        send(0x412, listOf(0, 0) + le16((residualWh / 1000 / 0.145).toInt()) + listOf(0, 0, 0, 0))

        val wheel = (speedKmh / 0.05625).toInt()
        send(0x0A0, le16(wheel) + le16(wheel) + listOf(0, 0, 0, 0))
        val odo10 = (odometerKm * 10).toLong()
        val spd10 = (speedKmh * 1.035 * 10).toLong() and 0x7FFF
        val rpm4 = (speedKmh * 42 / 4).toLong() and 0x7FFF
        val packed = odo10 or (spd10 shl 32) or (rpm4 shl 47)
        send(0x104, (0 until 8).map { ((packed ushr (8 * it)) and 0xFF).toInt() })
        val riding = scenario == Scenario.RIDING
        send(0x101, listOf(if (riding) 0x2B else 0x3E, 0, 0, 0, 0, 0, 0, 0))
        val roll = if (riding) (roll * 10).toInt() else -105
        val pitchDeg = pitchOverride ?: max(-8.0, min(8.0, -accel * 0.9))
        val pitch = if (riding) (pitchDeg * 10).toInt() else -40
        // b2 bit 2: left blinker lamp, bit 3: right. The script flashes left for 8 s out of every 40.
        var blink = 0
        if (riding && t % 0.8 < 0.4) {
            if (signalsTouched) {
                if (leftSignal) blink = blink or 0x04
                if (rightSignal) blink = blink or 0x08
            } else if (t % 40 < 8) blink = 0x04
        }
        send(0x102, listOf(0, if (riding) 0x38 else 0x10, blink, 0) + le16(roll) + le16(pitch))
        send(0x02C, listOf(0, 0) + le16((max(-60.0, min(215.0, powerKW * 2.3)) * 10).toInt()) + listOf(0, 0, 0, 0))
        val throttlePct = if (manual) throttle * 100 else max(0.0, powerKW) / 95 * 100
        send(0x109, le16((throttlePct * 10).toInt()) + listOf(0, 0, 0, 0, rideMap shl 1, regenMap shl 1))
        send(0x022, listOf(0, 0, 0, 0) + le16((motorTemp * 10).toInt()) + listOf(0, 0))
        val igbt = ((motorTemp + 4) * 10).toInt()
        send(0x020, le16(igbt) + le16(igbt) + le16(igbt) + le16((batteryTemp * 10).toInt()))
        send(0x501, le16(13_650) + le16(9_030) + le16(4_200) + listOf(0, 0))

        val sessionByte = if (!plugged) 0 else when (scenario) { Scenario.AC_CHARGING -> 0x02; Scenario.DC_CHARGING -> 0x23; else -> 0 }
        send(0x610, listOf(if (plugged) 0x19 else 0x08, 0, 0, 0, 0xF1, 0, 0, sessionByte))
        send(0x625, le16(371) + listOf(dcMax, 0xFF, 0, 0, 0, 0))
        if (plugged) {
            send(0x615, listOf(0, 0x01, if (scenario == Scenario.DC_CHARGING) dcAmps else 0, soc.roundToInt(), 0, 0, 0, 0))
            send(0x620, listOf(if (scenario == Scenario.DC_CHARGING) 80 else 0, if (scenario == Scenario.AC_CHARGING) 31 else 0, 0, 1, 0, 0, 0, 0))
        }
        if (plugged && scenario == Scenario.AC_CHARGING) {
            send(0x305, listOf(0, min(255, acAmps * 10), 0) + le16((packAmps * 10).toInt()) + le16((v * 10).toInt()) + listOf(0))
            send(0x306, listOf(0, 0, 230, 0, 0, 0, 0, 0))
        }
    }
}

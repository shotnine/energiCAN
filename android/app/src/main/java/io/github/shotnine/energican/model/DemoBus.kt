package io.github.shotnine.energican.model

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

    fun start(scope: CoroutineScope) {
        job = scope.launch { while (isActive) { step(0.1); delay(100) } }
    }

    fun stop() { job?.cancel(); job = null }

    private val packVolts get() = cells * (3.45 + 0.70 * soc / 100)

    private fun step(dt: Double) {
        t += dt
        if (scenario == Scenario.RIDING) {
            val newSpeed = 75 + 40 * sin(t / 9) + 6 * sin(t / 2.3)
            val accel = (newSpeed - speedKmh) / dt
            speedKmh = max(0.0, newSpeed)
            powerKW = min(95.0, max(-22.0, 6 + 0.12 * speedKmh + 2.2 * accel))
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
        val roll = if (riding) (30 * sin(t / 3)).toInt() else -105
        val pitch = if (riding) max(-120.0, min(120.0, -powerKW * 1.5)).toInt() else -40
        val blink = if (riding && t % 40 < 8 && t % 0.8 < 0.4) 0x04 else 0
        send(0x102, listOf(0, if (riding) 0x38 else 0x10, blink, 0) + le16(roll) + le16(pitch))
        send(0x02C, listOf(0, 0) + le16((max(-60.0, min(215.0, powerKW * 2.3)) * 10).toInt()) + listOf(0, 0, 0, 0))
        send(0x109, le16((max(0.0, powerKW) / 95 * 1000).toInt()) + listOf(0, 0, 0, 0, rideMap shl 1, regenMap shl 1))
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

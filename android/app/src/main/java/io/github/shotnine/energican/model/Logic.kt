package io.github.shotnine.energican.model

import io.github.shotnine.energican.ble.CanFrame
import io.github.shotnine.energican.ble.TxFrame
import io.github.shotnine.energican.ble.nowSec
import org.json.JSONObject
import java.util.Calendar
import java.util.TimeZone
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** Ride map and regen level from 0x109 (b6 / b7: bit 0 changing, bits 1–5 map, b6 bit 7 TC event). */
data class RideModes(
    val rideMap: Int? = null,
    val regenMap: Int? = null,
    val changing: Boolean = false,
    val tractionEvent: Boolean = false,
    val time: Double = 0.0,
) {
    fun ingest(f: CanFrame): RideModes {
        if (f.id != 0x109 || f.data.size < 8) return this
        val b6 = f.data[6]; val b7 = f.data[7]
        return RideModes((b6 shr 1) and 0x1F, (b7 shr 1) and 0x1F, b6 and 1 != 0 || b7 and 1 != 0, b6 and 0x80 != 0, f.time)
    }

    val rideName get() = rideMap?.let { rideName(it) }
    val regenName get() = regenMap?.let { regenName(it) }

    companion object {
        /** Menu order: gentlest first (Eco, Urban, Rain, Sport). */
        val rideOrder = listOf(2, 0, 3, 1)
        fun rideName(m: Int) = when (m) { 0 -> "Urban"; 1 -> "Sport"; 2 -> "Eco"; 3 -> "Rain"; else -> "Map $m" }
        fun regenName(m: Int) = when (m) { 0 -> "Off"; 1 -> "Low"; 2 -> "Medium"; 3 -> "High"; else -> "Map $m" }
    }
}

/** Trip figures the app keeps itself from odometer, power and charge state. Distances in km. */
class TripStats {
    var tripStartKm: Double? = null
    var tripEnergyWh = 0.0
    var lastChargeKm: Double? = null
    var keyOnKm: Double? = null
    var lastRideKm: Double? = null
    var lastSoc: Double? = null
    var lastSocKm: Double? = null
    /** kWh/100 km for each 0.2 km of riding, newest last (not saved). */
    val graph = ArrayList<Double>()
    private var segStartKm: Double? = null
    private var segWh = 0.0

    fun trip(odo: Double?) = if (odo != null && tripStartKm != null) max(0.0, odo - tripStartKm!!) else null
    fun sinceCharge(odo: Double?) = if (odo != null && lastChargeKm != null) max(0.0, odo - lastChargeKm!!) else null
    fun thisRide(odo: Double?) = if (odo != null && keyOnKm != null) max(0.0, odo - keyOnKm!!) else null

    fun avgKWhPer100(odo: Double?): Double? {
        val d = trip(odo) ?: return null
        return if (d > 0.5) tripEnergyWh / d / 10 else null
    }

    fun resetTrip(odo: Double?) {
        tripStartKm = odo; tripEnergyWh = 0.0; graph.clear(); segStartKm = odo; segWh = 0.0
    }

    fun tick(odo: Double?, powerKW: Double?, speedKmh: Double?, soc: Double?, charging: Boolean, dt: Double) {
        if (odo == null) return
        if (tripStartKm == null) tripStartKm = odo
        if (lastChargeKm == null) lastChargeKm = odo
        if (charging) lastChargeKm = odo
        if (soc != null) {
            val s0 = lastSoc; val k0 = lastSocKm
            if (s0 != null && k0 != null && soc - s0 >= 3 && abs(odo - k0) < 0.5) lastChargeKm = odo
            if (s0 == null || soc < s0 || abs(odo - (k0 ?: odo)) >= 0.5 || soc - s0 >= 3) { lastSoc = soc; lastSocKm = odo }
        }
        if (powerKW != null && (speedKmh ?: 0.0) > 1) {
            val wh = powerKW * 1000 * dt / 3600
            tripEnergyWh += wh; segWh += wh
        }
        if (segStartKm == null) segStartKm = odo
        val s = segStartKm!!
        if (odo - s >= 0.2) {
            graph += segWh / (odo - s) / 10
            while (graph.size > 150) graph.removeAt(0)
            segStartKm = odo; segWh = 0.0
        }
    }

    fun key(on: Boolean, odo: Double?) {
        if (odo == null) return
        if (on) keyOnKm = odo else keyOnKm?.let { if (odo - it > 0.05) lastRideKm = odo - it }
    }

    fun toJson(): String = JSONObject().apply {
        tripStartKm?.let { put("tripStartKm", it) }; put("tripEnergyWh", tripEnergyWh)
        lastChargeKm?.let { put("lastChargeKm", it) }; keyOnKm?.let { put("keyOnKm", it) }
        lastRideKm?.let { put("lastRideKm", it) }; lastSoc?.let { put("lastSoc", it) }; lastSocKm?.let { put("lastSocKm", it) }
    }.toString()

    companion object {
        fun fromJson(s: String?): TripStats {
            val t = TripStats()
            val o = runCatching { JSONObject(s ?: return t) }.getOrNull() ?: return t
            fun d(k: String) = if (o.has(k)) o.getDouble(k) else null
            t.tripStartKm = d("tripStartKm"); t.tripEnergyWh = d("tripEnergyWh") ?: 0.0
            t.lastChargeKm = d("lastChargeKm"); t.keyOnKm = d("keyOnKm"); t.lastRideKm = d("lastRideKm")
            t.lastSoc = d("lastSoc"); t.lastSocKm = d("lastSocKm")
            return t
        }
    }
}

/** Conservative range from remaining energy and an assumed riding speed. */
object RangeEstimator {
    /** ~75 Wh/km at 50 km/h, 125 at 100, 175 at 130. */
    fun modelWhPerKm(speedKmh: Double) = 55 + 0.0072 * speedKmh * speedKmh

    data class Result(val km: Double, val whPerKm: Double, val usedMeasured: Boolean)

    fun estimate(energyKWh: Double, speedKmh: Double, measuredWhPerKm: Double?, reservePct: Double, marginPct: Double = 10.0): Result? {
        if (energyKWh <= 0 || speedKmh <= 0) return null
        val modelled = modelWhPerKm(speedKmh) * (1 + marginPct / 100)
        val measured = measuredWhPerKm ?: 0.0
        val wh = max(modelled, measured)
        val usable = energyKWh * 1000 * max(0.0, 1 - reservePct / 100)
        return Result(usable / wh, wh, measured > modelled)
    }
}

/** Rolling record of the last ~10 minutes of riding. */
class RecentRiding {
    private data class Sample(val t: Double, val kmh: Double, val kw: Double)
    private val samples = ArrayList<Sample>()

    fun add(speedKmh: Double?, powerKW: Double?, t: Double = nowSec()) {
        if (speedKmh == null) return
        samples.lastOrNull()?.let { if (t - it.t < 1) return }
        samples += Sample(t, speedKmh, powerKW ?: 0.0)
        samples.removeAll { t - it.t > 600 }
    }

    val avgMovingSpeedKmh: Double?
        get() {
            val moving = samples.filter { it.kmh > 5 }
            return if (moving.size >= 60) moving.sumOf { it.kmh } / moving.size else null
        }

    val whPerKm: Double?
        get() {
            if (samples.size < 2) return null
            var km = 0.0; var wh = 0.0
            for (i in 0 until samples.size - 1) {
                val a = samples[i]; val b = samples[i + 1]
                val dt = min(b.t - a.t, 5.0)
                km += a.kmh * dt / 3600; wh += a.kw * 1000 * dt / 3600
            }
            return if (km >= 2) max(0.0, wh / km) else null
        }
}

/** Sets the bike's clock: one frame on 0x120, `94 FF` + five bit-packed bytes. Weekday Sunday = 0. */
object BikeClock {
    fun frame(epochMs: Long, tz: TimeZone = TimeZone.getTimeZone("UTC")): TxFrame? {
        val c = Calendar.getInstance(tz).apply { timeInMillis = epochMs }
        val y = c.get(Calendar.YEAR); val mo = c.get(Calendar.MONTH) + 1; val d = c.get(Calendar.DAY_OF_MONTH)
        val h = c.get(Calendar.HOUR_OF_DAY); val mi = c.get(Calendar.MINUTE); val s = c.get(Calendar.SECOND)
        val wd = c.get(Calendar.DAY_OF_WEEK) - 1
        if (y !in 2000..2255) return null
        val b = MutableList(8) { 0 }
        b[0] = 0x94; b[1] = 0xFF
        b[2] = ((h and 0x1F) or ((mi and 0x07) shl 5)) and 0xFF
        b[3] = (((mi and 0x38) shr 3) or ((s and 0x1F) shl 3)) and 0xFF
        b[4] = (((s and 0x20) shr 5) or (d shl 1) or ((wd and 0x03) shl 6)) and 0xFF
        b[5] = (((wd and 0x04) shr 2) or ((mo and 0x0F) shl 1)) and 0xFF
        b[6] = y - 2000
        return TxFrame(0x120, b)
    }
}

/** How to finish a charge by a deadline: fast stage → slow stage → optional balance time. */
object ChargePlanner {
    /** Energy into the pack per 0–100 % while charging, used by the charge ETA and the planner. About 199 Wh
     *  per SOC point was measured on real AC and DC charges (cool-eva's notes) and matches the dash's estimate.
     *  The 21.5 kWh nameplate is gross (ETA ~8 % long); residual energy is discharge-side (too short). */
    const val CHARGE_ENERGY_KEY = "charge.kWhFull"
    const val DEFAULT_CHARGE_KWH = 19.9
    val chargeKWh get() = Prefs.double(CHARGE_ENERGY_KEY, DEFAULT_CHARGE_KWH).value

    enum class Mode { AC, DC }

    data class Input(
        val mode: Mode = Mode.AC,
        val socPct: Double,
        val slowAtPct: Double = 80.0,
        /** Off: one stage straight to finalPct, no slow (balance-assist) stage. */
        val slowDown: Boolean = true,
        val finalPct: Double = 100.0,
        val capacityKWh: Double,
        val mainsVolts: Double = 230.0,
        val packVolts: Double = 330.0,
        val acEfficiency: Double = 0.90,
        val dcEfficiency: Double = 0.95,
        val slowAmps: Int,
        val maxAmps: Int,
        val balanceHours: Double = 0.0,
        val availableHours: Double,
    )

    data class Result(
        val fastAmps: Int?, val fastHours: Double, val slowHours: Double, val balanceHours: Double,
        val earliestHours: Double, val feasible: Boolean, val fastKW: Double, val slowKW: Double,
    ) {
        val totalHours get() = fastHours + slowHours + balanceHours
    }

    fun packKW(amps: Int, i: Input): Double {
        val a = max(amps, 0).toDouble()
        return if (i.mode == Mode.AC) i.mainsVolts * a * i.acEfficiency / 1000 else i.packVolts * a * i.dcEfficiency / 1000
    }

    fun energyKWh(a: Double, b: Double, capacity: Double) = if (b > a) capacity * (min(b, 100.0) - max(a, 0.0)) / 100 else 0.0

    fun plan(i: Input): Result {
        val slowAt = if (i.slowDown) min(max(i.slowAtPct, 0.0), i.finalPct) else i.finalPct
        val slowKW = packKW(i.slowAmps, i)
        val maxKW = packKW(i.maxAmps, i)
        val slowEnergy = energyKWh(max(i.socPct, slowAt), i.finalPct, i.capacityKWh)
        val slowHours = if (slowKW > 0) slowEnergy / slowKW else if (slowEnergy > 0) Double.POSITIVE_INFINITY else 0.0
        val fastEnergy = energyKWh(i.socPct, slowAt, i.capacityKWh)
        val earliest = (if (maxKW > 0) fastEnergy / maxKW else Double.POSITIVE_INFINITY) + slowHours + i.balanceHours
        if (fastEnergy <= 0) {
            return Result(null, 0.0, slowHours, i.balanceHours, earliest, slowHours + i.balanceHours <= i.availableHours, 0.0, slowKW)
        }
        val timeForFast = i.availableHours - slowHours - i.balanceHours
        var amps = i.maxAmps
        var feasible = false
        if (timeForFast > 0) {
            val neededKW = fastEnergy / timeForFast
            val perAmp = packKW(1, i)
            val needed = if (perAmp > 0) ceil(neededKW / perAmp).toInt() else i.maxAmps + 1
            feasible = needed <= i.maxAmps
            amps = min(maxOf(needed, if (i.slowDown) i.slowAmps else 1, 1), i.maxAmps)
        }
        val fastKW = packKW(amps, i)
        return Result(amps, fastEnergy / fastKW, slowHours, i.balanceHours, earliest, feasible, fastKW, slowKW)
    }

    fun formatHours(hours: Double): String {
        if (!hours.isFinite()) return "—"
        val mins = (hours * 60).roundToInt()
        return if (mins >= 60) "${mins / 60} h ${"%02d".format(mins % 60)} min" else "$mins min"
    }
}

object Units {
    fun speed(kmh: Double, miles: Boolean) = if (miles) "%.0f mph".format(kmh / 1.609344) else "%.0f km/h".format(kmh)
    fun distance(km: Double, miles: Boolean) = if (miles) "%.1f mi".format(km / 1.609344) else "%.1f km".format(km)
    fun temperature(c: Double, f: Boolean) = if (f) "%.0f °F".format(c * 9 / 5 + 32) else "%.0f °C".format(c)
    fun efficiency(whPerKm: Double, miles: Boolean) = if (miles) "%.0f Wh/mi".format(whPerKm * 1.609344) else "%.0f Wh/km".format(whPerKm)
}

/** The packs Energica has sold, by the maximum (gross) figure on the spec sheet. */
class BatteryPack(val name: String, val kWh: Double) {
    /** The charging figures were measured on the 21.5 kWh pack; other packs scale with size. */
    val chargeKWh get() = Math.round(ChargePlanner.DEFAULT_CHARGE_KWH * kWh / DEFAULT_KWH * 10) / 10.0
    val bikeEtaWh get() = Math.round(163.0 * kWh / DEFAULT_KWH).toDouble()

    companion object {
        const val KEY = "planner.capacity"
        const val DEFAULT_KWH = 21.5
        val capacityKWh get() = Prefs.double(KEY, DEFAULT_KWH).value
        val all = listOf(BatteryPack("Experia", 22.5), BatteryPack("Ego+, EsseEsse9+, Ribelle and RS", 21.5),
            BatteryPack("Ego, EsseEsse9 (small pack)", 13.4))
    }
}

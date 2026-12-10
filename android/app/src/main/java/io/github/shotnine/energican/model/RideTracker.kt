package io.github.shotnine.energican.model

import android.annotation.SuppressLint
import android.content.Context
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Looper
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import io.github.shotnine.energican.ble.nowSec
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

data class Ride(
    val id: String = UUID.randomUUID().toString(),
    val start: Long, val end: Long,
    val distanceKm: Double = 0.0, val movingSeconds: Double = 0.0, val maxSpeedKmh: Double = 0.0,
    val energyKWh: Double? = null, val regenKWh: Double? = null, val socStart: Double? = null, val socEnd: Double? = null,
) {
    val durationSec get() = (end - start) / 1000.0
    val avgMovingSpeedKmh get() = if (movingSeconds > 0) distanceKm / (movingSeconds / 3600) else 0.0
    val whPerKm get() = if (energyKWh != null && distanceKm > 0.1) energyKWh * 1000 / distanceKm else null
    val socUsed get() = if (socStart != null && socEnd != null) socStart - socEnd else null

    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id); put("start", start); put("end", end); put("distanceKm", distanceKm); put("movingSeconds", movingSeconds)
        put("maxSpeedKmh", maxSpeedKmh); energyKWh?.let { put("energyKWh", it) }; regenKWh?.let { put("regenKWh", it) }
        socStart?.let { put("socStart", it) }; socEnd?.let { put("socEnd", it) }
    }

    companion object {
        fun fromJson(o: JSONObject): Ride {
            fun d(k: String) = if (o.has(k)) o.getDouble(k) else null
            return Ride(o.getString("id"), o.getLong("start"), o.getLong("end"), o.optDouble("distanceKm", 0.0),
                o.optDouble("movingSeconds", 0.0), o.optDouble("maxSpeedKmh", 0.0), d("energyKWh"), d("regenKWh"), d("socStart"), d("socEnd"))
        }
    }
}

/** Ride statistics from GPS (distance, speed) plus energy from mapped CAN signals. */
@SuppressLint("MissingPermission")
class RideTracker(private val context: Context) {
    var active by mutableStateOf<Ride?>(null); private set
    var history by mutableStateOf<List<Ride>>(emptyList()); private set
    var currentSpeedKmh by mutableDoubleStateOf(0.0); private set

    private val lm = context.getSystemService(LocationManager::class.java)
    private var lastLocation: Location? = null
    /** Latest good GPS fix, during a ride or while ABRP live data wants the location. */
    var lastFix: Location? = null; private set
    private var locationForABRP = false
    private var lastEnergyTick: Double? = null
    private val file get() = File(context.filesDir, "rides.json")
    private val listener = LocationListener { handle(it) }

    init { load() }

    fun start(soc: Double?) {
        if (active != null) return
        val now = System.currentTimeMillis()
        active = Ride(start = now, end = now, socStart = soc, socEnd = soc)
        lastLocation = null
        lastEnergyTick = null
        if (!locationForABRP) runCatching { lm?.requestLocationUpdates(LocationManager.GPS_PROVIDER, 1000L, 5f, listener, Looper.getMainLooper()) }
    }

    fun stop(soc: Double?) {
        val ride = active ?: return
        if (!locationForABRP) runCatching { lm?.removeUpdates(listener) }
        val done = ride.copy(end = System.currentTimeMillis(), socEnd = soc ?: ride.socEnd)
        history = listOf(done) + history
        active = null
        currentSpeedKmh = 0.0
        save()
    }

    /** Keeps GPS running outside rides while ABRP live data is being sent. */
    fun wantLocation(forABRP: Boolean) {
        if (forABRP == locationForABRP) return
        locationForABRP = forABRP
        if (forABRP) {
            if (active == null) runCatching { lm?.requestLocationUpdates(LocationManager.GPS_PROVIDER, 1000L, 5f, listener, Looper.getMainLooper()) }
        } else if (active == null) {
            runCatching { lm?.removeUpdates(listener) }
            lastFix = null
        }
    }

    fun delete(ride: Ride) { history = history.filter { it.id != ride.id }; save() }

    fun tick(powerKW: Double?, soc: Double?) {
        var ride = active ?: return
        val now = nowSec()
        val last = lastEnergyTick
        if (powerKW != null && last != null) {
            val dtH = (now - last) / 3600
            if (dtH > 0 && dtH < 0.01) {
                ride = if (powerKW >= 0) ride.copy(energyKWh = (ride.energyKWh ?: 0.0) + powerKW * dtH)
                else ride.copy(regenKWh = (ride.regenKWh ?: 0.0) - powerKW * dtH, energyKWh = (ride.energyKWh ?: 0.0) + powerKW * dtH)
            }
        }
        lastEnergyTick = if (powerKW == null) null else now
        if (soc != null) ride = ride.copy(socStart = ride.socStart ?: soc, socEnd = soc)
        active = ride.copy(end = System.currentTimeMillis())
    }

    private fun handle(loc: Location) {
        if (!loc.hasAccuracy() || loc.accuracy >= 30) return
        lastFix = loc
        var ride = active ?: return
        val speed = maxOf(0f, loc.speed) * 3.6
        currentSpeedKmh = speed
        lastLocation?.let { last ->
            val d = loc.distanceTo(last).toDouble()
            val dt = (loc.time - last.time) / 1000.0
            if (dt > 0 && d / dt < 90) {
                ride = ride.copy(distanceKm = ride.distanceKm + d / 1000, movingSeconds = ride.movingSeconds + if (speed > 3) dt else 0.0)
            }
        }
        active = ride.copy(maxSpeedKmh = maxOf(ride.maxSpeedKmh, speed))
        lastLocation = loc
    }

    private fun load() {
        val arr = runCatching { JSONArray(file.readText()) }.getOrNull() ?: return
        history = (0 until arr.length()).mapNotNull { runCatching { Ride.fromJson(arr.getJSONObject(it)) }.getOrNull() }
    }

    private fun save() {
        val arr = JSONArray(); history.forEach { arr.put(it.toJson()) }
        runCatching { file.writeText(arr.toString()) }
    }
}

package io.github.shotnine.energican.model

import android.location.Location
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import io.github.shotnine.energican.ble.nowSec
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import kotlin.math.roundToInt
import kotlin.math.roundToLong

/**
 * Sends live data to A Better Route Planner (ABRP) through the Iternio Telemetry API
 * (https://api.iternio.com/1/tlm/send). Same behaviour as the iPhone app's ABRPUploader:
 * the rider pastes their ABRP "Generic" token and a free telemetry API key from the ABRP
 * website. Only read-only figures leave the phone; nothing is sent to the bike.
 */
class ABRPUploader(private val model: AppModel) {
    companion object {
        /** The app's own telemetry key; empty, so each rider uses their own ("abrp.apiKey"). */
        const val BUILT_IN_API_KEY = ""
        const val ENDPOINT = "https://api.iternio.com/1/tlm/send"
        const val KEYS_URL = "https://abetterrouteplanner.com/home/app/api-keys/telemetry"
        /** ABRP asks for one point every 5 s. */
        const val INTERVAL = 5.0
        /** Readings older than this are left out; with no fresh charge level nothing is sent. */
        const val MAX_AGE = 30.0

        private fun r1(v: Double) = (v * 10).roundToLong() / 10.0
        private fun r2(v: Double) = (v * 100).roundToLong() / 100.0

        /** One telemetry point in ABRP's units (metric; power/current positive when drawing
         *  from the pack, negative when charging). Null without a fresh state of charge. */
        fun telemetry(model: AppModel, includeLocation: Boolean, carModel: String): JSONObject? {
            val s = model.signals
            val now = nowSec()
            fun fresh(role: SignalRole): Double? {
                val def = s.definition(role) ?: return null
                val r = s.readings[def.id] ?: return null
                if (now - r.time >= MAX_AGE || !r.value.isFinite()) return null
                return if (role == SignalRole.SOC && Prefs.bool("abrp.adjustedSOC", false).value) SignalStore.adjustedSoc(r.value) else r.value
            }
            val soc = fresh(SignalRole.SOC) ?: return null
            val session = model.charging.state.session
            val charging = session.charging
            val t = JSONObject()
            t.put("utc", now.toLong())
            t.put("soc", r1(soc))
            t.put("is_charging", if (charging) 1 else 0)
            t.put("is_dcfc", if (session == ChargeController.Session.DC) 1 else 0)
            val speed = model.currentSpeedKmh
            speed?.let { t.put("speed", r1(maxOf(0.0, it))) }
            val still = (speed ?: 0.0) < 1
            t.put("is_parked", if (charging || (still && (!model.inGo || model.standDown))) 1 else 0)
            val volts = fresh(SignalRole.PACK_VOLTAGE); val amps = fresh(SignalRole.PACK_CURRENT)
            val p = fresh(SignalRole.POWER) ?: if (volts != null && amps != null) volts * amps / 1000 else null
            p?.let { t.put("power", r2(it)) }
            volts?.let { t.put("voltage", r1(it)) }
            amps?.let { t.put("current", r1(it)) }
            fresh(SignalRole.BATTERY_TEMP)?.let { t.put("batt_temp", r1(it)) }
            fresh(SignalRole.ODOMETER)?.let { t.put("odometer", r1(it)) }
            fresh(SignalRole.RANGE)?.let { t.put("est_battery_range", r1(it)) }
            val capacity = Prefs.double("planner.capacity", 21.5).value
            t.put("capacity", capacity)
            val e = fresh(SignalRole.RESIDUAL_ENERGY)?.takeIf { it > 0 } ?: (capacity * soc / 100)
            t.put("soe", r2(e))
            val fix: Location? = model.rides.lastFix
            if (includeLocation && fix != null && now - fix.time / 1000.0 < MAX_AGE) {
                t.put("lat", (fix.latitude * 1e6).roundToLong() / 1e6)
                t.put("lon", (fix.longitude * 1e6).roundToLong() / 1e6)
                if (fix.hasAltitude()) t.put("elevation", fix.altitude.roundToInt())
                if (fix.hasBearing() && fix.speed > 2) t.put("heading", fix.bearing.roundToInt())
            }
            if (carModel.isNotEmpty()) t.put("car_model", carModel)
            return t
        }

        /** ABRP's Android app. */
        const val ABRP_PACKAGE = "com.iternio.abrpapp"

        /** Opens the ABRP app, or ABRP's website when it isn't installed. */
        fun openApp(context: android.content.Context) {
            val launch = context.packageManager.getLaunchIntentForPackage(ABRP_PACKAGE)
                ?: android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse("https://abetterrouteplanner.com/"))
            launch.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
            runCatching { context.startActivity(launch) }
        }

        fun formBody(fields: Map<String, String>) =
            fields.toSortedMap().entries.joinToString("&") { "${it.key}=${URLEncoder.encode(it.value, "UTF-8").replace("+", "%20")}" }
    }

    var lastStatus by mutableStateOf<String?>(null); private set
    var lastSentMs by mutableStateOf<Long?>(null); private set
    var lastError by mutableStateOf<String?>(null); private set
    var sentCount by mutableIntStateOf(0); private set

    private var lastAttempt = 0.0
    private var inFlight = false

    val enabled get() = Prefs.bool("abrp.enabled", false).value
    val token get() = Prefs.string("abrp.token", "").value.trim()
    val apiKey get() = Prefs.string("abrp.apiKey", "").value.trim().ifEmpty { BUILT_IN_API_KEY }
    val sendLocation get() = Prefs.bool("abrp.gps", true).value
    val carModel get() = Prefs.string("abrp.carModel", "").value.trim()
    val configured get() = enabled && token.isNotEmpty() && apiKey.isNotEmpty()
    /** "Send demo data too": off by default, so a demo never overwrites the bike's real charge in ABRP. */
    val sendDemo get() = Prefs.bool("abrp.sendDemo", false).value
    /** This data may go to ABRP: always from the bike, from a demo only if allowed. */
    val allowed get() = model.demo == null || sendDemo
    val openOnConnect get() = Prefs.bool("abrp.openOnConnect", false).value

    private var autoOpenDone = false
    private var liveSince: Double? = null
    private var sentAtLive = 0

    /** From the refresh: opens ABRP once per connection, after the stream has gone live and the
     *  first point has been sent (or 10 s have passed), with energiCAN on screen. Not while the
     *  bike is plugged in, when you're more likely checking the charge. */
    fun autoOpenIfDue() {
        val live = model.dashboardStreaming && model.demo == null
        if (!live) {
            if (!model.transport.isReady) autoOpenDone = false
            liveSince = null
            return
        }
        val now = nowSec()
        if (liveSince == null) { liveSince = now; sentAtLive = sentCount }
        if (!configured || !openOnConnect || autoOpenDone || model.inBackground) return
        if (model.charging.state.session.charging) { autoOpenDone = true; return }
        if (sentCount <= sentAtLive && now - (liveSince ?: now) <= 10) return
        autoOpenDone = true
        openApp(model.appContext)
    }

    /** From the refresh: at most every 5 s, from the bike (or a demo, if allowed). */
    fun tick() {
        if (!configured || !allowed || inFlight) return
        val now = nowSec()
        if (now - lastAttempt < INTERVAL) return
        val tlm = telemetry(model, sendLocation, carModel) ?: return
        lastAttempt = now
        send(tlm)
    }

    /** "Send one point now" in Settings. */
    fun sendNow() {
        when {
            token.isEmpty() -> { lastError = "Add your ABRP token first."; return }
            apiKey.isEmpty() -> { lastError = "Add your ABRP API key first."; return }
            !allowed -> { lastError = "Demo data isn't sent to ABRP (see Send demo data too)."; return }
        }
        val tlm = telemetry(model, sendLocation, carModel) ?: run { lastError = "No charge level yet."; return }
        lastAttempt = nowSec()
        send(tlm)
    }

    private fun send(tlm: JSONObject) {
        val body = formBody(mapOf("token" to token, "tlm" to tlm.toString()))
        val key = apiKey
        inFlight = true
        model.scope.launch {
            try {
                val (code, text) = withContext(Dispatchers.IO) {
                    val c = URL(ENDPOINT).openConnection() as HttpURLConnection
                    try {
                        c.requestMethod = "POST"
                        c.connectTimeout = 15000; c.readTimeout = 15000
                        c.doOutput = true
                        c.setRequestProperty("Content-Type", "application/x-www-form-urlencoded")
                        c.setRequestProperty("Authorization", "APIKEY $key")
                        c.outputStream.use { it.write(body.toByteArray()) }
                        val code = c.responseCode
                        val stream = if (code in 200..299) c.inputStream else c.errorStream
                        code to (stream?.bufferedReader()?.use { it.readText() } ?: "")
                    } finally { c.disconnect() }
                }
                val obj = runCatching { JSONObject(text) }.getOrNull()
                val status = obj?.optString("status")?.takeIf { it.isNotEmpty() }
                if (code == 200 && status == "ok") {
                    lastSentMs = System.currentTimeMillis(); lastStatus = "ok"; lastError = null; sentCount++
                } else {
                    lastStatus = status ?: "HTTP $code"
                    var msg = status?.let { "ABRP: $it" } ?: "HTTP $code"
                    if (obj?.has("errors") == true) msg += " ${obj.get("errors")}"
                    else if (code == 401 || code == 403) msg += " (API key or token rejected)"
                    lastError = msg
                }
            } catch (e: Exception) {
                lastStatus = "offline"; lastError = e.message ?: e.toString()
            } finally {
                inFlight = false
            }
        }
    }
}

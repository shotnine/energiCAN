package io.github.shotnine.energican.model

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Build
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import io.github.shotnine.energican.ble.nowSec
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject
import android.text.format.DateFormat
import java.util.Calendar
import java.util.Date
import java.util.UUID
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.roundToInt
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

// MARK: Notifications

object Notifier {
    const val ALERTS = "alerts"
    const val LIVE = "live"
    private lateinit var app: Context
    val appContext: Context get() = app

    fun init(context: Context) {
        app = context.applicationContext
        if (Build.VERSION.SDK_INT >= 26) {
            val nm = app.getSystemService(NotificationManager::class.java)
            nm.createNotificationChannel(NotificationChannel(ALERTS, "Alerts and reminders", NotificationManager.IMPORTANCE_HIGH))
            nm.createNotificationChannel(NotificationChannel(LIVE, "Connection and range", NotificationManager.IMPORTANCE_LOW).apply {
                setShowBadge(false)
            })
        }
    }

    val allowed: Boolean
        get() = Build.VERSION.SDK_INT < 33 ||
            ContextCompat.checkSelfPermission(app, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    /** Set by the activity to ask for the notification permission (Android 13+). */
    var askPermission: (() -> Unit)? = null

    private fun openApp(): PendingIntent? {
        val i = app.packageManager.getLaunchIntentForPackage(app.packageName) ?: return null
        i.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
        return PendingIntent.getActivity(app, 0, i, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    fun alert(id: Int, title: String, text: String) {
        if (!allowed) return
        val n = NotificationCompat.Builder(app, ALERTS)
            .setSmallIcon(android.R.drawable.stat_notify_more)
            .setContentTitle(title).setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setContentIntent(openApp()).setAutoCancel(true).build()
        app.getSystemService(NotificationManager::class.java).notify(id, n)
    }

    /** The ongoing "range" notification (Android's take on the iPhone Live Activity). */
    /** `progress` = (value, max) draws a bar under the text, for the charge view. */
    fun live(text: String, sub: String, progress: Pair<Int, Int>? = null) {
        lastLive = Triple(text, sub, progress)
        if (!allowed) return
        app.getSystemService(NotificationManager::class.java).notify(LIVE_ID, liveNotification(text, sub, progress))
    }

    /** The range notification's content, or (by default) the connection service's own. */
    fun liveNotification(text: String = "Connected to the bike", sub: String = "energiCAN keeps the link and ABRP live data going in the background",
                         progress: Pair<Int, Int>? = null): android.app.Notification =
        NotificationCompat.Builder(app, LIVE)
            .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
            .setContentTitle(text).setContentText(sub)
            .apply { progress?.let { (v, max) -> setProgress(max, v.coerceIn(0, max), false) } }
            .setOngoing(true).setOnlyAlertOnce(true).setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_STATUS)
            .setContentIntent(openApp()).build()

    private var lastLive: Triple<String, String, Pair<Int, Int>?>? = null

    /** Puts the range notification back after the service has drawn its own. */
    fun redrawLive() { lastLive?.let { (t, s, p) -> live(t, s, p) } }

    fun endLive() {
        lastLive = null
        if (!::app.isInitialized) return
        val nm = app.getSystemService(NotificationManager::class.java)
        // While the connection service runs, its notification can't go: show its own text instead.
        if (LinkService.running) { if (allowed) nm.notify(LIVE_ID, liveNotification()) } else nm.cancel(LIVE_ID)
    }

    const val LIVE_ID = 4242
}

/** Keeps the ongoing range notification in step: on change, at most every 5 s, gone 3 min after data stops. */
class LiveNotification {
    private var last = ""
    private var lastSignal = ""
    private var lastSent = 0.0
    private var lastData = 0.0
    private var shown = false

    fun update(model: AppModel) {
        val enabled = Prefs.bool("liveActivity.enabled", false).value
        val now = nowSec()
        val range = model.displayRangeKm
        val soc = model.signals.value(SignalRole.SOC)
        val live = model.dashboardStreaming || model.demo != null
        if (live && (range != null || soc != null)) lastData = now
        if (!enabled || now - lastData > 180) { end(); return }
        if (!live || (range == null && soc == null)) return
        val miles = Prefs.bool("useMiles", false).value
        val showEnergy = Prefs.bool("liveActivity.energy", true).value
        val r = range?.let { "%.0f %s".format(if (miles) it / 1.609344 else it, if (miles) "mi" else "km") } ?: "–"
        val safe = Prefs.bool("range.conservative", false).value
        val signal = if (!Prefs.bool("liveActivity.signals", true).value) "" else when (model.blinker) {
            AppModel.Blinker.LEFT -> "◀ Left · "; AppModel.Blinker.RIGHT -> "Right ▶ · "
            AppModel.Blinker.HAZARD -> "⚠ Hazards · "; AppModel.Blinker.OFF -> ""
        }
        val chargingNow = model.charging.state.session.charging
        val chargeView = chargingNow && Prefs.bool("liveActivity.charge", true).value
        var progress: Pair<Int, Int>? = null
        val title: String
        val sub: String
        if (chargeView) {
            // Charging: battery % to the target, finish time, power.
            val eta = model.charging.eta
            val target = eta?.targetPct ?: model.charging.state.socLimitPct?.takeIf { it >= 50 } ?: 100
            title = signal + "⚡ Charging " + (soc?.let { "%.0f %%".format(it) } ?: "–") + " → $target %"
            sub = if (eta == null) "Calculating time to $target % · $r" else listOf(
                "Done " + DateFormat.getTimeFormat(Notifier.appContext).format(Date(eta.finishMillis)),
                if (eta.minutes >= 60) "%d h %02d min".format(eta.minutes / 60, eta.minutes % 60) else "${eta.minutes} min",
                "%.1f kW".format(eta.kW)).joinToString(" · ")
            progress = soc?.let { it.roundToInt() to target }
        } else {
            title = signal + (if (chargingNow) "⚡ " else "") + (if (safe) "Safe range $r" else "Range $r")
            sub = listOfNotNull(soc?.let { "%.0f %%".format(it) },
                if (showEnergy) model.remainingKWh?.let { "%.1f kWh left".format(it) } else null).joinToString(" · ")
        }
        val key = "$title|$sub|$progress"
        // A turn signal going on or off goes out at once (at most once a second); other changes wait 5 s.
        val signalChanged = signal != lastSignal
        if ((signalChanged && now - lastSent >= 1) || (key != last && now - lastSent >= 5) || now - lastSent >= 60) {
            last = key; lastSignal = signal; lastSent = now; shown = true
            Notifier.live(title, sub, progress)
        }
    }

    fun end() {
        if (!shown) return
        shown = false; last = ""; lastSignal = ""
        Notifier.endLive()
    }
}

// MARK: Turn signals

/** Relay clicks and the "signal still on?" alarms; see the iPhone version for the logic. */
class BlinkerAlerts(context: Context) : SensorEventListener {
    enum class Sound { TICK, TOCK, ALARM }

    val clicksOn get() = Prefs.bool("blinker.click", false).value
    /** Seconds the signal must be on before clicking starts (0 = right away). */
    val clickDelay get() = Prefs.double("blinker.clickDelay", 0.0).value
    val nagVisual get() = Prefs.bool("blinker.nagVisual", true).value
    private val nagAudio get() = Prefs.bool("blinker.nagAudio", false).value
    private val nagSeconds get() = Prefs.double("blinker.nagSeconds", 20.0).value
    private val turnAlarmOn get() = Prefs.bool("blinker.turnAlarm", false).value
    private val turnSeconds get() = Prefs.double("blinker.turnSeconds", 3.0).value

    var nagging = false; private set
    private var lastAlarm = 0.0
    private var side = AppModel.Blinker.OFF
    private var headingChange = 0.0
    private var turned = false
    private var straightSince: Double? = null

    fun update(blinker: AppModel.Blinker, onFor: Double, speedKmh: Double?, toggled: Boolean, lit: Boolean, dt: Double) {
        if (toggled && blinker != AppModel.Blinker.OFF && clicksOn && onFor >= clickDelay) play(if (lit) Sound.TICK else Sound.TOCK)
        if (blinker != side) {
            side = blinker; headingChange = 0.0; turned = false; straightSince = null; nagging = false
        }
        val turning = blinker == AppModel.Blinker.LEFT || blinker == AppModel.Blinker.RIGHT
        setSensors(turning && turnAlarmOn)
        if (!turning) { nagging = false; return }
        val now = nowSec()
        val speed = speedKmh ?: 0.0
        val leftOn = onFor > nagSeconds && speed > 15
        var turnDone = false
        if (turnAlarmOn) yawRateDeg()?.let { yaw ->
            headingChange += yaw * dt
            if (abs(headingChange) >= 45) turned = true
            if (turned && abs(yaw) < 6 && (speedKmh == null || speed > 8)) {
                if (straightSince == null) straightSince = now
                turnDone = now - straightSince!! >= turnSeconds
            } else straightSince = null
        }
        nagging = leftOn || turnDone
        if (((leftOn && nagAudio) || turnDone) && now - lastAlarm > 6) {
            lastAlarm = now
            play(Sound.ALARM)
        }
    }

    // Gyro: rotation around gravity, so the phone can be mounted at any angle.
    private val sm = context.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private var listening = false
    private val gyro = FloatArray(3)
    private val gravity = floatArrayOf(0f, 0f, 9.8f)
    private var gyroTime = 0.0

    private fun setSensors(on: Boolean) {
        if (on && !listening) {
            val g = sm.getDefaultSensor(Sensor.TYPE_GYROSCOPE) ?: return
            sm.registerListener(this, g, SensorManager.SENSOR_DELAY_GAME)
            sm.getDefaultSensor(Sensor.TYPE_GRAVITY)?.let { sm.registerListener(this, it, SensorManager.SENSOR_DELAY_GAME) }
            listening = true
        } else if (!on && listening) {
            sm.unregisterListener(this)
            listening = false
        }
    }

    override fun onSensorChanged(e: SensorEvent) {
        when (e.sensor.type) {
            Sensor.TYPE_GYROSCOPE -> { e.values.copyInto(gyro, 0, 0, 3); gyroTime = nowSec() }
            Sensor.TYPE_GRAVITY -> e.values.copyInto(gravity, 0, 0, 3)
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    /** Degrees per second around the vertical. */
    private fun yawRateDeg(): Double? {
        if (nowSec() - gyroTime > 1) return null
        val len = max(0.1, sqrt((gravity[0] * gravity[0] + gravity[1] * gravity[1] + gravity[2] * gravity[2]).toDouble()))
        val dot = gyro[0] * gravity[0] + gyro[1] * gravity[1] + gyro[2] * gravity[2]
        return dot / len * 180 / PI
    }

    // Sound: generated tones, mixed with other audio.
    private val rate = 44_100
    private val clips: Map<Sound, ShortArray> by lazy {
        mapOf(Sound.TICK to render(0.03) { t -> sin(2 * PI * 2600 * t) * exp(-t * 220) * 0.9 },
            Sound.TOCK to render(0.03) { t -> sin(2 * PI * 1700 * t) * exp(-t * 220) * 0.9 },
            Sound.ALARM to render(0.62) { t ->
                val slot = (t / 0.2).toInt(); val local = t - slot * 0.2
                if (local >= 0.13) 0.0 else {
                    val f = listOf(988.0, 1319.0, 1760.0)[min(slot, 2)]
                    sin(2 * PI * f * t) * min(1.0, local / 0.01) * min(1.0, (0.13 - local) / 0.02) * 0.8
                }
            })
    }

    private fun render(seconds: Double, f: (Double) -> Double) =
        ShortArray((rate * seconds).toInt()) { i -> (f(i.toDouble() / rate).coerceIn(-1.0, 1.0) * Short.MAX_VALUE).toInt().toShort() }

    fun preview(s: Sound) = play(s)

    private fun play(s: Sound) {
        val data = clips[s] ?: return
        val volume = if (s == Sound.ALARM) 1f else Prefs.double("blinker.clickVolume", 0.6).value.toFloat()
        runCatching {
            val track = AudioTrack.Builder()
                .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
                .setAudioFormat(AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_16BIT).setSampleRate(rate)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
                .setBufferSizeInBytes(data.size * 2).setTransferMode(AudioTrack.MODE_STATIC).build()
            track.write(data, 0, data.size)
            track.setVolume(volume)
            track.setNotificationMarkerPosition(data.size)
            track.setPlaybackPositionUpdateListener(object : AudioTrack.OnPlaybackPositionUpdateListener {
                override fun onMarkerReached(t: AudioTrack) { t.release() }
                override fun onPeriodicNotification(t: AudioTrack) {}
            })
            track.play()
        }
    }
}

// MARK: Trip counters

/** A named distance counter from the odometer (trips, chain, tyres…). km. */
data class OdoCounter(
    val id: String = UUID.randomUUID().toString(),
    val name: String,
    val startKm: Double? = null,
    val initialKm: Double = 0.0,
    val remindEveryKm: Double = 0.0,
    val remindedSteps: Int = 0,
) {
    fun distance(odo: Double?): Double? {
        val s = startKm ?: return initialKm
        return if (odo == null) null else max(0.0, odo - s)
    }

    fun toNextReminder(odo: Double?): Double? {
        if (remindEveryKm <= 0) return null
        val d = distance(odo) ?: return null
        return ((d / remindEveryKm).toInt() + 1) * remindEveryKm - d
    }

    fun toJson() = JSONObject().put("id", id).put("name", name).put("startKm", startKm ?: JSONObject.NULL)
        .put("initialKm", initialKm).put("remindEveryKm", remindEveryKm).put("remindedSteps", remindedSteps)

    companion object {
        val suggestions = listOf("Trip A", "Trip B", "Chain", "Front tyre", "Rear tyre", "Brake pads", "Service")
        fun fromJson(o: JSONObject) = OdoCounter(o.optString("id"), o.optString("name"),
            if (o.isNull("startKm")) null else o.optDouble("startKm"), o.optDouble("initialKm", 0.0),
            o.optDouble("remindEveryKm", 0.0), o.optInt("remindedSteps", 0))
    }
}

class CounterStore {
    var counters by mutableStateOf(load()); private set
    var dueMessage by mutableStateOf<String?>(null)
    var lastOdoKm: Double? = Prefs.sp.getFloat("lastOdoKm", -1f).takeIf { it > 0 }?.toDouble(); private set
    private var lastSavedOdo = 0.0

    private fun set(list: List<OdoCounter>) {
        counters = list
        Prefs.sp.edit().putString("odoCounters", JSONArray(list.map { it.toJson() }).toString()).apply()
    }

    fun add(name: String, alreadyKm: Double, remindEveryKm: Double) {
        val odo = lastOdoKm
        set(counters + OdoCounter(name = name, startKm = odo?.let { it - alreadyKm }, initialKm = alreadyKm, remindEveryKm = remindEveryKm,
            remindedSteps = if (remindEveryKm > 0) (alreadyKm / remindEveryKm).toInt() else 0))
        if (remindEveryKm > 0) Notifier.askPermission?.invoke()
    }

    fun update(id: String, name: String, km: Double, remindEveryKm: Double) {
        set(counters.map { c ->
            if (c.id != id) c else {
                val odo = lastOdoKm
                c.copy(name = name, remindEveryKm = remindEveryKm,
                    startKm = odo?.let { it - km }, initialKm = if (odo == null) km else c.initialKm,
                    remindedSteps = if (remindEveryKm > 0) (km / remindEveryKm).toInt() else 0)
            }
        })
        if (remindEveryKm > 0) Notifier.askPermission?.invoke()
    }

    fun reset(id: String) {
        val c = counters.firstOrNull { it.id == id } ?: return
        update(id, c.name, 0.0, c.remindEveryKm)
    }

    fun delete(id: String) = set(counters.filter { it.id != id })

    fun observe(odo: Double) {
        if (odo <= 0) return
        lastOdoKm = odo
        if (abs(odo - lastSavedOdo) >= 0.1) { lastSavedOdo = odo; Prefs.sp.edit().putFloat("lastOdoKm", odo.toFloat()).apply() }
        var changed = false
        val list = counters.map { c0 ->
            var c = c0
            if (c.startKm == null) { c = c.copy(startKm = odo - c.initialKm); changed = true }
            val d = c.distance(odo)
            if (c.remindEveryKm > 0 && d != null) {
                val steps = (d / c.remindEveryKm).toInt()
                if (steps > c.remindedSteps) { c = c.copy(remindedSteps = steps); changed = true; remind(c, d) }
            }
            c
        }
        if (changed) set(list)
    }

    private fun remind(c: OdoCounter, km: Double) {
        val miles = Prefs.bool("useMiles", false).value
        fun d(v: Double) = if (miles) "%.0f mi".format(v / 1.609344) else "%.0f km".format(v)
        val text = "${c.name} is at ${d(km)} (reminder every ${d(c.remindEveryKm)})."
        dueMessage = text
        Notifier.alert(c.id.hashCode(), "energiCAN reminder", text)
    }

    private fun load(): List<OdoCounter> = runCatching {
        val a = JSONArray(Prefs.sp.getString("odoCounters", "[]"))
        (0 until a.length()).map { OdoCounter.fromJson(a.getJSONObject(it)) }
    }.getOrDefault(emptyList())
}

// MARK: Battery alerts

data class BatteryAlert(val id: String = UUID.randomUUID().toString(), val pct: Int, val rideMap: Int? = null,
                        val regenMap: Int? = null, val fired: Boolean = false) {
    fun toJson() = JSONObject().put("id", id).put("pct", pct).put("rideMap", rideMap ?: JSONObject.NULL)
        .put("regenMap", regenMap ?: JSONObject.NULL).put("fired", fired)

    companion object {
        fun fromJson(o: JSONObject) = BatteryAlert(o.optString("id"), o.optInt("pct", 20),
            if (o.isNull("rideMap")) null else o.optInt("rideMap"), if (o.isNull("regenMap")) null else o.optInt("regenMap"),
            o.optBoolean("fired"))
    }
}

class BatteryAlertStore {
    var alerts by mutableStateOf(load()); private set
    var message by mutableStateOf<String?>(null)
    private var pendingRide: Int? = null
    private var pendingRegen: Int? = null
    private var pendingSince = 0.0

    fun set(list: List<BatteryAlert>) {
        alerts = list
        Prefs.sp.edit().putString("batteryAlerts", JSONArray(list.map { it.toJson() }).toString()).apply()
    }

    fun add() {
        val used = alerts.map { it.pct }.toSet()
        val pct = listOf(20, 30, 10, 40, 15, 25, 50).firstOrNull { it !in used } ?: 20
        set((alerts + BatteryAlert(pct = pct)).sortedByDescending { it.pct })
        Notifier.askPermission?.invoke()
    }

    fun evaluate(soc: Double?, charging: Boolean, model: AppModel) {
        applyPending(model)
        if (soc == null || alerts.isEmpty()) return
        val crossed = ArrayList<BatteryAlert>()
        val list = alerts.map { a ->
            when {
                charging || soc > a.pct + 3 -> a.copy(fired = false)
                !a.fired && soc <= a.pct -> a.copy(fired = true).also { crossed += it }
                else -> a
            }
        }
        if (list != alerts) set(list)
        crossed.minByOrNull { it.pct }?.let { fire(it, soc, model) }
    }

    private fun fire(a: BatteryAlert, soc: Double, model: AppModel) {
        var text = "Battery at %.0f %%.".format(soc)
        if (a.rideMap != null || a.regenMap != null) {
            if (model.modes.available) {
                val parts = listOfNotNull(a.rideMap?.let { RideModes.rideName(it) }, a.regenMap?.let { "regen " + RideModes.regenName(it) })
                text += " Switching to ${parts.joinToString(", ")}."
                pendingRide = a.rideMap; pendingRegen = a.regenMap; pendingSince = nowSec()
            } else text += " (Mode change skipped: ride mode controls are off.)"
        }
        message = text
        Notifier.alert(1000 + a.pct, "energiCAN battery", text)
    }

    private fun applyPending(model: AppModel) {
        if (pendingRide == null && pendingRegen == null) return
        val modes = model.modes
        if (!modes.available || nowSec() - pendingSince > 1800) { pendingRide = null; pendingRegen = null; return }
        if (modes.working || !(model.dashboardStreaming || model.demo != null)) return
        if (!(modes.allowWhileMovingPref.value || modes.parked)) return
        pendingRide?.let { r ->
            pendingRide = null
            if (model.rideModes.rideMap != r) { model.scope.launch { modes.setRide(r) }; return }
        }
        pendingRegen?.let { g ->
            pendingRegen = null
            if (model.rideModes.regenMap != g) model.scope.launch { modes.setRegen(g) }
        }
    }

    private fun load(): List<BatteryAlert> = runCatching {
        val a = JSONArray(Prefs.sp.getString("batteryAlerts", "[]"))
        (0 until a.length()).map { BatteryAlert.fromJson(a.getJSONObject(it)) }
    }.getOrDefault(emptyList())
}


// MARK: Cell spread records

/** Highest cell spread (mV): at rest (< 2 kW), under load, and per day. One-sample glitches are ignored. */
class CellSpreadLog {
    data class Entry(val mv: Double, val date: Long, val soc: Double?, val powerKW: Double?, val context: String) {
        fun toJson() = JSONObject().put("mv", mv).put("date", date).put("soc", soc ?: JSONObject.NULL)
            .put("powerKW", powerKW ?: JSONObject.NULL).put("context", context)

        companion object {
            fun fromJson(o: JSONObject?) = o?.let {
                Entry(it.optDouble("mv"), it.optLong("date"), if (it.isNull("soc")) null else it.optDouble("soc"),
                    if (it.isNull("powerKW")) null else it.optDouble("powerKW"), it.optString("context"))
            }
        }
    }

    /** Highest at rest / under load / per day; lowest at rest, ever and per day (optional log). */
    data class Store(val rest: Entry? = null, val load: Entry? = null, val daily: List<Entry> = emptyList(),
                     val restMin: Entry? = null, val dailyMin: List<Entry> = emptyList())

    companion object {
        val logMax get() = Prefs.bool("spreadLog.max", true).value
        val logMin get() = Prefs.bool("spreadLog.min", false).value
    }

    var store by mutableStateOf(loadStore()); private set
    private var lastSampleTime = 0.0
    private var prevMv: Double? = null
    private var prevMinMv: Double? = null
    private var lastSave = 0.0
    private var dirty = false

    val today: Entry? get() = store.daily.firstOrNull()?.takeIf { sameDay(it.date, System.currentTimeMillis()) }
    val todayMin: Entry? get() = store.dailyMin.firstOrNull()?.takeIf { sameDay(it.date, System.currentTimeMillis()) }

    fun observe(low: Double, high: Double, time: Double, soc: Double?, powerKW: Double?, context: String) {
        if (time == lastSampleTime) return
        lastSampleTime = time
        val mv = (high - low) * 1000
        if (low <= 2.0 || high >= 4.5 || mv < 0 || mv >= 1000) { prevMv = null; prevMinMv = null; return }
        val atRest = abs(powerKW ?: 0.0) < 2
        val prev = prevMv
        prevMv = mv
        var s = store
        // Highest: the lower of two readings in a row must beat the record.
        if (logMax && prev != null) {
            val sustained = min(mv, prev)
            val e = Entry(Math.round(sustained).toDouble(), System.currentTimeMillis(), soc, powerKW, context)
            if (atRest) { if (sustained > (s.rest?.mv ?: -1.0)) s = s.copy(rest = e) }
            else if (sustained > (s.load?.mv ?: -1.0)) s = s.copy(load = e)
            val first = s.daily.firstOrNull()
            s = if (first != null && sameDay(first.date, e.date)) {
                if (sustained > first.mv) s.copy(daily = listOf(e) + s.daily.drop(1)) else s
            } else s.copy(daily = (listOf(e) + s.daily).take(60))
        }
        // Lowest, at rest only: the higher of two resting readings in a row must beat the record.
        if (logMin && atRest) {
            val prevMin = prevMinMv
            if (prevMin != null) {
                val sustained = maxOf(mv, prevMin)
                val e = Entry(Math.round(sustained).toDouble(), System.currentTimeMillis(), soc, powerKW, context)
                if (sustained < (s.restMin?.mv ?: Double.MAX_VALUE)) s = s.copy(restMin = e)
                val first = s.dailyMin.firstOrNull()
                s = if (first != null && sameDay(first.date, e.date)) {
                    if (sustained < first.mv) s.copy(dailyMin = listOf(e) + s.dailyMin.drop(1)) else s
                } else s.copy(dailyMin = (listOf(e) + s.dailyMin).take(60))
            }
            prevMinMv = mv
        } else prevMinMv = null
        if (s != store) { store = s; dirty = true }
        if (dirty && nowSec() - lastSave > 30) { save(); lastSave = nowSec() }
    }

    fun reset() { store = Store(); save() }

    fun save() {
        dirty = false
        val s = store
        Prefs.sp.edit().putString("cellSpreadLog", JSONObject().put("rest", s.rest?.toJson() ?: JSONObject.NULL)
            .put("load", s.load?.toJson() ?: JSONObject.NULL).put("daily", JSONArray(s.daily.map { it.toJson() }))
            .put("restMin", s.restMin?.toJson() ?: JSONObject.NULL).put("dailyMin", JSONArray(s.dailyMin.map { it.toJson() })).toString()).apply()
    }

    private fun loadStore(): Store = runCatching {
        val o = JSONObject(Prefs.sp.getString("cellSpreadLog", null) ?: return Store())
        val d = o.optJSONArray("daily") ?: JSONArray()
        val dm = o.optJSONArray("dailyMin") ?: JSONArray()
        Store(Entry.fromJson(o.optJSONObject("rest")), Entry.fromJson(o.optJSONObject("load")),
            (0 until d.length()).mapNotNull { Entry.fromJson(d.getJSONObject(it)) },
            Entry.fromJson(o.optJSONObject("restMin")),
            (0 until dm.length()).mapNotNull { Entry.fromJson(dm.getJSONObject(it)) })
    }.getOrDefault(Store())

    private fun sameDay(a: Long, b: Long): Boolean {
        val ca = Calendar.getInstance().apply { timeInMillis = a }
        val cb = Calendar.getInstance().apply { timeInMillis = b }
        return ca.get(Calendar.YEAR) == cb.get(Calendar.YEAR) && ca.get(Calendar.DAY_OF_YEAR) == cb.get(Calendar.DAY_OF_YEAR)
    }
}

// MARK: Ride screen layout

/** Order and visibility of the speed page blocks and swipe pages (comma lists in prefs). */
object RideLayout {
    val sections = listOf("modes", "indicators", "speed", "power", "powerBar", "peaks", "range", "rangeAtSpeeds",
        "battery", "cells", "spreadLog")
    val pages = listOf("trip", "counters", "tilt")

    fun name(id: String) = when (id) {
        "modes" -> "Ride mode and regen"; "indicators" -> "Go, kickstand, reverse"; "speed" -> "Speed"
        "power" -> "Power and consumption"; "powerBar" -> "Power bar"; "peaks" -> "Peak power"
        "range" -> "Range, consumption, odometer"; "rangeAtSpeeds" -> "Range at set speeds"; "battery" -> "Battery bar"
        "cells" -> "Cells and temperatures"; "spreadLog" -> "Cell spread records"
        "trip" -> "Trip page"; "counters" -> "Trip counters page"; "tilt" -> "Tilt page"; else -> id
    }

    /** Stored order first; anything new goes at the end. */
    fun ordered(stored: String, all: List<String>): List<String> {
        val s = stored.split(",").filter { it in all }.distinct()
        return s + all.filter { it !in s }
    }

    fun items(order: String, pinned: String): List<String> {
        val pins = pinned.split(",").filter { it.isNotBlank() }.map { "sig:$it" }
        var stored = order.split(",").filter { it.isNotBlank() }
        if (stored.isNotEmpty() && "speed" !in stored) stored = listOf("modes", "indicators", "speed") + stored
        return ordered(stored.joinToString(","), sections + pins)
    }

    fun pinned(): List<String> = Prefs.string("ride.pinned", "").value.split(",").filter { it.isNotBlank() }
    fun setPinned(ids: List<String>) { Prefs.string("ride.pinned", "").value = ids.joinToString(",") }

    /** Pinned tile width as 1/n of a row (1, 2, 3 or 4); new tiles are half width. */
    fun width(id: String, stored: String): Int {
        for (pair in stored.split(",")) {
            val kv = pair.split("=")
            if (kv.size == 2 && kv[0] == id) kv[1].toIntOrNull()?.takeIf { it in 1..4 }?.let { return it }
        }
        return 2
    }

    fun setWidth(n: Int, id: String, stored: String) =
        (stored.split(",").filter { it.isNotBlank() && !it.startsWith("$id=") } + "$id=$n").joinToString(",")

    /** Phone landscape: the riding blocks on the left; the rest, battery first, in [count] − 1 columns on the right. */
    fun landscape(rows: List<List<String>>, count: Int): Pair<List<List<String>>, List<List<List<String>>>> {
        val riding = setOf("modes", "indicators", "speed", "power", "powerBar")
        val speed = rows.indexOf(listOf("speed")).coerceAtLeast(0)
        val (left, others) = rows.withIndex().partition { (i, r) -> r[0] in riding || (i < speed && r[0].startsWith("sig:")) }
        val rest = others.map { it.value }.sortedBy { if (it[0] == "battery") 0 else 1 }   // stable: only the battery moves
        fun weight(row: List<String>) = if (row[0] == "cells" || row[0] == "spreadLog") 3.0 else 1.0
        val n = minOf(count - 1, rest.size).coerceAtLeast(1)
        val share = rest.sumOf { weight(it) } / n
        val right = mutableListOf(mutableListOf<List<String>>())
        var height = 0.0
        rest.forEachIndexed { i, r ->
            val w = weight(r); val open = n - right.size   // columns still to start
            if (right.last().isNotEmpty() && open > 0 && (height + w / 2 > share || rest.size - i <= open)) {
                right += mutableListOf<List<String>>(); height = 0.0
            }
            right.last() += r; height += w
        }
        return left.map { it.value } to right
    }

    /** Tablet landscape: splits the rows into [count] columns of roughly equal (estimated) height,
     *  keeping the speed and every block above it in the first column. */
    fun landscapeColumns(rows: List<List<String>>, count: Int): List<List<List<String>>> {
        fun weight(row: List<String>) = when (row.firstOrNull()) {
            "speed" -> 4.0
            "cells", "spreadLog" -> 3.0
            "rangeAtSpeeds", "range", "power" -> 1.5
            else -> 1.0
        }
        val n = count.coerceIn(1, maxOf(1, rows.size))
        val speedRow = rows.indexOfFirst { "speed" in it }.coerceAtLeast(0)
        val total = rows.sumOf { weight(it) }
        val cols = mutableListOf(mutableListOf<List<String>>())
        var height = 0.0
        rows.forEachIndexed { i, r ->
            val w = weight(r)
            val left = rows.size - i
            val colsLeft = n - cols.size
            val full = height + w / 2 > total / n
            if (cols.last().isNotEmpty() && i > speedRow && colsLeft > 0 && (full || left <= colsLeft)) {
                cols += mutableListOf<List<String>>(); height = 0.0
            }
            cols.last() += r; height += w
        }
        return cols
    }

    /** Built-in blocks alone; runs of pinned signals packed into rows while they fit. */
    fun rows(items: List<String>, widths: String): List<List<String>> {
        val out = ArrayList<List<String>>()
        var row = ArrayList<String>()
        var used = 0.0
        for (id in items) {
            if (!id.startsWith("sig:")) {
                if (row.isNotEmpty()) { out += row; row = ArrayList(); used = 0.0 }
                out += listOf(id); continue
            }
            val f = 1.0 / width(id, widths)
            if (used + f > 1.0001) { out += row; row = ArrayList(); used = 0.0 }
            row += id; used += f
        }
        if (row.isNotEmpty()) out += row
        return out
    }
}

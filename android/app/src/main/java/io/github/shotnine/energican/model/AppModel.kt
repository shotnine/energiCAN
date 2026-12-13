package io.github.shotnine.energican.model

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import io.github.shotnine.energican.ble.BleTransport
import io.github.shotnine.energican.ble.CanFilter
import io.github.shotnine.energican.ble.CanFrame
import io.github.shotnine.energican.ble.Elm327
import io.github.shotnine.energican.ble.nowSec
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/** Wires the dongle, decoders, recorder and ride tracker together and drives the 5 Hz UI refresh. */
class AppModel(context: Context) {
    val appContext: Context = context.applicationContext
    val scope: CoroutineScope = MainScope()
    val transport = BleTransport(context.applicationContext)
    val elm = Elm327(transport, scope)
    val frames = FrameStore()
    val signals = SignalStore(context.applicationContext)
    val recorder = Recorder(context.applicationContext)
    val rides = RideTracker(context.applicationContext)
    val service = ServiceLog(context.applicationContext)
    val diagnostics = Diagnostics(elm, frames)
    val charging = ChargeController(context.applicationContext, elm)
    val modes: ModeController
    val counters = CounterStore()
    val batteryAlerts = BatteryAlertStore()
    val spreadLog = CellSpreadLog()
    val blinkerAlerts = BlinkerAlerts(context.applicationContext)
    private val liveNote = LiveNotification()
    val abrp = ABRPUploader(this)

    var peakPowerKW by mutableDoubleStateOf(0.0); private set
    var peakRegenKW by mutableDoubleStateOf(0.0); private set

    val sniffId = Prefs.string("sniffFilter.id", "")
    val sniffMask = Prefs.string("sniffFilter.mask", "")

    /** Bumped on every tick, so screens reading non-state values recompose at 5 Hz. */
    var tickCount by mutableIntStateOf(0); private set

    enum class ParkAssist { OFF, REVERSE, CREEP }
    enum class Blinker { OFF, LEFT, RIGHT, HAZARD }

    var parkAssist by mutableStateOf(ParkAssist.OFF); private set
    var substateTime = 0.0; private set
    var standTime = 0.0; private set
    var standDown by mutableStateOf(false); private set
    private var keyOn = false
    var leftBlinkTime = 0.0; private set
    var rightBlinkTime = 0.0; private set
    private var blinkerSince: Double? = null
    var blinkerOnFor = 0.0; private set
    /** The app's own flasher (0.4 s on / off), shared by the arrows and the clicks. */
    var blinkLit by mutableStateOf(true); private set
    private var blinkPhase = 0
    var rollDeg: Double? = null; private set
    var pitchDeg: Double? = null; private set
    var throttlePct: Double? = null; private set
    var motorRpm: Double? = null; private set
    var torqueNm: Double? = null; private set
    var inGo by mutableStateOf(false); private set
    var needsLockCheck by mutableStateOf(true)
    var rideModes by mutableStateOf(RideModes()); private set

    var trip = loadTrip(); private set
    private var lastTripSave = 0.0
    val recent = RecentRiding()

    var demo by mutableStateOf<DemoBus.Scenario?>(null); private set
    /** The running demo, for its rider controls (throttle, signals, lean). */
    var demoBus by mutableStateOf<DemoBus?>(null); private set

    var dashboardStreaming by mutableStateOf(false)   // set only here and by the snapshot scan
    private var streamedForCharging = false
    private var lastMonitoringSeen = 0.0
    private var lastAutoRestart = 0.0

    /** Asked by the activity to keep the screen awake. */
    var keepScreenOn by mutableStateOf(false); private set

    init {
        elm.onFrame = { ingest(it) }
        charging.isStreaming = { dashboardStreaming }
        modes = ModeController(this)
        elm.onInitialized = {
            needsLockCheck = true
            val auto = Prefs.bool("autoGoLive", true).value
            if (auto && demo == null && signals.signals.isNotEmpty()) scope.launch { runCatching { startDashboardStream() } }
        }
        charging.restartStream = { runCatching { startDashboardStream() } }
        scope.launch { while (isActive) { delay(200); tickIfDue(0.15) } }
    }

    val blinker: Blinker
        get() {
            val now = nowSec()
            val l = now - leftBlinkTime < 2.5; val r = now - rightBlinkTime < 2.5
            return when { l && r -> Blinker.HAZARD; l -> Blinker.LEFT; r -> Blinker.RIGHT; else -> Blinker.OFF }
        }

    private fun le16s(lo: Int, hi: Int): Int = ((hi shl 8) or lo).toShort().toInt()

    /** Frames collected during a snapshot's bus scan (latest per ID, with a count); null otherwise. */
    var snapshotFrames: HashMap<Int, Pair<CanFrame, Int>>? = null
    /** Progress text while a snapshot is being made. */
    var snapshotStatus by mutableStateOf<String?>(null)

    /** True while energiCAN isn't on screen; set by MainActivity's onStart / onStop. */
    var inBackground = false
    private var lastTickTime = 0.0

    private fun tickIfDue(minGap: Double) {
        val now = nowSec()
        if (now - lastTickTime < minGap) return
        lastTickTime = now
        tick()
    }

    private fun ingest(f: CanFrame) {
        // With the screen off the CPU may sleep between Bluetooth packets and the timer can stall:
        // in the background the data drives the refresh too (ABRP, alerts, notification).
        if (inBackground) tickIfDue(0.2)
        snapshotFrames?.let { m -> m[f.id] = f to ((m[f.id]?.second ?: 0) + 1) }
        frames.ingest(f)
        signals.ingest(f)
        recorder.record(f)
        charging.ingest(f)
        val d = f.data
        if (f.id == 0x101 && d.isNotEmpty()) {
            substateTime = f.time
            // b0 VCU substate: 0x34 reverse, 0x35 creep forward, 0x2B riding, 0x3E on the stand.
            val m = when (d[0]) { 0x34 -> ParkAssist.REVERSE; 0x35 -> ParkAssist.CREEP; else -> ParkAssist.OFF }
            if (m != parkAssist) parkAssist = m
        }
        if (f.id == 0x102 && d.size >= 3) {
            if (d[2] and 0x04 != 0 || d[0] and 0x10 != 0) leftBlinkTime = f.time
            if (d[2] and 0x08 != 0 || d[0] and 0x08 != 0) rightBlinkTime = f.time
        }
        if (f.id == 0x102 && d.size >= 2) {
            standTime = f.time
            val key = d[1] and 0x10 != 0
            val down = key && d[1] and 0x20 == 0
            if (down != standDown) standDown = down
            if (key && !keyOn) needsLockCheck = true
            if (key != keyOn) { trip.key(key, signals.value(SignalRole.ODOMETER)); saveTrip() }
            if (d.size >= 8) {
                rollDeg = le16s(d[4], d[5]) / 10.0
                pitchDeg = le16s(d[6], d[7]) / 10.0
            }
            keyOn = key
            val go = key && d[1] and 0x08 != 0
            if (go != inGo) inGo = go
        }
        if (f.id == 0x109 && d.size >= 2) throttlePct = ((d[1] shl 8) or d[0]) / 10.0
        if (f.id == 0x104 && d.size >= 8) motorRpm = (((d[5] or (d[6] shl 8) or (d[7] shl 16)) shr 7) and 0x7FFF) * 4.0   // bits 47-61, rpm / 4
        if (f.id == 0x02C && d.size >= 4) torqueNm = le16s(d[2], d[3]) / 10.0
        if (f.id == 0x109) {
            val m = rideModes.ingest(f)
            rideModes = if (m.rideMap != rideModes.rideMap || m.regenMap != rideModes.regenMap ||
                m.changing != rideModes.changing || f.time - rideModes.time > 2) m else rideModes
        }
    }

    fun saveTrip() {
        if (demo != null) return
        Prefs.sp.edit().putString("tripStats", trip.toJson()).apply()
        lastTripSave = nowSec()
    }

    fun resetTrip() {
        trip.resetTrip(signals.value(SignalRole.ODOMETER))
        saveTrip()
    }

    private fun loadTrip() = TripStats.fromJson(Prefs.sp.getString("tripStats", null))

    // Demo mode

    suspend fun startDemo(scenario: DemoBus.Scenario) {
        needsLockCheck = true
        if (demo == null) { saveTrip(); trip = TripStats() }
        dashboardStreaming = false
        if (elm.isMonitoring) elm.stopMonitor()
        stopDemo()
        if (signals.signals.isEmpty()) runCatching { signals.loadStarterMap() }
        frames.clear()
        resetPeaks()
        val bus = DemoBus(scenario) { ingest(it) }
        demoBus = bus
        charging.demoTransmit = { bus.handle(it) }
        charging.demoMode = true
        demo = scenario
        bus.start(scope)
    }

    fun stopDemo() {
        demoBus?.stop()
        demoBus = null
        charging.demoTransmit = null
        charging.demoMode = false
        if (demo != null) trip = loadTrip()
        demo = null
    }

    private fun tick() {
        frames.publish(lists = !inBackground)
        signals.publish()
        recorder.flush()
        charging.publish()
        superviseStream()
        keepScreenOn = charging.wantsScreenOn || when (Prefs.string("screen.keepOn", "always").value) {
            "off" -> false
            "connected" -> transport.isReady || demo != null
            else -> true
        }
        batteryAlerts.evaluate(signals.value(SignalRole.SOC), charging.state.session.charging, this)
        if (charging.plan.enabled) {
            val soc = signals.value(SignalRole.SOC)
            scope.launch { charging.evaluateAssist(soc) }
        }
        currentPowerKW?.let { p ->
            if (p > peakPowerKW) peakPowerKW = p
            if (-p > peakRegenKW) peakRegenKW = -p
        }
        rides.tick(currentPowerKW, signals.value(SignalRole.SOC), bikeSpeedKmh)
        if (needsLockCheck && (currentSpeedKmh ?: 0.0) > 3) needsLockCheck = false
        val b = blinker
        var toggled = false
        if (b == Blinker.OFF) {
            blinkerSince = null; blinkerOnFor = 0.0; blinkPhase = 0
            if (!blinkLit) blinkLit = true
        } else {
            val now = nowSec()
            if (blinkerSince == null) { blinkerSince = now; blinkLit = true; toggled = true }
            blinkerOnFor = now - blinkerSince!!
            blinkPhase++
            if (blinkPhase % 2 == 0) { blinkLit = !blinkLit; toggled = true }
        }
        // The bike's lean, only while 0x102 is fresh (read together with the speed while riding).
        val lean = if (nowSec() - standTime < 3) rollDeg else null
        blinkerAlerts.update(b, blinkerOnFor, currentSpeedKmh, toggled, blinkLit, 0.2, lean)
        if (demo == null) signals.value(SignalRole.ODOMETER)?.let { counters.observe(it) }
        updateIdle()
        run {
            val lo = signals.value(SignalRole.CELL_MIN); val hi = signals.value(SignalRole.CELL_MAX)
            val chargingNow = charging.state.session.charging
            val t = signals.definition(SignalRole.CELL_MAX)?.let { signals.readings[it.id]?.time }
            if (demo == null && lo != null && hi != null && t != null) {
                spreadLog.observe(lo, hi, t, signals.value(SignalRole.SOC), currentPowerKW,
                    if (chargingNow) "charging" else if ((currentSpeedKmh ?: 0.0) > 3) "riding" else "parked")
            }
            if (chargingNow) {
                val spread = if (lo != null && hi != null) (hi - lo) * 1000 else null
                val soc = signals.value(SignalRole.SOC)
                scope.launch { charging.evaluateGoal(soc, spread) }
            }
        }
        charging.bikeNow = charging.bikeEta(signals)
        charging.updateEta(signals.value(SignalRole.SOC), currentPowerKW, signals.value(SignalRole.PACK_VOLTAGE),
            signals.value(SignalRole.MAINS_VOLTAGE), ChargePlanner.chargeKWh)
        liveNote.update(this)
        rides.wantLocation(abrp.configured && abrp.sendLocation && demo == null && (dashboardStreaming || transport.isReady))
        abrp.tick()
        abrp.autoOpenIfDue()
        LinkService.sync(appContext, wanted = (transport.wantsLink && demo == null) || rides.active != null, location = rides.active != null, foreground = !inBackground)
        trip.tick(signals.value(SignalRole.ODOMETER), currentPowerKW, currentSpeedKmh, signals.value(SignalRole.SOC), charging.state.session.charging, 0.2)
        if (demo == null && nowSec() - lastTripSave > 15) saveTrip()
        recent.add(currentSpeedKmh, currentPowerKW)
        tickCount++
    }

    companion object {
        val speedSources = listOf("dash" to "Speedometer", "wheel" to "Rear wheel", "front" to "Front wheel", "gps" to "GPS")
    }

    /** "dash" (speedometer, 0x104, read with the turn signals), "wheel", "front" or "gps". */
    val speedSource get() = Prefs.string("speedSource", "dash").value
    val speedFromDash get() = speedSource == "dash" || speedSource == "gps"

    /** The bike's own speed (no GPS), only while fresh: for ride top speed and moving time. */
    val bikeSpeedKmh: Double?
        get() {
            val dash = signals.freshValue(SignalRole.DASH_SPEED, 3.0); val rear = signals.freshValue(SignalRole.SPEED, 3.0)
            return when (speedSource) {
                "wheel" -> rear ?: dash
                "front" -> signals.signals.firstOrNull { it.name == "Speed (front wheel)" }?.let { signals.readings[it.id] }
                    ?.takeIf { io.github.shotnine.energican.ble.nowSec() - it.time <= 3 }?.value ?: rear ?: dash
                else -> dash ?: rear
            }
        }

    val currentSpeedKmh: Double?
        get() {
            val dash = signals.value(SignalRole.DASH_SPEED); val rear = signals.value(SignalRole.SPEED)
            val gps = if (rides.active != null) rides.currentSpeedKmh else null
            return when (speedSource) {
                "wheel" -> rear ?: dash ?: gps
                "front" -> signals.valueNamed("Speed (front wheel)") ?: rear ?: dash ?: gps
                "gps" -> gps ?: dash ?: rear
                else -> dash ?: rear ?: gps
            }
        }

    /** The range the dashboard shows: the bike's, or the conservative estimate when that's on. km. */
    val displayRangeKm: Double?
        get() {
            if (!Prefs.bool("range.conservative", false).value) return signals.value(SignalRole.RANGE)
            val e = remainingKWh ?: return null
            val fixed = Prefs.double("range.speedKmh", 110.0).value
            val speed = if (Prefs.string("range.basis", "recent").value == "fixed") fixed else recent.avgMovingSpeedKmh ?: fixed
            return RangeEstimator.estimate(e, speed, recent.whPerKm, Prefs.double("range.reserve", 10.0).value)?.km
        }

    /** Range at a steady speed: the speed model scaled to recent real consumption (±40 %). km. */
    fun rangeKm(atSpeedKmh: Double): Double? {
        val e = remainingKWh ?: return null
        var factor = 1.0
        val measured = recent.whPerKm; val avg = recent.avgMovingSpeedKmh
        if (measured != null && avg != null && avg > 20) factor = (measured / RangeEstimator.modelWhPerKm(avg)).coerceIn(0.6, 1.4)
        val reserve = Prefs.double("range.reserve", 10.0).value
        return e * 1000 * maxOf(0.0, 1 - reserve / 100) / (RangeEstimator.modelWhPerKm(atSpeedKmh) * factor)
    }

    // Parked and idle

    var idleCountdown by mutableStateOf<Int?>(null); private set
    var idleExpired by mutableStateOf(false); private set
    private var idleSince: Double? = null

    private fun updateIdle() {
        val session = charging.state.session
        val parked = Prefs.bool("idle.enabled", false).value && keyOn && (dashboardStreaming || demo != null) &&
            !session.charging && (currentSpeedKmh?.let { it < 1 } ?: false) &&
            (!Prefs.bool("idle.standOnly", true).value || standDown)
        if (!parked) { idleSince = null; idleCountdown = null; idleExpired = false; return }
        val now = nowSec()
        if (idleSince == null) idleSince = now
        if (idleExpired) return
        val left = Prefs.double("idle.minutes", 5.0).value * 60 - (now - idleSince!!)
        val countdown = Prefs.double("idle.countdown", 15.0).value
        when {
            left <= 0 -> { idleCountdown = null; idleExpired = true; blinkerAlerts.preview(BlinkerAlerts.Sound.ALARM) }
            left <= countdown -> idleCountdown = Math.ceil(left).toInt()
            else -> idleCountdown = null
        }
    }

    fun cancelIdle() { idleSince = nowSec(); idleCountdown = null; idleExpired = false }

    val remainingKWh: Double?
        get() {
            signals.value(SignalRole.RESIDUAL_ENERGY)?.let { if (it > 0) return it }
            val soc = signals.value(SignalRole.SOC) ?: return null
            return BatteryPack.capacityKWh * soc / 100
        }

    val currentPowerKW: Double?
        get() {
            signals.value(SignalRole.POWER)?.let { return it }
            val v = signals.value(SignalRole.PACK_VOLTAGE) ?: return null
            val a = signals.value(SignalRole.PACK_CURRENT) ?: return null
            return v * a / 1000
        }

    private var streamedSpeedSource = ""
    private var streamedPinned = ""

    /**
     * Streams the IDs the dashboard needs in small filter groups, revisiting the hero groups often.
     * While riding, the speedometer (0x104) and turn signals (0x102) share one filter that is
     * visited between every other group, so both update together about every 1.5 s.
     */
    suspend fun startDashboardStream() {
        stopDemo()
        val allIds = signals.mappedIds + ChargeController.streamIds + listOf(0x109, 0x102, 0x101, 0x02C)
        val chargingNow = charging.state.session.charging
        streamedForCharging = chargingNow
        streamedSpeedSource = speedSource
        streamedPinned = Prefs.string("ride.pinned", "").value
        if (!chargingNow) {
            val fastIds = if (speedFromDash && signals.definition(SignalRole.DASH_SPEED) != null) listOf(0x102, 0x104) else listOf(0x102)
            val fast = CanFilter.covering(fastIds)
            val groups = CanFilter.groups(allIds.filter { !fast.passes(it) })
            val heroRoles = setOf(SignalRole.SOC, SignalRole.POWER, SignalRole.PACK_VOLTAGE, SignalRole.PACK_CURRENT, SignalRole.SPEED)
            val heroIds = signals.signals.filter { it.role in heroRoles && !(speedFromDash && it.role == SignalRole.SPEED) }
                .mapNotNull { it.numericId }.toMutableSet()
            heroIds += 0x109
            val pinned = RideLayout.pinned().toSet()
            heroIds += signals.signals.filter { it.id in pinned }.mapNotNull { it.numericId }
            if (speedSource == "front") heroIds += signals.signals.filter { it.name == "Speed (front wheel)" }.mapNotNull { it.numericId }
            val hero = groups.filter { g -> heroIds.any { g.passes(it) } }
            val other = groups.filter { g -> heroIds.none { g.passes(it) } }
            val slow = if (hero.isEmpty() || other.isEmpty()) groups.map { it to 0.7 }
                else other.flatMap { o -> hero.map { it to 0.5 } + (o to 0.8) }
            // Watch the charge manager (0x610) while stopped: first thing after going live, then every
            // ~6 steps (~5 s), so plugging in is noticed quickly (a full rotation is about a minute).
            // While moving those extra looks are skipped, so riding refreshes are unaffected. Same as iOS.
            val base = slow.flatMap { listOf(fast to 0.7, it) }.ifEmpty { listOf(fast to 0.7) }
            val probe = groups.firstOrNull { it.passes(0x610) }
            val probeSteps = HashSet<Int>()
            val schedule = if (probe == null) base else buildList {
                probeSteps += 0; add(probe to 1.0)
                base.forEachIndexed { n, step ->
                    add(step)
                    if (n % 6 == 5) { probeSteps += size; add(probe to 0.6) }
                }
            }
            elm.startSchedule(schedule) { i -> i in probeSteps && (currentSpeedKmh ?: 0.0) > 3 }
            dashboardStreaming = true
            lastMonitoringSeen = nowSec()
            return
        }
        val groups = CanFilter.groups(allIds)
        if (groups.isEmpty()) return
        val heroRoles = if (chargingNow) setOf(SignalRole.SOC, SignalRole.POWER, SignalRole.PACK_VOLTAGE, SignalRole.PACK_CURRENT)
        else setOf(SignalRole.SOC, SignalRole.POWER, SignalRole.PACK_VOLTAGE, SignalRole.PACK_CURRENT, SignalRole.SPEED)
        val heroIds = signals.signals.filter { it.role in heroRoles }.mapNotNull { it.numericId }.toMutableSet()
        heroIds += if (chargingNow) listOf(0x610, 0x615, 0x10A, 0x305) else listOf(0x109, 0x102, 0x101)
        val hero = groups.filter { g -> heroIds.any { g.passes(it) } }
        val other = groups.filter { g -> heroIds.none { g.passes(it) } }
        val schedule = if (other.isEmpty() || hero.isEmpty()) groups else other.flatMap { hero + it }
        elm.startMonitor(schedule)
        dashboardStreaming = true
        lastMonitoringSeen = nowSec()
    }

    private fun superviseStream() {
        if (!dashboardStreaming) return
        val now = nowSec()
        if (!transport.isReady) { dashboardStreaming = false; return }
        if (elm.isMonitoring) lastMonitoringSeen = now
        if (charging.busy || now - lastAutoRestart <= 10) return
        val chargingNow = charging.state.session.charging
        if (chargingNow != streamedForCharging || now - lastMonitoringSeen > 5 ||
            (!chargingNow && (speedSource != streamedSpeedSource || Prefs.string("ride.pinned", "").value != streamedPinned))) {
            lastAutoRestart = now
            scope.launch { runCatching { startDashboardStream() } }
        }
    }

    suspend fun startSniffing() {
        stopDemo()
        dashboardStreaming = false
        elm.startMonitor(CanFilter(sniffId.value, sniffMask.value))
    }

    fun resetPeaks() { peakPowerKW = 0.0; peakRegenKW = 0.0 }

    suspend fun stopStreaming() {
        dashboardStreaming = false
        elm.stopMonitor()
    }

    /** "Exit energiCAN": stop streaming and any demo, drop the dongle, remove the ongoing
     *  notification, close the app. The dongle is released first so the bike isn't left mid-command. */
    suspend fun quit(activity: android.app.Activity) {
        stopDemo()
        if (dashboardStreaming || elm.isMonitoring) stopStreaming()
        transport.disconnect()
        LinkService.sync(appContext, wanted = false, location = false, foreground = false)
        liveNote.end()
        Notifier.endLive()
        activity.finishAndRemoveTask()
        kotlinx.coroutines.delay(300)
        android.os.Process.killProcess(android.os.Process.myPid())
    }

    /** Sets the bike clock: phone time (UTC or local) plus the rider's offset in minutes. */
    suspend fun syncClock(): String {
        val local = Prefs.bool("clock.sendLocal", false).value
        val offsetMin = Prefs.int("clock.offsetMin", 10).value
        val tz = if (local) java.util.TimeZone.getDefault() else java.util.TimeZone.getTimeZone("UTC")
        val frame = BikeClock.frame(System.currentTimeMillis() + offsetMin * 60_000L, tz) ?: return "Couldn't build the clock frame."
        return try {
            if (charging.sendCommand("Set clock", listOf(frame)) == null) "Busy with another command; try again."
            else "Clock sent. Check the time on the dash."
        } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) {
            "Clock sync failed: ${e.message}"
        }
    }
}

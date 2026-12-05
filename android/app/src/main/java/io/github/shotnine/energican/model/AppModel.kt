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
    val scope: CoroutineScope = MainScope()
    val transport = BleTransport(context.applicationContext)
    val elm = Elm327(transport, scope)
    val frames = FrameStore()
    val signals = SignalStore(context.applicationContext)
    val recorder = Recorder(context.applicationContext)
    val rides = RideTracker(context.applicationContext)
    val diagnostics = Diagnostics(elm, frames)
    val charging = ChargeController(context.applicationContext, elm)
    val modes: ModeController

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
    var rollDeg: Double? = null; private set
    var pitchDeg: Double? = null; private set
    var throttlePct: Double? = null; private set
    var torqueNm: Double? = null; private set
    var inGo by mutableStateOf(false); private set
    var needsLockCheck by mutableStateOf(true)
    var rideModes by mutableStateOf(RideModes()); private set

    var trip = loadTrip(); private set
    private var lastTripSave = 0.0
    val recent = RecentRiding()

    var demo by mutableStateOf<DemoBus.Scenario?>(null); private set
    private var demoBus: DemoBus? = null

    var dashboardStreaming by mutableStateOf(false); private set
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
        scope.launch { while (isActive) { delay(200); tick() } }
    }

    val blinker: Blinker
        get() {
            val now = nowSec()
            val l = now - leftBlinkTime < 2; val r = now - rightBlinkTime < 2
            return when { l && r -> Blinker.HAZARD; l -> Blinker.LEFT; r -> Blinker.RIGHT; else -> Blinker.OFF }
        }

    private fun le16s(lo: Int, hi: Int): Int = ((hi shl 8) or lo).toShort().toInt()

    private fun ingest(f: CanFrame) {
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
        frames.publish()
        signals.publish()
        recorder.flush()
        charging.publish()
        superviseStream()
        keepScreenOn = charging.wantsScreenOn
        if (charging.plan.enabled) {
            val soc = signals.value(SignalRole.SOC)
            scope.launch { charging.evaluateAssist(soc) }
        }
        currentPowerKW?.let { p ->
            if (p > peakPowerKW) peakPowerKW = p
            if (-p > peakRegenKW) peakRegenKW = -p
        }
        rides.tick(currentPowerKW, signals.value(SignalRole.SOC))
        if (needsLockCheck && (currentSpeedKmh ?: 0.0) > 3) needsLockCheck = false
        if (blinker == Blinker.OFF) { blinkerSince = null; blinkerOnFor = 0.0 } else {
            val now = nowSec()
            if (blinkerSince == null) blinkerSince = now
            blinkerOnFor = now - blinkerSince!!
        }
        trip.tick(signals.value(SignalRole.ODOMETER), currentPowerKW, currentSpeedKmh, signals.value(SignalRole.SOC), charging.state.session.charging, 0.2)
        if (demo == null && nowSec() - lastTripSave > 15) saveTrip()
        recent.add(currentSpeedKmh, currentPowerKW)
        tickCount++
    }

    val currentSpeedKmh: Double?
        get() = signals.value(SignalRole.SPEED) ?: if (rides.active != null) rides.currentSpeedKmh else null

    val remainingKWh: Double?
        get() {
            signals.value(SignalRole.RESIDUAL_ENERGY)?.let { if (it > 0) return it }
            val soc = signals.value(SignalRole.SOC) ?: return null
            return Prefs.double("planner.capacity", 21.5).value * soc / 100
        }

    val currentPowerKW: Double?
        get() {
            signals.value(SignalRole.POWER)?.let { return it }
            val v = signals.value(SignalRole.PACK_VOLTAGE) ?: return null
            val a = signals.value(SignalRole.PACK_CURRENT) ?: return null
            return v * a / 1000
        }

    /** Streams the IDs the dashboard needs in small filter groups, revisiting the hero groups often. */
    suspend fun startDashboardStream() {
        stopDemo()
        val groups = CanFilter.groups(signals.mappedIds + ChargeController.streamIds + listOf(0x109, 0x102, 0x101, 0x02C))
        if (groups.isEmpty()) return
        val chargingNow = charging.state.session.charging
        streamedForCharging = chargingNow
        val heroRoles = if (chargingNow) setOf(SignalRole.SOC, SignalRole.POWER, SignalRole.PACK_VOLTAGE, SignalRole.PACK_CURRENT)
        else setOf(SignalRole.SOC, SignalRole.POWER, SignalRole.PACK_VOLTAGE, SignalRole.PACK_CURRENT, SignalRole.SPEED)
        val heroIds = signals.signals.filter { it.role in heroRoles }.mapNotNull { it.numericId }.toMutableSet()
        heroIds += if (chargingNow) listOf(0x610, 0x615, 0x10A) else listOf(0x109, 0x102, 0x101)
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
        if (chargingNow != streamedForCharging || now - lastMonitoringSeen > 5) {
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

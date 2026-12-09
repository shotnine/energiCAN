package io.github.shotnine.energican.model

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import io.github.shotnine.energican.ble.CanFrame
import io.github.shotnine.energican.ble.Elm327
import io.github.shotnine.energican.ble.TxFrame
import io.github.shotnine.energican.ble.hex
import io.github.shotnine.energican.ble.nowSec
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.roundToInt

/**
 * Charge telemetry and the charge commands (AC/DC current, stop, SOC limit). Frame layouts
 * from the cool-eva project. 0x120 is the dash → VCU request channel; 0x121 the command / answer.
 */
class ChargeController(private val context: Context, private val elm: Elm327) {
    enum class Session(val label: String) {
        UNKNOWN("Unknown"), NONE("Not charging"), AC("AC charging"), DC("DC fast charging");
        val charging get() = this == AC || this == DC
    }

    data class State(
        val session: Session = Session.UNKNOWN,
        val acCommittedA: Double? = null,
        val acSelectedA: Int? = null,
        val acCeilingA: Int? = null,
        val acSupplyA: Int? = null,
        val dcTargetA: Int? = null,
        val dcSelectedA: Int? = null,
        val dcCeilingA: Int? = null,
        val dcStationA: Int? = null,
        val socLimitPct: Int? = null,
        val inletPresent: Boolean? = null,
        val inletLocked: Boolean? = null,
        /** 0x305 b1 ÷ 10: measured wall current while AC charging. */
        val mainsA: Double? = null,
    )

    data class BalancePlan(
        val enabled: Boolean = false, val triggerPct: Int = 80, val acAmps: Int = 4, val dcAmps: Int = 20, val keepScreenOn: Boolean = true,
        /** App-side balance goal: notify (and optionally stop) once the spread stays ≤ goalMv for 2 min above triggerPct. */
        val goalEnabled: Boolean = false, val goalMv: Int = 20, val stopAtGoal: Boolean = false,
    ) {
        companion object { val goalRange = 5..50 }
    }

    var state by mutableStateOf(State()); private set
    var busy by mutableStateOf(false); private set
    var status by mutableStateOf<String?>(null); private set
    val enabledPref = Prefs.bool("chargeControlsEnabled", false)
    var enabled: Boolean get() = enabledPref.value; set(v) { enabledPref.value = v }

    var demoMode by mutableStateOf(false)
    var demoTransmit: ((List<TxFrame>) -> List<CanFrame>)? = null

    val controlsAvailable get() = enabled || demoMode

    private var live = State()
    private var sessionByte: Int? = null
    private var sessionTime = 0.0

    var restartStream: (suspend () -> Unit)? = null
    var isStreaming: (() -> Boolean)? = null

    fun ingest(f: CanFrame) {
        val d = f.data
        if (f.extended || d.size != 8) return
        when {
            f.id == 0x610 && d[4] == 0xF1 -> {
                sessionByte = d[7]; sessionTime = f.time
                live = live.copy(inletPresent = d[0] and 0x08 != 0, inletLocked = d[0] and 0x10 != 0)
            }
            f.id == 0x305 -> live = live.copy(mainsA = d[1] / 10.0)
            f.id == 0x10A -> live = live.copy(acCommittedA = (d[7] / 7.0 * 10).roundToInt() / 10.0)
            f.id == 0x615 && d[1] == 1 && d.subList(4, 8).all { it == 0 } -> live = live.copy(dcTargetA = d[2])
            f.id == 0x620 && d[3] != 0 && d.subList(4, 8).all { it == 0 } -> live = live.copy(dcStationA = d[0], acSupplyA = d[1])
            f.id == 0x625 && d[1] == 1 && d[3] == 0xFF -> if (live.dcCeilingA == null) live = live.copy(dcCeilingA = d[2])
            f.id == 0x121 && d[1] == 0xFF -> decodeCommand(d)
        }
    }

    private fun decodeCommand(d: List<Int>) {
        if ((d[0] == 0x18 || d[0] == 0x1A) && d[3] == 1 && d.subList(5, 8).all { it == 0 } && d[2] >= 1 && d[2] <= d[4]) {
            live = if (d[0] == 0x1A) live.copy(acSelectedA = d[2], acCeilingA = d[4]) else live.copy(dcSelectedA = d[2], dcCeilingA = d[4])
        } else if (d[0] == 0x2C && d.subList(3, 8).all { it == 0 } && d[2] <= 100) {
            live = live.copy(socLimitPct = d[2])
        }
    }

    /** While a snapshot's bus scan has the dongle (~25 s), 0x610 isn't streamed; keep the last session
     *  instead of timing it out, which flipped the app to Ride and back mid-scan. */
    /** The session the tabs last followed, so returning from a subscreen doesn't override a manual pick. */
    var lastFollowed: Session? = null
    var holdSession = false
        set(v) { field = v; if (!v) sessionTime = nowSec() }

    fun publish() {
        val b = sessionByte
        val session = if (b == null) Session.UNKNOWN else {
            // 0x610 comes every second or so while charging, ~15 s otherwise.
            val fresh = holdSession || nowSec() - sessionTime < 20
            if (!fresh) Session.NONE else when (b) { 0x02 -> Session.AC; 0x23 -> Session.DC; else -> Session.NONE }
        }
        val s = live.copy(session = session)
        if (s.session.charging && !state.session.charging) resetAssistForNewSession()
        if (s != state) state = s
    }

    // Balance assist

    var plan by mutableStateOf(loadPlan()); private set
    fun updatePlan(p: BalancePlan) {
        plan = p
        Prefs.sp.edit().putString("balancePlan", JSONObject().put("enabled", p.enabled).put("triggerPct", p.triggerPct)
            .put("acAmps", p.acAmps).put("dcAmps", p.dcAmps).put("keepScreenOn", p.keepScreenOn)
            .put("goalEnabled", p.goalEnabled).put("goalMv", p.goalMv).put("stopAtGoal", p.stopAtGoal).toString()).apply()
    }
    private fun loadPlan(): BalancePlan {
        val o = runCatching { JSONObject(Prefs.sp.getString("balancePlan", null) ?: return BalancePlan()) }.getOrNull() ?: return BalancePlan()
        return BalancePlan(o.optBoolean("enabled"), o.optInt("triggerPct", 80), o.optInt("acAmps", 4), o.optInt("dcAmps", 20), o.optBoolean("keepScreenOn", true),
            o.optBoolean("goalEnabled"), o.optInt("goalMv", 20), o.optBoolean("stopAtGoal"))
    }

    var assistStatus by mutableStateOf<String?>(null); private set
    private var assistDone = false
    private var assistAttempts = 0
    private var assistLastAttempt = 0.0
    private var assistRunning = false

    // Balance goal

    var goalStatus by mutableStateOf<String?>(null); private set
    private var goalSince: Double? = null
    private var goalDone = false
    private var goalRunning = false

    suspend fun evaluateGoal(soc: Double?, spreadMv: Double?) {
        if (!plan.goalEnabled || goalDone || goalRunning || !state.session.charging) return
        val goal = plan.goalMv.coerceIn(BalancePlan.goalRange).toDouble()
        if (soc == null || spreadMv == null) { goalStatus = "Waiting for cell readings."; return }
        if (soc < plan.triggerPct) {
            goalStatus = "Watching from %d %% (now %.0f %%, spread %.0f mV).".format(plan.triggerPct, soc, spreadMv)
            goalSince = null; return
        }
        val now = nowSec()
        if (spreadMv > goal) { goalSince = null; goalStatus = "Spread %.0f mV, goal %.0f mV.".format(spreadMv, goal); return }
        if (goalSince == null) goalSince = now
        val held = now - goalSince!!
        if (held < 120) { goalStatus = "Spread %.0f mV: at goal, confirming (%.0f s).".format(spreadMv, 120 - held); return }
        goalDone = true
        goalRunning = true
        var text = "Cells balanced to %.0f mV at %.0f %%.".format(spreadMv, soc)
        if (plan.stopAtGoal && controlsAvailable) { stopCharging(); text += " Charging stopped." }
        goalRunning = false
        goalStatus = text
        Notifier.alert(2001, "energiCAN charging", text)
    }

    // ETA

    /** Time to the charge target at the smoothed charge power; with balance assist on, the part
     *  above its trigger % is timed at the slow current. Same rules as the iPhone app. */
    /** minutes / kW use the session average (since the session started or since connecting) when [usesAverage],
     *  otherwise the current rate; the rider picks which (pref "charge.etaBasis"). alt* = the other basis. */
    data class ChargeEta(val minutes: Int, val targetPct: Int, val kW: Double, val usesAverage: Boolean = false,
                         val altMinutes: Int? = null, val altKW: Double? = null) {
        val finishMillis get() = System.currentTimeMillis() + minutes * 60_000L
        val altFinishMillis get() = altMinutes?.let { System.currentTimeMillis() + it * 60_000L }
    }

    var eta by mutableStateOf<ChargeEta?>(null); private set
    private var etaKW: Double? = null

    /** The last estimate made on a real bike, kept across disconnects and relaunches
     *  (pref "charge.lastEta", JSON), so the finish time is still there after the app is closed. */
    data class SavedEta(val finishMillis: Long, val targetPct: Int, val socPct: Double, val kW: Double, val savedAtMillis: Long, val dc: Boolean, val average: Boolean = false,
                        /** The same estimate on the other basis, and the bike's own estimate, when there were. */
                        val altFinishMillis: Long? = null, val altKW: Double? = null,
                        val bikeFinishMillis: Long? = null, val bikeTarget: Int? = null) {
        fun toJson() = JSONObject().put("finish", finishMillis / 1000.0).put("target", targetPct).put("soc", socPct)
            .put("kW", kW).put("savedAt", savedAtMillis / 1000.0).put("dc", dc).put("average", average)
            .apply {
                altFinishMillis?.let { put("altFinish", it / 1000.0) }; altKW?.let { put("altKW", it) }
                bikeFinishMillis?.let { put("bikeFinish", it / 1000.0) }; bikeTarget?.let { put("bikeTarget", it) }
            }.toString()

        companion object {
            fun fromJson(s: String): SavedEta? = runCatching {
                val o = JSONObject(s)
                SavedEta((o.getDouble("finish") * 1000).toLong(), o.getInt("target"), o.getDouble("soc"),
                    o.getDouble("kW"), (o.getDouble("savedAt") * 1000).toLong(), o.getBoolean("dc"), o.optBoolean("average", false),
                    if (o.has("altFinish")) (o.getDouble("altFinish") * 1000).toLong() else null,
                    if (o.has("altKW")) o.getDouble("altKW") else null,
                    if (o.has("bikeFinish")) (o.getDouble("bikeFinish") * 1000).toLong() else null,
                    if (o.has("bikeTarget")) o.getInt("bikeTarget") else null)
            }.getOrNull()
        }
    }

    private val lastEtaPref = Prefs.string("charge.lastEta", "")
    /** "current" (smoothed over ~15 s) or "average" (since the session started). */
    val etaBasisPref = Prefs.string("charge.etaBasis", "current")
    var lastEta by mutableStateOf(SavedEta.fromJson(lastEtaPref.value)); private set

    /** The bike's estimate this tick (minutes, target), set by AppModel before updateEta so it's saved too. */
    var bikeNow: Pair<Int, Int>? = null

    private fun saveEta(e: ChargeEta, soc: Double, dc: Boolean) {
        fun minute(ms: Long) = Math.round(ms / 60_000.0) * 60_000L
        val finish = minute(e.finishMillis)
        val alt = e.altFinishMillis?.let(::minute)
        val bike = bikeNow?.let { minute(System.currentTimeMillis() + it.first * 60_000L) }
        val old = lastEta
        // Write when a shown finish minute, target or SOC moves, not on every tick.
        if (old != null && old.finishMillis == finish && old.targetPct == e.targetPct && old.socPct.toInt() == soc.toInt() && old.dc == dc &&
            old.average == e.usesAverage && old.altFinishMillis == alt && old.bikeFinishMillis == bike) return
        val saved = SavedEta(finish, e.targetPct, soc, e.kW, System.currentTimeMillis(), dc, e.usesAverage, alt, e.altKW, bike, bikeNow?.second)
        lastEta = saved
        lastEtaPref.value = saved.toJson()
    }

    fun clearLastEta() { lastEta = null; lastEtaPref.value = "" }

    // The bike's own estimate, uncapped. The dash's "Estimated time left" isn't on the bus, and on AC
    // it's capped at 9 h 59 min. It is energy ÷ input power: (target − SOC) × ~163 Wh per % ÷ power,
    // with the wall's power (mains V × measured A) on AC and the pack's (V × A) on DC; the target is
    // 100 % on AC, 80 % on DC. Checked against 3 dash readings with snapshots (5.2/8.4/13.7 A:
    // 320/198/122 min vs 320/200/123) and one DC reading. Runs long above ~85 % SOC. Same as iOS.
    val bikeEtaWhPref = Prefs.double("charge.bikeEtaWhPerPct", 163.0)

    data class BikeEtaInputs(val powerKW: Double, val whPerPct: Double, val target: Int, val dc: Boolean)

    fun bikeEtaInputs(signals: SignalStore): BikeEtaInputs? {
        val wh = bikeEtaWhPref.value
        return when (state.session) {
            Session.AC -> {
                val a = (state.mainsA ?: state.acCommittedA)?.takeIf { it >= 0.5 } ?: return null
                val v = signals.value(SignalRole.MAINS_VOLTAGE)?.takeIf { it > 90 } ?: 230.0
                BikeEtaInputs(v * a / 1000, wh, 100, false)
            }
            Session.DC -> {
                val v = signals.value(SignalRole.PACK_VOLTAGE)?.takeIf { it > 100 } ?: return null
                val a = signals.value(SignalRole.PACK_CURRENT)?.let { kotlin.math.abs(it) }?.takeIf { it >= 1 }
                    ?: state.dcTargetA?.toDouble()?.takeIf { it >= 1 } ?: return null
                BikeEtaInputs(v * a / 1000, wh, 80, true)
            }
            else -> null
        }
    }

    /** Minutes to the dash's target as the bike would estimate them, without its 9 h 59 min cap. */
    fun bikeEta(signals: SignalStore): Pair<Int, Int>? {
        val soc = signals.value(SignalRole.SOC) ?: return null
        val i = bikeEtaInputs(signals) ?: return null
        if (Math.round(soc) >= i.target) return null
        val hours = (i.target - Math.round(soc)) * i.whPerPct / 1000 / i.powerKW
        return (hours * 60).roundToInt() to i.target
    }

    /** Refits Wh per % from what the dash shows now; false without a reading or a sane value. */
    fun matchDash(minutes: Int, signals: SignalStore): Boolean {
        val soc = signals.value(SignalRole.SOC) ?: return false
        val i = bikeEtaInputs(signals) ?: return false
        if (Math.round(soc) >= i.target || minutes <= 0 || (!i.dc && minutes >= 599)) return false
        val wh = minutes / 60.0 * i.powerKW * 1000 / (i.target - Math.round(soc))
        if (wh <= 50 || wh >= 400) return false
        bikeEtaWhPref.value = Math.round(wh).toDouble()
        return true
    }
    private var etaLast = 0.0
    private var etaStepCount = 0
    private var avgEnergyKWh = 0.0
    private var avgSeconds = 0.0
    /** When the session average started counting (epoch ms). */
    var avgSinceMillis by mutableStateOf<Long?>(null); private set

    private fun resetAverage() { avgEnergyKWh = 0.0; avgSeconds = 0.0; if (avgSinceMillis != null) avgSinceMillis = null }

    fun updateEta(soc: Double?, powerKW: Double?, packVolts: Double?, mainsVolts: Double?, capacityKWh: Double) {
        val session = state.session
        if (!session.charging) { if (eta != null) eta = null; etaKW = null; resetAverage(); return }
        val now = nowSec()
        if (now - etaLast < 1) return
        val dt = if (etaLast == 0.0) 0.0 else now - etaLast
        etaLast = now
        powerKW?.let { kotlin.math.abs(it) }?.takeIf { it.isFinite() }?.let { p ->
            if (dt > 0 && dt < 10) {
                avgEnergyKWh += p * dt / 3600; avgSeconds += dt
                if (avgSinceMillis == null) avgSinceMillis = System.currentTimeMillis()
            }
            // About 15 s of smoothing; after 3 samples in a row more than 15 % away (a current change), jump to it.
            val k = etaKW
            etaStepCount = if (k != null && k > 0.05 && kotlin.math.abs(p - k) / k > 0.15) etaStepCount + 1 else 0
            if (etaStepCount >= 3) { etaKW = p; etaStepCount = 0 }
            else etaKW = etaKW?.let { it + (dt / (15 + dt)) * (p - it) } ?: p
        }
        val target = state.socLimitPct?.takeIf { it >= 50 } ?: 100
        val kw = etaKW
        if (soc == null || kw == null || kw < 0.05) { if (eta != null) eta = null; return }
        fun hoursAt(kw: Double): Double = when {
            soc >= target -> 0.0
            plan.enabled && !assistDone && soc < plan.triggerPct && plan.triggerPct < target -> {
                val dc = session == Session.DC
                var slow = if (dc) plan.dcAmps else minOf(plan.acAmps, acCeiling)
                if (dc) dcCeiling?.let { slow = minOf(slow, it) }
                val input = ChargePlanner.Input(
                    mode = if (dc) ChargePlanner.Mode.DC else ChargePlanner.Mode.AC, socPct = soc, capacityKWh = capacityKWh,
                    mainsVolts = mainsVolts?.takeIf { it > 90 } ?: 230.0, packVolts = packVolts?.takeIf { it > 100 } ?: 330.0,
                    slowAmps = slow, maxAmps = slow, availableHours = 0.0)
                val slowKW = ChargePlanner.packKW(slow, input)
                val fast = ChargePlanner.energyKWh(soc, plan.triggerPct.toDouble(), capacityKWh) / kw
                val rest = ChargePlanner.energyKWh(plan.triggerPct.toDouble(), target.toDouble(), capacityKWh)
                fast + if (slowKW > 0) rest / slowKW else Double.POSITIVE_INFINITY
            }
            else -> ChargePlanner.energyKWh(soc, target.toDouble(), capacityKWh) / kw
        }
        val hours = hoursAt(kw)
        if (!hours.isFinite()) { if (eta != null) eta = null; return }
        // The session average needs two minutes of data before it means anything.
        val avgKW = if (avgSeconds >= 120) avgEnergyKWh / (avgSeconds / 3600) else null
        val avgHours = avgKW?.takeIf { it >= 0.05 }?.let { hoursAt(it) }?.takeIf { it.isFinite() }
        fun mins(h: Double) = (h * 60).roundToInt()
        fun tenth(k: Double) = (k * 10).roundToInt() / 10.0
        val next = if (etaBasisPref.value == "average" && avgHours != null && avgKW != null)
            ChargeEta(mins(avgHours), target, tenth(avgKW), usesAverage = true, altMinutes = mins(hours), altKW = tenth(kw))
        else
            ChargeEta(mins(hours), target, tenth(kw), altMinutes = avgHours?.let(::mins), altKW = avgKW?.let(::tenth))
        if (next != eta) eta = next
        if (!demoMode) saveEta(next, soc, session == Session.DC)
    }

    private fun resetAssistForNewSession() {
        eta = null; etaKW = null; etaLast = 0.0; etaStepCount = 0; resetAverage()
        goalDone = false; goalSince = null; goalStatus = null
        assistDone = false; assistAttempts = 0; assistLastAttempt = 0.0
        assistStatus = if (plan.enabled) "Waiting for ${plan.triggerPct} %." else null
    }

    val wantsScreenOn get() = plan.enabled && plan.keepScreenOn && controlsAvailable && state.session.charging

    suspend fun evaluateAssist(soc: Double?) {
        if (!plan.enabled || !controlsAvailable || assistDone || assistRunning || busy || soc == null || !state.session.charging) return
        if (soc < plan.triggerPct) {
            assistStatus = "Waiting for %d %% (now %.0f %%).".format(plan.triggerPct, soc); return
        }
        val dc = state.session == Session.DC
        var target = if (dc) plan.dcAmps else plan.acAmps
        if (!dc) target = minOf(target, acCeiling)
        if (dc) dcCeiling?.let { target = minOf(target, it) }
        val current = if (dc) state.dcSelectedA ?: state.dcTargetA else state.acSelectedA ?: state.acCommittedA?.roundToInt()
        if (current != null && current in 1..target) {
            assistDone = true; assistStatus = "At ${plan.triggerPct} %: already at $current A."; return
        }
        val now = nowSec()
        if (assistAttempts >= 3 || now - assistLastAttempt <= 30) return
        assistRunning = true; assistAttempts++; assistLastAttempt = now
        val ok = setCurrent(dc, target, automatic = true)
        assistRunning = false
        if (ok) {
            assistDone = true
            assistStatus = "At ${plan.triggerPct} %: lowered ${if (dc) "DC" else "AC"} to $target A."
        } else {
            assistStatus = if (assistAttempts < 3) "No acknowledgement for $target A yet; will retry."
            else "Couldn't confirm $target A after 3 tries. Check the dash."
            if (assistAttempts >= 3) assistDone = true
        }
    }

    val acCeiling get() = state.acCeilingA ?: AC_FALLBACK_CEILING
    val acCeilingIsFallback get() = state.acCeilingA == null
    val dcCeiling get() = state.dcCeilingA

    // Commands

    suspend fun setCurrent(dc: Boolean, amps: Int, automatic: Boolean = false): Boolean {
        val op = if (dc) 0x18 else 0x1A
        val ceiling: Int
        if (dc) {
            if (state.session != Session.DC) { fail("Start a DC charge first."); return false }
            ceiling = dcCeiling ?: run { fail("The bike hasn't broadcast its DC limit yet. Go live and wait a few seconds."); return false }
        } else {
            if (state.session != Session.AC) { fail("Start an AC charge first."); return false }
            ceiling = acCeiling
        }
        if (amps !in 1..ceiling || ceiling > 255) { fail("$amps A is outside 1–$ceiling A."); return false }
        val frames = listOf(
            TxFrame(0x120, listOf(op or 0x80, 0xFF, amps, 0, 0, 0, 0, 0)),
            TxFrame(0x121, listOf(op, 0xFF, amps, 1, ceiling, 0, 0, 0)),
        )
        var acked = false
        val title = (if (automatic) "Balance assist: set " else "Set ") + "${if (dc) "DC" else "AC"} current to $amps A"
        run(title, frames) { replies ->
            acked = replies.any { it.id == 0x121 && it.data.size == 8 && it.data[0] == op && it.data[2] == amps }
            if (acked) "The bike acknowledged $amps A." else "Sent $amps A, but no acknowledgement came back. Check the bike's dash."
        }
        return acked
    }

    suspend fun stopCharging() {
        if (!state.session.charging) return fail("No charge session to stop.")
        val frames = listOf(
            TxFrame(0x120, listOf(0x96, 0xFF, 0x01, 0, 0, 0, 0, 0)),
            TxFrame(0x121, listOf(0x16, 0xFF, 0x01, 0, 0, 0, 0, 0)),
        )
        run("Stop charging", frames) { "Stop sent. The charge should wind down within about 10 seconds; watch the cable lock below." }
    }

    suspend fun readSocLimit() {
        val frames = listOf(TxFrame(0x120, listOf(0x2C, 0xFF, 0, 0, 0, 0, 0, 0)))
        run("Read charge limit", frames, audit = false) { replies ->
            replies.firstOrNull { it.id == 0x121 && it.data.size == 8 && it.data[0] == 0x2C }
                ?.let { "The bike's charge limit is ${it.data[2]} %." } ?: "No reply to the read request."
        }
    }

    suspend fun setSocLimit(pct: Int, stationary: Boolean) {
        if (!stationary && !state.session.charging) return fail("Only change the charge limit while the bike is parked.")
        if (pct !in 50..100) return fail("Pick a limit from 50 to 100 %.")
        val frames = listOf(TxFrame(0x120, listOf(0xAC, 0xFF, pct, 0, 0, 0, 0, 0)))
        run("Set charge limit to $pct %", frames) { replies ->
            val r = replies.firstOrNull { it.id == 0x121 && it.data.size == 8 && it.data[0] == 0x2C }
            when {
                r == null -> "Sent $pct %, but no reply came back. Use Read to check."
                r.data[2] == pct -> "The bike confirmed a $pct % charge limit."
                else -> "The bike replied with ${r.data[2]} %, not $pct %."
            }
        }
    }

    private fun fail(m: String) { status = m }

    private suspend fun run(title: String, frames: List<TxFrame>, audit: Boolean = true, evaluate: (List<CanFrame>) -> String) {
        if (!controlsAvailable) return fail("Turn on charging controls in Settings first.")
        if (busy) return
        busy = true
        status = "$title…"
        val demo = demoTransmit
        val wasStreaming = (isStreaming?.invoke() ?: elm.isMonitoring) && demo == null
        val result = try {
            val replies = if (demo != null) { delay(300); demo(frames) } else elm.transmit(frames, 0x121)
            replies.forEach { ingest(it) }
            publish()
            evaluate(replies)
        } catch (e: CancellationException) {
            busy = false; throw e
        } catch (e: Exception) {
            "$title failed: ${e.message}"
        }
        status = result
        if (audit && demo == null) appendAudit(title, frames, result)
        if (wasStreaming) restartStream?.invoke()
        busy = false
    }

    /** Sends frames without the charging-controls gate (ride modes, clock have their own). Null if busy. */
    suspend fun sendCommand(title: String, frames: List<TxFrame>): List<CanFrame>? {
        if (busy) return null
        busy = true
        try {
            val demo = demoTransmit
            val wasStreaming = (isStreaming?.invoke() ?: elm.isMonitoring) && demo == null
            var replies: List<CanFrame> = emptyList()
            var failure: Exception? = null
            try {
                replies = if (demo != null) { delay(300); demo(frames) } else elm.transmit(frames, 0x121)
            } catch (e: CancellationException) { throw e } catch (e: Exception) { failure = e }
            if (demo == null) appendAudit(title, frames, failure?.let { "failed: ${it.message}" } ?: "sent, ${replies.size} replies")
            if (wasStreaming) restartStream?.invoke()
            failure?.let { throw it }
            return replies
        } finally {
            busy = false
        }
    }

    val auditFile get() = File(context.filesDir, "charge-writes.log")

    private fun appendAudit(title: String, frames: List<TxFrame>, result: String) {
        val stamp = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ssXXX", Locale.US).format(Date())
        val tx = frames.joinToString(" | ") { "%03X ".format(it.id) + it.data.hex() }
        runCatching { auditFile.appendText("$stamp\t$title\t$tx\t$result\n") }
    }

    companion object {
        val streamIds = listOf(0x10A, 0x121, 0x305, 0x610, 0x615, 0x620, 0x625)
        const val AC_FALLBACK_CEILING = 15
    }
}

package io.github.shotnine.energican.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import io.github.shotnine.energican.model.AppModel
import io.github.shotnine.energican.model.ChargeController
import io.github.shotnine.energican.model.ChargePlanner
import io.github.shotnine.energican.model.Prefs
import io.github.shotnine.energican.model.SignalRole
import kotlinx.coroutines.launch
import java.text.DateFormat
import java.util.Date
import kotlin.math.abs
import kotlin.math.roundToInt

private fun plannerInput(model: AppModel): ChargePlanner.Input? {
    val c = model.charging
    val s = model.signals
    val soc = s.value(SignalRole.SOC) ?: return null
    val mode = when (c.state.session) {
        ChargeController.Session.DC -> ChargePlanner.Mode.DC
        ChargeController.Session.AC -> ChargePlanner.Mode.AC
        else -> if (Prefs.string("planner.mode", "ac").value == "dc") ChargePlanner.Mode.DC else ChargePlanner.Mode.AC
    }
    return ChargePlanner.Input(
        mode = mode, socPct = soc, slowAtPct = c.plan.triggerPct.toDouble(),
        slowDown = Prefs.bool("planner.slowDown", true).value,
        finalPct = Prefs.int("planner.final", 100).value.toDouble(),
        capacityKWh = ChargePlanner.chargeKWh,
        mainsVolts = s.value(SignalRole.MAINS_VOLTAGE)?.takeIf { it > 80 } ?: Prefs.double("planner.mains", 230.0).value,
        packVolts = s.value(SignalRole.PACK_VOLTAGE) ?: 330.0,
        slowAmps = if (mode == ChargePlanner.Mode.AC) c.plan.acAmps else c.plan.dcAmps,
        maxAmps = if (mode == ChargePlanner.Mode.AC) c.acCeiling else c.dcCeiling ?: 75,
        balanceHours = if (Prefs.bool("planner.balance", true).value) 1.0 else 0.0,
        availableHours = Prefs.double("planner.hours", 12.0).value,
    )
}

private fun clock(hoursFromNow: Double): String =
    if (!hoursFromNow.isFinite()) "—" else DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(System.currentTimeMillis() + (hoursFromNow * 3_600_000).toLong()))

fun plannerSummary(model: AppModel): String {
    val input = plannerInput(model) ?: return "Finish a charge by a set time."
    val r = ChargePlanner.plan(input)
    val goal = "${input.finalPct.toInt()} % by ${clock(input.availableHours)}"
    return when {
        !r.feasible -> "$goal: not possible, earliest ${clock(r.earliestHours)}"
        r.fastAmps != null -> "$goal: start at ${r.fastAmps} A"
        input.slowDown -> "$goal: slow stage only"
        else -> "$goal: already there"
    }
}

@Composable
fun ChargePlannerScreen(model: AppModel, onBack: () -> Unit) {
    model.tickCount
    val charging = model.charging
    val plan = charging.plan
    var hours by Prefs.double("planner.hours", 12.0)
    var finalPct by Prefs.int("planner.final", 100)
    var balance by Prefs.bool("planner.balance", true)
    var slowDown by Prefs.bool("planner.slowDown", true)
    var capacity by Prefs.double("planner.capacity", 21.5)
    var chargeKWh by Prefs.double(ChargePlanner.CHARGE_ENERGY_KEY, ChargePlanner.DEFAULT_CHARGE_KWH)
    var mains by Prefs.double("planner.mains", 230.0)
    var modeRaw by Prefs.string("planner.mode", "ac")
    var confirm by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val input = plannerInput(model)
    val result = input?.let { ChargePlanner.plan(it) }
    val isAc = (input?.mode ?: ChargePlanner.Mode.AC) == ChargePlanner.Mode.AC

    Column(Modifier.fillMaxSize()) {
        Bar("Charge planner", onBack)
        Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            Group("Goal") {
                StepperRow("Charge to", "$finalPct %", { finalPct = maxOf(50, finalPct - 5) }, { finalPct = minOf(100, finalPct + 5) })
                StepperRow("Finish in", "${ChargePlanner.formatHours(hours)} · ${clock(hours)}", { hours = maxOf(0.5, hours - 0.5) }, { hours = minOf(24.0, hours + 0.5) })
                SwitchRow("Add 1 h for cell balancing", balance) { balance = it }
            }
            Group("Stages", if (slowDown) "The planner picks the lowest stage-1 current that still finishes on time. These settings are shared with Balance assist."
                else "One stage at the lowest current that still finishes on time. Applying the plan turns Balance assist off.") {
                SwitchRow("Slow down near the top", slowDown) { slowDown = it }
                if (slowDown) StepperRow("Slow down at", "${plan.triggerPct} %", { charging.updatePlan(plan.copy(triggerPct = maxOf(50, plan.triggerPct - 5))) },
                    { charging.updatePlan(plan.copy(triggerPct = minOf(95, plan.triggerPct + 5))) })
                if (slowDown && isAc) StepperRow("Slow AC current", "${plan.acAmps} A", { charging.updatePlan(plan.copy(acAmps = maxOf(1, plan.acAmps - 1))) },
                    { charging.updatePlan(plan.copy(acAmps = minOf(charging.acCeiling, plan.acAmps + 1))) })
                else if (slowDown) StepperRow("Slow DC current", "${plan.dcAmps} A", { charging.updatePlan(plan.copy(dcAmps = maxOf(5, plan.dcAmps - 5))) },
                    { charging.updatePlan(plan.copy(dcAmps = minOf(maxOf(5, charging.dcCeiling ?: 75), plan.dcAmps + 5))) })
            }
            Group("Battery and supply", "Battery capacity is used for range. Charge energy is what a full 0–100 % charge puts into the pack, about 19.9 kWh measured on real charges; it sets the charge time here and on the Charge screen. AC current is measured at the wall (about 90 % reaches the pack); DC current is measured at the pack. Real charging slows a little near 100 %, so leave some margin.") {
                if (charging.state.session.charging) ValueRow("Charger", charging.state.session.label)
                else Segmented(listOf("ac" to "AC", "dc" to "DC"), modeRaw, Modifier.padding(16.dp)) { modeRaw = it }
                StepperRow("Battery capacity", "%.1f kWh".format(capacity), { capacity = maxOf(5.0, capacity - 0.5) }, { capacity = minOf(40.0, capacity + 0.5) })
                val e = model.signals.value(SignalRole.RESIDUAL_ENERGY); val soc = model.signals.value(SignalRole.SOC)
                val est = if (e != null && soc != null && soc >= 10) e / (soc / 100) else null
                if (est != null && abs(est - capacity) >= 0.1) ActionRow("Use the bike's estimate (%.1f kWh)".format(est)) { capacity = (est * 2).roundToInt() / 2.0 }
                StepperRow("Charge energy (0–100 %)", "%.1f kWh".format(chargeKWh),
                    { chargeKWh = maxOf(5.0, ((chargeKWh - 0.1) * 10).roundToInt() / 10.0) },
                    { chargeKWh = minOf(40.0, ((chargeKWh + 0.1) * 10).roundToInt() / 10.0) })
                if (isAc) {
                    val v = model.signals.value(SignalRole.MAINS_VOLTAGE)
                    if (v != null && v > 80) ValueRow("Mains voltage", "%.0f V (measured)".format(v))
                    else StepperRow("Mains voltage", "%.0f V".format(mains), { mains = maxOf(100.0, mains - 10) }, { mains = minOf(250.0, mains + 10) })
                }
            }
            if (input != null && result != null) {
                Group("Plan") {
                    result.fastAmps?.let { fast ->
                        StageRow("%.0f %% → %.0f %%".format(input.socPct, if (slowDown) input.slowAtPct else finalPct.toDouble()), "%d A · %.1f kW".format(fast, result.fastKW), result.fastHours, result.fastHours)
                    }
                    if (slowDown) StageRow("%.0f %% → %d %%".format(maxOf(input.socPct, input.slowAtPct), finalPct), "%d A · %.1f kW".format(input.slowAmps, result.slowKW),
                        result.slowHours, result.fastHours + result.slowHours)
                    if (result.balanceHours > 0) StageRow("Balancing", "extra time at the top", result.balanceHours, result.totalHours)
                    ValueRow("Total", "${ChargePlanner.formatHours(result.totalHours)} · done ${clock(result.totalHours)}")
                    if (result.feasible) Footnote("✓ Finishes in time", Palette.drive, modifier = Modifier.padding(16.dp))
                    else Footnote("⚠ Can't finish in ${ChargePlanner.formatHours(hours)}. The earliest finish at full current is ${clock(result.earliestHours)} (${ChargePlanner.formatHours(result.earliestHours)}).",
                        Palette.high, modifier = Modifier.padding(16.dp))
                }
                val linkUp = model.transport.isReady || charging.demoMode
                val matches = (input.mode == ChargePlanner.Mode.AC && charging.state.session == ChargeController.Session.AC) ||
                    (input.mode == ChargePlanner.Mode.DC && charging.state.session == ChargeController.Session.DC)
                val canApply = linkUp && charging.controlsAvailable && matches
                Group(footer = when {
                    !charging.controlsAvailable -> "Turn on charging controls in Settings to apply a plan."
                    !canApply -> "Plug in and go live to apply the plan. You can still use it as a calculator."
                    slowDown -> "Sets the stage-1 current now, turns on Balance assist for the slow stage, and sets the bike's charge limit."
                    else -> "Sets the charge current now and the bike's charge limit."
                }) {
                    Button({ confirm = true }, Modifier.fillMaxWidth().padding(12.dp), enabled = canApply && !charging.busy) { Text("Apply plan to the bike") }
                    charging.status?.let { Footnote(it, modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) }
                }
                if (confirm) {
                    val lines = buildList {
                        result.fastAmps?.let { add("Set the ${input.mode.name} current to $it A now.") }
                        if (slowDown) add("At ${input.slowAtPct.toInt()} %, lower it to ${input.slowAmps} A (Balance assist).")
                        else if (charging.plan.enabled) add("Turn Balance assist off.")
                        add("Set the charge limit to $finalPct %.")
                    }
                    Confirm("Apply this charge plan?", lines.joinToString("\n"), "Send to bike", onDismiss = { confirm = false }) {
                        scope.launch {
                            val dc = input.mode == ChargePlanner.Mode.DC
                            result.fastAmps?.let { if (!charging.setCurrent(dc, it) && !charging.demoMode) return@launch }
                            charging.updatePlan(charging.plan.copy(enabled = slowDown))
                            if (charging.state.socLimitPct != finalPct) charging.setSocLimit(finalPct, true)
                        }
                    }
                }
            } else {
                Group { Footnote("Go live with the dongle, or start the demo, to plan from the bike's current charge.", modifier = Modifier.padding(16.dp)) }
            }
        }
    }
}

@Composable
private fun StageRow(title: String, detail: String, hours: Double, endsIn: Double) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) { Text(title); Footnote(detail) }
        Column(horizontalAlignment = Alignment.End) {
            Text(ChargePlanner.formatHours(hours), fontWeight = FontWeight.Bold)
            Footnote("until ${clock(endsIn)}")
        }
    }
}

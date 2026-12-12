package io.github.shotnine.energican.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import io.github.shotnine.energican.model.AppModel
import io.github.shotnine.energican.model.Prefs
import io.github.shotnine.energican.model.SignalRole
import io.github.shotnine.energican.model.SignalStore
import io.github.shotnine.energican.ble.nowSec
import org.json.JSONArray
import org.json.JSONObject
import java.text.DateFormat
import java.util.Date
import kotlin.math.roundToInt

/** One side-by-side reading: what the battery (BMS) sent and what the bike's dash showed. */
data class SocCheck(val timeMs: Long, val bms: Int, val dash: Int) {
    val gap get() = dash - bms
}

object SocCheckLog {
    private const val KEY = "soc.checks"

    fun load(): List<SocCheck> = runCatching {
        val a = JSONArray(Prefs.sp.getString(KEY, "[]"))
        (0 until a.length()).map { a.getJSONObject(it).let { o -> SocCheck(o.getLong("t"), o.getInt("bms"), o.getInt("dash")) } }
    }.getOrDefault(emptyList())

    fun save(list: List<SocCheck>) {
        val a = JSONArray()
        list.forEach { a.put(JSONObject().put("t", it.timeMs).put("bms", it.bms).put("dash", it.dash)) }
        Prefs.sp.edit().putString(KEY, a.toString()).apply()
    }
}

private fun signed(v: Int) = if (v > 0) "+$v %" else "$v %"

/** Settings → Battery %: compare the app's state of charge with the dash and set the offset. */
@Composable
fun BatteryCheckScreen(model: AppModel, onBack: () -> Unit) {
    model.tickCount // refresh with new data
    var offset by Prefs.int(SignalStore.SOC_OFFSET_KEY, 0)
    var checks by remember { mutableStateOf(SocCheckLog.load()) }
    val raw = model.signals.rawValue(SignalRole.SOC)?.roundToInt()
    val stale = model.signals.definition(SignalRole.SOC)?.let { model.signals.readings[it.id] }?.let { nowSec() - it.time > 20 } ?: true
    var dash by remember { mutableIntStateOf(raw?.let { SignalStore.adjustedSoc(it.toDouble()).toInt() } ?: 50) }
    fun store(l: List<SocCheck>) { checks = l; SocCheckLog.save(l) }

    Column(Modifier.fillMaxSize()) {
        Bar("Compare readings", onBack)
        Column(Modifier.verticalScroll(rememberScrollState())) {
            Group("Now", "The battery sends whole percents in frame 0x200. The app adds the correction below to every state of charge it shows and uses: battery bar, alerts, charge estimates and ride stats. ABRP gets it only if Send corrected battery % is on in ABRP settings.") {
                ValueRow("From the battery (BMS)", raw?.let { "$it %" } ?: "–")
                ValueRow("App shows", raw?.let { "${SignalStore.adjustedSoc(it.toDouble()).toInt()} %" } ?: "–")
                if (raw == null) Footnote("No state of charge yet. Connect the dongle and go live (or start a demo), then come back.",
                    color = Color(0xFFFFA94D), modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp))
                else if (stale) Footnote("The reading is more than 20 s old.", color = Color(0xFFFFA94D),
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp))
            }
            Group("Compare with the dash", "With the bike on, set the number to what the dash shows. Wait for the dash and the app to settle (a few seconds after riding or plugging in). Save readings at a few charge levels, e.g. 90, 50 and 20 %, to see if the gap stays the same.") {
                StepperRow("Dash shows", "$dash %", { dash = maxOf(0, dash - 1) }, { dash = minOf(100, dash + 1) })
                if (raw != null) ValueRow("Gap (dash − battery)", signed(dash - raw))
                ActionRow("Save this reading", enabled = raw != null) {
                    if (raw != null) store(listOf(SocCheck(System.currentTimeMillis(), raw, dash)) + checks)
                }
                if (raw != null && dash - raw != offset) ActionRow("Set correction to ${signed(dash - raw)}") { offset = dash - raw }
            }
            Group(footer = "Negative lowers the app's percentage. 0 shows exactly what the battery sends.") {
                StepperRow("Correction", signed(offset), { offset = maxOf(-10, offset - 1) }, { offset = minOf(10, offset + 1) })
            }
            if (checks.isNotEmpty()) {
                Group("Saved readings") {
                    val fmt = DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT)
                    checks.forEach { c ->
                        Row(Modifier.fillMaxWidth().padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f)) {
                                Text("Battery ${c.bms} % · Dash ${c.dash} %")
                                Footnote(fmt.format(Date(c.timeMs)))
                            }
                            Text(signed(c.gap), fontWeight = FontWeight.Bold, color = if (c.gap == 0) Palette.dim else Color(0xFFFFA94D))
                            IconButton({ store(checks - c) }) { Icon(Icons.Default.Delete, "Delete reading", tint = Palette.dim) }
                        }
                    }
                    val gaps = checks.map { it.gap }
                    val avg = (gaps.sum().toDouble() / gaps.size).roundToInt()
                    ValueRow("Gap", if (gaps.min() == gaps.max()) signed(avg) else "${signed(gaps.min())} to ${signed(gaps.max())}, avg ${signed(avg)}")
                    if (avg != offset) ActionRow("Use average gap as correction (${signed(avg)})") { offset = avg }
                    val socs = checks.map { it.bms }
                    if (checks.size >= 3 && socs.max() - socs.min() >= 30 && gaps.max() - gaps.min() >= 2)
                        Footnote("The gap changes with charge level, so the dash is probably rescaling rather than subtracting a fixed amount. A single correction will match it only around one level.",
                            color = Color(0xFFFFA94D), modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp))
                    ActionRow("Clear readings", color = Color(0xFFFF6B6B)) { store(emptyList()) }
                }
            }
        }
    }
}

package io.github.shotnine.energican.ui

import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.TextButton
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import io.github.shotnine.energican.model.BikeVin
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import io.github.shotnine.energican.model.AppModel
import io.github.shotnine.energican.model.BatteryPack
import io.github.shotnine.energican.model.ChargePlanner
import io.github.shotnine.energican.model.Prefs
import io.github.shotnine.energican.model.SignalRole
import kotlin.math.abs
import kotlin.math.roundToInt

/** Settings → Battery size: the pack's capacity, picked by bike or set by hand. */
@Composable
fun BatterySizeScreen(model: AppModel, onMatchDash: () -> Unit, onBack: () -> Unit) {
    model.tickCount // refresh with new data
    var capacity by Prefs.double(BatteryPack.KEY, BatteryPack.DEFAULT_KWH)
    var chargeKWh by Prefs.double(ChargePlanner.CHARGE_ENERGY_KEY, ChargePlanner.DEFAULT_CHARGE_KWH)
    var bikeEtaWh by model.charging.bikeEtaWhPref
    fun step(v: Double, by: Double) = (((v + by) * 10).roundToInt() / 10.0).coerceIn(5.0, 40.0)
    val energy = model.signals.value(SignalRole.RESIDUAL_ENERGY)?.takeIf { it > 0 }
    val soc = model.signals.rawValue(SignalRole.SOC)?.takeIf { it >= 10 }

    var bikeModel by Prefs.string("bike.model", "")
    var bikeYear by Prefs.int("bike.year", 0)
    // Not saved anywhere: only the model and year are kept, and the VIN is cleared once it's been understood.
    var vinText by remember { mutableStateOf("") }
    var found by remember { mutableStateOf<BikeVin?>(null) }
    var vinProblem by remember { mutableStateOf<String?>(null) }
    var confirmPack by remember { mutableStateOf<BatteryPack?>(null) }
    val focus = LocalFocusManager.current
    fun use(p: BatteryPack) { capacity = p.kWh; chargeKWh = p.chargeKWh; bikeEtaWh = p.bikeEtaWh }
    fun decode() {
        try {
            val v = BikeVin.parse(vinText)
            found = v; vinProblem = null; vinText = ""
            bikeModel = v.model ?: ""; bikeYear = v.year ?: 0
            focus.clearFocus()
        } catch (e: BikeVin.Problem) { found = null; vinProblem = e.message }
    }
    confirmPack?.let { p ->
        Confirm("Change the battery size?", "This also replaces the charging figures, including any you matched to the dash.", "Use %.1f kWh".format(p.kWh),
            onDismiss = { confirmPack = null }) { use(p); confirmPack = null }
    }

    Column(Modifier.fillMaxSize()) {
        Bar("Battery size", onBack)
        Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            Group("Find it from your VIN", "The VIN is on the frame and in your registration papers. It stays on this phone: the app keeps only the model and year.") {
                Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                    OutlinedTextField(vinText, { vinText = it }, Modifier.weight(1f), label = { Text("VIN (17 characters)") }, singleLine = true,
                        textStyle = TextStyle(fontFamily = Mono),
                        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Characters, autoCorrectEnabled = false, imeAction = ImeAction.Done),
                        keyboardActions = KeyboardActions(onDone = { decode() }))
                    TextButton({ decode() }, enabled = vinText.isNotBlank()) { Text("Check") }
                }
                val note = Modifier.padding(horizontal = 16.dp, vertical = 6.dp)
                vinProblem?.let { Footnote(it, color = Palette.high, modifier = note) }
                if (bikeModel.isNotEmpty()) ValueRow("Your bike", bikeModel + if (bikeYear > 0) " · $bikeYear" else "")
                found?.let { v ->
                    val pack = BatteryPack.all.firstOrNull { it.kWh == v.kWh }
                    when {
                        pack == null -> Footnote(if (v.model == null) "This is an Energica, but the app doesn't know the model. Pick the size below."
                            else "The app doesn't have a confirmed battery size for this model. Pick it below.", color = Palette.high, modifier = note)
                        abs(pack.kWh - capacity) < 0.05 -> Footnote("Battery size already matches this bike.", modifier = note)
                        else -> ActionRow("Use %.1f kWh".format(pack.kWh)) { confirmPack = pack }
                    }
                }
            }
            Group("Pick your bike", "Picking a bike sets the capacity and the charging figures below, replacing any you changed or matched to the dash. The charging figures were measured on the 21.5 kWh pack and are scaled for the others.") {
                BatteryPack.all.forEach { p ->
                    Row(Modifier.fillMaxWidth().clickable { use(p) }
                        .padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text(p.name, Modifier.weight(1f))
                        Text("%.1f kWh".format(p.kWh), color = Palette.dim)
                        Spacer(Modifier.width(8.dp))
                        if (abs(p.kWh - capacity) < 0.05) Icon(Icons.Default.Check, "Selected", Modifier.size(20.dp), tint = Palette.drive)
                        else Spacer(Modifier.size(20.dp))
                    }
                }
            }
            Group("Set by hand", "Capacity is sent to ABRP, and gives the energy left and range when the bike doesn't send its own energy figure. Charge energy sets the charge times. The bike's figure is usable energy, so it normally reads below the capacity on the spec sheet.") {
                StepperRow("Battery capacity", "%.1f kWh".format(capacity), { capacity = step(capacity, -0.1) }, { capacity = step(capacity, 0.1) })
                StepperRow("Charge energy (0–100 %)", "%.1f kWh".format(chargeKWh), { chargeKWh = step(chargeKWh, -0.1) }, { chargeKWh = step(chargeKWh, 0.1) })
                ValueRow("Bike's charge estimate", "%.0f Wh per %%".format(bikeEtaWh))
                if (energy != null && soc != null) ValueRow("Full pack from the bike's energy left", "%.1f kWh".format(energy / (soc / 100)))
            }
            Group(footer = "Battery size doesn't change the battery %: the bike sends that itself. If it differs from the dash, match it here.") {
                ValueRow("Match the battery % to the dash", "›") { onMatchDash() }
            }
        }
    }
}

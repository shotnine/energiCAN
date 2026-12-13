package io.github.shotnine.energican.ui

import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.TextButton
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import kotlinx.coroutines.launch
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import io.github.shotnine.energican.model.BikeVin
import io.github.shotnine.energican.model.BikeProfile
import androidx.compose.runtime.LaunchedEffect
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

/** Settings → Your bike: what the VIN says, and the pack's capacity, picked by bike or set by hand.
 *  [autoRead] reads the VIN from the bike as soon as the screen opens (first-connection setup). */
@Composable
fun BatterySizeScreen(model: AppModel, onMatchDash: (() -> Unit)?, autoRead: Boolean = false, backLabel: String? = null, onBack: () -> Unit) {
    model.tickCount // refresh with new data
    var capacity by Prefs.double(BatteryPack.KEY, BatteryPack.DEFAULT_KWH)
    var chargeKWh by Prefs.double(ChargePlanner.CHARGE_ENERGY_KEY, ChargePlanner.DEFAULT_CHARGE_KWH)
    var bikeEtaWh by model.charging.bikeEtaWhPref
    fun step(v: Double, by: Double) = (((v + by) * 10).roundToInt() / 10.0).coerceIn(5.0, 40.0)
    val energy = model.signals.value(SignalRole.RESIDUAL_ENERGY)?.takeIf { it > 0 }
    val soc = model.signals.rawValue(SignalRole.SOC)?.takeIf { it >= 10 }

    var bikeModel by Prefs.string(BikeProfile.MODEL, "")
    var bikeYear by Prefs.int(BikeProfile.YEAR, 0)
    var bikePack by Prefs.double(BikeProfile.PACK, 0.0)
    var keepVin by Prefs.bool(BikeProfile.KEEP_VIN, false)
    var savedVin by Prefs.string(BikeProfile.VIN, "")
    // The VIN is kept only if the rider turns on Keep the VIN; otherwise it's cleared once understood.
    var vinText by remember { mutableStateOf("") }
    var found by remember { mutableStateOf<BikeVin?>(null) }
    var vinProblem by remember { mutableStateOf<String?>(null) }
    var confirmPack by remember { mutableStateOf<BatteryPack?>(null) }
    val focus = LocalFocusManager.current
    val scope = rememberCoroutineScope()
    var reading by remember { mutableStateOf(false) }
    fun use(p: BatteryPack) { capacity = p.kWh; chargeKWh = p.chargeKWh; bikeEtaWh = p.bikeEtaWh }
    fun decode() {
        try {
            val v = BikeVin.parse(vinText)
            found = v; vinProblem = null; vinText = ""
            BikeProfile.remember(v)
            focus.clearFocus()
        } catch (e: BikeVin.Problem) { found = null; vinProblem = e.message }
    }
    fun readFromBike() = scope.launch {
        reading = true
        try { vinText = model.diagnostics.readVin(); decode() }
        catch (e: kotlinx.coroutines.CancellationException) { throw e }
        catch (e: Exception) { found = null; vinProblem = e.message }
        finally { reading = false }
    }
    LaunchedEffect(Unit) { if (autoRead) readFromBike() }
    confirmPack?.let { p ->
        Confirm("Change the battery size?", "This also replaces the charging figures, including any you matched to the dash.", "Use %.1f kWh".format(p.kWh),
            onDismiss = { confirmPack = null }) { use(p); confirmPack = null }
    }

    val vinGroup: @Composable () -> Unit = {
            Group("Find it from your VIN", "Read it from the bike over the dongle (key on), or type it: it's on the frame and in your registration papers. Reading pauses the live data for a few seconds. The app keeps the model, year and battery size; the VIN itself only if you turn on Keep the VIN, and then only on this phone.") {
                Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                    OutlinedTextField(vinText, { vinText = it }, Modifier.weight(1f), label = { Text("VIN (17 characters)") }, singleLine = true,
                        textStyle = TextStyle(fontFamily = Mono),
                        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Characters, autoCorrectEnabled = false, imeAction = ImeAction.Done),
                        keyboardActions = KeyboardActions(onDone = { decode() }))
                    TextButton({ decode() }, enabled = vinText.isNotBlank()) { Text("Check") }
                }
                ActionRow(if (reading) "Reading from the bike…" else "Read from the bike",
                    enabled = model.transport.isReady && !reading && !model.diagnostics.running) { readFromBike() }
                val note = Modifier.padding(horizontal = 16.dp, vertical = 6.dp)
                vinProblem?.let { Footnote(it, color = Palette.high, modifier = note) }
                SwitchRow("Keep the VIN in energiCAN", keepVin) { on ->
                    keepVin = on
                    savedVin = if (on) found?.vin ?: savedVin else ""
                }
                found?.let { v ->
                    val pack = BatteryPack.all.firstOrNull { it.kWh == v.kWh }
                    when {
                        pack == null -> Footnote(if (v.model == null) "This is an Energica, but the app doesn't know the model. Pick it under Model and year, or the battery under Battery pack."
                            else "The app doesn't have a confirmed battery size for this model. Pick it under Battery pack, or set it by hand.", color = Palette.high, modifier = note)
                        abs(pack.kWh - capacity) < 0.05 -> Footnote("Battery size already matches this bike.", modifier = note)
                        else -> ActionRow("Use %.1f kWh".format(pack.kWh)) { confirmPack = pack }
                    }
                }
            }
    }
    Column(Modifier.fillMaxSize()) {
        if (backLabel == null) Bar("Your bike", onBack)
        else Bar("Your bike") { TextButton(onBack) { Text(backLabel) } }
        Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            if (bikeModel.isNotEmpty() || bikeYear > 0 || savedVin.isNotEmpty()) {
                Group("Your bike", if (bikePack > 0 && abs(bikePack - capacity) >= 0.05)
                    "The battery size the app uses differs from this model's spec sheet. Pick your model or battery pack below if that's a mistake."
                    else "From the VIN: maker, model and year. Energica hasn't published what the other VIN characters mean, so options and equipment can't be read from it.") {
                    ValueRow("Maker", "Energica (Italy)")
                    ValueRow("Model", bikeModel.ifEmpty { "Not known" })
                    if (bikeYear > 0) ValueRow("Model year", "$bikeYear")
                    if (bikePack > 0) ValueRow("Battery on the spec sheet", "%.1f kWh".format(bikePack))
                    ValueRow("Battery size the app uses", "%.1f kWh".format(capacity))
                    if (savedVin.isNotEmpty()) {
                        ValueRow("VIN", savedVin)
                        ActionRow("Forget the VIN", color = Palette.hot) { savedVin = ""; keepVin = false }
                    }
                }
            }
            if (autoRead) vinGroup()
            Group("Model and year", "Picking a model offers its battery size. If yours isn't listed, set the size by hand below.") {
                BikeModelPickers(bikeModel, bikeYear, { m ->
                    bikeModel = if (m == "other") "" else m
                    val k = io.github.shotnine.energican.model.BikeModels.kWh(m)
                    bikePack = k ?: 0.0
                    if (k != null && abs(k - capacity) >= 0.05) confirmPack = BatteryPack(m, k)
                }) { bikeYear = it }
            }
            Group("Battery pack", "Picking a pack sets the capacity and the charging figures below, replacing any you changed or matched to the dash. The charging figures were measured on the 21.5 kWh pack and are scaled for the others.") {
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
            if (!autoRead) vinGroup()
            if (onMatchDash != null) Group(footer = "Battery size doesn't change the battery %: the bike sends that itself. If it differs from the dash, match it here.") {
                ValueRow("Match the battery % to the dash", "›") { onMatchDash() }
            }
        }
    }
}

/** A row that opens a menu of choices. */
@Composable
fun MenuRow(title: String, value: String, options: List<Pair<String, String>>, onPick: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    androidx.compose.foundation.layout.Box {
        ValueRow(title, "$value  ›") { open = true }
        androidx.compose.material3.DropdownMenu(open, { open = false }) {
            options.forEach { (key, label) -> androidx.compose.material3.DropdownMenuItem({ Text(label) }, { onPick(key); open = false }) }
        }
    }
}

/** Model and year menus, shared by first launch and Settings → Your bike. "other" = not listed. */
@Composable
fun BikeModelPickers(model: String, year: Int, onModel: (String) -> Unit, onYear: (Int) -> Unit) {
    val models = listOf("" to "Choose") + io.github.shotnine.energican.model.BikeModels.all.map { it.first to it.first } + ("other" to "Not listed")
    MenuRow("Model", models.firstOrNull { it.first == model }?.second ?: model, models, onModel)
    val years = listOf("0" to "Not sure") + io.github.shotnine.energican.model.BikeModels.years.map { "$it" to "$it" }
    MenuRow("Model year", if (year > 0) "$year" else "Not sure", years) { onYear(it.toInt()) }
}

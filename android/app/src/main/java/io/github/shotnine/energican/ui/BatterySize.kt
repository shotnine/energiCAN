package io.github.shotnine.energican.ui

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

    Column(Modifier.fillMaxSize()) {
        Bar("Battery size", onBack)
        Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            Group("Your bike", "Picking a bike sets the capacity and the charging figures below, replacing any you changed or matched to the dash. The charging figures were measured on the 21.5 kWh pack and are scaled for the others.") {
                BatteryPack.all.forEach { p ->
                    Row(Modifier.fillMaxWidth().clickable { capacity = p.kWh; chargeKWh = p.chargeKWh; bikeEtaWh = p.bikeEtaWh }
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
            Group(footer = "Battery size doesn't change the battery %: the bike sends that itself. If it differs from the dash, set an offset here.") {
                ValueRow("Match the battery % to the dash", "›") { onMatchDash() }
            }
        }
    }
}

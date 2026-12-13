package io.github.shotnine.energican.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import io.github.shotnine.energican.MainActivity
import io.github.shotnine.energican.model.AppModel
import io.github.shotnine.energican.model.Prefs
import io.github.shotnine.energican.model.Ride
import io.github.shotnine.energican.model.SignalRole
import io.github.shotnine.energican.model.Units
import java.text.DateFormat
import java.util.Date

private fun hms(sec: Double): String {
    val s = sec.toLong().coerceAtLeast(0)
    return "%d:%02d:%02d".format(s / 3600, (s % 3600) / 60, s % 60)
}

@Composable
fun RidesScreen(model: AppModel, nav: Nav, activity: MainActivity, onBack: (() -> Unit)? = null) {
    val rides = model.rides
    val useMiles by Prefs.bool("useMiles", false)
    nav.top?.let { top ->
        rides.history.firstOrNull { it.id == top }?.let { RideDetail(it, useMiles, { nav.pop() }) { rides.delete(it); nav.pop() }; return }
    }
    Column(Modifier.fillMaxSize()) {
        Bar("Rides", onBack) { ConnectionButton(model) }
        Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            Group(footer = "Distance and speed come from GPS. Energy and battery use need power (or voltage and current) and charge level mapped as signals, with the dashboard live. GPS keeps recording with another app on screen, while the \"Connected to the bike\" notification shows.") {
                val ride = rides.active
                if (ride != null) {
                    model.tickCount
                    Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Text(Units.speed(rides.liveSpeedKmh, useMiles), fontSize = 44.sp, fontWeight = FontWeight.Bold)
                        Row { Metric("Distance", Units.distance(ride.distanceKm, useMiles)); Metric("Time", hms(ride.durationSec)) }
                        Row { Metric("Energy", ride.energyKWh?.let { "%.2f kWh".format(it) } ?: "–"); Metric("Efficiency", ride.whPerKm?.let { Units.efficiency(it, useMiles) } ?: "–") }
                        Row { Metric("Charge used", ride.socUsed?.let { "%.1f %%".format(it) } ?: "–"); Metric("Top speed", Units.speed(ride.maxSpeedKmh, useMiles)) }
                        OutlinedButton({ rides.stop(model.signals.value(SignalRole.SOC)) }, Modifier.fillMaxWidth(),
                            colors = ButtonDefaults.outlinedButtonColors(contentColor = Palette.hot)) { Text("Finish ride") }
                    }
                } else {
                    Button({
                        if (!activity.hasLocation()) activity.askLocation()
                        rides.start(model.signals.value(SignalRole.SOC))
                    }, Modifier.fillMaxWidth().padding(12.dp)) { Text("Start ride") }
                    if (!activity.hasLocation()) Footnote("Distance needs location access; Android will ask when you start.", modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp))
                }
            }
            if (rides.history.isNotEmpty()) {
                Group("History") {
                    rides.history.forEach { r ->
                        Column(Modifier.fillMaxWidth().padding(0.dp)) {
                            ValueRow(DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(r.start)),
                                listOfNotNull(Units.distance(r.distanceKm, useMiles), r.whPerKm?.let { Units.efficiency(it, useMiles) }).joinToString(" · ")) { nav.push(r.id) }
                        }
                    }
                }
                Group("Totals") {
                    ValueRow("Rides", "${rides.history.size}")
                    ValueRow("Distance", Units.distance(rides.history.sumOf { it.distanceKm }, useMiles))
                    val kwh = rides.history.mapNotNull { it.energyKWh }.sum()
                    if (kwh > 0) ValueRow("Energy", "%.1f kWh".format(kwh))
                }
            }
        }
    }
}

@Composable
private fun androidx.compose.foundation.layout.RowScope.Metric(title: String, value: String) {
    Column(Modifier.weight(1f)) {
        Footnote(title)
        Text(value, fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
    }
}

@Composable
private fun RideDetail(r: Ride, useMiles: Boolean, onBack: () -> Unit, onDelete: () -> Unit) {
    var confirm by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxSize()) {
        Bar("Ride", onBack)
        Column(Modifier.verticalScroll(rememberScrollState())) {
            Group {
                ValueRow("Started", DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(r.start)))
                ValueRow("Duration", hms(r.durationSec))
                ValueRow("Distance", Units.distance(r.distanceKm, useMiles))
                ValueRow("Average moving speed", r.plausibleAvgMovingSpeedKmh?.let { Units.speed(it, useMiles) } ?: "–")
                ValueRow("Top speed", Units.speed(r.maxSpeedKmh, useMiles))
                r.energyKWh?.let { ValueRow("Net energy", "%.2f kWh".format(it)) }
                r.regenKWh?.let { ValueRow("Regenerated", "%.2f kWh".format(it)) }
                r.whPerKm?.let { ValueRow("Efficiency", Units.efficiency(it, useMiles)) }
                if (r.socStart != null && r.socEnd != null) ValueRow("Charge", "%.0f %% → %.0f %%".format(r.socStart, r.socEnd))
            }
            Group { ActionRow("Delete ride", Palette.hot) { confirm = true } }
        }
    }
    if (confirm) Confirm("Delete this ride?", "It's removed from the history.", "Delete", true, { confirm = false }, onDelete)
}

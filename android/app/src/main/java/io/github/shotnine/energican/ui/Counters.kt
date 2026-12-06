package io.github.shotnine.energican.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.Route
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import io.github.shotnine.energican.model.AppModel
import io.github.shotnine.energican.model.OdoCounter
import io.github.shotnine.energican.model.Prefs
import io.github.shotnine.energican.model.SignalRole

/** Named distance counters from the odometer. Tap to edit, hold to reset. */
@Composable
fun CountersPage(model: AppModel) {
    model.tickCount
    val store = model.counters
    val useMiles by Prefs.bool("useMiles", false)
    val odo = model.signals.value(SignalRole.ODOMETER) ?: store.lastOdoKm
    var editing by remember { mutableStateOf<OdoCounter?>(null) }
    var adding by remember { mutableStateOf(false) }
    var resetting by remember { mutableStateOf<OdoCounter?>(null) }
    fun dist(km: Double, d: Int) = "%.${d}f %s".format(if (useMiles) km / 1.609344 else km, if (useMiles) "mi" else "km")
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (store.counters.isEmpty()) {
            Column(Modifier.fillMaxWidth().padding(vertical = 24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Icon(Icons.Default.Route, null, tint = Palette.drive, modifier = Modifier.size(40.dp))
                Text("Trip counters", fontSize = 22.sp, fontWeight = FontWeight.Bold)
                Footnote("Keep as many named counters as you like: Trip A and B, chain, tyres, service. They count from the bike's odometer, so they keep up even when the app isn't open, and can remind you every so many km.",
                    align = TextAlign.Center)
            }
        }
        store.counters.forEach { c ->
            Row(Modifier.fillMaxWidth().background(Palette.card, RoundedCornerShape(16.dp)).clickable { editing = c }
                .onHold { resetting = c }.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(c.name, fontWeight = FontWeight.SemiBold)
                    c.toNextReminder(odo)?.let { next ->
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Default.Notifications, null, tint = Palette.dim, modifier = Modifier.size(12.dp))
                            Spacer(Modifier.width(4.dp))
                            Footnote("Reminder in ${dist(next, 0)}", color = if (next < c.remindEveryKm * 0.05) Palette.high else Palette.dim)
                        }
                    }
                }
                Text(c.distance(odo)?.let { dist(it, if (it < 1000) 1 else 0) } ?: "–", fontSize = 30.sp, fontWeight = FontWeight.Black, maxLines = 1)
            }
        }
        OutlinedButton({ adding = true }, Modifier.fillMaxWidth()) {
            Icon(Icons.Default.Add, null); Spacer(Modifier.width(6.dp)); Text("Add counter")
        }
        if (store.counters.isNotEmpty()) Footnote("Tap to edit · hold to reset", align = TextAlign.Center, modifier = Modifier.fillMaxWidth())
    }
    if (adding) CounterEditor(model, null) { adding = false }
    editing?.let { c -> CounterEditor(model, c) { editing = null } }
    resetting?.let { c ->
        Confirm("Reset ${c.name}?", "Sets it back to 0.", "Reset to 0", true, { resetting = null }) { store.reset(c.id) }
    }
}

@Composable
private fun CounterEditor(model: AppModel, counter: OdoCounter?, onClose: () -> Unit) {
    val store = model.counters
    val useMiles by Prefs.bool("useMiles", false)
    val unit = if (useMiles) "mi" else "km"
    fun toKm(t: String) = t.replace(',', '.').toDoubleOrNull()?.let { if (useMiles) it * 1.609344 else it }
    fun fromKm(km: Double) = "%.1f".format(if (useMiles) km / 1.609344 else km).replace(',', '.')
    val odo = model.signals.value(SignalRole.ODOMETER) ?: store.lastOdoKm
    var name by remember { mutableStateOf(counter?.name ?: "") }
    var distance by remember { mutableStateOf(counter?.let { fromKm(it.distance(odo) ?: 0.0) } ?: "0") }
    var remind by remember { mutableStateOf((counter?.remindEveryKm ?: 0.0) > 0) }
    var every by remember {
        mutableStateOf(counter?.remindEveryKm?.takeIf { it > 0 }?.let { "%.0f".format(if (useMiles) it / 1.609344 else it) } ?: if (useMiles) "600" else "1000")
    }
    var confirmDelete by remember { mutableStateOf(false) }
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(if (counter == null) "New counter" else "Edit counter") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(name, { name = it }, label = { Text("Name") }, singleLine = true)
                if (counter == null) {
                    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        OdoCounter.suggestions.forEach { sug -> OutlinedButton({ name = sug }) { Text(sug, fontSize = 12.sp) } }
                    }
                }
                OutlinedTextField(distance, { distance = it }, label = { Text(if (counter == null) "Already done ($unit)" else "Distance ($unit)") },
                    singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                SwitchRow("Remind me", remind) { remind = it }
                if (remind) OutlinedTextField(every, { every = it }, label = { Text("Every ($unit)") }, singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                Footnote("Reminders: a notification and a note on the ride screen each time the counter passes a multiple of this distance.")
                if (counter != null) TextButton({ confirmDelete = true }) { Text("Delete counter", color = Palette.hot) }
            }
        },
        confirmButton = {
            TextButton({
                val km = maxOf(0.0, toKm(distance) ?: 0.0)
                val interval = if (remind) maxOf(0.0, toKm(every) ?: 0.0) else 0.0
                if (counter == null) store.add(name.trim(), km, interval) else store.update(counter.id, name.trim(), km, interval)
                onClose()
            }, enabled = name.isNotBlank()) { Text("Save") }
        },
        dismissButton = { TextButton(onClose) { Text("Cancel") } },
    )
    if (confirmDelete && counter != null) Confirm("Delete ${counter.name}?", "This can't be undone.", "Delete", true, { confirmDelete = false }) {
        store.delete(counter.id); onClose()
    }
}

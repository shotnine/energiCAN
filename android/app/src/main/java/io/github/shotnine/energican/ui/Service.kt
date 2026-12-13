package io.github.shotnine.energican.ui

import android.content.Intent
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import io.github.shotnine.energican.model.AppModel
import io.github.shotnine.energican.model.BikeProfile
import io.github.shotnine.energican.model.Prefs
import io.github.shotnine.energican.model.ServiceEntry
import io.github.shotnine.energican.model.ServiceLog
import io.github.shotnine.energican.model.SignalRole
import java.io.File

/** Settings → Service history: what was done to the bike, and when. Shareable as text or a spreadsheet. */
@Composable
fun ServiceHistoryScreen(model: AppModel, onBack: () -> Unit) {
    val log = model.service
    val miles by Prefs.bool("useMiles", false)
    val bikeModel by Prefs.string(BikeProfile.MODEL, "")
    val bikeYear by Prefs.int(BikeProfile.YEAR, 0)
    val savedVin by Prefs.string(BikeProfile.VIN, "")
    var shareVin by Prefs.bool("service.shareVIN", false)
    var editing by remember { mutableStateOf<ServiceEntry?>(null) }
    var menu by remember { mutableStateOf(false) }
    val context = LocalContext.current

    editing?.let { e ->
        ServiceEditor(model, e, isNew = log.entries.none { it.id == e.id }, miles = miles) { editing = null }
        return
    }
    Column(Modifier.fillMaxSize()) {
        Bar("Service history", onBack) {
            if (log.entries.isNotEmpty()) Box {
                IconButton({ menu = true }) { Icon(Icons.Default.Share, "Share") }
                DropdownMenu(menu, { menu = false }) {
                    DropdownMenuItem({ Text("Share as text") }, {
                        menu = false
                        val text = ServiceLog.text(log.entries, ServiceLog.Bike(bikeModel, bikeYear, if (shareVin) savedVin else ""), miles)
                        context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain")
                            .putExtra(Intent.EXTRA_TEXT, text), "Service history"))
                    })
                    DropdownMenuItem({ Text("Share as spreadsheet (CSV)") }, {
                        menu = false
                        val f = File(context.cacheDir, "energiCAN service history ${ServiceLog.day(System.currentTimeMillis())}.csv")
                        f.writeText(ServiceLog.csv(log.entries, miles))
                        shareFile(context, f, "text/csv")
                    })
                }
            }
            IconButton({ editing = ServiceEntry(km = model.signals.value(SignalRole.ODOMETER)) }) { Icon(Icons.Default.Add, "Add") }
        }
        Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            if (log.entries.isEmpty()) {
                Group(footer = "Service history stays on this phone. You can share it as text or as a spreadsheet, for example when you sell the bike.") {
                    Footnote("Nothing recorded yet. Tap + to add a service, repair or software update.", modifier = Modifier.padding(16.dp))
                }
            } else {
                Group {
                    log.entries.forEach { e ->
                        Column(Modifier.fillMaxWidth().clickable { editing = e }.padding(horizontal = 16.dp, vertical = 10.dp)) {
                            Row {
                                Text(e.kind, Modifier.weight(1f), fontWeight = FontWeight.SemiBold)
                                Text(ServiceLog.day(e.date), color = Palette.dim)
                            }
                            val detail = listOf(ServiceLog.distance(e.km, miles), e.by).filter { it.isNotEmpty() }.joinToString(" · ")
                            if (detail.isNotEmpty()) Footnote(detail)
                            if (e.notes.isNotEmpty()) Footnote(e.notes.lines().take(2).joinToString(" "))
                        }
                    }
                }
                if (savedVin.isNotEmpty()) Group { SwitchRow("Include the VIN when sharing", shareVin) { shareVin = it } }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ServiceEditor(model: AppModel, start: ServiceEntry, isNew: Boolean, miles: Boolean, close: () -> Unit) {
    var e by remember { mutableStateOf(start) }
    var odoText by remember { mutableStateOf(start.km?.let { "%.0f".format(if (miles) it / 1.609344 else it) } ?: "") }
    var kindMenu by remember { mutableStateOf(false) }
    var pickDate by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf(false) }
    val unit = if (miles) "mi" else "km"
    if (pickDate) {
        val state = rememberDatePickerState(initialSelectedDateMillis = e.date)
        DatePickerDialog({ pickDate = false }, confirmButton = {
            TextButton({ state.selectedDateMillis?.let { e = e.copy(date = it) }; pickDate = false }) { Text("OK") }
        }, dismissButton = { TextButton({ pickDate = false }) { Text("Cancel") } }) { DatePicker(state) }
    }
    if (confirmDelete) Confirm("Delete this service?", "It's removed from the history on this phone.", "Delete", destructive = true,
        onDismiss = { confirmDelete = false }) { model.service.delete(e.id); close() }
    Column(Modifier.fillMaxSize()) {
        Bar(if (isNew) "Add service" else "Service", close) {
            TextButton({
                val v = odoText.replace(',', '.').toDoubleOrNull()
                model.service.save(e.copy(km = v?.let { if (miles) it * 1.609344 else it }))
                close()
            }) { Text("Save") }
        }
        Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            Group {
                Box {
                    ValueRow("Service", e.kind + "  ›") { kindMenu = true }
                    DropdownMenu(kindMenu, { kindMenu = false }) {
                        ServiceLog.KINDS.forEach { k -> DropdownMenuItem({ Text(k) }, { e = e.copy(kind = k); kindMenu = false }) }
                    }
                }
                ValueRow("Date", ServiceLog.day(e.date) + "  ›") { pickDate = true }
                OutlinedTextField(odoText, { odoText = it }, Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp),
                    label = { Text("Odometer ($unit)") }, singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                model.signals.value(SignalRole.ODOMETER)?.let { odo ->
                    ActionRow("Use the bike's odometer") { odoText = "%.0f".format(if (miles) odo / 1.609344 else odo) }
                }
                OutlinedTextField(e.by, { e = e.copy(by = it) }, Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp),
                    label = { Text("Done by (dealer or yourself)") }, singleLine = true)
            }
            Group("Notes") {
                OutlinedTextField(e.notes, { e = e.copy(notes = it) }, Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp),
                    label = { Text("Parts, costs, anything worth keeping") }, minLines = 3)
            }
            if (!isNew) Group { ActionRow("Delete", color = Palette.hot) { confirmDelete = true } }
        }
    }
}

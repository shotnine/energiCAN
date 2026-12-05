package io.github.shotnine.energican.ui

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.Verified
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import io.github.shotnine.energican.MainActivity
import io.github.shotnine.energican.model.AppModel
import io.github.shotnine.energican.model.DemoBus
import io.github.shotnine.energican.model.Prefs
import io.github.shotnine.energican.model.SignalDef
import io.github.shotnine.energican.model.SignalRole
import kotlinx.coroutines.launch
import java.io.File

private class Ack(val key: String, val title: String, val message: String, val confirm: () -> Unit)

@Composable
fun SettingsScreen(model: AppModel, nav: Nav, activity: MainActivity) {
    when (nav.top) {
        "signals" -> { SignalsList(model, nav); return }
        "logs" -> { LogsScreen(model) { nav.pop() }; return }
        "notice" -> { Column { Bar("Safety notice", { nav.pop() }); RiskNotice() }; return }
        else -> if (nav.top?.startsWith("edit:") == true) {
            val id = nav.top!!.removePrefix("edit:")
            SignalEditor(model, model.signals.signals.firstOrNull { it.id == id } ?: SignalDef()) { nav.pop() }
            return
        }
    }
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var useMiles by Prefs.bool("useMiles", false)
    var useF by Prefs.bool("useFahrenheit", false)
    var autoGoLive by Prefs.bool("autoGoLive", true)
    var riskEvery by Prefs.bool("riskNoticeEveryLaunch", false)
    var clockLocal by Prefs.bool("clock.sendLocal", false)
    var clockAdjust by Prefs.int("clock.offsetMin", 10)
    var regenGreen by Prefs.bool("ride.regenGreen", true)
    var lockReminder by Prefs.bool("ride.lockReminder", false)
    var showStand by Prefs.bool("ride.showStand", true)
    var showPark by Prefs.bool("ride.showParkAssist", true)
    var showAge by Prefs.bool("ride.showAge", true)
    var showGo by Prefs.bool("ride.showGo", true)
    var showBlinkers by Prefs.bool("ride.showBlinkers", true)
    var tripPage by Prefs.bool("ride.tripPage", true)
    var tiltPage by Prefs.bool("ride.tiltPage", true)
    var throttleCorner by Prefs.string("ride.throttleCorner", "topTrailing")
    var drawWarm by Prefs.bool("ride.drawWarm", true)
    var conservative by Prefs.bool("range.conservative", false)
    var basis by Prefs.string("range.basis", "recent")
    var fixedKmh by Prefs.double("range.speedKmh", 110.0)
    var reserve by Prefs.double("range.reserve", 10.0)
    var modesOn by model.modes.enabledPref
    var whileMoving by model.modes.allowWhileMovingPref
    var chargeOn by model.charging.enabledPref
    var pendingAck by remember { mutableStateOf<Ack?>(null) }
    var confirmClock by remember { mutableStateOf(false) }
    var clockStatus by remember { mutableStateOf<String?>(null) }
    var cornerMenu by remember { mutableStateOf(false) }

    fun guarded(on: Boolean, ack: Ack, set: (Boolean) -> Unit) {
        if (on && !Prefs.sp.getBoolean(ack.key, false)) pendingAck = ack else set(on)
    }

    Column(Modifier.fillMaxSize()) {
        Bar("Settings")
        Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = 32.dp)) {
            Group("Connection", "Starts the live dashboard as soon as the dongle connects.") {
                SwitchRow("Go live automatically", autoGoLive) { autoGoLive = it }
            }
            Group("Units") {
                Column(Modifier.padding(16.dp)) {
                    Segmented(listOf(false to "Kilometres", true to "Miles"), useMiles) { useMiles = it }
                    Segmented(listOf(false to "°C", true to "°F"), useF, Modifier.padding(top = 10.dp)) { useF = it }
                }
            }
            Group("Ride modes (experimental)", if (whileMoving)
                "⚠️ Changes while moving are on. A new ride mode or regen level changes how the bike accelerates and slows the moment it lands, and the app takes a second or two to send it. Only change modes when upright, steady and with the throttle settled, never mid-corner or while braking. You're responsible for using this safely."
            else "Tap the mode and regen buttons on the Ride screen to change them. Only works while the bike is stopped unless you allow it while moving. The app checks the bike actually switched. Changes are logged with the charge commands.") {
                SwitchRow("Ride mode and regen controls", modesOn) {
                    guarded(it, Ack("ack.modeControls", "Turn on ride mode and regen controls?",
                        "The app will be able to change your bike's ride mode and regen level, which changes how it accelerates and slows down. This uses community-researched commands, not an official feature. Use at your own risk.") { modesOn = true }) { v -> modesOn = v }
                }
                if (modesOn) SwitchRow("Allow changes while moving", whileMoving) { whileMoving = it }
            }
            Group("Ride screen", "Disc lock reminder: each time the key is turned on, the speed is replaced by a reminder until you tap it or start moving. Indicator age shows when the bike last reported, e.g. (1 s). Red means hard acceleration (50 kW or more, or 150 Wh/km or more).") {
                SwitchRow("Trip page (swipe left)", tripPage) { tripPage = it }
                SwitchRow("Tilt page (swipe left)", tiltPage) { tiltPage = it }
                val corners = listOf("off" to "Off", "topLeading" to "Top left", "topTrailing" to "Top right", "bottomLeading" to "Bottom left", "bottomTrailing" to "Bottom right")
                Box {
                    ValueRow("Throttle % on speed", corners.first { it.first == throttleCorner }.second) { cornerMenu = true }
                    DropdownMenu(cornerMenu, { cornerMenu = false }) {
                        corners.forEach { (k, l) -> DropdownMenuItem(text = { Text(l) }, onClick = { throttleCorner = k; cornerMenu = false }) }
                    }
                }
                SwitchRow("Disc lock reminder", lockReminder) { lockReminder = it }
                SwitchRow("Turn signal and hazard arrows", showBlinkers) { showBlinkers = it }
                SwitchRow("Kickstand warning", showStand) { showStand = it }
                SwitchRow("Go indicator", showGo) { showGo = it }
                SwitchRow("Reverse / creep indicator", showPark) { showPark = it }
                SwitchRow("Show how old indicators are", showAge, enabled = showStand || showPark || showGo) { showAge = it }
                SwitchRow("Regen in green", regenGreen) { regenGreen = it }
                SwitchRow("Power and consumption in orange/red", drawWarm) { drawWarm = it }
            }
            Group("Range", if (conservative)
                "Range from the energy left, minus the reserve, at the chosen speed. Consumption comes from a speed model with 10 % padding, or your last 10 minutes of riding if that was worse. \"Recent riding speed\" uses your average moving speed over the last 10 minutes."
            else "Shows the range the bike's dash calculates.") {
                Column(Modifier.padding(16.dp)) {
                    Segmented(listOf(false to "Bike's estimate", true to "Conservative"), conservative) { conservative = it }
                    if (conservative) Segmented(listOf("recent" to "Recent speed", "fixed" to "Fixed speed"), basis, Modifier.padding(top = 10.dp)) { basis = it }
                }
                if (conservative) {
                    val label = if (basis == "fixed") "Speed" else "Until known"
                    val step = if (useMiles) 8.04672 else 10.0
                    StepperRow(label, if (useMiles) "%.0f mph".format(fixedKmh / 1.609344) else "%.0f km/h".format(fixedKmh),
                        { fixedKmh = maxOf(40.0, fixedKmh - step) }, { fixedKmh = minOf(180.0, fixedKmh + step) })
                    StepperRow("Keep in reserve", "%.0f %%".format(reserve), { reserve = maxOf(0.0, reserve - 5) }, { reserve = minOf(30.0, reserve + 5) })
                }
            }
            Group("Data") {
                ValueRow("Signal map", "${model.signals.signals.size}  ›") { nav.push("signals") }
                ValueRow("Recorded logs", "›") { nav.push("logs") }
            }
            Group("Charging", "Lets the Charge view send commands to the bike: set the AC/DC charge current, set the charge limit, and stop a charge. These use the dash's own command frames as captured by the cool-eva project on a 2021 Eva Ribelle; they aren't official Energica tools and may behave differently on other models or firmware. Every send asks for confirmation and is logged.") {
                SwitchRow("Charging controls", chargeOn) {
                    guarded(it, Ack("ack.chargeControls", "Turn on charging controls?",
                        "The app will be able to change the charge current, set the charge limit and stop charging. This uses community-researched commands, not an official feature. Use at your own risk.") { chargeOn = true }) { v -> chargeOn = v }
                }
                if (model.charging.auditFile.exists()) ActionRow("Share charge command log") { shareFile(ctx, model.charging.auditFile) }
            }
            Group("Demo mode", "Runs the whole app on a simulated bike, no dongle needed. Charging runs 60× faster, and charge commands go to the simulator, not the bike.") {
                model.demo?.let {
                    ValueRow("Running", it.label)
                    ActionRow("End demo", Palette.hot) { model.stopDemo() }
                }
                DemoBus.Scenario.entries.forEach { sc ->
                    ActionRow((if (model.demo == sc) "✓ " else "▶ ") + "Demo: ${sc.label}") { scope.launch { model.startDemo(sc) } }
                }
            }
            Group("Bike clock", "Energica's service tool sends UTC and the dash adds its own time zone. If the dash ends up hours off, switch to Local time. The offset is added to the time sent: +10 min is right for the bike this was tested on; set it to whatever makes your dash match.") {
                ActionRow("Set bike clock to phone time", enabled = (model.transport.isReady || model.demo != null) && !model.charging.busy) { confirmClock = true }
                Column(Modifier.padding(horizontal = 16.dp, vertical = 6.dp)) {
                    Segmented(listOf(false to "UTC (Energica's way)", true to "Local time"), clockLocal) { clockLocal = it }
                }
                StepperRow("Clock offset", if (clockAdjust == 0) "none" else "%+d min".format(clockAdjust),
                    { clockAdjust = maxOf(-60, clockAdjust - 1) }, { clockAdjust = minOf(60, clockAdjust + 1) })
                clockStatus?.let { Footnote(it, modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp)) }
            }
            Group("Dongle") {
                ValueRow("Status", if (model.transport.isReady) "Connected" else "Not connected")
                if (model.elm.adapterInfo.isNotEmpty()) ValueRow("Adapter", model.elm.adapterInfo)
                if (model.transport.hasRememberedDevice) ActionRow("Forget dongle", Palette.hot) { model.transport.forgetDevice() }
            }
            Group("About", "energiCAN is an unofficial app, not made by or affiliated with Energica. It listens to the bike's data network through an OBD dongle. It only sends commands you ask for: read-only diagnostic requests, and, if you turn them on, charge controls, ride mode and regen changes, and the clock sync. It has no clear-codes functions. (The terminal sends exactly what you type, so use it with care.) Signal meanings come from community research and your own mapping, not official Energica data.") {
                ValueRow("Safety notice", "›") { nav.push("notice") }
                SwitchRow("Show safety notice at every launch", riskEvery) { riskEvery = it }
                val info = remember { ctx.packageManager.getPackageInfo(ctx.packageName, 0) }
                ValueRow("Version", "${info.versionName} (${androidx.core.content.pm.PackageInfoCompat.getLongVersionCode(info)})")
            }
        }
    }
    pendingAck?.let { a ->
        Confirm(a.title, a.message, "Turn on", true, { pendingAck = null }) { Prefs.sp.edit().putBoolean(a.key, true).apply(); a.confirm() }
    }
    if (confirmClock) Confirm("Set the bike's clock?", "Sends the phone's time to the bike. The bike can't report its time back, so check the dash afterwards.",
        "Set clock", onDismiss = { confirmClock = false }) { scope.launch { clockStatus = model.syncClock() } }
}

@Composable
private fun SignalsList(model: AppModel, nav: Nav) {
    val ctx = LocalContext.current
    val useF by Prefs.bool("useFahrenheit", false)
    val useMiles by Prefs.bool("useMiles", false)
    var menu by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var confirmDelete by remember { mutableStateOf<SignalDef?>(null) }
    val importer = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) try {
            val text = ctx.contentResolver.openInputStream(uri)!!.bufferedReader().use { it.readText() }
            model.signals.importMap(text); error = null
        } catch (e: Exception) { error = "Import failed: ${e.message}" }
    }
    Column(Modifier.fillMaxSize()) {
        Bar("Signal map", { nav.pop() }) {
            IconButton({ menu = true }) { Icon(Icons.Default.MoreVert, "Import / export") }
            DropdownMenu(menu, { menu = false }) {
                DropdownMenuItem(text = { Text("Add Energica starter map") }, onClick = {
                    menu = false; try { model.signals.loadStarterMap(); error = null } catch (e: Exception) { error = "Couldn't load starter map: ${e.message}" }
                })
                DropdownMenuItem(text = { Text("Import signals.json…") }, onClick = { menu = false; importer.launch(arrayOf("application/json", "text/*", "*/*")) })
                DropdownMenuItem(text = { Text("Export / share") }, onClick = {
                    menu = false
                    val f = File(ctx.cacheDir, "signals.json").apply { writeText(model.signals.exportText()) }
                    shareFile(ctx, f, "application/json")
                })
            }
            IconButton({ nav.push("edit:new") }) { Icon(Icons.Default.Add, "Add signal") }
        }
        error?.let { Footnote(it, Palette.high, modifier = Modifier.padding(16.dp)) }
        if (model.signals.signals.isEmpty()) Footnote("No signals. Add one here or from the Sniffer.", modifier = Modifier.padding(16.dp))
        LazyColumn {
            items(model.signals.signals, key = { it.id }) { def ->
                Row(Modifier.fillMaxWidth().clickable { nav.push("edit:${def.id}") }.padding(start = 16.dp, top = 8.dp, bottom = 8.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(def.name)
                            if (def.verified) Icon(Icons.Default.Verified, "Verified", tint = Palette.drive, modifier = Modifier.padding(start = 4.dp).padding(0.dp))
                        }
                        Footnote("${def.canId} · byte ${def.startByte}+${def.length} · ×${def.scale}" + if (def.role == SignalRole.NONE) "" else " · ${def.role.label}")
                    }
                    Footnote(model.signals.readings[def.id]?.let { def.displayString(it.value, useF, useMiles) } ?: "")
                    IconButton({ confirmDelete = def }) { Icon(Icons.Default.Delete, "Delete", tint = Palette.dim) }
                }
            }
        }
    }
    confirmDelete?.let { d -> Confirm("Delete ${d.name}?", "Removes it from the signal map.", "Delete", true, { confirmDelete = null }) { model.signals.remove(d) } }
}

@Composable
private fun LogsScreen(model: AppModel, onBack: () -> Unit) {
    val ctx = LocalContext.current
    var logs by remember { mutableStateOf(model.recorder.allLogs()) }
    Column(Modifier.fillMaxSize()) {
        Bar("Logs", onBack)
        if (logs.isEmpty()) Footnote("No logs. Tap the record button in the Sniffer.", modifier = Modifier.padding(16.dp))
        LazyColumn {
            items(logs, key = { it.name }) { f ->
                Row(Modifier.fillMaxWidth().padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(f.name, fontFamily = Mono)
                        Footnote(android.text.format.Formatter.formatShortFileSize(ctx, f.length()))
                    }
                    IconButton({ shareFile(ctx, f, "text/csv") }) { Icon(Icons.Default.Share, "Share") }
                    IconButton({ f.delete(); logs = model.recorder.allLogs() }) { Icon(Icons.Default.Delete, "Delete", tint = Palette.dim) }
                }
            }
        }
    }
}

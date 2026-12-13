package io.github.shotnine.energican.ui

import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.Spacer
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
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
import androidx.compose.material.icons.filled.ArrowUpward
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
        "abrp" -> { ABRPScreen(model) { nav.pop() }; return }
        "batterysize" -> { BatterySizeScreen(model, { nav.push("matchdash") }) { nav.pop() }; return }
        "service" -> { ServiceHistoryScreen(model) { nav.pop() }; return }
        "batterysize-read" -> { BatterySizeScreen(model, { nav.push("matchdash") }, autoRead = true) { nav.pop() }; return }
        "matchdash" -> { MatchDashScreen(model, { nav.push("soccheck") }, { nav.pop() }); return }
        "soccheck" -> { BatteryCheckScreen(model) { nav.pop() }; return }
        "notice" -> { Column { Bar("Safety notice", { nav.pop() }); RiskNotice() }; return }
        "screen:sniffer", "screen:rides", "screen:diagnostics" -> {
            val sub = remember(nav.top) { Nav() }
            androidx.activity.compose.BackHandler(enabled = sub.stack.isNotEmpty()) { sub.pop() }
            when (nav.top) {
                "screen:sniffer" -> SnifferScreen(model, sub) { nav.pop() }
                "screen:rides" -> RidesScreen(model, sub, activity) { nav.pop() }
                else -> DiagnosticsScreen(model, sub) { nav.pop() }
            }
            return
        }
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
    var tilt3D by Prefs.bool("ride.tilt3D", true)
    var throttleCorner by Prefs.string("ride.throttleCorner", "topTrailing")
    var rpmCorner by Prefs.string("ride.rpmCorner", "off")
    var rpmMenu by remember { mutableStateOf(false) }
    var tabsShown by Prefs.string("tabs.shown", AppTab.DEFAULT_SHOWN)
    var compactHeader by Prefs.bool("dash.compactHeader", false)
    var autoHideHeader by Prefs.bool("dash.autoHideHeader", false)
    var autoHideSeconds by Prefs.double("dash.autoHideSeconds", 5.0)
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
    var autoChargeView by Prefs.bool("autoChargeView", true)
    var keepOn by Prefs.string("screen.keepOn", "always")
    var countersPage by Prefs.bool("ride.countersPage", true)
    var speedSource by Prefs.string("speedSource", "dash")
    var showSource by Prefs.bool("ride.showSpeedSource", true)
    var pageOrder by Prefs.string("ride.pageOrder", "")
    var blinkFlash by Prefs.bool("blinker.flash", true)
    var blinkEdge by Prefs.bool("blinker.edge", false)
    var blinkClick by Prefs.bool("blinker.click", false)
    var clickVolume by Prefs.double("blinker.clickVolume", 0.6)
    var clickDelay by Prefs.double("blinker.clickDelay", 0.0)
    var clickWhen by Prefs.string("blinker.clickWhen", "always")
    var useLean by Prefs.bool("blinker.useLean", true)
    var nagVisual by Prefs.bool("blinker.nagVisual", true)
    var nagAudio by Prefs.bool("blinker.nagAudio", false)
    var nagSeconds by Prefs.double("blinker.nagSeconds", 20.0)
    var turnAlarm by Prefs.bool("blinker.turnAlarm", false)
    var laneAlarm by Prefs.bool("blinker.laneAlarm", false)
    var turnSeconds by Prefs.double("blinker.turnSeconds", 3.0)
    var atSpeeds by Prefs.bool("range.atSpeeds", false)
    var atSpeed1 by Prefs.double("range.atSpeed1", 60.0)
    var atSpeed2 by Prefs.double("range.atSpeed2", 90.0)
    var atSpeed3 by Prefs.double("range.atSpeed3", 120.0)
    var skipConfirm by Prefs.bool("charge.skipConfirm", false)
    var liveOn by Prefs.bool("liveActivity.enabled", false)
    var liveEnergy by Prefs.bool("liveActivity.energy", true)
    var liveSignals by Prefs.bool("liveActivity.signals", true)
    var liveCharge by Prefs.bool("liveActivity.charge", true)
    var idleOn by Prefs.bool("idle.enabled", false)
    var idleMinutes by Prefs.double("idle.minutes", 5.0)
    var idleCountdown by Prefs.double("idle.countdown", 15.0)
    var idleStandOnly by Prefs.bool("idle.standOnly", true)
    var speedMenu by remember { mutableStateOf(false) }
    fun speedLabel(kmh: Double) = if (useMiles) "%.0f mph".format(kmh / 1.609344) else "%.0f km/h".format(kmh)

    fun guarded(on: Boolean, ack: Ack, set: (Boolean) -> Unit) {
        if (on && !Prefs.sp.getBoolean(ack.key, false)) pendingAck = ack else set(on)
    }

    Column(Modifier.fillMaxSize()) {
        Bar("Settings")
        Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = 32.dp)) {
            val shown = AppTab.shown(tabsShown)
            val tucked = AppTab.optional.filter { it !in shown && it != AppTab.CHARGE }
            if (tucked.isNotEmpty()) Group {
                tucked.forEach { t ->
                    Row(Modifier.fillMaxWidth().clickable { nav.push("screen:${t.key}") }.padding(horizontal = 16.dp, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        Icon(t.icon, null, tint = Palette.drive)
                        Spacer(Modifier.width(14.dp))
                        Text(t.title, Modifier.weight(1f))
                        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = Palette.dim)
                    }
                }
            }
            Group("Connection", "Go live starts the live dashboard as soon as the dongle connects. Charge view switches to Charge when the bike is plugged in and back to Ride when unplugged. Keep screen on stops the phone sleeping while the app is open.") {
                SwitchRow("Go live automatically", autoGoLive) { autoGoLive = it }
                SwitchRow("Charge view when plugged in", autoChargeView) { autoChargeView = it }
                Column(Modifier.padding(horizontal = 16.dp, vertical = 6.dp)) {
                    Footnote("Keep screen on")
                    Segmented(listOf("always" to "Always", "connected" to "Connected", "off" to "Off"), keepOn) { keepOn = it }
                }
            }
            Group("Battery", "If the app's battery % differs from your dash, press − or + until it matches, or tap the battery on the Dash or Charge screen. Battery size is used for charge times, ABRP and range.\n\nHidden reserve (experimental): try this if the gap to your dash grows as the battery empties (for example 1 % apart when full, 3 % at 40 %). Some bikes seem to keep the bottom few percent out of the dash's number; 5 % fits the readings we have. Set it first, then use the correction above for any gap that's left.") {
                model.tickCount // refresh with new data
                var socOffset by Prefs.int(io.github.shotnine.energican.model.SignalStore.SOC_OFFSET_KEY, 0)
                val soc = model.signals.value(io.github.shotnine.energican.model.SignalRole.SOC)
                val bikeName by Prefs.string(io.github.shotnine.energican.model.BikeProfile.MODEL, "")
                ValueRow("Your bike", (if (bikeName.isEmpty()) "" else "$bikeName · ") + "%.1f kWh  ›".format(io.github.shotnine.energican.model.BatteryPack.capacityKWh)) { nav.push("batterysize") }
                StepperRow("Battery % correction", correctionLabel(socOffset) + (soc?.let { " · app shows ${f0(it)} %" } ?: ""),
                    { socOffset = maxOf(-10, socOffset - 1) }, { socOffset = minOf(10, socOffset + 1) })
                var socReserve by Prefs.int(io.github.shotnine.energican.model.SignalStore.SOC_RESERVE_KEY, 0)
                StepperRow("Hidden reserve (experimental)", if (socReserve == 0) "Off" else "$socReserve %",
                    { socReserve = maxOf(0, socReserve - 1) }, { socReserve = minOf(10, socReserve + 1) })
            }
            Group(footer = "Optional: keep a record of services, repairs and software updates, and share it as text or a spreadsheet.") {
                ValueRow("Service history", if (model.service.entries.isEmpty()) "›" else "${model.service.entries.size}  ›") { nav.push("service") }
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
            Group("Charging", "Lets the Charge view send commands to the bike: set the AC/DC charge current, set the charge limit, and stop a charge. These use the dash's own command frames as captured by the cool-eva project on a 2021 Eva Ribelle; they aren't official Energica tools and may behave differently on other models or firmware. Every send is logged. With \"Ask before each send\" off, current and limit changes go straight to the bike; stopping a charge always asks. Show last charge estimate keeps the last finish time on the Charge screen after unplugging or closing the app (hold it to clear).") {
                SwitchRow("Charging controls", chargeOn) {
                    guarded(it, Ack("ack.chargeControls", "Turn on charging controls?",
                        "The app will be able to change the charge current, set the charge limit and stop charging. This uses community-researched commands, not an official feature. Use at your own risk.") { chargeOn = true }) { v -> chargeOn = v }
                }
                if (chargeOn) SwitchRow("Ask before each send", !skipConfirm) { skipConfirm = !it }
                var showLastEta by Prefs.bool("charge.showLastEta", false)
                SwitchRow("Show last charge estimate", showLastEta) { showLastEta = it }
                if (model.charging.auditFile.exists()) ActionRow("Share charge command log") { shareFile(ctx, model.charging.auditFile) }
            }
            Group("Data", "Cell spread logs keep records of the gap between the highest and lowest cell (mV), shown in the cell spread card. Highest: at rest, under load and per day. Lowest: at rest only, best and per day.") {
                ValueRow("Signal map", "${model.signals.signals.size}  ›") { nav.push("signals") }
                ValueRow("Recorded logs", "›") { nav.push("logs") }
                var spreadMax by Prefs.bool("spreadLog.max", true)
                var spreadMin by Prefs.bool("spreadLog.min", false)
                SwitchRow("Log highest cell spread", spreadMax) { spreadMax = it }
                SwitchRow("Log lowest cell spread", spreadMin) { spreadMin = it }
            }
            Group("ABRP", "Sends live data to A Better Route Planner while connected.") {
                ValueRow("ABRP live data", (if (Prefs.bool("abrp.enabled", false).value) "On" else "Off") + "  ›") { nav.push("abrp") }
            }
            Group("Tab bar", "Dash and Settings are always in the tab bar. Screens you turn off here are listed at the top of Settings. With Charge off, the Dash tab switches between Ride and Charge.") {
                AppTab.optional.forEach { t ->
                    SwitchRow(t.title, t in shown) { on -> tabsShown = AppTab.store(if (on) shown + t else shown - t) }
                }
            }
            Group("Dash header", "One-row header puts Ride/Charge and the live or demo button on one line. Hide header tucks those controls away a few seconds after you go live or start a demo, so more of the dash fits; tap the arrow at the top left to bring them back.") {
                SwitchRow("One-row header", compactHeader) { compactHeader = it }
                SwitchRow("Hide header when live", autoHideHeader) { autoHideHeader = it }
                if (autoHideHeader) StepperRow("After", "${autoHideSeconds.toInt()} s",
                    { autoHideSeconds = maxOf(2.0, autoHideSeconds - 1) }, { autoHideSeconds = minOf(30.0, autoHideSeconds + 1) })
            }
            Group("Screen", "On a phone in landscape the Dash and Charge screens swap the title and tab bars for one slim bar; its menu at the top left has the other tabs. The ride screen is split into columns (2 by default): the left stays put and the right scrolls, with the battery at the bottom. Landscape keeps its own arrangement: hold any block while in landscape to change it. Turn with phone follows the phone's auto-rotate setting.") {
                var orientation by Prefs.string("screen.orientation", "portrait")
                var columns by Prefs.int("landscape.columns", 2)
                Column(Modifier.padding(horizontal = 16.dp, vertical = 6.dp)) {
                    Footnote("Orientation")
                    Segmented(listOf("portrait" to "Portrait", "auto" to "Turn with phone", "landscape" to "Landscape"), orientation) { orientation = it }
                    if (orientation != "portrait") {
                        Footnote("Ride screen columns in landscape", modifier = Modifier.padding(top = 10.dp))
                        Segmented(listOf(1 to "1", 2 to "2", 3 to "3"), columns) { columns = it }
                    }
                }
            }
            Group("Units") {
                Column(Modifier.padding(16.dp)) {
                    Segmented(listOf(false to "Kilometres", true to "Miles"), useMiles) { useMiles = it }
                    Segmented(listOf(false to "°C", true to "°F"), useF, Modifier.padding(top = 10.dp)) { useF = it }
                }
            }
            Group("Ride screen", "Hold any block on the ride screen to rearrange, hide or resize it. Speed: the speedometer is read together with the turn signals, so both update about every 1.5 s; it matches the bike's dash, about 3.5 % above true speed. The wheel sensors are within about 1 % of GPS but update less often. GPS works only while a ride is being recorded. Disc lock reminder: each time the key is turned on, the speed is replaced by a reminder until you tap it or start moving. Indicator age shows when the bike last reported, e.g. (1 s). Red means hard acceleration (50 kW or more, or 150 Wh/km or more).") {
                SwitchRow("Trip page (swipe left)", tripPage) { tripPage = it }
                SwitchRow("Tilt page (swipe left)", tiltPage) { tiltPage = it }
                if (tiltPage) SwitchRow("3D bike on the tilt page", tilt3D) { tilt3D = it }
                SwitchRow("Trip counters page (swipe left)", countersPage) { countersPage = it }
                val order = io.github.shotnine.energican.model.RideLayout.ordered(pageOrder, io.github.shotnine.energican.model.RideLayout.pages)
                order.forEachIndexed { i, pg ->
                    Row(Modifier.fillMaxWidth().padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text("${i + 1}. ${io.github.shotnine.energican.model.RideLayout.name(pg)}", Modifier.weight(1f), color = Palette.dim)
                        IconButton({ if (i > 0) pageOrder = order.toMutableList().also { it[i] = it[i - 1]; it[i - 1] = pg }.joinToString(",") }, enabled = i > 0) {
                            Icon(Icons.Default.ArrowUpward, "Move page earlier")
                        }
                    }
                }
                Box {
                    ValueRow("Speed from", AppModel.speedSources.first { it.first == speedSource }.second) { speedMenu = true }
                    DropdownMenu(speedMenu, { speedMenu = false }) {
                        AppModel.speedSources.forEach { (k, l) -> DropdownMenuItem(text = { Text(l) }, onClick = { speedSource = k; speedMenu = false }) }
                    }
                }
                SwitchRow("Show speed source under speed", showSource) { showSource = it }
                val corners = listOf("off" to "Off", "topLeading" to "Top left", "topTrailing" to "Top right", "bottomLeading" to "Bottom left", "bottomTrailing" to "Bottom right")
                Box {
                    ValueRow("Throttle % on speed", corners.first { it.first == throttleCorner }.second) { cornerMenu = true }
                    DropdownMenu(cornerMenu, { cornerMenu = false }) {
                        corners.forEach { (k, l) -> DropdownMenuItem(text = { Text(l) }, onClick = { throttleCorner = k; cornerMenu = false }) }
                    }
                }
                Box {
                    ValueRow("Motor rpm on speed", corners.first { it.first == rpmCorner }.second) { rpmMenu = true }
                    DropdownMenu(rpmMenu, { rpmMenu = false }) {
                        corners.forEach { (k, l) -> DropdownMenuItem(text = { Text(l) }, onClick = { rpmCorner = k; rpmMenu = false }) }
                    }
                }
                SwitchRow("Disc lock reminder", lockReminder) { lockReminder = it }
                SwitchRow("Kickstand warning", showStand) { showStand = it }
                SwitchRow("Go indicator", showGo) { showGo = it }
                SwitchRow("Reverse / creep indicator", showPark) { showPark = it }
                SwitchRow("Show how old indicators are", showAge, enabled = showStand || showPark || showGo) { showAge = it }
                SwitchRow("Regen in green", regenGreen) { regenGreen = it }
                SwitchRow("Power and consumption in orange/red", drawWarm) { drawWarm = it }
            }
            Group("Battery alerts", "A notification when the charge drops to each level. It can also switch ride mode or regen (needs ride mode controls on); if changes while moving aren't allowed, the switch waits until you stop. Each alert fires once per discharge and resets when you charge.") {
                val alerts = model.batteryAlerts
                alerts.alerts.forEach { a ->
                    var rideMenu by remember { mutableStateOf(false) }
                    var regenMenu by remember { mutableStateOf(false) }
                    fun upd(n: io.github.shotnine.energican.model.BatteryAlert) = alerts.set(alerts.alerts.map { if (it.id == a.id) n else it })
                    StepperRow("At", "${a.pct} %", { upd(a.copy(pct = maxOf(5, a.pct - 5))) }, { upd(a.copy(pct = minOf(95, a.pct + 5))) })
                    Box {
                        ValueRow("  Ride mode", a.rideMap?.let { io.github.shotnine.energican.model.RideModes.rideName(it) } ?: "Don't change") { rideMenu = true }
                        DropdownMenu(rideMenu, { rideMenu = false }) {
                            DropdownMenuItem(text = { Text("Don't change") }, onClick = { upd(a.copy(rideMap = null)); rideMenu = false })
                            io.github.shotnine.energican.model.RideModes.rideOrder.forEach { m ->
                                DropdownMenuItem(text = { Text(io.github.shotnine.energican.model.RideModes.rideName(m)) }, onClick = { upd(a.copy(rideMap = m)); rideMenu = false })
                            }
                        }
                    }
                    Box {
                        ValueRow("  Regen", a.regenMap?.let { io.github.shotnine.energican.model.RideModes.regenName(it) } ?: "Don't change") { regenMenu = true }
                        DropdownMenu(regenMenu, { regenMenu = false }) {
                            DropdownMenuItem(text = { Text("Don't change") }, onClick = { upd(a.copy(regenMap = null)); regenMenu = false })
                            (0..3).forEach { m ->
                                DropdownMenuItem(text = { Text(io.github.shotnine.energican.model.RideModes.regenName(m)) }, onClick = { upd(a.copy(regenMap = m)); regenMenu = false })
                            }
                        }
                    }
                    ActionRow("  Delete this alert", Palette.hot) { alerts.set(alerts.alerts.filter { it.id != a.id }) }
                    RowDivider()
                }
                ActionRow("Add battery alert") { alerts.add() }
            }
            Group("Parked and idle", "When the key is on, the bike is stopped and not charging for the set time, a countdown replaces the speed; tap it to keep going. At zero it sounds the alarm and asks you to turn the bike off. The app can't switch the bike off itself: no OBD command for that is known.") {
                SwitchRow("Idle reminder", idleOn) { idleOn = it }
                if (idleOn) {
                    StepperRow("After", "%.0f min parked".format(idleMinutes), { idleMinutes = maxOf(1.0, idleMinutes - 1) }, { idleMinutes = minOf(30.0, idleMinutes + 1) })
                    StepperRow("Countdown", "%.0f s".format(idleCountdown), { idleCountdown = maxOf(5.0, idleCountdown - 5) }, { idleCountdown = minOf(60.0, idleCountdown + 5) })
                    SwitchRow("Only with the side stand down", idleStandOnly) { idleStandOnly = it }
                }
            }
            Group("Turn signals", "\"Left on\" counts steady riding above 15 km/h. It starts over when you stop and pauses while you slow down, so waiting to turn doesn't set it off; hazards never do. \"Turn finished\" and \"lane change finished\" use the phone's motion sensors and the bike's speed: after a real turn (45° or more), or after moving over about a lane above 30 km/h, if you've then ridden on for the set time with the signal still on, the alarm sounds. Lane changes are an estimate: a gentle one, or one on a bend, can be missed. The phone needs to be mounted on the bike. \"Use the bike's lean angle\" also counts leaning into a turn (12° or more towards the signal) as a turn, and keeps quiet while the bike is still leaned over. \"Click only when left on\" keeps the clicks silent until the signal looks forgotten while you ride (left on, turn finished or lane change finished), so the clicking itself is the reminder. The bike only reports its signals in bursts, so sound and arrows can lag the lamp by a second or two.") {
                SwitchRow("Turn signal and hazard arrows", showBlinkers) { showBlinkers = it }
                if (showBlinkers) {
                    SwitchRow("Flash the arrows", blinkFlash) { blinkFlash = it }
                    SwitchRow("Flash the speed's edge too", blinkEdge) { blinkEdge = it }
                }
                SwitchRow("Clicking sound", blinkClick) { blinkClick = it }
                if (blinkClick) StepperRow("Click volume", "%.0f %%".format(clickVolume * 100),
                    { clickVolume = maxOf(0.1, clickVolume - 0.1); model.blinkerAlerts.preview(io.github.shotnine.energican.model.BlinkerAlerts.Sound.TICK) },
                    { clickVolume = minOf(1.0, clickVolume + 0.1); model.blinkerAlerts.preview(io.github.shotnine.energican.model.BlinkerAlerts.Sound.TICK) })
                if (blinkClick) SwitchRow("Click only when left on", clickWhen == "forgotten",
                    subtitle = "Silent until the signal looks forgotten while you ride") { clickWhen = if (it) "forgotten" else "always" }
                if (blinkClick && clickWhen != "forgotten") StepperRow("Click", if (clickDelay == 0.0) "right away" else "after %.0f s on".format(clickDelay),
                    { clickDelay = maxOf(0.0, clickDelay - (if (clickDelay <= 10) 1 else 5)) },
                    { clickDelay = minOf(60.0, clickDelay + (if (clickDelay < 10) 1 else 5)) })
                StepperRow("Left on: after", "%.0f s".format(nagSeconds), { nagSeconds = maxOf(5.0, nagSeconds - 5) }, { nagSeconds = minOf(120.0, nagSeconds + 5) })
                SwitchRow("Left on: orange arrows", nagVisual) { nagVisual = it }
                SwitchRow("Left on: alarm sound", nagAudio) { nagAudio = it }
                SwitchRow("Alarm when the turn is finished", turnAlarm) { turnAlarm = it }
                SwitchRow("Alarm when the lane change is finished", laneAlarm) { laneAlarm = it }
                val watching = turnAlarm || laneAlarm || (blinkClick && clickWhen == "forgotten")
                if (watching) StepperRow("Straight for", "%.0f s".format(turnSeconds), { turnSeconds = maxOf(1.0, turnSeconds - 1) }, { turnSeconds = minOf(15.0, turnSeconds + 1) })
                if (watching) SwitchRow("Use the bike's lean angle", useLean) { useLean = it }
                if (nagAudio || turnAlarm || laneAlarm) ActionRow("Play the alarm") { model.blinkerAlerts.preview(io.github.shotnine.energican.model.BlinkerAlerts.Sound.ALARM) }
            }
            Group("Range", (if (conservative)
                "Range from the energy left, minus the reserve, at the chosen speed. Consumption comes from a speed model with 10 % padding, or your last 10 minutes of riding if that was worse. \"Recent riding speed\" uses your average moving speed over the last 10 minutes."
            else "Shows the range the bike's dash calculates.") + if (atSpeeds) " Range at set speeds: how far you'd get riding steadily at each speed from now, from a speed model adjusted to your recent consumption, minus the reserve." else "") {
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
                SwitchRow("Range at set speeds", atSpeeds) { atSpeeds = it }
                if (atSpeeds) {
                    val st = if (useMiles) 8.04672 else 10.0
                    StepperRow("Speed 1", speedLabel(atSpeed1), { atSpeed1 = maxOf(30.0, atSpeed1 - st) }, { atSpeed1 = minOf(200.0, atSpeed1 + st) })
                    StepperRow("Speed 2", speedLabel(atSpeed2), { atSpeed2 = maxOf(30.0, atSpeed2 - st) }, { atSpeed2 = minOf(200.0, atSpeed2 + st) })
                    StepperRow("Speed 3", speedLabel(atSpeed3), { atSpeed3 = maxOf(30.0, atSpeed3 - st) }, { atSpeed3 = minOf(200.0, atSpeed3 + st) })
                }
            }
            Group("Range notification", "An ongoing notification with range and charge while the app is connected, Android's version of the iPhone Live Activity. It updates when a number changes, at most every 5 seconds (turn signals within a second or two), and goes away 3 minutes after the bike stops reporting. While charging, Charge progress shows the battery % with a bar to the charge limit, when it should be done and the charge power.") {
                SwitchRow("Range in notifications", liveOn) {
                    liveOn = it
                    if (it) io.github.shotnine.energican.model.Notifier.askPermission?.invoke()
                }
                if (liveOn) SwitchRow("Show energy left (kWh)", liveEnergy) { liveEnergy = it }
                if (liveOn) SwitchRow("Turn signals in the notification", liveSignals) { liveSignals = it }
                if (liveOn) SwitchRow("Charge progress while charging", liveCharge) { liveCharge = it }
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
            Group("Exit", "Disconnects, removes the ongoing notification and closes the app.") { ExitAppRow(model) }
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

package io.github.shotnine.energican.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.BatteryChargingFull
import androidx.compose.material.icons.filled.Bluetooth
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.DirectionsBike
import androidx.compose.material.icons.filled.MedicalServices
import androidx.compose.material.icons.filled.Route
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Speed
import androidx.compose.material.icons.filled.Straighten
import androidx.compose.material.icons.filled.TwoWheeler
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material.icons.filled.MonitorHeart
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import io.github.shotnine.energican.MainActivity
import io.github.shotnine.energican.ble.BleTransport
import io.github.shotnine.energican.model.AppModel
import io.github.shotnine.energican.model.Prefs
import java.util.Locale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/** A tiny per-tab back stack: each screen is a key; the tab's root is the empty stack. */
class Nav {
    val stack = androidx.compose.runtime.mutableStateListOf<String>()
    val top get() = stack.lastOrNull()
    fun push(s: String) { stack += s }
    fun pop() { if (stack.isNotEmpty()) stack.removeAt(stack.size - 1) }
}

@Composable
fun Root(model: AppModel, activity: MainActivity) {
    androidx.compose.material3.MaterialTheme(colorScheme = AppColors) {
        Surface(Modifier.fillMaxSize(), color = Color.Black) {
            var unitsChosen by Prefs.bool("unitsChosen", false)
            var riskAccepted by Prefs.bool("riskAccepted", false)
            val everyLaunch by Prefs.bool("riskNoticeEveryLaunch", true)
            var noticeDone by rememberSaveable { mutableStateOf(false) }
            var bikeSetup by Prefs.string(io.github.shotnine.energican.model.BikeProfile.SETUP, "")
            val hadBike = remember { io.github.shotnine.energican.model.BikeProfile.alreadySetUp }
            val needsNotice = !noticeDone && (!riskAccepted || everyLaunch)

            LaunchedEffect(model.keepScreenOn) { activity.setKeepScreenOn(model.keepScreenOn) }
            val orientation by Prefs.string("screen.orientation", "portrait")
            LaunchedEffect(orientation) { activity.setOrientation(orientation) }

            when {
                needsNotice -> RiskNotice(Modifier.fillMaxSize()) { riskAccepted = true; noticeDone = true }
                !unitsChosen -> UnitsWelcome { unitsChosen = true }
                bikeSetup.isEmpty() && !hadBike -> BikeWelcome(model) { if (bikeSetup.isEmpty()) bikeSetup = "done" }
                !activity.permissionsGranted.value -> PermissionScreen(activity)
                else -> Tabs(model, activity)
            }
        }
    }
}

/** Landscape with little height, as on a phone (not a tablet). */
@Composable
fun phoneLandscape(): Boolean {
    val c = androidx.compose.ui.platform.LocalConfiguration.current
    return c.orientation == android.content.res.Configuration.ORIENTATION_LANDSCAPE && c.screenHeightDp < 480
}

/** The bottom tabs. Dash and Settings are always there; the rest can move into Settings. */
enum class AppTab(val title: String, val icon: ImageVector) {
    DASH("Dash", Icons.Default.Speed), CHARGE("Charge", Icons.Default.BatteryChargingFull),
    SNIFFER("Sniffer", Icons.Default.MonitorHeart), RIDES("Rides", Icons.Default.Route),
    DIAGNOSTICS("Diagnostics", Icons.Default.MedicalServices), SETTINGS("Settings", Icons.Default.Settings);

    val key get() = name.lowercase()

    companion object {
        val optional = listOf(CHARGE, SNIFFER, RIDES, DIAGNOSTICS)
        const val DEFAULT_SHOWN = "charge,rides,diagnostics"
        fun shown(stored: String): List<AppTab> {
            val keys = stored.split(",").toSet()
            return entries.filter { it == DASH || it == SETTINGS || it.key in keys }
        }
        fun store(list: Collection<AppTab>) = optional.filter { it in list }.joinToString(",") { it.key }
    }
}

@Composable
private fun Tabs(model: AppModel, activity: MainActivity) {
    val tabsShown by Prefs.string("tabs.shown", AppTab.DEFAULT_SHOWN)
    val autoCharge by Prefs.bool("autoChargeView", true)
    val shown = AppTab.shown(tabsShown)
    var tabKey by rememberSaveable { mutableStateOf(AppTab.DASH.key) }
    val tab = shown.firstOrNull { it.key == tabKey } ?: AppTab.SETTINGS
    val navs = remember { AppTab.entries.associateWith { Nav() } }
    val nav = navs.getValue(tab)
    val session = model.charging.state.session
    var followPending by remember { mutableStateOf(false) }
    val subscreenOpen = nav.stack.isNotEmpty()
    LaunchedEffect(session, subscreenOpen) {
        // Follow the bike between the Dash and Charge tabs when Charge has its own tab, but not while
        // a screen like All signals is open: that waits until it's closed.
        if (!autoCharge || AppTab.CHARGE !in AppTab.shown(tabsShown)) return@LaunchedEffect
        val wanted = if (session.charging) AppTab.CHARGE.key else AppTab.DASH.key
        val switches = (session.charging && tabKey == AppTab.DASH.key) || (!session.charging && tabKey == AppTab.CHARGE.key)
        if (subscreenOpen) { if (switches) followPending = true; return@LaunchedEffect }
        if (switches && (followPending || model.charging.lastFollowed != session)) tabKey = wanted
        followPending = false
        model.charging.lastFollowed = session
    }
    BikeSetupPrompt(model) { tabKey = AppTab.SETTINGS.key; navs.getValue(AppTab.SETTINGS).stack.apply { clear(); add("batterysize-read") } }
    BackHandler(enabled = nav.stack.isNotEmpty()) { nav.pop() }
    // A phone on its side: the Dash and Charge screens trade the title, tab and status bars for one slim bar.
    val slim = phoneLandscape() && (tab == AppTab.DASH || tab == AppTab.CHARGE) && nav.stack.isEmpty()
    androidx.compose.runtime.DisposableEffect(slim) {
        activity.setStatusBarHidden(slim)
        onDispose { activity.setStatusBarHidden(false) }
    }
    Scaffold(
        containerColor = Color.Black,
        // Each screen's top bar handles the status bar; the navigation bar handles the bottom.
        contentWindowInsets = androidx.compose.foundation.layout.WindowInsets(0, 0, 0, 0),
        bottomBar = {
            if (!slim) NavigationBar(containerColor = Color(0xFF111111)) {
                shown.forEach { t ->
                    NavigationBarItem(selected = tab == t, onClick = { if (tab == t) navs.getValue(t).stack.clear() else tabKey = t.key },
                        icon = { Icon(t.icon, t.title) }, label = { Text(t.title, fontSize = 11.sp, maxLines = 1) })
                }
            }
        },
    ) { pad ->
        Box(Modifier.padding(pad)) {
            val chargeTab = AppTab.CHARGE in shown
            val others = shown.filter { it != tab }
            when (tab) {
                AppTab.DASH -> DashboardScreen(model, nav, fixedCharge = if (chargeTab) false else null, slim, others) { tabKey = it.key }
                AppTab.CHARGE -> DashboardScreen(model, nav, fixedCharge = true, slim, others) { tabKey = it.key }
                AppTab.SNIFFER -> SnifferScreen(model, nav)
                AppTab.RIDES -> RidesScreen(model, nav, activity)
                AppTab.DIAGNOSTICS -> DiagnosticsScreen(model, nav)
                AppTab.SETTINGS -> SettingsScreen(model, nav, activity)
            }
        }
    }
}

const val RISK_TEXT = """energiCAN is an unofficial app. It is not made, endorsed or supported by Energica.

It can send commands to your motorcycle that change charging, ride mode, regen and the clock. These are based on community research, not official documentation, and may behave differently on your bike.

Use it at your own risk. You are responsible for your bike, your safety and anyone around you. The authors accept no liability for damage, injury or warranty issues.

Don't operate the app while riding."""

@Composable
fun RiskNotice(modifier: Modifier = Modifier, onAccept: (() -> Unit)? = null) {
    var everyLaunch by Prefs.bool("riskNoticeEveryLaunch", true)
    Column(modifier.padding(28.dp).verticalScroll(rememberScrollState()), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(20.dp, Alignment.CenterVertically)) {
        Spacer(Modifier.height(24.dp))
        Icon(Icons.Default.Warning, null, tint = Palette.yellow, modifier = Modifier.size(52.dp))
        Text("Use at your own risk", fontSize = 28.sp, fontWeight = FontWeight.Bold)
        Text(RISK_TEXT, color = Palette.dim, fontSize = 15.sp)
        if (onAccept != null) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("Show this every time the app opens", Modifier.weight(1f), fontSize = 14.sp)
                Switch(everyLaunch, { everyLaunch = it })
            }
            Button(onAccept, Modifier.fillMaxWidth().height(52.dp)) { Text("I understand", fontWeight = FontWeight.SemiBold) }
        }
    }
}

@Composable
private fun UnitsWelcome(done: () -> Unit) {
    var useMiles by Prefs.bool("useMiles", false)
    var useF by Prefs.bool("useFahrenheit", false)
    LaunchedEffect(Unit) {
        val c = Locale.getDefault().country
        if (!Prefs.has("useMiles")) useMiles = c in listOf("US", "GB", "LR", "MM")
        if (!Prefs.has("useFahrenheit")) useF = c in listOf("US", "LR", "MM", "BS", "BZ", "KY", "PW")
    }
    Column(Modifier.fillMaxSize().padding(28.dp), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(24.dp, Alignment.CenterVertically)) {
        Icon(Icons.Default.Straighten, null, tint = Palette.drive, modifier = Modifier.size(48.dp))
        Text("Choose your units", fontSize = 28.sp, fontWeight = FontWeight.Bold)
        Text("You can change these any time in Settings, or by tapping a range, odometer or temperature reading.",
            color = Palette.dim, textAlign = TextAlign.Center)
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("Speed and distance", fontWeight = FontWeight.SemiBold)
            Segmented(listOf(false to "km/h · km", true to "mph · miles"), useMiles) { useMiles = it }
            Text("Temperature", fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(top = 8.dp))
            Segmented(listOf(false to "°C", true to "°F"), useF) { useF = it }
        }
        Button(done, Modifier.fillMaxWidth().height(52.dp)) { Text("Continue", fontWeight = FontWeight.SemiBold) }
    }
}

/** First launch: pick the model and year (the battery size follows), or enter the capacity,
 *  or read the VIN later, so battery size is right from the start. */
@Composable
private fun BikeWelcome(model: AppModel, done: () -> Unit) {
    var setup by Prefs.string(io.github.shotnine.energican.model.BikeProfile.SETUP, "")
    var typeVin by remember { mutableStateOf(false) }
    var bike by remember { mutableStateOf("") }
    var year by remember { mutableStateOf(0) }
    var ownSize by remember { mutableStateOf(false) }
    var kWh by remember { mutableStateOf(io.github.shotnine.energican.model.BatteryPack.DEFAULT_KWH) }
    if (typeVin) {
        BatterySizeScreen(model, onMatchDash = null, backLabel = "Done") { setup = "done"; done() }
        return
    }
    val known = io.github.shotnine.energican.model.BikeModels.kWh(bike)
    val size = if (ownSize || (bike.isNotEmpty() && known == null)) kWh else known
    Column(Modifier.fillMaxSize()) {
        Bar("Your bike")
        Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            Group(footer = "energiCAN needs the battery size for charge times, range and ABRP. Pick your model and the battery size follows.") {
                BikeModelPickers(bike, year, { bike = it }) { year = it }
            }
            Group(footer = if (bike.isNotEmpty() && known == null && !ownSize) "The app doesn't have a confirmed battery size for this model: set it from your spec sheet." else null) {
                if (known != null && !ownSize) ValueRow("Battery", "%.1f kWh".format(known))
                SwitchRow("Enter the battery size myself", ownSize) { ownSize = it }
                if (size != null && (ownSize || known == null)) StepperRow("Battery size", "%.1f kWh".format(kWh),
                    { kWh = (Math.round((kWh - 0.1) * 10) / 10.0).coerceAtLeast(5.0) }, { kWh = (Math.round((kWh + 0.1) * 10) / 10.0).coerceAtMost(40.0) })
            }
            Button({ io.github.shotnine.energican.model.BikeModels.apply(if (bike == "other") "" else bike, year, size!!); done() },
                Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 12.dp).height(52.dp), enabled = size != null) {
                Text("Continue", fontWeight = FontWeight.SemiBold)
            }
            Group("Or", "You can change all of this later in Settings → Your bike.") {
                ActionRow("Read the VIN from the bike when I connect") { setup = "pending"; done() }
                ActionRow("Type the VIN") { typeVin = true }
                ActionRow("Skip for now", color = Palette.dim) { setup = "done"; done() }
            }
        }
    }
}

/** When the bike first goes live after the rider chose "read it from the bike", offer to read the VIN. */
@Composable
private fun BikeSetupPrompt(model: AppModel, onRead: () -> Unit) {
    var setup by Prefs.string(io.github.shotnine.energican.model.BikeProfile.SETUP, "")
    var asked by rememberSaveable { mutableStateOf(false) }
    var ask by remember { mutableStateOf(false) }
    LaunchedEffect(model.dashboardStreaming, setup) {
        if (setup == "pending" && !asked && model.dashboardStreaming && model.demo == null) { asked = true; ask = true }
    }
    if (!ask) return
    androidx.compose.material3.AlertDialog(
        onDismissRequest = { ask = false },
        title = { Text("Set up your bike?") },
        text = { Text("energiCAN can read the VIN from the bike to get the battery size, charge times and range right. Live data pauses for a few seconds.") },
        confirmButton = { TextButton({ ask = false; setup = "done"; onRead() }) { Text("Read the VIN") } },
        dismissButton = {
            androidx.compose.foundation.layout.Row {
                TextButton({ ask = false; setup = "done" }) { Text("Don't ask again") }
                TextButton({ ask = false }) { Text("Not now") }
            }
        },
    )
}

@Composable
private fun PermissionScreen(activity: MainActivity) {
    Column(Modifier.fillMaxSize().padding(28.dp), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(20.dp, Alignment.CenterVertically)) {
        Icon(Icons.Default.Bluetooth, null, tint = Palette.drive, modifier = Modifier.size(48.dp))
        Text("Bluetooth access", fontSize = 26.sp, fontWeight = FontWeight.Bold)
        Text("energiCAN talks to your OBD dongle over Bluetooth Low Energy. Android asks you to allow finding and connecting to nearby devices" +
            (if (android.os.Build.VERSION.SDK_INT < 31) " (on this Android version that's part of the location permission; the app doesn't track you)." else "."),
            color = Palette.dim, textAlign = TextAlign.Center)
        Button({ activity.askPermissions() }, Modifier.fillMaxWidth().height(52.dp)) { Text("Allow") }
        Footnote("If Android stops asking, allow \"Nearby devices\" for energiCAN in the system app settings.", align = TextAlign.Center)
    }
}

/** Link state pill; tap to open the dongle picker. */
@Composable
fun ConnectionButton(model: AppModel) {
    var show by remember { mutableStateOf(false) }
    val t = model.transport
    val live = model.dashboardStreaming || model.elm.isMonitoring
    val (color, label) = when (t.state) {
        BleTransport.State.READY -> (if (live) Palette.drive else Color(0xFF66D4CF)) to (if (live) "Live" else "Connected")
        BleTransport.State.CONNECTING, BleTransport.State.DISCOVERING -> Palette.yellow to "Connecting…"
        BleTransport.State.SCANNING -> Palette.yellow to "Scanning…"
        BleTransport.State.POWERED_OFF -> Palette.hot to "Bluetooth off"
        BleTransport.State.UNAUTHORIZED -> Palette.hot to "No permission"
        else -> Palette.hot to "Connect"
    }
    Row(Modifier.clickable { show = true }.padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(9.dp).background(color, CircleShape))
        Spacer(Modifier.width(6.dp))
        Text(label, fontSize = 13.sp, fontWeight = FontWeight.Medium, color = MaterialTheme.colorScheme.primary)
    }
    if (show) ConnectSheet(model) { show = false }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ConnectSheet(model: AppModel, onClose: () -> Unit) {
    val t = model.transport
    val elm = model.elm
    LaunchedEffect(Unit) { if (!t.isReady) t.startScan() }
    LaunchedEffect(t.state) { if (t.state == BleTransport.State.READY && t.connectedName != null) { /* stay open to show info */ } }
    androidx.compose.runtime.DisposableEffect(Unit) { onDispose { t.stopScan() } }
    ModalBottomSheet(onDismissRequest = onClose, containerColor = Color(0xFF111111)) {
        Column(Modifier.fillMaxWidth().heightIn(max = 640.dp).verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("OBD dongle", fontSize = 20.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                if (t.state == BleTransport.State.SCANNING) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                TextButton(onClose) { Text("Done") }
            }
            if (t.isReady) {
                Group("Connected") {
                    ValueRow("Dongle", t.connectedName ?: "Unknown")
                    if (elm.adapterInfo.isNotEmpty()) ValueRow("Adapter", elm.adapterInfo)
                    elm.initError?.let { Footnote(it, color = Palette.high, modifier = Modifier.padding(16.dp)) }
                    ActionRow("Re-run adapter setup") { model.scope.launchCatching { elm.initialize() } }
                    ActionRow("Disconnect", color = Palette.hot) { t.disconnect() }
                }
            }
            Group("Exit", footer = "Disconnects, removes the ongoing notification and closes the app.") { ExitAppRow(model) }
            Group("Nearby devices", footer = "Turn the ignition on so the dongle is powered. Don't pair it in Android's Bluetooth settings; connect from here.") {
                LazyColumn(Modifier.heightIn(max = 320.dp)) {
                    items(t.discovered, key = { it.address }) { d ->
                        Row(Modifier.fillMaxWidth().clickable { t.connect(d.address) }.padding(horizontal = 16.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically) {
                            Icon(if (d.looksLikeOBD) Icons.Default.DirectionsBike else Icons.Default.Bluetooth, null,
                                tint = if (d.looksLikeOBD) Palette.drive else Palette.dim)
                            Spacer(Modifier.width(12.dp))
                            Text(d.name, Modifier.weight(1f))
                            Footnote("${d.rssi} dBm")
                        }
                    }
                }
                if (t.discovered.isEmpty()) Footnote("Searching…", modifier = Modifier.padding(16.dp))
            }
            t.lastError?.let { Footnote(it, color = Palette.high, modifier = Modifier.padding(20.dp)) }
            if (!t.isReady || model.demo != null) {
                val scope = androidx.compose.runtime.rememberCoroutineScope()
                Group("Demo", footer = "No bike nearby? A demo plays made-up data through the whole app.") {
                    io.github.shotnine.energican.model.DemoBus.Scenario.entries.forEach { sc ->
                        val running = model.demo == sc
                        Row(Modifier.fillMaxWidth().clickable(enabled = !running) { scope.launch { model.startDemo(sc) }; onClose() }
                            .padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Default.PlayArrow, null, tint = if (running) Palette.dim else Palette.yellow)
                            Spacer(Modifier.width(12.dp))
                            Text(sc.label, Modifier.weight(1f), color = if (running) Palette.dim else Color.Unspecified)
                            if (running) Footnote("Running")
                        }
                    }
                    if (model.demo != null) ActionRow("End demo", color = Palette.hot) { model.stopDemo() }
                }
            }
            if (!t.isReady && t.state != BleTransport.State.SCANNING) {
                OutlinedButton({ t.startScan() }, Modifier.padding(16.dp).fillMaxWidth()) { Text("Scan again") }
            }
        }
    }
}

fun CoroutineScope.launchCatching(block: suspend () -> Unit) =
    launch { try { block() } catch (e: CancellationException) { throw e } catch (_: Exception) {} }

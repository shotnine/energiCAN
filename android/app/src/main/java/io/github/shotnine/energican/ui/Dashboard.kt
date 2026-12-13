package io.github.shotnine.energican.ui

import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import io.github.shotnine.energican.model.LandscapeLayout
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateRotation
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.material3.Slider
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.pager.PagerState
import androidx.compose.material.icons.filled.Menu
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.material.icons.filled.BatteryChargingFull
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Autorenew
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Eco
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.HelpOutline
import androidx.compose.material.icons.filled.LocationCity
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.LockOpen
import androidx.compose.material.icons.filled.Power
import androidx.compose.material.icons.filled.PowerOff
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.SlowMotionVideo
import androidx.compose.material.icons.filled.Speed
import androidx.compose.material.icons.filled.Undo
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material.icons.filled.WaterDrop
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedIconButton
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.material.icons.filled.Navigation
import io.github.shotnine.energican.model.ABRPUploader
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.material3.TextButton
import androidx.compose.material.icons.filled.ArrowDownward
import androidx.compose.material.icons.filled.ArrowUpward
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Dashboard
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.PowerSettingsNew
import androidx.compose.material.icons.filled.PushPin
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import io.github.shotnine.energican.ble.Elm327
import io.github.shotnine.energican.ble.nowSec
import io.github.shotnine.energican.model.AppModel
import io.github.shotnine.energican.model.ChargeController
import io.github.shotnine.energican.model.DemoBus
import io.github.shotnine.energican.model.Prefs
import io.github.shotnine.energican.model.RangeEstimator
import io.github.shotnine.energican.model.RideLayout
import io.github.shotnine.energican.model.RideModes
import io.github.shotnine.energican.model.SignalDef
import io.github.shotnine.energican.model.SignalRole
import io.github.shotnine.energican.model.SignalStore
import io.github.shotnine.energican.model.Units
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import io.github.shotnine.energican.model.exportSnapshot
import java.text.DateFormat
import java.util.Date
import kotlin.math.abs

private enum class DashMode { RIDE, CHARGE }

@Composable
fun DashboardScreen(model: AppModel, nav: Nav, fixedCharge: Boolean? = null, slim: Boolean = false,
                    otherTabs: List<AppTab> = emptyList(), onTab: (AppTab) -> Unit = {}) {
    val pages = ridePages()
    val pager = rememberPagerState { pages.size }
    // Kept above the subscreens so opening All signals doesn't reset the Ride/Charge choice.
    var picked by rememberSaveable { mutableStateOf(DashMode.RIDE) }
    var followed by rememberSaveable { mutableStateOf<String?>(null) }
    val session = model.charging.state.session
    val autoCharge by Prefs.bool("autoChargeView", true)
    LaunchedEffect(session) {
        // Follow the bike: plugged in → Charge, unplugged → Ride. A new plug-in overrides a manual pick.
        if (followed == session.name) return@LaunchedEffect
        val first = followed == null
        followed = session.name
        if (autoCharge && fixedCharge == null && (!first || session.charging))
            picked = if (session.charging) DashMode.CHARGE else DashMode.RIDE
    }
    when (nav.top) {
        "allSignals" -> { AllSignalsScreen(model) { nav.pop() }; return }
        "planner" -> { ChargePlannerScreen(model, { nav.push("batterysize") }) { nav.pop() }; return }
        "batterysize" -> { BatterySizeScreen(model, { nav.push("matchdash") }) { nav.pop() }; return }
        "matchdash" -> { MatchDashScreen(model, { nav.push("soccheck") }, { nav.pop() }); return }
        "soccheck" -> { BatteryCheckScreen(model) { nav.pop() }; return }
    }
    val mode = when (fixedCharge) { null -> picked; true -> DashMode.CHARGE; false -> DashMode.RIDE }
    var error by remember { mutableStateOf<String?>(null) }
    val compact by Prefs.bool("dash.compactHeader", false)
    val autoHide by Prefs.bool("dash.autoHideHeader", false)
    val hideSeconds by Prefs.double("dash.autoHideSeconds", 5.0)
    var hidden by remember { mutableStateOf(false) }
    var reveals by remember { mutableIntStateOf(0) }
    var menuOpen by remember { mutableStateOf(false) }
    val active = model.demo != null || model.dashboardStreaming
    LaunchedEffect(autoHide, active, reveals, menuOpen) {
        // Tuck the controls away a few seconds after going live or starting a demo (not while a menu is open).
        if (!autoHide || !active) { hidden = false; return@LaunchedEffect }
        if (menuOpen) return@LaunchedEffect
        delay((hideSeconds.coerceAtLeast(2.0) * 1000).toLong())
        hidden = true
    }
    val abrpEnabled by Prefs.bool("abrp.enabled", false)
    val abrpToken by Prefs.string("abrp.token", "")
    val abrpKey by Prefs.string("abrp.apiKey", "")
    val abrpButton by Prefs.bool("abrp.button", true)
    val abrpSendDemo by Prefs.bool("abrp.sendDemo", false)
    // Shown once ABRP live data is set up (on, with a token and a key); in a demo only if demo data is sent too.
    val showABRP = abrpButton && abrpEnabled && abrpToken.isNotBlank()
        && abrpKey.trim().ifEmpty { ABRPUploader.BUILT_IN_API_KEY }.isNotEmpty() && (model.demo == null || abrpSendDemo)
    val context = androidx.compose.ui.platform.LocalContext.current
    val bus = model.demoBus
    val demoControls: @Composable () -> Unit = {
        if (mode == DashMode.RIDE && model.demo == DemoBus.Scenario.RIDING && bus != null) DemoRiderControls(bus, showHint = !hidden)
    }
    val footer: @Composable () -> Unit = {
        OutlinedButton({ nav.push("allSignals") }, Modifier.fillMaxWidth()) {
            Icon(Icons.Default.GridView, null); Spacer(Modifier.width(8.dp)); Text("All signals")
        }
        error?.let { Footnote(it, color = Palette.high) }
    }
    if (slim) {
        val hasMap = model.signals.signals.isNotEmpty()
        val riding = mode == DashMode.RIDE && hasMap
        Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing).padding(horizontal = 12.dp).padding(top = 6.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)) {
            SlimBar(model, mode, otherTabs, onTab, if (fixedCharge == null) ({ picked = it }) else null,
                if (showABRP) ({ ABRPUploader.openApp(context) }) else null, { error = it }) {
                if (riding && pages.size > 1) PageDots(pager, large = true)
            }
            if (riding) {
                RideDash(model, pages, pager, LandscapeExtras(demoControls, footer))
            } else {
                Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    if (hasMap) { ChargeDash(model, nav); footer() } else { EmptyMapCard(model); error?.let { Footnote(it, color = Palette.high) } }
                }
            }
        }
        return
    }
    Column(Modifier.fillMaxSize()) {
        Bar(if (mode == DashMode.RIDE) "Ride" else "Charge", leading = if (hidden || showABRP) {
            {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (hidden) IconButton({ hidden = false; reveals++ }) { Icon(Icons.Default.ExpandMore, "Show the top controls") }
                    if (showABRP) TextButton({ ABRPUploader.openApp(context) }) {
                        Icon(Icons.Default.Navigation, null, Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text("ABRP")
                    }
                }
            }
        } else null) { ConnectionButton(model) }
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
            if (model.signals.signals.isEmpty()) {
                EmptyMapCard(model)
            } else {
                androidx.compose.animation.AnimatedVisibility(!hidden) {
                    val picker: @Composable (Modifier) -> Unit = { m ->
                        Box(m) { Segmented(listOf(DashMode.RIDE to "Ride", DashMode.CHARGE to "Charge"), picked) { picked = it; reveals++ } }
                    }
                    if (compact) {
                        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            if (fixedCharge == null) picker(Modifier.weight(1f)) else Spacer(Modifier.weight(1f))
                            CompactStreamControl(model, { menuOpen = it }) { error = it }
                        }
                    } else {
                        Column(verticalArrangement = Arrangement.spacedBy(20.dp)) {
                            if (fixedCharge == null) picker(Modifier.fillMaxWidth())
                            StreamControl(model) { error = it }
                        }
                    }
                }
                demoControls()
                if (mode == DashMode.RIDE) RideDash(model, pages, pager) else ChargeDash(model, nav)
                footer()
            }
        }
    }
}

/** What goes above and below the ride pages in landscape, where each page scrolls by itself. */
private class LandscapeExtras(val top: @Composable () -> Unit, val bottom: @Composable () -> Unit)

/** Landscape on a phone: one bar in place of the title and tab bars. The menu has the other tabs and the live/demo controls. */
@Composable
private fun SlimBar(model: AppModel, mode: DashMode, tabs: List<AppTab>, onTab: (AppTab) -> Unit, setMode: ((DashMode) -> Unit)?,
                    openABRP: (() -> Unit)?, onError: (String?) -> Unit, center: @Composable () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val scope = model.scope
    val demo = model.demo
    val hasMap = model.signals.signals.isNotEmpty()
    val pill = Modifier.clip(CircleShape).background(Color.White.copy(alpha = 0.08f))
    Box(Modifier.fillMaxWidth().height(36.dp)) {
        Box(Modifier.align(Alignment.CenterStart)) {
            Row(pill.clickable { menu = true }.height(36.dp).padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                val tint = if (demo != null) Palette.yellow else Color.White
                Icon(Icons.Default.Menu, "Menu", Modifier.size(18.dp), tint = tint)
                Spacer(Modifier.width(6.dp))
                Text(if (demo != null) "Demo" else if (mode == DashMode.RIDE) "Ride" else "Charge", color = tint, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
            }
            DropdownMenu(menu, { menu = false }) {
                tabs.forEach { t ->
                    DropdownMenuItem(text = { Text(t.title) }, leadingIcon = { Icon(t.icon, null) }, onClick = { menu = false; onTab(t) })
                }
                if (setMode != null) {
                    val other = if (mode == DashMode.RIDE) DashMode.CHARGE else DashMode.RIDE
                    DropdownMenuItem(text = { Text(if (other == DashMode.CHARGE) "Charge view" else "Ride view") }, onClick = { menu = false; setMode(other) })
                }
                if (hasMap) {
                    HorizontalDivider()
                    if (demo == null && model.dashboardStreaming) {
                        DropdownMenuItem(text = { Text("Stop live data", color = Palette.hot) }, onClick = { menu = false; scope.launch { model.stopStreaming() } })
                    } else if (demo != null || !model.transport.isReady) {
                        DemoBus.Scenario.entries.forEach { sc ->
                            DropdownMenuItem(text = { Text("Demo: ${sc.label}") }, enabled = sc != demo, onClick = { menu = false; scope.launch { model.startDemo(sc) } })
                        }
                        if (demo != null) DropdownMenuItem(text = { Text("End demo", color = Palette.hot) }, onClick = { menu = false; model.stopDemo() })
                    }
                }
            }
        }
        Box(Modifier.align(Alignment.Center)) { center() }
        Row(Modifier.align(Alignment.CenterEnd), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (openABRP != null) IconButton(openABRP, Modifier.size(36.dp)) {
                Icon(Icons.Default.Navigation, "Open A Better Route Planner", Modifier.size(20.dp), tint = Palette.drive)
            }
            if (demo == null && !model.dashboardStreaming && model.transport.isReady && hasMap) {
                Button({ scope.launch { try { model.startDashboardStream(); onError(null) } catch (e: Exception) { onError(e.message) } } },
                    Modifier.height(36.dp), enabled = model.elm.mode != Elm327.Mode.BUSY,
                    contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 14.dp)) { Text("Go live", fontSize = 13.sp) }
            }
            Box(pill.height(36.dp), contentAlignment = Alignment.Center) { ConnectionButton(model) }
        }
    }
}

/** The live or demo control alone, for the one-row header. */
@Composable
private fun CompactStreamControl(model: AppModel, onMenu: (Boolean) -> Unit, onError: (String?) -> Unit) {
    val scope = model.scope
    var menu by remember { mutableStateOf(false) }
    LaunchedEffect(menu) { onMenu(menu) }
    androidx.compose.runtime.DisposableEffect(Unit) { onDispose { onMenu(false) } }
    val demo = model.demo
    when {
        demo != null -> Box {
            TextButton({ menu = true }) { Text("▶ Demo · ${demo.label}", color = Palette.yellow, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1) }
            DropdownMenu(menu, { menu = false }) {
                DemoBus.Scenario.entries.forEach { sc ->
                    DropdownMenuItem(text = { Text(sc.label) }, enabled = sc != demo, onClick = { menu = false; scope.launch { model.startDemo(sc) } })
                }
                DropdownMenuItem(text = { Text("End demo", color = Palette.hot) }, onClick = { menu = false; model.stopDemo() })
            }
        }
        model.dashboardStreaming -> Row(verticalAlignment = Alignment.CenterVertically) {
            LiveIndicator(model)
            Spacer(Modifier.width(8.dp))
            OutlinedButton({ scope.launch { model.stopStreaming() } }) { Text("Stop") }
        }
        model.transport.isReady -> Button({
            scope.launch { try { model.startDashboardStream(); onError(null) } catch (e: Exception) { onError(e.message) } }
        }, enabled = model.elm.mode != Elm327.Mode.BUSY) { Text("Go live") }
        else -> Box {
            OutlinedButton({ menu = true }) { Text("Demo") }
            DemoMenu(model, menu) { menu = false }
        }
    }
}

/** The demo's virtual throttle, brake and hazards. Signals are tapped beside the speed,
 *  and the bike is leaned by dragging it on the tilt page. */
@Composable
private fun DemoRiderControls(bus: DemoBus, showHint: Boolean = true) {
    Column(Modifier.fillMaxWidth().background(Palette.yellow.copy(alpha = 0.06f), RoundedCornerShape(14.dp)).padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Segmented(listOf(false to "Scripted ride", true to "Throttle"), bus.manual) { bus.manual = it }
        val hazards: @Composable () -> Unit = {
            OutlinedIconButton({ bus.toggleHazards() }) {
                Icon(Icons.Default.Warning, "Hazard lights", tint = if (bus.leftSignal && bus.rightSignal) Palette.high else Palette.dim)
            }
        }
        if (bus.manual) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.Bolt, null, tint = Palette.drive)
                Slider(bus.throttle.toFloat(), { bus.throttle = it.toDouble() }, Modifier.weight(1f).padding(horizontal = 8.dp)
                    .semantics { contentDescription = "Throttle" })
                Text("%.0f%%".format(bus.throttle * 100), fontWeight = FontWeight.SemiBold, modifier = Modifier.width(48.dp), textAlign = TextAlign.End)
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Box(Modifier.weight(1f).heightIn(min = 44.dp)
                    .background(Palette.hot.copy(alpha = if (bus.braking) 0.9f else 0.18f), RoundedCornerShape(12.dp))
                    .pointerInput(bus) {
                        awaitEachGesture {
                            awaitFirstDown()
                            bus.braking = true; bus.throttle = 0.0
                            waitForUpOrCancellation()
                            bus.braking = false
                        }
                    }, contentAlignment = Alignment.Center) {
                    Text("Hold to brake", color = if (bus.braking) Color.White else Palette.hot, fontWeight = FontWeight.Bold)
                }
                OutlinedButton({ bus.throttle = 0.0 }) { Text("Close") }
                hazards()
            }
        } else {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Footnote("The bike rides itself. Switch to Throttle to ride it.", modifier = Modifier.weight(1f))
                hazards()
            }
        }
        if (showHint) Footnote("Tap beside the speed to signal. Drag the bike on the tilt page to lean it.")
    }
}

@Composable
private fun StreamControl(model: AppModel, onError: (String?) -> Unit) {
    val scope = rememberCoroutineScope()
    var demoMenu by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        val demo = model.demo
        when {
            demo != null -> {
                Text("▶ Demo · ${demo.label}", color = Palette.yellow, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                Box {
                    OutlinedButton({ demoMenu = true }) { Text("Switch") }
                    DemoMenu(model, demoMenu) { demoMenu = false }
                }
                Spacer(Modifier.width(8.dp))
                OutlinedButton({ model.stopDemo() }) { Text("End demo") }
            }
            model.dashboardStreaming -> {
                LiveIndicator(model)
                Spacer(Modifier.weight(1f))
                OutlinedButton({ scope.launch { model.stopStreaming() } }) { Text("Stop") }
            }
            else -> {
                Footnote(if (model.transport.isReady) "Dongle connected" else "Dongle not connected", modifier = Modifier.weight(1f))
                Button({
                    scope.launch {
                        try { model.startDashboardStream(); onError(null) } catch (e: Exception) { onError(e.message) }
                    }
                }, enabled = model.transport.isReady && model.elm.mode != Elm327.Mode.BUSY) { Text("Go live") }
                if (!model.transport.isReady) {
                    Spacer(Modifier.width(8.dp))
                    Box {
                        OutlinedButton({ demoMenu = true }) { Text("Demo") }
                        DemoMenu(model, demoMenu) { demoMenu = false }
                    }
                }
            }
        }
    }
}

@Composable
private fun DemoMenu(model: AppModel, expanded: Boolean, onClose: () -> Unit) {
    val scope = rememberCoroutineScope()
    DropdownMenu(expanded, onClose) {
        DemoBus.Scenario.entries.forEach { sc ->
            DropdownMenuItem(text = { Text(sc.label) }, onClick = { onClose(); scope.launch { model.startDemo(sc) } })
        }
    }
}

@Composable
private fun LiveIndicator(model: AppModel) {
    val pulse by rememberInfiniteTransition(label = "live").animateFloat(0.35f, 1f, infiniteRepeatable(tween(900), RepeatMode.Reverse), label = "pulse")
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(8.dp).alpha(pulse).background(Palette.drive, CircleShape))
        Spacer(Modifier.width(6.dp))
        Text("Live", color = Palette.drive, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
        Spacer(Modifier.width(6.dp))
        Footnote("${f0(model.frames.framesPerSecond)} fps")
    }
}

// Building blocks

@Composable
private fun BatteryBar(soc: Double?, height: Int = 80) {
    val f = ((soc ?: 0.0) / 100).coerceIn(0.0, 1.0).toFloat()
    val fill = when { (soc ?: 100.0) < 15 -> Palette.hot; (soc ?: 100.0) < 30 -> Palette.high; else -> Palette.drive }
    Row(Modifier.fillMaxWidth().height(height.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.weight(1f).fillMaxHeight().border(3.dp, Color.White.copy(alpha = 0.3f), RoundedCornerShape(14.dp)).padding(if (height < 70) 5.dp else 6.dp)) {
            Box(Modifier.fillMaxHeight().fillMaxWidth(f).background(fill, RoundedCornerShape(10.dp)))
            Text(soc?.let { "${f0(it)}%" } ?: "–", Modifier.align(Alignment.Center), fontSize = if (height < 70) 26.sp else 40.sp, fontWeight = FontWeight.Black)
        }
        Spacer(Modifier.width(4.dp))
        Box(Modifier.width(8.dp).height(30.dp).background(Color.White.copy(alpha = 0.3f), RoundedCornerShape(3.dp)))
    }
}

/** The battery bar, tapped to match it to the dash. A hint says so until it's been opened or dismissed once. */
@Composable
private fun BatteryBlock(model: AppModel, height: Int = 80) {
    var hintDone by Prefs.bool("soc.matchHintDone", false)
    var matching by remember { mutableStateOf(false) }
    val soc = model.signals.value(SignalRole.SOC)
    fun open() {
        // A stray touch while riding shouldn't cover the dash.
        if (model.demo == null && (model.currentSpeedKmh ?: 0.0) >= 5) return
        hintDone = true; matching = true
    }
    Column {
        Box(Modifier.clickable(onClickLabel = "Match it to the bike's dash") { open() }) { BatteryBar(soc, height) }
        if (!hintDone && soc != null) Row(verticalAlignment = Alignment.CenterVertically) {
            Footnote("Doesn't match your dash? Tap the battery.", modifier = Modifier.weight(1f).clickable { open() }.padding(vertical = 8.dp))
            IconButton({ hintDone = true }, Modifier.size(36.dp)) { Icon(Icons.Default.Close, "Dismiss hint", Modifier.size(16.dp), tint = Palette.dim) }
        }
    }
    if (matching) MatchDashDialog(model) { matching = false }
}

@Composable
private fun PowerBar(kw: Double?, maxDrive: Double = 110.0, maxRegen: Double = 40.0) {
    Canvas(Modifier.fillMaxWidth().height(10.dp).padding(horizontal = 8.dp)) {
        val w = size.width
        val zero = w * (maxRegen / (maxDrive + maxRegen)).toFloat()
        val p = kw ?: 0.0
        drawRoundRect(Color.White.copy(alpha = 0.1f), cornerRadius = androidx.compose.ui.geometry.CornerRadius(size.height / 2))
        val len = if (p >= 0) (w - zero) * (p / maxDrive).coerceAtMost(1.0).toFloat() else zero * (-p / maxRegen).coerceAtMost(1.0).toFloat()
        drawRect(if (p >= 0) Palette.drive else Palette.regen, topLeft = Offset(if (p >= 0) zero else zero - len, 0f),
            size = androidx.compose.ui.geometry.Size(len, size.height))
        drawRect(Color.White.copy(alpha = 0.6f), topLeft = Offset(zero - 1, 0f), size = androidx.compose.ui.geometry.Size(2f, size.height))
    }
}

@Composable
private fun CellPanel(model: AppModel) {
    val s = model.signals
    var useF by Prefs.bool("useFahrenheit", false)
    val lo = s.value(SignalRole.CELL_MIN); val hi = s.value(SignalRole.CELL_MAX)
    val spread = if (lo != null && hi != null) (hi - lo) * 1000 else null
    fun temp(c: Double?) = c?.let { Units.temperature(it, useF) } ?: "–"
    Card {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Readout(spread?.let { f0(it) } ?: "–", "mV", 52.sp,
                    color = when { spread == null -> Color.White; spread < 20 -> Palette.drive; spread < 50 -> Palette.yellow; else -> Palette.high })
                Footnote("cell spread")
            }
            Spacer(Modifier.width(16.dp))
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                CellLine("Low", s.value(SignalRole.CELL_MIN_INDEX), lo, Palette.low)
                CellLine("High", s.value(SignalRole.CELL_MAX_INDEX), hi, Palette.high)
                s.value(SignalRole.CELL_AVG)?.let { Footnote("Avg %.3f V".format(it)) }
            }
        }
        Spacer(Modifier.height(14.dp))
        Row {
            Stat("Battery low", temp(s.value(SignalRole.BATTERY_TEMP_LOW)), Palette.low, onTap = { useF = !useF })
            Stat("Battery high", temp(s.value(SignalRole.BATTERY_TEMP)), Palette.high, onTap = { useF = !useF })
            Stat("Motor", temp(s.value(SignalRole.MOTOR_TEMP)), onTap = { useF = !useF })
        }
    }
}

@Composable
private fun CellLine(title: String, index: Double?, volts: Double?, color: Color) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(title, color = Palette.dim, fontSize = 12.sp, modifier = Modifier.width(34.dp))
        Text(index?.let { "#${f0(it)}" } ?: "#–", color = Palette.dim, fontSize = 15.sp)
        Spacer(Modifier.width(8.dp))
        Text(volts?.let { "%.3f V".format(it) } ?: "–", color = color, fontSize = 20.sp, fontWeight = FontWeight.Bold)
    }
}

@Composable
private fun RangeRow(model: AppModel) {
    val s = model.signals
    var useMiles by Prefs.bool("useMiles", false)
    val conservative by Prefs.bool("range.conservative", false)
    val basis by Prefs.string("range.basis", "recent")
    val fixedKmh by Prefs.double("range.speedKmh", 110.0)
    val reserve by Prefs.double("range.reserve", 10.0)
    fun km(v: Double) = if (useMiles) "%.0f mi".format(v / 1.609344) else "%.0f km".format(v)
    val consumption = s.value(SignalRole.CONSUMPTION)?.takeIf { it > 0 && it < 60 }?.let {
        if (useMiles) "%.0f Wh/mi".format(it * 10 * 1.609344) else "%.1f kWh/100".format(it)
    } ?: "–"
    Row {
        if (conservative) {
            val e = model.remainingKWh
            val speed = if (basis == "fixed") fixedKmh else model.recent.avgMovingSpeedKmh ?: fixedKmh
            val r = e?.let { RangeEstimator.estimate(it, speed, model.recent.whPerKm, reserve)?.km }
            Stat("Range (safe)", r?.let { km(it) } ?: "–", onTap = { useMiles = !useMiles })
        } else {
            Stat("Range", s.value(SignalRole.RANGE)?.let { km(it) } ?: "–", onTap = { useMiles = !useMiles })
        }
        Stat("Consumption", consumption, Palette.regen)
        Stat("Odometer", s.value(SignalRole.ODOMETER)?.let { km(it) } ?: "–", onTap = { useMiles = !useMiles })
    }
}

// Ride view

/** The swipe pages that are turned on, speed first. */
@Composable
private fun ridePages(): List<String> {
    val tripPage by Prefs.bool("ride.tripPage", true)
    val tiltPage by Prefs.bool("ride.tiltPage", true)
    val countersPage by Prefs.bool("ride.countersPage", true)
    val pageOrder by Prefs.string("ride.pageOrder", "")
    val on = mapOf("trip" to tripPage, "counters" to countersPage, "tilt" to tiltPage)
    return listOf("speed") + RideLayout.ordered(pageOrder, RideLayout.pages).filter { on[it] == true }
}

@Composable
private fun PageDots(pager: PagerState, large: Boolean = false) {
    val scope = rememberCoroutineScope()
    Row(horizontalArrangement = Arrangement.Center) {
        repeat(pager.pageCount) { i ->
            val sel = i == pager.currentPage
            val tap = Modifier.clickable { scope.launch { pager.animateScrollToPage(i) } }
            Box((if (large) tap.height(36.dp).padding(horizontal = 8.dp) else Modifier.padding(horizontal = 4.dp)), contentAlignment = Alignment.Center) {
                Box(Modifier.width(if (sel) 22.dp else 8.dp).height(8.dp)
                    .background(if (sel) Color.White else Palette.dim.copy(alpha = 0.5f), CircleShape)
                    .then(if (large) Modifier else tap))
            }
        }
    }
}

@Composable
private fun RideDash(model: AppModel, pages: List<String>, pager: PagerState, landscape: LandscapeExtras? = null) {
    val columns by Prefs.int("landscape.columns", 2)
    var editing by rememberSaveable { mutableStateOf(false) }
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        val banner = model.batteryAlerts.message ?: model.counters.dueMessage
        if (banner != null) {
            Row(Modifier.fillMaxWidth().background(Palette.yellow, RoundedCornerShape(24.dp)).clickable {
                if (model.batteryAlerts.message != null) model.batteryAlerts.message = null else model.counters.dueMessage = null
            }.padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.Notifications, null, tint = Color.Black)
                Spacer(Modifier.width(8.dp))
                Text(banner, color = Color.Black, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
            }
        }
        if (pages.size > 1 && landscape == null) Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { PageDots(pager) }
        HorizontalPager(pager, if (landscape != null) Modifier.fillMaxWidth().weight(1f) else Modifier, pageSpacing = if (landscape != null) 16.dp else 0.dp,
            verticalAlignment = Alignment.Top, beyondViewportPageCount = 0, userScrollEnabled = !editing && !BikeTouch.held) { i ->
            val id = pages.getOrNull(i)
            val content: @Composable () -> Unit = {
                when (id) {
                    "trip" -> TripPage(model)
                    "tilt" -> TiltPage(model)
                    "counters" -> CountersPage(model)
                    else -> SpeedPage(model, editing) { editing = it }
                }
            }
            when {
                landscape == null -> content()
                (id == null || id == "speed") && columns > 1 -> SpeedPage(model, editing, landscape) { editing = it }
                else -> Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    landscape.top(); content(); landscape.bottom()
                }
            }
        }
    }
}

@Composable
private fun SpeedPage(model: AppModel, editing: Boolean, landscape: LandscapeExtras? = null, setEditing: (Boolean) -> Unit) {
    model.tickCount // refresh at 5 Hz
    var layoutOrder by Prefs.string("ride.layout", "")
    var layoutHidden by Prefs.string("ride.layoutHidden", "")
    val pinned by Prefs.string("ride.pinned", "")
    var widths by Prefs.string("ride.sigWidths", "")
    val items = RideLayout.items(layoutOrder, pinned)
    // Landscape with columns has its own layout; one column uses the portrait one.
    val sideways = landscape != null
    var landStored by Prefs.string(LandscapeLayout.KEY, "")
    var landHidden by Prefs.string(LandscapeLayout.HIDDEN_KEY, LandscapeLayout.SAME_AS_PORTRAIT)
    val land = LandscapeLayout.load(landStored, items)
    val hidden = LandscapeLayout.hidden(if (sideways) landHidden else LandscapeLayout.SAME_AS_PORTRAIT, layoutHidden)
    val power = model.currentPowerKW
    var socCheck by remember { mutableStateOf(false) }

    fun toggleHidden(id: String) {
        val h = (if (id in hidden) hidden - id else hidden + id).sorted().joinToString(",")
        if (sideways) landHidden = h else layoutHidden = h
    }
    fun unpin(id: String) = RideLayout.setPinned(RideLayout.pinned().filter { "sig:$it" != id })
    fun move(id: String, delta: Int) {
        if (sideways) { landStored = land.move(id, delta).stored; return }
        val list = items.toMutableList()
        val i = list.indexOf(id); val j = (i + delta).coerceIn(0, list.size - 1)
        if (i < 0 || i == j) return
        list[i] = list[j].also { list[j] = list[i] }
        layoutOrder = list.joinToString(",")
    }

    @Composable
    fun holdable(id: String, modifier: Modifier = Modifier, speedSize: Int = 150, batteryHeight: Int = 80) {
        var menu by remember { mutableStateOf(false) }
        Box(modifier.onHold { menu = true }) {
            RideBlock(model, id, power, speedSize, batteryHeight)
            BlockMenu(model, id, menu, { menu = false }, widths, { widths = it }, onRearrange = { setEditing(true) },
                onHide = { toggleHidden(id) }, onRemove = { unpin(id) }, onCheckSoc = { socCheck = true }, sideways = sideways)
        }
    }

    @Composable
    fun rowView(row: List<String>, speedSize: Int = 150, batteryHeight: Int = 80) {
        if (row.size == 1 && !row[0].startsWith("sig:")) {
            holdable(row[0], Modifier.fillMaxWidth(), speedSize, batteryHeight)
        } else {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                var used = 0f
                row.forEach { id ->
                    val f = 1f / RideLayout.width(id, widths)
                    used += f
                    holdable(id, Modifier.weight(f))
                }
                if (used < 0.999f) Spacer(Modifier.weight(1f - used))
            }
        }
    }
    @Composable
    fun editCard(id: String, i: Int, count: Int) {
        val isHidden = id in hidden
        // In landscape a pinned signal is only hidden there, not unpinned everywhere.
        val unpins = id.startsWith("sig:") && !sideways
        Column(Modifier.fillMaxWidth().background(Color.White.copy(alpha = 0.04f), RoundedCornerShape(14.dp))
            .border(1.dp, Palette.drive.copy(alpha = 0.5f), RoundedCornerShape(14.dp)).padding(10.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(blockName(model, id), fontWeight = FontWeight.SemiBold, fontSize = 14.sp, maxLines = 1,
                    overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                if (id.startsWith("sig:")) {
                    var wMenu by remember { mutableStateOf(false) }
                    Box {
                        TextButton({ wMenu = true }) { Text(widthLabel(RideLayout.width(id, widths))) }
                        DropdownMenu(wMenu, { wMenu = false }) {
                            (1..4).forEach { n -> DropdownMenuItem(text = { Text(widthLabel(n)) }, onClick = { widths = RideLayout.setWidth(n, id, widths); wMenu = false }) }
                        }
                    }
                }
                IconButton({ move(id, -1) }, enabled = i > 0) { Icon(Icons.Default.ArrowUpward, "Move up") }
                IconButton({ move(id, 1) }, enabled = i < count - 1) { Icon(Icons.Default.ArrowDownward, "Move down") }
                if (sideways) {
                    val onLeft = id in land.left
                    IconButton({ landStored = land.switchSide(id).stored }) {
                        Icon(if (onLeft) Icons.AutoMirrored.Filled.ArrowForward else Icons.AutoMirrored.Filled.ArrowBack,
                            if (onLeft) "Move to the right side" else "Move to the left side")
                    }
                }
                IconButton({ if (unpins) unpin(id) else toggleHidden(id) }) {
                    Icon(if (unpins) Icons.Default.Close else if (isHidden) Icons.Default.VisibilityOff else Icons.Default.Visibility,
                        if (unpins) "Remove" else if (isHidden) "Show" else "Hide")
                }
            }
            Box(Modifier.fillMaxWidth().heightIn(min = 24.dp).alpha(if (isHidden) 0.25f else 0.8f)) {
                RideBlock(model, id, power, if (sideways) 70 else 150, if (sideways) 52 else 80)
            }
        }
    }

    val rows = RideLayout.rows(items.filter { it !in hidden }, widths)

    if (landscape != null) {
        if (editing) {
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Footnote("Landscape layout. Move blocks with the arrows.", modifier = Modifier.weight(1f))
                    TextButton({ landStored = ""; landHidden = LandscapeLayout.SAME_AS_PORTRAIT }) { Text("Reset") }
                    Button({ setEditing(false) }) { Text("Done") }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(20.dp)) {
                    listOf("Left: stays put" to land.left,
                        (if (land.right.lastOrNull() == "battery") "Right: scrolls, battery stays at the bottom" else "Right: scrolls") to land.right).forEach { (title, side) ->
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            Footnote(title)
                            side.forEachIndexed { i, id -> androidx.compose.runtime.key(id) { editCard(id, i, side.size) } }
                        }
                    }
                }
            }
        } else {
            // The left side stays put, its speed sized to fit the height; the right side scrolls.
            // A battery at the bottom right stays in view below the scrolling part.
            val columns by Prefs.int("landscape.columns", 2)
            val left = RideLayout.rows(land.left.filter { it !in hidden }, widths)
            val visible = land.right.filter { it !in hidden }
            val batteryLast = visible.lastOrNull() == "battery"
            val right = LandscapeLayout.columns(RideLayout.rows(if (batteryLast) visible.dropLast(1) else visible, widths), columns - 1)
            Row(Modifier.fillMaxSize(), horizontalArrangement = Arrangement.spacedBy(20.dp)) {
                if (left.isNotEmpty()) Cockpit(left.size, left.indexOf(listOf("speed")), Modifier.weight(1f).fillMaxHeight()) { i, size ->
                    model.tickCount // this is composed separately, so it has to follow the 5 Hz refresh itself
                    left.getOrNull(i)?.let { rowView(it, speedSize = size, batteryHeight = 52) }
                }
                Column(Modifier.weight(right.size.toFloat()).fillMaxHeight(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(bottom = if (batteryLast) 0.dp else 16.dp),
                        verticalArrangement = Arrangement.spacedBy(14.dp)) {
                        landscape.top()
                        Row(horizontalArrangement = Arrangement.spacedBy(20.dp)) {
                            right.forEach { col ->
                                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                                    col.forEach { rowView(it, speedSize = 100, batteryHeight = 52) }
                                }
                            }
                        }
                        landscape.bottom()
                    }
                    if (batteryLast) Box(Modifier.padding(bottom = 6.dp)) { rowView(listOf("battery"), batteryHeight = 52) }
                }
            }
        }
    } else Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        if (editing) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Footnote((if (landscape == null && !phoneLandscape()) "Portrait layout. " else "") + "Move blocks with the arrows. Tap the eye to hide one.", modifier = Modifier.weight(1f))
                Button({ setEditing(false) }) { Text("Done") }
            }
            items.forEachIndexed { i, id -> editCard(id, i, items.size) }
            TextButton({ layoutOrder = ""; layoutHidden = "" }) { Text("Reset layout") }
        } else {
            // Tablets in landscape keep the normal bars and scroll as one page.
            val wide = LocalConfiguration.current.orientation == android.content.res.Configuration.ORIENTATION_LANDSCAPE && !phoneLandscape()
            val columns by Prefs.int("landscape.columns", 2)
            if (wide && columns > 1 && rows.size > 1) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    RideLayout.landscapeColumns(rows, columns).forEach { col ->
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(16.dp)) { col.forEach { rowView(it) } }
                    }
                }
            } else {
                rows.forEach { rowView(it) }
            }
        }
    }
    if (socCheck) MatchDashDialog(model) { socCheck = false }
}

/**
 * The fixed left side of the landscape ride screen: rows top to bottom with the biggest speed that fits,
 * spare height split around the speed. With too many blocks for even the smallest, it scrolls.
 */
@Composable
private fun Cockpit(count: Int, speedRow: Int, modifier: Modifier, row: @Composable (Int, Int) -> Unit) {
    androidx.compose.ui.layout.SubcomposeLayout(modifier) { c ->
        val gap = 10.dp.roundToPx()
        val w = c.maxWidth; val h = c.maxHeight
        val loose = androidx.compose.ui.unit.Constraints(minWidth = w, maxWidth = w)
        for (size in listOf(150, 125, 100, 84)) {
            val placed = subcompose(size) { repeat(count) { i -> Box(Modifier.fillMaxWidth()) { row(i, size) } } }.map { it.measure(loose) }
            val spare = h - placed.sumOf { it.height } - gap * (count - 1)
            if (spare < 0) continue
            return@SubcomposeLayout layout(w, h) {
                var y = 0
                placed.forEachIndexed { i, p ->
                    if (i == speedRow) y += spare / 2
                    p.place(0, y)
                    y += p.height + gap
                    if (i == speedRow) y += spare - spare / 2
                }
            }
        }
        val scroll = subcompose("scroll") {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                repeat(count) { i -> Box(Modifier.fillMaxWidth()) { row(i, 84) } }
            }
        }.map { it.measure(c) }
        layout(w, h) { scroll.forEach { it.place(0, 0) } }
    }
}

private fun widthLabel(n: Int) = when (n) { 1 -> "Full"; 2 -> "Half"; 3 -> "Third"; else -> "Quarter" }

private fun blockName(model: AppModel, id: String) =
    if (id.startsWith("sig:")) model.signals.signals.firstOrNull { it.id == id.removePrefix("sig:") }?.name ?: "Signal"
    else RideLayout.name(id)

/** The hold menu on a ride-screen block. */
@Composable
private fun BlockMenu(model: AppModel, id: String, expanded: Boolean, onClose: () -> Unit, widths: String, setWidths: (String) -> Unit,
                      onRearrange: () -> Unit, onHide: () -> Unit, onRemove: () -> Unit, onCheckSoc: () -> Unit = {}, sideways: Boolean = false) {
    var speedSource by Prefs.string("speedSource", "dash")
    DropdownMenu(expanded, onClose) {
        DropdownMenuItem(text = { Text("Rearrange screen") }, leadingIcon = { Icon(Icons.Default.Dashboard, null) },
            onClick = { onClose(); onRearrange() })
        if (id == "battery") {
            DropdownMenuItem(text = { Text("Match battery % to the dash") }, leadingIcon = { Icon(Icons.Default.BatteryChargingFull, null) },
                onClick = { onClose(); onCheckSoc() })
        }
        if (id == "speed") {
            HorizontalDivider()
            AppModel.speedSources.forEach { (k, name) ->
                DropdownMenuItem(text = { Text("Speed from: $name") },
                    leadingIcon = { if (speedSource == k) Icon(Icons.Default.CheckCircle, null) },
                    onClick = { speedSource = k; onClose() })
            }
        }
        if (id.startsWith("sig:")) {
            HorizontalDivider()
            (1..4).forEach { n ->
                DropdownMenuItem(text = { Text("Width: ${widthLabel(n)}") },
                    leadingIcon = { if (RideLayout.width(id, widths) == n) Icon(Icons.Default.CheckCircle, null) },
                    onClick = { setWidths(RideLayout.setWidth(n, id, widths)); onClose() })
            }
            if (sideways) DropdownMenuItem(text = { Text("Hide in landscape") }, leadingIcon = { Icon(Icons.Default.VisibilityOff, null) }, onClick = { onClose(); onHide() })
            DropdownMenuItem(text = { Text("Remove from ride screen") }, onClick = { onClose(); onRemove() })
        } else {
            DropdownMenuItem(text = { Text(if (sideways) "Hide in landscape" else "Hide") }, leadingIcon = { Icon(Icons.Default.VisibilityOff, null) }, onClick = { onClose(); onHide() })
        }
    }
}

/** One rearrangeable block of the speed page. */
@Composable
private fun RideBlock(model: AppModel, id: String, power: Double?, speedSize: Int = 150, batteryHeight: Int = 80) {
    var useMiles by Prefs.bool("useMiles", false)
    when (id) {
        "modes" -> ModeStrip(model)
        "indicators" -> IndicatorBlock(model)
        "speed" -> SpeedBlock(model, speedSize)
        "power" -> Row(Modifier.fillMaxWidth()) {
            val plugged = model.charging.state.session.charging
            Readout(power?.let { f0(abs(it)) } ?: "–",
                if (plugged && (power ?: 0.0) < 0) "kW charging" else if ((power ?: 0.0) < -0.5) "kW regen" else "kW", 44.sp,
                if (plugged) Palette.drive else drawColour(power), Modifier.weight(1f))
            val wh = power?.let { p -> model.currentSpeedKmh?.takeIf { it > 5 }?.let { p * 1000 / it } }
            Readout(wh?.let { f0(abs(if (useMiles) it * 1.609344 else it)) } ?: "–", if (useMiles) "Wh/mi" else "Wh/km", 44.sp,
                drawColour(wh?.let { it / 150 * 50 }), Modifier.weight(1f))
        }
        "powerBar" -> PowerBar(power)
        "peaks" -> Row(verticalAlignment = Alignment.CenterVertically) {
            Stat("Peak", "${f0(model.peakPowerKW)} kW", Palette.high)
            Stat("Peak regen", "${f0(model.peakRegenKW)} kW", Palette.regen)
            IconButton({ model.resetPeaks() }) { Icon(Icons.Default.Refresh, "Reset peaks", tint = Palette.dim) }
        }
        "range" -> RangeRow(model)
        "rangeAtSpeeds" -> RangeAtSpeeds(model)
        "battery" -> BatteryBlock(model, batteryHeight)
        "cells" -> CellPanel(model)
        "spreadLog" -> SpreadRecordCard(model)
        else -> if (id.startsWith("sig:")) {
            val def = model.signals.signals.firstOrNull { it.id == id.removePrefix("sig:") }
            if (def != null) {
                var useF by Prefs.bool("useFahrenheit", false)
                SignalTile(def, model.signals.readings[def.id], useF, useMiles) {
                    if (def.isTemperature) useF = !useF else if (def.hasSwitchableUnit) useMiles = !useMiles
                }
            }
        }
    }
}

@Composable
private fun IndicatorBlock(model: AppModel) {
    val showStand by Prefs.bool("ride.showStand", true)
    val showPark by Prefs.bool("ride.showParkAssist", true)
    val showGo by Prefs.bool("ride.showGo", true)
    // While charging the ride-state frames aren't read and the bike changes them on plug-in: say so.
    val session = model.charging.state.session
    if (session.charging) {
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
            Indicator(if (session == ChargeController.Session.DC) "PLUGGED IN · DC CHARGING" else "PLUGGED IN · AC CHARGING",
                Icons.Default.Power, Palette.drive, nowSec(), showAge = false)
        }
        return
    }
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
        if (showPark && model.parkAssist != AppModel.ParkAssist.OFF) {
            val rev = model.parkAssist == AppModel.ParkAssist.REVERSE
            Indicator(if (rev) "REVERSE" else "CREEP FORWARD", if (rev) Icons.Default.Undo else Icons.Default.SlowMotionVideo,
                if (rev) Palette.high else Palette.yellow, model.substateTime)
        }
        if (showGo && model.inGo && model.parkAssist == AppModel.ParkAssist.OFF && !model.standDown) {
            Indicator("GO", Icons.Default.CheckCircle, Palette.drive, model.standTime)
        }
        if (showStand && model.standDown) Indicator("KICKSTAND DOWN", Icons.Default.Warning, Palette.high, model.standTime)
    }
}

@Composable
private fun SpeedBlock(model: AppModel, speedSize: Int = 150) {
    var useMiles by Prefs.bool("useMiles", false)
    val lockReminder by Prefs.bool("ride.lockReminder", false)
    val throttleCorner by Prefs.string("ride.throttleCorner", "topTrailing")
    val rpmCorner by Prefs.string("ride.rpmCorner", "off")
    val showBlinkers by Prefs.bool("ride.showBlinkers", true)
    val blinkEdge by Prefs.bool("blinker.edge", false)
    val showSource by Prefs.bool("ride.showSpeedSource", true)
    val source by Prefs.string("speedSource", "dash")
    when {
        lockReminder && model.needsLockCheck -> Column(Modifier.padding(vertical = 6.dp).fillMaxWidth().heightIn(min = 150.dp)
            .background(Palette.yellow.copy(alpha = 0.12f), RoundedCornerShape(20.dp))
            .border(2.dp, Palette.yellow.copy(alpha = 0.5f), RoundedCornerShape(20.dp))
            .clickable { model.needsLockCheck = false }.padding(16.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Icon(Icons.Default.Lock, null, tint = Palette.yellow, modifier = Modifier.size(64.dp))
            Text("Disc lock removed?", color = Palette.yellow, fontSize = 22.sp, fontWeight = FontWeight.Black)
            Footnote("Tap to confirm")
        }
        model.idleExpired || model.idleCountdown != null -> Column(Modifier.fillMaxWidth().heightIn(min = 170.dp)
            .background(Palette.high.copy(alpha = 0.12f), RoundedCornerShape(20.dp)).clickable { model.cancelIdle() }.padding(16.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            val c = model.idleCountdown
            if (c != null) {
                Text("$c", color = Palette.high, fontSize = 110.sp, fontWeight = FontWeight.Black)
                Text("Bike idle · tap to keep it on", color = Palette.high, fontWeight = FontWeight.SemiBold)
            } else {
                Icon(Icons.Default.PowerSettingsNew, null, tint = Palette.high, modifier = Modifier.size(72.dp))
                Text("Turn the bike off", color = Palette.high, fontSize = 22.sp, fontWeight = FontWeight.Black)
                Footnote("Parked and idle. Tap to dismiss.")
            }
        }
        else -> Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
            Box(Modifier.fillMaxWidth().clickable { useMiles = !useMiles }) {
                if (showBlinkers && blinkEdge) EdgeFlash(model, Modifier.matchParentSize())
                val kmh = model.currentSpeedKmh
                Readout(kmh?.let { f0(if (useMiles) it / 1.609344 else it) } ?: "–", if (useMiles) "mph" else "km/h", speedSize.sp,
                    modifier = Modifier.fillMaxWidth())
                if (showBlinkers) BlinkerArrows(model, Modifier.matchParentSize())
                for ((corner, align) in listOf("topLeading" to Alignment.TopStart, "topTrailing" to Alignment.TopEnd,
                        "bottomLeading" to Alignment.BottomStart, "bottomTrailing" to Alignment.BottomEnd)) {
                    val throttle = throttleCorner == corner; val rpm = rpmCorner == corner
                    if (!throttle && !rpm) continue
                    Column(Modifier.align(align).padding(6.dp), verticalArrangement = Arrangement.spacedBy(4.dp),
                        horizontalAlignment = if (corner.endsWith("Leading")) Alignment.Start else Alignment.End) {
                        if (throttle) CornerReadout(model.throttlePct?.let { "${f0(it)}%" } ?: "–", "throttle", speedSize < 130)
                        if (rpm) CornerReadout(model.motorRpm?.let { f0(it) } ?: "–", "rpm", speedSize < 130)
                    }
                }
            }
            if (showSource) Footnote(AppModel.speedSources.firstOrNull { it.first == source }?.second?.lowercase() ?: "")
        }
    }
}

/** Set while a finger is on the 3D bike, so its drags don't swipe pages. */
object BikeTouch {
    var held by mutableStateOf(false)
}

/** A small value in a corner of the speed readout, such as throttle % or rpm. */
@Composable
private fun CornerReadout(value: String, label: String, tight: Boolean = false) {
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        val line = androidx.compose.ui.unit.TextUnit.Unspecified
        Text(value, fontSize = if (tight) 17.sp else 20.sp, lineHeight = if (tight) 18.sp else line, fontWeight = FontWeight.Bold)
        Text(label, color = Palette.dim, fontSize = 11.sp, lineHeight = if (tight) 12.sp else line)
    }
}

/** A glow on the signalling side of the speed readout. */
@Composable
private fun EdgeFlash(model: AppModel, modifier: Modifier) {
    val flash by Prefs.bool("blinker.flash", true)
    val b = model.blinker
    val on = b != AppModel.Blinker.OFF && (model.blinkLit || !flash)
    val c = if (b == AppModel.Blinker.HAZARD || model.blinkerAlerts.nagging) Palette.high else Palette.drive
    Row(modifier.clip(RoundedCornerShape(16.dp))) {
        Box(Modifier.fillMaxHeight().width(44.dp).alpha(if (on && (b == AppModel.Blinker.LEFT || b == AppModel.Blinker.HAZARD)) 0.55f else 0f)
            .background(Brush.horizontalGradient(listOf(c, Color.Transparent))))
        Spacer(Modifier.weight(1f))
        Box(Modifier.fillMaxHeight().width(44.dp).alpha(if (on && (b == AppModel.Blinker.RIGHT || b == AppModel.Blinker.HAZARD)) 0.55f else 0f)
            .background(Brush.horizontalGradient(listOf(Color.Transparent, c))))
    }
}

/** "Range at 60 · 90 · 120" (optional). */
@Composable
private fun RangeAtSpeeds(model: AppModel) {
    val enabled by Prefs.bool("range.atSpeeds", false)
    if (!enabled) return
    var useMiles by Prefs.bool("useMiles", false)
    val s1 by Prefs.double("range.atSpeed1", 60.0)
    val s2 by Prefs.double("range.atSpeed2", 90.0)
    val s3 by Prefs.double("range.atSpeed3", 120.0)
    Row {
        listOf(s1, s2, s3).distinct().sorted().forEach { v ->
            Stat("at " + if (useMiles) "%.0f mph".format(v / 1.609344) else "%.0f km/h".format(v),
                model.rangeKm(v)?.let { if (useMiles) "%.0f mi".format(it / 1.609344) else "%.0f km".format(it) } ?: "–",
                onTap = { useMiles = !useMiles })
        }
    }
}

/** Cell spread on record: highest (at rest, under load, today) and, if that log is on, the lowest
 *  at rest (best, today). Tap for the daily history. Hidden when both logs are off. */
@Composable
private fun SpreadRecordCard(model: AppModel) {
    val log = model.spreadLog
    val s = log.store
    val logMax by Prefs.bool("spreadLog.max", true)
    val logMin by Prefs.bool("spreadLog.min", false)
    var history by remember { mutableStateOf(false) }
    if (!logMax && !logMin) return
    Column(Modifier.fillMaxWidth().background(Palette.card, RoundedCornerShape(18.dp)).clickable { history = true }.padding(16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(if (logMax && logMin) "Cell spread" else if (logMax) "Highest cell spread" else "Lowest cell spread",
                fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
            Icon(Icons.Default.ChevronRight, null, tint = Palette.dim)
        }
        if (logMax) {
            if (logMin) Footnote("Highest", modifier = Modifier.padding(top = 6.dp))
            Spacer(Modifier.height(if (logMin) 2.dp else 8.dp))
            Row {
                SpreadEntry("At rest", s.rest, Modifier.weight(1f))
                SpreadEntry("Under load", s.load, Modifier.weight(1f))
                SpreadEntry("Today", log.today, Modifier.weight(1f))
            }
        }
        if (logMin) {
            if (logMax) Footnote("Lowest (at rest)", modifier = Modifier.padding(top = 10.dp))
            Spacer(Modifier.height(if (logMax) 2.dp else 8.dp))
            Row {
                SpreadEntry(if (logMax) "Best" else "Best at rest", s.restMin, Modifier.weight(1f), colour = false)
                SpreadEntry("Today", log.todayMin, Modifier.weight(1f), colour = false)
                Spacer(Modifier.weight(1f))
            }
        }
    }
    if (history) SpreadHistory(model) { history = false }
}

@Composable
private fun SpreadEntry(title: String, e: io.github.shotnine.energican.model.CellSpreadLog.Entry?, modifier: Modifier, colour: Boolean = true) {
    Column(modifier) {
        Footnote(title)
        Text(e?.let { "${f0(it.mv)} mV" } ?: "–", fontSize = 20.sp, fontWeight = FontWeight.Bold,
            color = e?.takeIf { colour }?.let { if (it.mv >= 50) Palette.hot else if (it.mv >= 25) Palette.high else Color.White } ?: Color.White)
        e?.let { Footnote(DateFormat.getDateInstance(DateFormat.SHORT).format(Date(it.date))) }
    }
}

@Composable
private fun SpreadHistory(model: AppModel, onClose: () -> Unit) {
    val log = model.spreadLog
    val logMax by Prefs.bool("spreadLog.max", true)
    val logMin by Prefs.bool("spreadLog.min", false)
    var confirmReset by remember { mutableStateOf(false) }
    fun line(e: io.github.shotnine.energican.model.CellSpreadLog.Entry) = listOfNotNull(e.context, e.soc?.let { "${f0(it)} %" },
        e.powerKW?.let { "${f0(it)} kW" }, DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(e.date))).joinToString(" · ")
    androidx.compose.material3.AlertDialog(
        onDismissRequest = onClose,
        title = { Text("Cell spread") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (logMax) {
                    Text("Highest", fontWeight = FontWeight.SemiBold)
                    listOf("At rest" to log.store.rest, "Under load" to log.store.load).forEach { (t, e) ->
                        Row { Text(t, Modifier.weight(1f)); Text(e?.let { "${f0(it.mv)} mV" } ?: "–", fontWeight = FontWeight.Bold) }
                        e?.let { Footnote(line(it)) }
                    }
                    Footnote("At rest = under 2 kW in or out. Under load the spread widens with voltage sag and doesn't mean imbalance. A reading only counts if it held for two samples.")
                    HorizontalDivider()
                    Text("Highest each day", fontWeight = FontWeight.SemiBold)
                    if (log.store.daily.isEmpty()) Footnote("Nothing recorded yet.")
                    log.store.daily.forEach { e ->
                        Row {
                            Text(DateFormat.getDateInstance(DateFormat.MEDIUM).format(Date(e.date)), Modifier.weight(1f))
                            Text("${f0(e.mv)} mV", fontWeight = FontWeight.Bold)
                        }
                    }
                }
                if (logMin) {
                    if (logMax) HorizontalDivider()
                    Text("Lowest", fontWeight = FontWeight.SemiBold)
                    Row { Text("Best at rest", Modifier.weight(1f)); Text(log.store.restMin?.let { "${f0(it.mv)} mV" } ?: "–", fontWeight = FontWeight.Bold) }
                    log.store.restMin?.let { Footnote(line(it)) }
                    Footnote("Only counted at rest (under 2 kW in or out), and only if it held for two samples. A low spread after a full charge shows the pack is well balanced.")
                    HorizontalDivider()
                    Text("Lowest each day (at rest)", fontWeight = FontWeight.SemiBold)
                    if (log.store.dailyMin.isEmpty()) Footnote("Nothing recorded yet.")
                    log.store.dailyMin.forEach { e ->
                        Row {
                            Text(DateFormat.getDateInstance(DateFormat.MEDIUM).format(Date(e.date)), Modifier.weight(1f))
                            Text("${f0(e.mv)} mV", fontWeight = FontWeight.Bold)
                        }
                    }
                }
            }
        },
        confirmButton = { TextButton(onClose) { Text("Done") } },
        dismissButton = { TextButton({ confirmReset = true }) { Text("Reset", color = Palette.hot) } },
    )
    if (confirmReset) Confirm("Reset cell spread records?", "Clears the records and the daily history.", "Reset", true, { confirmReset = false }) { log.reset() }
}

/** Regen green, draw orange (red when hard); each optional. Input is kW-equivalent. */
@Composable
private fun drawColour(kw: Double?): Color {
    val regenGreen by Prefs.bool("ride.regenGreen", true)
    val drawWarm by Prefs.bool("ride.drawWarm", true)
    if (kw == null) return Color.White
    if (kw < -0.5) return if (regenGreen) Palette.drive else Color.White
    if (kw > 0.5 && drawWarm) return if (kw >= 50) Palette.hot else Palette.high
    return Color.White
}

@Composable
private fun Indicator(text: String, icon: ImageVector, color: Color, since: Double, showAge: Boolean = true) {
    val ageOn by Prefs.bool("ride.showAge", true)
    val showAge = showAge && ageOn
    Row(Modifier.padding(top = 6.dp).background(color, CircleShape).padding(horizontal = 14.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, tint = Color.Black, modifier = Modifier.size(18.dp))
        Spacer(Modifier.width(6.dp))
        Text(text, color = Color.Black, fontWeight = FontWeight.Black, fontSize = 15.sp)
        if (showAge) {
            val age = maxOf(0.0, nowSec() - since)
            Spacer(Modifier.width(6.dp))
            Text(if (age < 60) "(${age.toInt()} s)" else "(${(age / 60).toInt()} min)", color = Color.Black.copy(alpha = 0.7f),
                fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}

/** Turn-signal arrows either side of the speed, flashing with the click sound; orange and bigger when forgotten. */
@Composable
private fun BlinkerArrows(model: AppModel, modifier: Modifier) {
    val flash by Prefs.bool("blinker.flash", true)
    val b = model.blinker
    val lit = model.blinkLit || !flash
    val forgotten = b != AppModel.Blinker.HAZARD && model.blinkerAlerts.nagging && model.blinkerAlerts.nagVisual
    val color = if (b == AppModel.Blinker.HAZARD || forgotten) Palette.high else Palette.drive
    val left = b == AppModel.Blinker.LEFT || b == AppModel.Blinker.HAZARD
    val right = b == AppModel.Blinker.RIGHT || b == AppModel.Blinker.HAZARD
    val sz = if (forgotten) 44.dp else 32.dp
    // In the riding demo, each side works the bike's signal switch.
    val bus = model.demoBus.takeIf { model.demo == DemoBus.Scenario.RIDING }
    @Composable
    fun side(isLeft: Boolean, on: Boolean) {
        val alpha = if (on) (if (lit) 1f else 0.15f) else if (bus != null) 0.12f else 0f
        val c = if (on) color else Color.White
        if (bus != null) {
            Box(Modifier.width(56.dp).fillMaxHeight().clickable { bus.toggleSignal(isLeft) }
                .semantics { contentDescription = if (isLeft) "Left signal" else "Right signal" }, contentAlignment = Alignment.Center) {
                Triangle(isLeft, c, sz, alpha)
            }
        } else Triangle(isLeft, c, sz, alpha)
    }
    Row(modifier.padding(horizontal = 2.dp), verticalAlignment = Alignment.CenterVertically) {
        side(true, left)
        Spacer(Modifier.weight(1f))
        side(false, right)
    }
}

@Composable
private fun Triangle(pointLeft: Boolean, color: Color, size: androidx.compose.ui.unit.Dp, alpha: Float) {
    Canvas(Modifier.size(size).alpha(alpha)) {
        val p = Path().apply {
            if (pointLeft) { moveTo(0f, this@Canvas.size.height / 2); lineTo(this@Canvas.size.width, 0f); lineTo(this@Canvas.size.width, this@Canvas.size.height) }
            else { moveTo(this@Canvas.size.width, this@Canvas.size.height / 2); lineTo(0f, 0f); lineTo(0f, this@Canvas.size.height) }
            close()
        }
        drawPath(p, color)
    }
}

@Composable
private fun TripPage(model: AppModel) {
    model.tickCount
    var useMiles by Prefs.bool("useMiles", false)
    var confirmReset by remember { mutableStateOf(false) }
    val s = model.signals
    val odo = s.value(SignalRole.ODOMETER)
    val t = model.trip
    fun cons(v: Double?) = v?.let { f1(if (useMiles) it * 1.609344 else it) + if (useMiles) " /100mi" else " /100km" } ?: "–"
    fun dist(km: Double?, d: Int = 0) = km?.let { "%.${d}f ".format(if (useMiles) it / 1.609344 else it) + if (useMiles) "mi" else "km" } ?: "–"
    val instant = model.currentPowerKW?.let { p -> model.currentSpeedKmh?.takeIf { it > 5 }?.let { p * 1000 / it / 10 } }
    val toggle = { useMiles = !useMiles }
    Card(Modifier.background(Color.White.copy(alpha = 0.04f), RoundedCornerShape(18.dp))) {
        Column(verticalArrangement = Arrangement.spacedBy(18.dp)) {
            Row {
                Text(DateFormat.getTimeInstance(DateFormat.SHORT).format(Date()), fontSize = 22.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                Text(s.value(SignalRole.SOC)?.let { "${f0(it)} %" } ?: "–", fontSize = 22.sp, fontWeight = FontWeight.Bold, color = Palette.drive)
            }
            Column(Modifier.fillMaxWidth().background(Palette.card, RoundedCornerShape(16.dp)).padding(12.dp)) {
                Footnote(if (useMiles) "kWh/100 mi" else "kWh/100 km")
                ConsumptionGraph(t.graph.map { if (useMiles) it * 1.609344 else it })
            }
            Row { Stat("Now", cons(instant)); Stat("Average", cons(t.avgKWhPer100(odo)), Palette.drive) }
            Row {
                Stat("Torque", model.torqueNm?.let { if (useMiles) "%.0f lb·ft".format(it * 0.737562) else "%.0f Nm".format(it) } ?: "–", onTap = toggle)
                Stat("Power", model.currentPowerKW?.let { "${f0(it)} kW" } ?: "–")
                Stat("Throttle", model.throttlePct?.let { "${f0(it)} %" } ?: "–")
            }
            Row {
                Stat("Since charge", dist(t.sinceCharge(odo)), onTap = toggle)
                Stat("This ride", dist(t.thisRide(odo)), onTap = toggle)
                Stat("Last ride", dist(t.lastRideKm), onTap = toggle)
            }
            Row {
                Stat("Trip  ↺", dist(t.trip(odo), 1), onLongPress = { confirmReset = true })
                Stat("Odometer", dist(odo), onTap = toggle)
            }
            Footnote("Long-press Trip to reset it. These are the app's own counters, kept from the odometer, so they only count while the app is connected.",
                align = TextAlign.Center, modifier = Modifier.fillMaxWidth())
        }
    }
    if (confirmReset) Confirm("Reset trip?", "Sets the trip distance and energy back to zero.", "Reset trip", true, { confirmReset = false }) { model.resetTrip() }
}

@Composable
private fun ConsumptionGraph(points: List<Double>) {
    if (points.size < 2) {
        Box(Modifier.fillMaxWidth().height(90.dp), contentAlignment = Alignment.Center) { Footnote("Builds up as you ride") }
        return
    }
    Canvas(Modifier.fillMaxWidth().height(90.dp)) {
        val top = maxOf(10.0, (points.maxOrNull() ?: 10.0) * 1.1)
        val bottom = minOf(0.0, points.minOrNull() ?: 0.0)
        val span = top - bottom
        val step = size.width / (points.size - 1)
        fun y(v: Double) = (size.height * (1 - (v - bottom) / span)).toFloat()
        if (bottom < 0) drawLine(Palette.dim.copy(alpha = 0.4f), Offset(0f, y(0.0)), Offset(size.width, y(0.0)), 1f,
            pathEffect = PathEffect.dashPathEffect(floatArrayOf(8f, 8f)))
        val path = Path()
        points.forEachIndexed { i, v -> if (i == 0) path.moveTo(0f, y(v)) else path.lineTo(i * step, y(v)) }
        drawPath(path, Palette.drive, style = Stroke(width = 4f, join = StrokeJoin.Round))
    }
}

@Composable
private fun TiltPage(model: AppModel) {
    model.tickCount
    var maxLeft by remember { mutableDoubleStateOf(0.0) }
    var maxRight by remember { mutableDoubleStateOf(0.0) }
    val tilt3D by Prefs.bool("ride.tilt3D", true)
    var held by remember { mutableStateOf<Pair<Double, Double>?>(null) }
    var yaw by remember { mutableDoubleStateOf(150.0) }   // from behind, a little left: lean right shows as right
    val bus = model.demoBus.takeIf { model.demo == DemoBus.Scenario.RIDING }
    val roll = held?.first ?: model.rollDeg; val pitch = held?.second ?: model.pitchDeg
    LaunchedEffect(roll) { val r = roll ?: 0.0; if (-r > maxLeft) maxLeft = -r; if (r > maxRight) maxRight = r }
    Card {
        Column(verticalArrangement = Arrangement.spacedBy(22.dp)) {
            if (tilt3D) {
                // Eases toward each ~10 Hz reading; follows the finger exactly while dragging.
                val spec = if (held != null) snap<Float>() else tween<Float>(120)
                val shownRoll by animateFloatAsState((roll ?: 0.0).toFloat(), spec, label = "roll")
                val shownPitch by animateFloatAsState((pitch ?: 0.0).toFloat(), spec, label = "pitch")
                var drag by remember { mutableStateOf(Offset.Zero) }
                Box(Modifier.fillMaxWidth().height(230.dp).pointerInput(Unit) {
                    // While a finger is on the bike, the pager doesn't swipe pages.
                    awaitEachGesture {
                        awaitFirstDown(requireUnconsumed = false, pass = androidx.compose.ui.input.pointer.PointerEventPass.Initial)
                        BikeTouch.held = true
                        try {
                            do { val e = awaitPointerEvent(androidx.compose.ui.input.pointer.PointerEventPass.Initial) }
                            while (e.changes.any { it.pressed })
                        } finally { BikeTouch.held = false }
                    }
                }.pointerInput(bus) {
                    // Outside the demo only sideways drags turn the view, so the page still scrolls.
                    if (bus == null) detectHorizontalDragGestures { change, dx -> change.consume(); yaw -= dx / density / 2 }
                    // Demo: one finger leans and pitches. A second finger turns the view instead (twist, or
                    // slide both sideways) and pauses lean/pitch until every finger lifts.
                    else awaitEachGesture {
                        awaitFirstDown(requireUnconsumed = false)
                        drag = Offset.Zero
                        var twoFinger = false
                        while (true) {
                            val e = awaitPointerEvent()
                            val down = e.changes.filter { it.pressed }
                            if (down.isEmpty()) break
                            if (down.size >= 2 && !twoFinger) {
                                twoFinger = true
                                bus.leanOverride = null; bus.pitchOverride = null; held = null
                            }
                            if (twoFinger) {
                                if (down.size >= 2) {
                                    yaw -= e.calculateRotation() * 1.5 + e.calculatePan().x / density / 2
                                }
                            } else {
                                drag += e.calculatePan()
                                val r = (drag.x / density / 2.5).coerceIn(-60.0, 60.0)
                                val p = (drag.y / density / 12.0).coerceIn(-10.0, 10.0)
                                held = r to p
                                bus.leanOverride = r; bus.pitchOverride = p
                            }
                            e.changes.forEach { it.consume() }
                        }
                        bus.leanOverride = null; bus.pitchOverride = null; held = null
                    }
                }) {
                    Bike3D(shownRoll.toDouble(), shownPitch.toDouble(), yaw, Modifier.matchParentSize())
                }
                Footnote(if (bus != null) "Drag to lean and pitch · two fingers to turn the view" else "Drag to turn the view",
                    align = TextAlign.Center, modifier = Modifier.fillMaxWidth().padding(top = 0.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    Gauge("Roll", roll, roll?.let { if (it < -0.5) "left" else if (it > 0.5) "right" else "level" }, Modifier.weight(1f), null)
                    Gauge("Pitch", pitch, pitch?.let { if (it > 0.5) "nose down" else if (it < -0.5) "nose up" else "level" }, Modifier.weight(1f), null)
                }
            } else
            Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                Gauge("Roll", roll, roll?.let { if (it < -0.5) "left" else if (it > 0.5) "right" else "level" }, Modifier.weight(1f)) {
                    Box(Modifier.rotate((roll ?: 0.0).toFloat()).width(22.dp).height(96.dp).background(Palette.drive, RoundedCornerShape(10.dp))) {
                        Box(Modifier.align(Alignment.TopCenter).padding(top = 12.dp).size(12.dp).background(Color.Black, CircleShape))
                    }
                }
                Gauge("Pitch", pitch, pitch?.let { if (it > 0.5) "nose down" else if (it < -0.5) "nose up" else "level" }, Modifier.weight(1f)) {
                    Canvas(Modifier.size(100.dp, 60.dp).rotate((pitch ?: 0.0).toFloat())) {
                        val r = 15.dp.toPx(); val cy = size.height * 0.65f
                        drawCircle(Palette.high, r, Offset(size.width / 2 - 35.dp.toPx(), cy), style = Stroke(5.dp.toPx()))
                        drawCircle(Palette.high, r, Offset(size.width / 2 + 35.dp.toPx(), cy), style = Stroke(5.dp.toPx()))
                        drawRoundRect(Palette.high, Offset(size.width / 2 - 42.dp.toPx(), cy - 18.dp.toPx()),
                            androidx.compose.ui.geometry.Size(84.dp.toPx(), 8.dp.toPx()), androidx.compose.ui.geometry.CornerRadius(4.dp.toPx()))
                    }
                }
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Stat("Max left", "${f0(maxLeft)}°", Palette.low)
                Stat("Max right", "${f0(maxRight)}°", Palette.low)
                IconButton({ maxLeft = 0.0; maxRight = 0.0 }) { Icon(Icons.Default.Refresh, "Reset maximums", tint = Palette.dim) }
            }
            Footnote("From the bike's accelerometer, not a gyroscope: good for slopes, the side stand and braking or acceleration (pitch), but in a steady corner roll reads close to level because the bike leans into the turn.",
                align = TextAlign.Center, modifier = Modifier.fillMaxWidth())
        }
    }
}

@Composable
private fun Gauge(title: String, value: Double?, label: String?, modifier: Modifier, art: (@Composable () -> Unit)?) {
    Column(modifier.background(Palette.card, RoundedCornerShape(16.dp)).padding(vertical = 12.dp), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(title, color = Palette.dim, fontWeight = FontWeight.SemiBold)
        if (art != null) Box(Modifier.height(120.dp), contentAlignment = Alignment.Center) { art() }
        Readout(value?.let { f1(abs(it)) } ?: "–", "°", 48.sp)
        Footnote(label ?: " ")
    }
}

/** Ride mode and regen chips; menus when mode controls are on. */
@Composable
private fun ModeStrip(model: AppModel) {
    val modes = model.modes
    val m = model.rideModes
    val stale = nowSec() - m.time > 20
    val scope = rememberCoroutineScope()
    var rideMenu by remember { mutableStateOf(false) }
    var regenMenu by remember { mutableStateOf(false) }
    Column(Modifier.padding(bottom = 4.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Row(Modifier.fillMaxWidth().alpha(if (stale) 0.4f else 1f), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.weight(1f)) {
                Chip(rideIcon(m.rideMap), m.rideName?.uppercase() ?: "MODE –", rideColor(m.rideMap), modes.available, !modes.working) { rideMenu = true }
                DropdownMenu(rideMenu, { rideMenu = false }) {
                    RideModes.rideOrder.forEach { i ->
                        DropdownMenuItem(text = { Text(RideModes.rideName(i)) },
                            leadingIcon = { Icon(if (m.rideMap == i) Icons.Default.CheckCircle else rideIcon(i), null, tint = rideColor(i)) },
                            onClick = { rideMenu = false; scope.launch { modes.setRide(i) } })
                    }
                }
            }
            Box(Modifier.weight(1f)) {
                Chip(Icons.Default.Autorenew, "REGEN " + (m.regenName?.uppercase() ?: "–"),
                    if ((m.regenMap ?: 0) > 0) Palette.drive else Palette.dim, modes.available, !modes.working) { regenMenu = true }
                DropdownMenu(regenMenu, { regenMenu = false }) {
                    (0..3).forEach { i ->
                        DropdownMenuItem(text = { Text(RideModes.regenName(i)) },
                            leadingIcon = { if (m.regenMap == i) Icon(Icons.Default.CheckCircle, null) },
                            onClick = { regenMenu = false; scope.launch { modes.setRegen(i) } })
                    }
                }
            }
            if (m.changing || modes.working) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
        }
        modes.status?.let { Footnote(it, align = TextAlign.Center, modifier = Modifier.padding(top = 6.dp, start = 16.dp, end = 16.dp)) }
    }
}

@Composable
private fun Chip(icon: ImageVector, text: String, color: Color, menu: Boolean, enabled: Boolean, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).background(color.copy(alpha = 0.16f), RoundedCornerShape(14.dp))
        .border(1.dp, color.copy(alpha = 0.35f), RoundedCornerShape(14.dp))
        .clickable(menu && enabled) { onClick() }.padding(horizontal = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center) {
        Icon(icon, null, tint = color)
        Spacer(Modifier.width(8.dp))
        Text(text, color = color, fontWeight = FontWeight.Black, fontSize = if (text.length > 11) 14.sp else 16.sp, maxLines = 1,
            modifier = Modifier.weight(1f, fill = false))
        if (menu) Icon(Icons.Default.ExpandMore, null, tint = color, modifier = Modifier.size(18.dp))
    }
}

private fun rideIcon(m: Int?): ImageVector = when (m) {
    2 -> Icons.Default.Eco; 0 -> Icons.Default.LocationCity; 3 -> Icons.Default.WaterDrop; 1 -> Icons.Default.Speed; else -> Icons.Default.Speed
}

private fun rideColor(m: Int?): Color = when (m) {
    2 -> Palette.drive; 0 -> Color(0xFFB3B3B3); 3 -> Color(0xFF4D99FF); 1 -> Palette.hot; else -> Palette.dim
}

// Charge view

@Composable
private fun ChargeDash(model: AppModel, nav: Nav) {
    model.tickCount
    val s = model.charging.state
    val sig = model.signals
    // "battery" = pack V × A (what goes into the cells, used for the ETA);
    // "charger" = the onboard charger's output, 0x305 V × A (AC only; includes the 12 V load).
    var powerSource by Prefs.string("charge.powerSource", "battery")
    val charger = sig.valueNamed("Charger DC voltage")?.let { v -> sig.valueNamed("Charger DC current")?.let { a -> v * a / 1000 } }
    val wall = if (s.session != ChargeController.Session.AC) null
        else sig.value(SignalRole.MAINS_VOLTAGE)?.let { v -> s.mainsA?.let { a -> v * a / 1000 } }
    val power = when (powerSource) { "charger" -> charger; "wall" -> wall; else -> model.currentPowerKW?.let { abs(it) } }
    Column(verticalArrangement = Arrangement.spacedBy(22.dp)) {
        BatteryBlock(model)
        Card {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(if (s.session.charging) Icons.Default.Bolt else Icons.Default.Power, null, tint = if (s.session.charging) Palette.drive else Palette.dim)
                Spacer(Modifier.width(8.dp))
                Text(s.session.label, fontWeight = FontWeight.SemiBold)
            }
            s.inletPresent?.let { present ->
                val locked = s.inletLocked == true
                Row(Modifier.padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    val c = if (present && !locked) Palette.drive else Palette.dim
                    Icon(if (!present) Icons.Default.PowerOff else if (locked) Icons.Default.Lock else Icons.Default.LockOpen, null, tint = c, modifier = Modifier.size(16.dp))
                    Spacer(Modifier.width(6.dp))
                    Footnote(if (!present) "No cable detected" else if (locked) "Cable locked" else "Cable unlocked: OK to unplug", color = c)
                }
            }
            Row(Modifier.padding(top = 10.dp)) {
                Stat(when (powerSource) { "charger" -> "Charger"; "wall" -> "Wall"; else -> "Battery" }, power?.let { "%.2f kW".format(it) } ?: "–", Palette.drive,
                    onTap = { powerSource = when (powerSource) { "battery" -> "charger"; "charger" -> "wall"; else -> "battery" } })
                // The current follows the power choice: into the pack (lower than the wall setting), charger output, or wall.
                val amps = when (powerSource) { "charger" -> sig.valueNamed("Charger DC current"); "wall" -> s.mainsA
                    else -> sig.value(SignalRole.PACK_CURRENT)?.let { abs(it) } }
                Stat(when (powerSource) { "charger" -> "Charger A"; "wall" -> "Wall A"; else -> "Into battery" }, amps?.let { "%.1f A".format(it) } ?: "–",
                    onTap = { powerSource = when (powerSource) { "battery" -> "charger"; "charger" -> "wall"; else -> "battery" } })
                Stat("Pack", sig.value(SignalRole.PACK_VOLTAGE)?.let { "%.0f V".format(it) } ?: "–")
            }
        }
        ChargeFinishCard(model)
        PlannerCard(model) { nav.push("planner") }
        if (model.charging.controlsAvailable) {
            ChargeControls(model)
            BalanceAssistCard(model)
        } else {
            Card {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Default.Lock, null); Spacer(Modifier.width(8.dp)); Text("Charging controls are off", fontWeight = FontWeight.SemiBold)
                }
                Footnote("Turn them on in Settings to set the AC/DC charge current, the charge limit, and stop a charge from here.", modifier = Modifier.padding(top = 6.dp))
            }
        }
        CellPanel(model)
        SpreadRecordCard(model)
        RangeRow(model)
    }
}

private sealed class Pending(val title: String) {
    class Ac(val a: Int) : Pending("Set AC charge current to $a A?")
    class Dc(val a: Int) : Pending("Set DC charge current to $a A?")
    class Soc(val p: Int) : Pending("Set the charge limit to $p %?")
    data object Stop : Pending("Stop charging now?")
}

@Composable
private fun ChargeControls(model: AppModel) {
    val charging = model.charging
    val s = charging.state
    val scope = rememberCoroutineScope()
    var ac by remember { mutableIntStateOf(10) }
    var dc by remember { mutableIntStateOf(40) }
    var soc by remember { mutableIntStateOf(80) }
    val edited = remember { androidx.compose.runtime.mutableStateListOf<String>() }
    val parked = (model.currentSpeedKmh)?.let { it < 1 } ?: false
    var pendingRaw by remember { mutableStateOf<Pending?>(null) }
    var stopArmed by remember { mutableStateOf(false) }
    val skipConfirm by Prefs.bool("charge.skipConfirm", false)
    fun run(p: Pending) {
        scope.launch {
            when (p) {
                is Pending.Ac -> { charging.setCurrent(false, p.a); edited -= "ac" }
                is Pending.Dc -> { charging.setCurrent(true, p.a); edited -= "dc" }
                is Pending.Soc -> { charging.setSocLimit(p.p, parked); edited -= "soc" }
                Pending.Stop -> charging.stopCharging()
            }
        }
    }
    /** Asks first unless confirmations are off (stopping always asks). */
    fun ask(p: Pending) { if (skipConfirm && p !is Pending.Stop) run(p) else pendingRaw = p }
    val linkUp = model.transport.isReady || charging.demoMode

    LaunchedEffect(s) {
        if ("ac" !in edited) (s.acSelectedA ?: s.acCommittedA?.let { Math.round(it).toInt() })?.takeIf { it > 0 }?.let { ac = minOf(it, charging.acCeiling) }
        if ("dc" !in edited) (s.dcSelectedA ?: s.dcTargetA)?.takeIf { it > 0 }?.let { dc = it }
        if ("soc" !in edited) s.socLimitPct?.takeIf { it >= 50 }?.let { soc = it }
    }

    Card {
        Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                val acDetail = buildList {
                    s.acCommittedA?.takeIf { it > 0 }?.let { add("Bike ${f0(it)} A") }
                    s.acSupplyA?.takeIf { it > 0 }?.let { add("Station $it A") }
                    add(if (charging.acCeilingIsFallback) "Max 15 A (default)" else "Max ${charging.acCeiling} A")
                }.joinToString(" · ")
                val dcDetail = buildList {
                    s.dcTargetA?.takeIf { it > 0 }?.let { add("Requesting $it A") }
                    s.dcStationA?.takeIf { it > 0 }?.let { add("Station $it A") }
                    add(charging.dcCeiling?.let { "Max $it A" } ?: "Max: waiting for bike")
                }.joinToString(" · ")
                CurrentControl("AC", ac, "ac" in edited, 1, 1..charging.acCeiling, s.session == ChargeController.Session.AC, acDetail,
                    charging.busy || !linkUp, Modifier.weight(1f), { ac = it; if ("ac" !in edited) edited += "ac" }) { ask(Pending.Ac(ac)) }
                CurrentControl("DC", dc, "dc" in edited, 5, 5..maxOf(5, charging.dcCeiling ?: 75),
                    s.session == ChargeController.Session.DC && charging.dcCeiling != null, dcDetail,
                    charging.busy || !linkUp, Modifier.weight(1f), { dc = it; if ("dc" !in edited) edited += "dc" }) { ask(Pending.Dc(dc)) }
            }
            HorizontalDivider(color = Color.White.copy(alpha = 0.15f))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text("Charge limit", fontWeight = FontWeight.SemiBold)
                    Footnote(s.socLimitPct?.let { "Bike: $it %" } ?: "Bike: tap Read")
                }
                AmountStepper(soc, "%", "soc" in edited, 5, 50..100) { soc = it; if ("soc" !in edited) edited += "soc" }
            }
            Row {
                OutlinedButton({ scope.launch { charging.readSocLimit() } }, enabled = !charging.busy && linkUp) { Text("Read") }
                Spacer(Modifier.weight(1f))
                Button({ ask(Pending.Soc(soc)) }, enabled = !charging.busy && linkUp && (parked || s.session.charging) && s.socLimitPct != soc) { Text("Apply limit") }
            }
            OutlinedButton({
                if (stopArmed) { ask(Pending.Stop); stopArmed = false }
                else { stopArmed = true; scope.launch { delay(3000); stopArmed = false } }
            }, Modifier.fillMaxWidth(), enabled = s.session.charging && !charging.busy && linkUp,
                colors = ButtonDefaults.outlinedButtonColors(contentColor = Palette.hot)) {
                Text(if (stopArmed) "Tap again to stop" else "Stop charging")
            }
            if (charging.busy) CircularProgressIndicator(Modifier.align(Alignment.CenterHorizontally))
            charging.status?.let { Footnote(it) }
        }
    }
    pendingRaw?.let { p ->
        val stop = p is Pending.Stop
        Confirm(p.title,
            if (stop) "Sends the same stop the bike's dash sends. Turn the key on first so the bike stays awake to release the cable, and check that it shows \"Cable unlocked\" before unplugging."
            else "This sends a command to the bike over the OBD port.",
            if (stop) "Stop charging" else "Send to bike", stop, { pendingRaw = null }) { run(p) }
    }
}

@Composable
private fun CurrentControl(title: String, value: Int, edited: Boolean, step: Int, range: IntRange, active: Boolean, detail: String,
                           blocked: Boolean, modifier: Modifier, onChange: (Int) -> Unit, apply: () -> Unit) {
    Column(modifier.alpha(if (active) 1f else 0.55f), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(title, color = Palette.dim, fontWeight = FontWeight.SemiBold)
        AmountStepper(value, "A", edited, step, range, onChange)
        Footnote(detail, align = TextAlign.Center, modifier = Modifier.heightIn(min = 32.dp))
        Button(apply, enabled = active && !blocked) { Text("Apply") }
    }
}

@Composable
private fun AmountStepper(value: Int, suffix: String, edited: Boolean, step: Int, range: IntRange, onChange: (Int) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        OutlinedIconButton({ onChange(maxOf(range.first, value - step)) }, Modifier.size(36.dp)) { Text("−", fontSize = 18.sp) }
        Text("$value $suffix", Modifier.widthIn(min = 64.dp), color = if (edited) Palette.high else Palette.drive,
            fontSize = 22.sp, fontWeight = FontWeight.Black, textAlign = TextAlign.Center)
        OutlinedIconButton({ onChange(minOf(range.last, value + step)) }, Modifier.size(36.dp)) { Text("+", fontSize = 18.sp) }
    }
}

@Composable
private fun BalanceAssistCard(model: AppModel) {
    val charging = model.charging
    val plan = charging.plan
    var confirmOn by remember { mutableStateOf(false) }
    Card(padding = 8.dp) {
        SwitchRow("Balance assist", plan.enabled, subtitle = "Charge at full current, then slow down near the top.") { on ->
            if (on) confirmOn = true else charging.updatePlan(plan.copy(enabled = false))
        }
        StepperRow("Slow down at", "${plan.triggerPct} %", { charging.updatePlan(plan.copy(triggerPct = maxOf(50, plan.triggerPct - 5))) },
            { charging.updatePlan(plan.copy(triggerPct = minOf(95, plan.triggerPct + 5))) })
        StepperRow("AC current after", "${plan.acAmps} A", { charging.updatePlan(plan.copy(acAmps = maxOf(1, plan.acAmps - 1))) },
            { charging.updatePlan(plan.copy(acAmps = minOf(charging.acCeiling, plan.acAmps + 1))) })
        StepperRow("DC current after", "${plan.dcAmps} A", { charging.updatePlan(plan.copy(dcAmps = maxOf(5, plan.dcAmps - 5))) },
            { charging.updatePlan(plan.copy(dcAmps = minOf(maxOf(5, charging.dcCeiling ?: 75), plan.dcAmps + 5))) })
        SwitchRow("Keep screen on while charging", plan.keepScreenOn) { charging.updatePlan(plan.copy(keepScreenOn = it)) }
        if (plan.enabled) charging.assistStatus?.let { Footnote(it, color = Palette.drive, modifier = Modifier.padding(horizontal = 16.dp)) }
        HorizontalDivider(Modifier.padding(vertical = 6.dp), color = Color.White.copy(alpha = 0.15f))
        SwitchRow("Cell spread goal", plan.goalEnabled, subtitle = "Tells you when the cells are balanced.") {
            charging.updatePlan(plan.copy(goalEnabled = it))
            if (it) io.github.shotnine.energican.model.Notifier.askPermission?.invoke()
        }
        if (plan.goalEnabled) {
            val r = ChargeController.BalancePlan.goalRange
            StepperRow("Goal", "${plan.goalMv} mV", { charging.updatePlan(plan.copy(goalMv = maxOf(r.first, plan.goalMv - 5))) },
                { charging.updatePlan(plan.copy(goalMv = minOf(r.last, plan.goalMv + 5))) })
            SwitchRow("Stop charging at the goal", plan.stopAtGoal, enabled = charging.controlsAvailable) { charging.updatePlan(plan.copy(stopAtGoal = it)) }
            charging.goalStatus?.let { Footnote(it, color = Palette.drive, modifier = Modifier.padding(horizontal = 16.dp)) }
            Footnote("Checked from ${plan.triggerPct} % up; counts once the spread stays at or under the goal for 2 minutes. The bike's own balancing target can't be changed over OBD (no command is known), so this only watches. 5–50 mV: below 5 mV is sensor noise. Balancing mostly happens near full.",
                modifier = Modifier.padding(horizontal = 16.dp))
        }
        Footnote("Balance assist works while energiCAN is open, live and connected. It sends one current change per charge, and leaves it alone if you change the current afterwards. To stop at a percentage, set the Charge limit above.",
            modifier = Modifier.padding(16.dp))
    }
    if (confirmOn) Confirm("Turn on balance assist?",
        "When the battery reaches ${plan.triggerPct} %, energiCAN will send a charge-current command to the bike automatically: ${plan.acAmps} A on AC or ${plan.dcAmps} A on DC.",
        "Turn on", onDismiss = { confirmOn = false }) { charging.updatePlan(charging.plan.copy(enabled = true)) }
}

// All signals

@Composable
private fun AllSignalsScreen(model: AppModel, onBack: () -> Unit) {
    var useF by Prefs.bool("useFahrenheit", false)
    var useMiles by Prefs.bool("useMiles", false)
    val pinned by Prefs.string("ride.pinned", "")
    val ctx = androidx.compose.ui.platform.LocalContext.current
    val scope = rememberCoroutineScope()
    var exportMenu by remember { mutableStateOf(false) }
    fun snapshot(full: Boolean) {
        scope.launch {
            val file = model.exportSnapshot(full)
            if (file != null) shareFile(ctx, file, "text/csv")
            else android.widget.Toast.makeText(ctx, "Couldn't write the snapshot", android.widget.Toast.LENGTH_SHORT).show()
        }
    }
    Column {
        Bar("All signals", onBack) {
            val status = model.snapshotStatus
            if (status != null) {
                CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp); Spacer(Modifier.width(6.dp))
                Text(status, fontSize = 12.sp, color = Palette.dim); Spacer(Modifier.width(12.dp))
            } else Box {
                TextButton({ exportMenu = true }) { Text("Export snapshot") }
                DropdownMenu(exportMenu, { exportMenu = false }) {
                    DropdownMenuItem(text = { Text("Snapshot with full bus scan (~30 s)") }, enabled = model.transport.isReady && model.demo == null,
                        onClick = { exportMenu = false; snapshot(true) })
                    DropdownMenuItem(text = { Text("Snapshot of current values") }, onClick = { exportMenu = false; snapshot(false) })
                }
            }
        }
        Footnote("Hold a signal to add it to the ride screen.", modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp))
        LazyVerticalGrid(GridCells.Fixed(2), Modifier.padding(horizontal = 12.dp), horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            items(model.signals.signals, key = { it.id }) { def ->
                val isPinned = def.id in pinned.split(",")
                var menu by remember { mutableStateOf(false) }
                Box(Modifier.onHold { menu = true }) {
                    SignalTile(def, model.signals.readings[def.id], useF, useMiles, pinnedMark = isPinned) {
                        if (def.isTemperature) useF = !useF else if (def.hasSwitchableUnit) useMiles = !useMiles
                    }
                    DropdownMenu(menu, { menu = false }) {
                        DropdownMenuItem(text = { Text(if (isPinned) "Remove from ride screen" else "Add to ride screen") }, onClick = {
                            menu = false
                            val ids = RideLayout.pinned()
                            RideLayout.setPinned(if (isPinned) ids - def.id else ids + def.id)
                        })
                    }
                }
            }
        }
    }
}

@Composable
private fun SignalTile(def: SignalDef, reading: io.github.shotnine.energican.model.Reading?, useF: Boolean, useMiles: Boolean,
                       pinnedMark: Boolean = false, onTap: () -> Unit) {
    val stale = reading?.let { nowSec() - it.time > 20 } ?: true
    Column(Modifier.fillMaxWidth().background(Color(0xFF1C1C1E), RoundedCornerShape(12.dp)).clickable { onTap() }.padding(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(def.name, color = Palette.dim, fontSize = 12.sp, maxLines = 1, modifier = Modifier.weight(1f, fill = false))
            if (!def.verified) Icon(Icons.Default.HelpOutline, "Unverified", tint = Palette.yellow, modifier = Modifier.size(12.dp))
            if (pinnedMark) { Spacer(Modifier.weight(1f)); Icon(Icons.Default.PushPin, "On ride screen", tint = Palette.drive, modifier = Modifier.size(12.dp)) }
        }
        val (v, u) = reading?.let { def.display(if (def.role == SignalRole.SOC) SignalStore.adjustedSoc(it.value) else it.value, useF, useMiles) } ?: ("–" to def.display(0.0, useF, useMiles).second)
        Row(Modifier.alpha(if (stale) 0.4f else 1f), verticalAlignment = Alignment.Bottom) {
            Text(v, fontSize = 20.sp, fontWeight = FontWeight.Bold, maxLines = 1, softWrap = false, modifier = Modifier.alignByBaseline().weight(1f, fill = false))
            Spacer(Modifier.width(4.dp))
            Text(u, color = Palette.dim, fontSize = 12.sp, maxLines = 1, modifier = Modifier.alignByBaseline())
        }
    }
}

@Composable
private fun EmptyMapCard(model: AppModel) {
    val scope = rememberCoroutineScope()
    var error by remember { mutableStateOf<String?>(null) }
    Card {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("No signals mapped yet", fontWeight = FontWeight.SemiBold)
            Button({ try { model.signals.loadStarterMap() } catch (e: Exception) { error = e.message } }, Modifier.fillMaxWidth()) {
                Text("Load Energica starter map")
            }
            OutlinedButton({ scope.launch { model.startDemo(DemoBus.Scenario.RIDING) } }, Modifier.fillMaxWidth()) { Text("Try the demo (no dongle needed)") }
            Footnote("Battery, cells, energy, speed, temperatures and charging, decoded by the cool-eva project on a 2021 Eva Ribelle. Check each value against your dash, then mark it verified.")
            error?.let { Footnote(it, color = Palette.high) }
        }
    }
}

/** Asks for the dash's "Estimated time left @ 100 % SOC" (hours + minutes). */
@Composable
private fun MatchDashDialog(onDismiss: () -> Unit, onMatch: (Int) -> Unit) {
    var h by remember { mutableStateOf("") }
    var m by remember { mutableStateOf("") }
    val numbers = androidx.compose.foundation.text.KeyboardOptions(keyboardType = androidx.compose.ui.text.input.KeyboardType.Number)
    androidx.compose.material3.AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Match the dash") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Enter the dash's \"Estimated time left\" as shown now. On AC it must be under 9 h 59 min, the dash's cap.", fontSize = 14.sp)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    androidx.compose.material3.OutlinedTextField(h, { h = it.filter(Char::isDigit).take(1) }, label = { Text("Hours") },
                        keyboardOptions = numbers, singleLine = true, modifier = Modifier.weight(1f))
                    androidx.compose.material3.OutlinedTextField(m, { m = it.filter(Char::isDigit).take(2) }, label = { Text("Minutes") },
                        keyboardOptions = numbers, singleLine = true, modifier = Modifier.weight(1f))
                }
            }
        },
        confirmButton = { TextButton({ onMatch((h.toIntOrNull() ?: 0) * 60 + (m.toIntOrNull() ?: 0)) }) { Text("Match") } },
        dismissButton = { TextButton(onDismiss) { Text("Cancel") } },
    )
}

/** Estimated charge finish: live while charging, otherwise the last saved estimate
 *  (kept across disconnects and relaunches; hold to clear it). */
@Composable
private fun ChargeFinishCard(model: AppModel) {
    val ch = model.charging
    val ctx = androidx.compose.ui.platform.LocalContext.current
    var now by remember { mutableStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) { while (true) { kotlinx.coroutines.delay(30_000); now = System.currentTimeMillis() } }
    fun time(ms: Long): String {
        val t = DateFormat.getTimeInstance(DateFormat.SHORT).format(java.util.Date(ms))
        val today = android.text.format.DateUtils.isToday(ms)
        return if (today) t else java.text.SimpleDateFormat("EEE", java.util.Locale.getDefault()).format(java.util.Date(ms)) + " " + t
    }
    fun duration(minutes: Int): String { val m = maxOf(0, minutes); return if (m >= 60) "${m / 60} h ${m % 60} min" else "$m min" }
    @Composable
    fun body(title: String, value: String, detail: String) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Default.Schedule, null); Spacer(Modifier.width(8.dp)); Text(title, fontWeight = FontWeight.SemiBold)
        }
        Text(value, color = Palette.drive, fontSize = 22.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(top = 6.dp))
        Footnote(detail, modifier = Modifier.padding(top = 4.dp))
    }
    val e = ch.eta
    val saved = ch.lastEta
    if (e != null) {
        model.tickCount
        var basis by ch.etaBasisPref
        val since = ch.avgSinceMillis?.let { " since ${time(it)}" } ?: ""
        fun kw(k: Double) = "%.1f".format(k)
        val detail = if (e.minutes <= 0) "At target." else buildString {
            append(if (e.usesAverage) "In ${duration(e.minutes)} at the average ${kw(e.kW)} kW$since."
                   else "In ${duration(e.minutes)} at the current ${kw(e.kW)} kW.")
            val alt = e.altFinishMillis
            if (alt != null && e.altKW != null) {
                append(if (e.usesAverage) "\nAt the current ${kw(e.altKW)} kW: ${time(alt)}."
                       else "\nAt the average ${kw(e.altKW)} kW$since: ${time(alt)}.")
            } else if (!e.usesAverage && basis == "average") append("\nThe average is ready after 2 minutes of charging.")
            ch.bikeEta(model.signals)?.let { (bike, target) ->
                append("\nBike's estimate to $target %: ${duration(bike)} (${time(System.currentTimeMillis() + bike * 60_000L)})" +
                    if (target == 100 && bike >= 599) ", the dash shows 9 h 59." else ".")
            }
            append("\nTap to use the " + (if (basis == "average") "current rate." else "average.") + " Hold to match the dash.")
        }
        var matching by remember { mutableStateOf(false) }
        Box(Modifier.pointerInput(Unit) {
            detectTapGestures(
                onTap = { basis = if (basis == "average") "current" else "average" },
                onLongPress = { if (ch.bikeEtaInputs(model.signals) != null) matching = true })
        }) {
            Card { body("Charge finish", "${e.targetPct} % at ${time(e.finishMillis)}", detail) }
        }
        if (matching) MatchDashDialog(onDismiss = { matching = false }) { mins ->
            matching = false
            if (!ch.matchDash(mins, model.signals))
                android.widget.Toast.makeText(ctx, "Couldn't match: needs a charge with a current reading, and on AC a dash time under 9 h 59.", android.widget.Toast.LENGTH_LONG).show()
        }
    } else if (saved != null && Prefs.bool("charge.showLastEta", false).value) {
        // Shown on the basis picked now (tap flips it, as on the live card), with the other basis and the
        // bike's own estimate when they were saved too.
        var basis by ch.etaBasisPref
        val flip = (basis == "average") != saved.average && saved.altFinishMillis != null && saved.altKW != null
        val finish = if (flip) saved.altFinishMillis!! else saved.finishMillis
        val kW = if (flip) saved.altKW!! else saved.kW
        val avg = if (flip) !saved.average else saved.average
        val past = finish <= now
        var menu by remember { mutableStateOf(false) }
        val detail = buildString {
            append("Estimated ${time(saved.savedAtMillis)} at ${saved.socPct.toInt()} %, ${if (saved.dc) "DC" else "AC"} ${"%.1f".format(kW)} kW")
            append(if (avg) " (session average)." else " (current rate).")
            if (!past) append(" About ${duration(((finish - now) / 60_000).toInt())} left.")
            (if (flip) saved.finishMillis else saved.altFinishMillis)?.let { append("\nAt the ${if (avg) "current rate" else "average"}: ${time(it)}.") }
            if (saved.bikeFinishMillis != null && saved.bikeTarget != null) append("\nBike's estimate to ${saved.bikeTarget} %: ${time(saved.bikeFinishMillis)}.")
            append(if (saved.altFinishMillis != null) "\nTap to show the ${if (avg) "current rate" else "average"}. Hold to clear." else "\nHold to clear.")
        }
        Box(Modifier.pointerInput(Unit) {
            detectTapGestures(onTap = { basis = if (basis == "average") "current" else "average" }, onLongPress = { menu = true })
        }) {
            Card {
                body("Last charge estimate", "${saved.targetPct} % ${if (past) "was due" else "due"} ${time(finish)}", detail)
            }
            DropdownMenu(menu, { menu = false }) {
                DropdownMenuItem(text = { Text("Clear") }, onClick = { menu = false; ch.clearLastEta() })
            }
        }
    }
}

@Composable
private fun PlannerCard(model: AppModel, open: () -> Unit) {
    Row(Modifier.fillMaxWidth().background(Palette.card, RoundedCornerShape(18.dp)).clickable { open() }.padding(16.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Default.Schedule, null, tint = Palette.drive, modifier = Modifier.size(28.dp))
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text("Charge planner", fontWeight = FontWeight.SemiBold)
            Footnote(plannerSummary(model))
        }
        Icon(Icons.Default.ChevronRight, null, tint = Palette.dim)
    }
}

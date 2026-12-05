package io.github.shotnine.energican.ui

import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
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
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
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
import io.github.shotnine.energican.model.RideModes
import io.github.shotnine.energican.model.SignalDef
import io.github.shotnine.energican.model.SignalRole
import io.github.shotnine.energican.model.Units
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.text.DateFormat
import java.util.Date
import kotlin.math.abs

private enum class DashMode { RIDE, CHARGE }

@Composable
fun DashboardScreen(model: AppModel, nav: Nav) {
    when (nav.top) {
        "allSignals" -> { AllSignalsScreen(model) { nav.pop() }; return }
        "planner" -> { ChargePlannerScreen(model) { nav.pop() }; return }
    }
    var mode by rememberSaveable { mutableStateOf(DashMode.RIDE) }
    var userPicked by rememberSaveable { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val session = model.charging.state.session
    LaunchedEffect(session) {
        if (!userPicked) mode = if (session.charging) DashMode.CHARGE else DashMode.RIDE
    }
    Column(Modifier.fillMaxSize()) {
        Bar(if (mode == DashMode.RIDE) "Ride" else "Charge") { ConnectionButton(model) }
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
            if (model.signals.signals.isEmpty()) {
                EmptyMapCard(model)
            } else {
                Segmented(listOf(DashMode.RIDE to "Ride", DashMode.CHARGE to "Charge"), mode) { mode = it; userPicked = true }
                StreamControl(model) { error = it }
                if (mode == DashMode.RIDE) RideDash(model) else ChargeDash(model, nav)
                OutlinedButton({ nav.push("allSignals") }, Modifier.fillMaxWidth()) {
                    Icon(Icons.Default.GridView, null); Spacer(Modifier.width(8.dp)); Text("All signals")
                }
            }
            error?.let { Footnote(it, color = Palette.high) }
        }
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
private fun BatteryBar(soc: Double?) {
    val f = ((soc ?: 0.0) / 100).coerceIn(0.0, 1.0).toFloat()
    val fill = when { (soc ?: 100.0) < 15 -> Palette.hot; (soc ?: 100.0) < 30 -> Palette.high; else -> Palette.drive }
    Row(Modifier.fillMaxWidth().height(80.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.weight(1f).fillMaxHeight().border(3.dp, Color.White.copy(alpha = 0.3f), RoundedCornerShape(14.dp)).padding(6.dp)) {
            Box(Modifier.fillMaxHeight().fillMaxWidth(f).background(fill, RoundedCornerShape(10.dp)))
            Text(soc?.let { "${f0(it)}%" } ?: "–", Modifier.align(Alignment.Center), fontSize = 40.sp, fontWeight = FontWeight.Black)
        }
        Spacer(Modifier.width(4.dp))
        Box(Modifier.width(8.dp).height(30.dp).background(Color.White.copy(alpha = 0.3f), RoundedCornerShape(3.dp)))
    }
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

@Composable
private fun RideDash(model: AppModel) {
    val tripPage by Prefs.bool("ride.tripPage", true)
    val tiltPage by Prefs.bool("ride.tiltPage", true)
    val pages = listOf("speed") + (if (tripPage) listOf("trip") else emptyList()) + (if (tiltPage) listOf("tilt") else emptyList())
    val pager = rememberPagerState { pages.size }
    val scope = rememberCoroutineScope()
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        if (pages.size > 1) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center) {
                pages.indices.forEach { i ->
                    val on = i == pager.currentPage
                    Box(Modifier.padding(horizontal = 4.dp).width(if (on) 22.dp else 8.dp).height(8.dp)
                        .background(if (on) Color.White else Palette.dim.copy(alpha = 0.5f), CircleShape)
                        .clickable { scope.launch { pager.animateScrollToPage(i) } })
                }
            }
        }
        HorizontalPager(pager, verticalAlignment = Alignment.Top, beyondViewportPageCount = 0) { i ->
            when (pages.getOrNull(i)) {
                "trip" -> TripPage(model)
                "tilt" -> TiltPage(model)
                else -> SpeedPage(model)
            }
        }
    }
}

@Composable
private fun SpeedPage(model: AppModel) {
    model.tickCount // refresh at 5 Hz
    var useMiles by Prefs.bool("useMiles", false)
    val showStand by Prefs.bool("ride.showStand", true)
    val showPark by Prefs.bool("ride.showParkAssist", true)
    val showGo by Prefs.bool("ride.showGo", true)
    val lockReminder by Prefs.bool("ride.lockReminder", false)
    val throttleCorner by Prefs.string("ride.throttleCorner", "topTrailing")
    val showBlinkers by Prefs.bool("ride.showBlinkers", true)
    val power = model.currentPowerKW
    Column(verticalArrangement = Arrangement.spacedBy(22.dp)) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            ModeStrip(model)
            if (showPark && model.parkAssist != AppModel.ParkAssist.OFF) {
                val rev = model.parkAssist == AppModel.ParkAssist.REVERSE
                Indicator(if (rev) "REVERSE" else "CREEP FORWARD", if (rev) Icons.Default.Undo else Icons.Default.SlowMotionVideo,
                    if (rev) Palette.high else Palette.yellow, model.substateTime)
            }
            if (showGo && model.inGo && model.parkAssist == AppModel.ParkAssist.OFF && !model.standDown) {
                Indicator("GO", Icons.Default.CheckCircle, Palette.drive, model.standTime)
            }
            if (showStand && model.standDown) Indicator("KICKSTAND DOWN", Icons.Default.Warning, Palette.high, model.standTime)
            if (lockReminder && model.needsLockCheck) {
                Column(Modifier.padding(vertical = 6.dp).fillMaxWidth().heightIn(min = 150.dp)
                    .background(Palette.yellow.copy(alpha = 0.12f), RoundedCornerShape(20.dp))
                    .border(2.dp, Palette.yellow.copy(alpha = 0.5f), RoundedCornerShape(20.dp))
                    .clickable { model.needsLockCheck = false }.padding(16.dp),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                    Icon(Icons.Default.Lock, null, tint = Palette.yellow, modifier = Modifier.size(64.dp))
                    Text("Disc lock removed?", color = Palette.yellow, fontSize = 22.sp, fontWeight = FontWeight.Black)
                    Footnote("Tap to confirm")
                }
            } else {
                Box(Modifier.fillMaxWidth().clickable { useMiles = !useMiles }) {
                    val kmh = model.currentSpeedKmh
                    Readout(kmh?.let { f0(if (useMiles) it / 1.609344 else it) } ?: "–", if (useMiles) "mph" else "km/h", 150.sp,
                        modifier = Modifier.fillMaxWidth())
                    if (showBlinkers) BlinkerArrows(model, Modifier.matchParentSize())
                    if (throttleCorner != "off") {
                        val align = when (throttleCorner) {
                            "topLeading" -> Alignment.TopStart; "bottomLeading" -> Alignment.BottomStart
                            "bottomTrailing" -> Alignment.BottomEnd; else -> Alignment.TopEnd
                        }
                        Column(Modifier.align(align).padding(6.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                            Text(model.throttlePct?.let { "${f0(it)}%" } ?: "–", fontSize = 20.sp, fontWeight = FontWeight.Bold)
                            Text("throttle", color = Palette.dim, fontSize = 11.sp)
                        }
                    }
                }
            }
            Row(Modifier.fillMaxWidth().padding(vertical = 4.dp)) {
                Readout(power?.let { f0(abs(it)) } ?: "–", if ((power ?: 0.0) < -0.5) "kW regen" else "kW", 44.sp,
                    drawColour(power), Modifier.weight(1f))
                val wh = power?.let { p -> model.currentSpeedKmh?.takeIf { it > 5 }?.let { p * 1000 / it } }
                Readout(wh?.let { f0(abs(if (useMiles) it * 1.609344 else it)) } ?: "–", if (useMiles) "Wh/mi" else "Wh/km", 44.sp,
                    drawColour(wh?.let { it / 150 * 50 }), Modifier.weight(1f))
            }
            PowerBar(power)
            Row(Modifier.padding(top = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Stat("Peak", "${f0(model.peakPowerKW)} kW", Palette.high)
                Stat("Peak regen", "${f0(model.peakRegenKW)} kW", Palette.regen)
                IconButton({ model.resetPeaks() }) { Icon(Icons.Default.Refresh, "Reset peaks", tint = Palette.dim) }
            }
        }
        RangeRow(model)
        BatteryBar(model.signals.value(SignalRole.SOC))
        CellPanel(model)
    }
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
private fun Indicator(text: String, icon: ImageVector, color: Color, since: Double) {
    val showAge by Prefs.bool("ride.showAge", true)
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

/** Turn-signal arrows either side of the speed; orange and bigger after 20 s riding with one on. */
@Composable
private fun BlinkerArrows(model: AppModel, modifier: Modifier) {
    val b = model.blinker
    var lit by remember { mutableStateOf(true) }
    LaunchedEffect(Unit) { while (true) { delay(400); lit = !lit } }
    val forgotten = b != AppModel.Blinker.HAZARD && model.blinkerOnFor > 20 && (model.currentSpeedKmh ?: 0.0) > 15
    val color = if (b == AppModel.Blinker.HAZARD || forgotten) Palette.high else Palette.drive
    val left = b == AppModel.Blinker.LEFT || b == AppModel.Blinker.HAZARD
    val right = b == AppModel.Blinker.RIGHT || b == AppModel.Blinker.HAZARD
    val sz = if (forgotten) 44.dp else 32.dp
    Row(modifier.padding(horizontal = 2.dp), verticalAlignment = Alignment.CenterVertically) {
        Triangle(true, color, sz, if (left) (if (lit) 1f else 0.15f) else 0f)
        Spacer(Modifier.weight(1f))
        Triangle(false, color, sz, if (right) (if (lit) 1f else 0.15f) else 0f)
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
    val roll = model.rollDeg; val pitch = model.pitchDeg
    LaunchedEffect(roll) { val r = roll ?: 0.0; if (-r > maxLeft) maxLeft = -r; if (r > maxRight) maxRight = r }
    Card {
        Column(verticalArrangement = Arrangement.spacedBy(22.dp)) {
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
private fun Gauge(title: String, value: Double?, label: String?, modifier: Modifier, art: @Composable () -> Unit) {
    Column(modifier.background(Palette.card, RoundedCornerShape(16.dp)).padding(vertical = 12.dp), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(title, color = Palette.dim, fontWeight = FontWeight.SemiBold)
        Box(Modifier.height(120.dp), contentAlignment = Alignment.Center) { art() }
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
    val power = model.currentPowerKW?.let { abs(it) }
    Column(verticalArrangement = Arrangement.spacedBy(22.dp)) {
        BatteryBar(sig.value(SignalRole.SOC))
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
                Stat("Power", power?.let { "%.1f kW".format(it) } ?: "–", Palette.drive)
                Stat("Current", sig.value(SignalRole.PACK_CURRENT)?.let { "%.1f A".format(abs(it)) } ?: "–")
                Stat("Pack", sig.value(SignalRole.PACK_VOLTAGE)?.let { "%.0f V".format(it) } ?: "–")
            }
        }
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
    var pending by remember { mutableStateOf<Pending?>(null) }
    var stopArmed by remember { mutableStateOf(false) }
    val linkUp = model.transport.isReady || charging.demoMode
    val parked = model.signals.value(SignalRole.SPEED)?.let { it < 1 } ?: false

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
                    charging.busy || !linkUp, Modifier.weight(1f), { ac = it; if ("ac" !in edited) edited += "ac" }) { pending = Pending.Ac(ac) }
                CurrentControl("DC", dc, "dc" in edited, 5, 5..maxOf(5, charging.dcCeiling ?: 75),
                    s.session == ChargeController.Session.DC && charging.dcCeiling != null, dcDetail,
                    charging.busy || !linkUp, Modifier.weight(1f), { dc = it; if ("dc" !in edited) edited += "dc" }) { pending = Pending.Dc(dc) }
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
                Button({ pending = Pending.Soc(soc) }, enabled = !charging.busy && linkUp && (parked || s.session.charging) && s.socLimitPct != soc) { Text("Apply limit") }
            }
            OutlinedButton({
                if (stopArmed) { pending = Pending.Stop; stopArmed = false }
                else { stopArmed = true; scope.launch { delay(3000); stopArmed = false } }
            }, Modifier.fillMaxWidth(), enabled = s.session.charging && !charging.busy && linkUp,
                colors = ButtonDefaults.outlinedButtonColors(contentColor = Palette.hot)) {
                Text(if (stopArmed) "Tap again to stop" else "Stop charging")
            }
            if (charging.busy) CircularProgressIndicator(Modifier.align(Alignment.CenterHorizontally))
            charging.status?.let { Footnote(it) }
        }
    }
    pending?.let { p ->
        val stop = p is Pending.Stop
        Confirm(p.title,
            if (stop) "Sends the same stop the bike's dash sends. Turn the key on first so the bike stays awake to release the cable, and check that it shows \"Cable unlocked\" before unplugging."
            else "This sends a command to the bike over the OBD port.",
            if (stop) "Stop charging" else "Send to bike", stop, { pending = null }) {
            scope.launch {
                when (p) {
                    is Pending.Ac -> { charging.setCurrent(false, p.a); edited -= "ac" }
                    is Pending.Dc -> { charging.setCurrent(true, p.a); edited -= "dc" }
                    is Pending.Soc -> { charging.setSocLimit(p.p, parked); edited -= "soc" }
                    Pending.Stop -> charging.stopCharging()
                }
            }
        }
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
        Footnote("Works while energiCAN is open, live and connected. It sends one current change per charge, and leaves it alone if you change the current afterwards. To stop at a percentage, set the Charge limit above.",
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
    Column {
        Bar("All signals", onBack)
        LazyVerticalGrid(GridCells.Fixed(2), Modifier.padding(horizontal = 12.dp), horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            items(model.signals.signals, key = { it.id }) { def ->
                SignalTile(def, model.signals.readings[def.id], useF, useMiles) {
                    if (def.isTemperature) useF = !useF else if (def.hasSwitchableUnit) useMiles = !useMiles
                }
            }
        }
    }
}

@Composable
private fun SignalTile(def: SignalDef, reading: io.github.shotnine.energican.model.Reading?, useF: Boolean, useMiles: Boolean, onTap: () -> Unit) {
    val stale = reading?.let { nowSec() - it.time > 20 } ?: true
    Column(Modifier.fillMaxWidth().background(Color(0xFF1C1C1E), RoundedCornerShape(12.dp)).clickable { onTap() }.padding(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(def.name, color = Palette.dim, fontSize = 12.sp, maxLines = 1, modifier = Modifier.weight(1f, fill = false))
            if (!def.verified) Icon(Icons.Default.HelpOutline, "Unverified", tint = Palette.yellow, modifier = Modifier.size(12.dp))
        }
        val (v, u) = reading?.let { def.display(it.value, useF, useMiles) } ?: ("–" to def.display(0.0, useF, useMiles).second)
        Row(Modifier.alpha(if (stale) 0.4f else 1f), verticalAlignment = Alignment.Bottom) {
            Text(v, fontSize = 20.sp, fontWeight = FontWeight.Bold, modifier = Modifier.alignByBaseline())
            Spacer(Modifier.width(4.dp))
            Text(u, color = Palette.dim, fontSize = 12.sp, modifier = Modifier.alignByBaseline())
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

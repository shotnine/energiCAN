package io.github.shotnine.energican.model

import io.github.shotnine.energican.ble.CanFilter
import io.github.shotnine.energican.ble.CanFrame
import kotlinx.coroutines.delay
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * "Export snapshot": one timestamped file with every signal's value and age, the app's derived
 * charge figures, and the latest raw frame of every CAN ID seen. With a full bus scan the dongle
 * sweeps the whole 11-bit ID range in 32 slices of 64 IDs (the bus is too busy to pass at once
 * over BLE), so frames the app doesn't normally stream are included. Same format as the iPhone app.
 */
suspend fun AppModel.exportSnapshot(fullScan: Boolean): File? {
    val started = System.currentTimeMillis()
    var scanNote = "no bus scan"
    if (fullScan && transport.isReady && demo == null && !charging.busy) {
        val wasStreaming = dashboardStreaming
        snapshotFrames = HashMap()
        dashboardStreaming = false   // so the stream supervisor doesn't take the dongle back
        charging.holdSession = true
        val slices = (0 until 32).map { CanFilter("%03X".format(it shl 6), "7C0") }
        val seen = HashSet<String>()
        try {
            elm.startMonitor(slices, 0.6)
            val deadline = System.currentTimeMillis() + 60_000
            while (seen.size < slices.size && System.currentTimeMillis() < deadline) {
                snapshotStatus = "Scanning the bus… ${seen.size * 100 / slices.size} %"
                seen += elm.currentFilter.id
                delay(200)
            }
            delay(700)   // the last slice's dwell
            scanNote = "full bus scan, ${seen.size}/${slices.size} slices, ${(System.currentTimeMillis() - started) / 1000} s, ${elm.overflowCount} adapter overflows"
        } catch (e: Exception) {
            scanNote = "bus scan failed: ${e.message}"
        }
        elm.stopMonitor()
        if (wasStreaming) runCatching { startDashboardStream() }
        charging.holdSession = false
    }
    snapshotStatus = "Writing…"
    try {
        val text = snapshotText(scanNote)
        snapshotFrames = null
        val dir = File(appContext.filesDir, "Snapshots").apply { mkdirs() }
        val file = File(dir, "snapshot-" + SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(Date(started)) + ".csv")
        file.writeText(text)
        return file
    } catch (e: Exception) {
        return null
    } finally {
        snapshotFrames = null
        snapshotStatus = null
    }
}

private fun AppModel.snapshotText(scanNote: String): String {
    val now = System.currentTimeMillis()
    val t = now / 1000.0
    val iso = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ssXXX", Locale.US)
    val info = appContext.packageManager.getPackageInfo(appContext.packageName, 0)
    val sb = StringBuilder("# energiCAN snapshot\n")
    sb.append("# time,${iso.format(Date(now))},unix ${"%.1f".format(Locale.US, t)}\n")
    sb.append("# app,${info.versionName} (${androidx.core.content.pm.PackageInfoCompat.getLongVersionCode(info)}),Android\n")
    sb.append("# source,${if (demo != null) "demo" else if (transport.isReady) "bike" else "not connected"},$scanNote\n")

    fun f(v: Double?, d: Int = 3) = v?.let { "%.${d}f".format(Locale.US, it) } ?: ""
    val s = charging.state
    val chargerKW = signals.valueNamed("Charger DC voltage")?.let { v -> signals.valueNamed("Charger DC current")?.let { a -> v * a / 1000 } }
    sb.append("\n[derived]\nname,value,unit\n")
    val rows = mutableListOf(
        Triple("Charge session", s.session.label, ""),
        Triple("Battery power (pack V x A)", f(currentPowerKW?.let { kotlin.math.abs(it) }), "kW"),
        Triple("Charger power (0x305 V x A)", f(chargerKW), "kW"),
        Triple("Pack voltage", f(signals.value(SignalRole.PACK_VOLTAGE), 1), "V"),
        Triple("Pack current (+ = discharge)", f(signals.value(SignalRole.PACK_CURRENT), 1), "A"),
        Triple("Mains voltage", f(signals.value(SignalRole.MAINS_VOLTAGE), 0), "V"),
        Triple("SOC", f(signals.value(SignalRole.SOC), 1), "%"),
        Triple("SOC from the BMS (0x200, before offset)", f(signals.rawValue(SignalRole.SOC), 0), "%"),
        Triple("SOC offset setting", SignalStore.socOffset.toString(), "%"),
        Triple("SOC reserve setting", SignalStore.socReserve.toString(), "%"),
        Triple("AC setpoint committed (0x10A)", f(s.acCommittedA, 1), "A"),
        Triple("AC selected (0x121)", s.acSelectedA?.toString() ?: "", "A"),
        Triple("AC ceiling (0x121)", s.acCeilingA?.toString() ?: "", "A"),
        Triple("AC station supply (0x620)", s.acSupplyA?.toString() ?: "", "A"),
        Triple("DC target (0x615)", s.dcTargetA?.toString() ?: "", "A"),
        Triple("DC station (0x620)", s.dcStationA?.toString() ?: "", "A"),
        Triple("SOC limit (0x121)", s.socLimitPct?.toString() ?: "", "%"),
        Triple("Battery capacity setting", f(BatteryPack.capacityKWh, 1), "kWh"),
        Triple("Charge energy setting", f(ChargePlanner.chargeKWh, 1), "kWh"),
        Triple("Mains current (0x305 b1)", f(s.mainsA, 1), "A"),
        Triple("Wall power (mains V x A)", f(s.mainsA?.let { a -> signals.value(SignalRole.MAINS_VOLTAGE)?.let { it * a / 1000 } }), "kW"),
        Triple("Bike's estimate (uncapped)", charging.bikeEta(signals)?.let { "${it.first} min to ${it.second} %" } ?: "", ""),
        Triple("Bike estimate energy", f(charging.bikeEtaInputs(signals)?.whPerPct, 0), "Wh per %"),
        Triple("Bike estimate power", f(charging.bikeEtaInputs(signals)?.powerKW), "kW"),
    )
    charging.eta?.let { e ->
        rows += Triple("ETA basis", if (e.usesAverage) "session average" else "current rate", "")
        rows += Triple("ETA minutes", e.minutes.toString(), "min")
        rows += Triple("ETA finish", iso.format(Date(e.finishMillis)), "")
        rows += Triple("ETA kW", f(e.kW, 1), "kW")
        rows += Triple("ETA target", e.targetPct.toString(), "%")
    }
    for ((a, b, c) in rows) sb.append("${csv(a)},${csv(b)},$c\n")

    sb.append("\n[signals]\nname,can_id,value,unit,age_s\n")
    for (def in signals.signals) {
        val r = signals.readings[def.id]
        sb.append("${csv(def.name)},${def.canId},${r?.value ?: ""},${csv(def.unit)},${r?.let { "%.1f".format(Locale.US, t - it.time) } ?: ""}\n")
    }

    sb.append("\n[frames]\nid,data,count,age_s\n")
    // Latest frame per ID: from the scan if there was one, plus everything the stream saw.
    val latest = HashMap<Int, Pair<CanFrame, Int>>()
    for (e in frames.entries) latest[e.id] = CanFrame(e.id, e.extended, e.data, e.lastTime) to e.count
    snapshotFrames?.forEach { (id, v) ->
        val old = latest[id]
        if (old == null || old.first.time < v.first.time) latest[id] = v.first to maxOf(v.second, old?.second ?: 0)
    }
    for (id in latest.keys.sorted()) {
        val (fr, n) = latest[id]!!
        sb.append("${CanFrame.format(fr.id, fr.extended)},${fr.data.joinToString(" ") { "%02X".format(it) }},$n,${"%.1f".format(Locale.US, t - fr.time)}\n")
    }
    return sb.toString()
}

private fun csv(s: String) = if (s.contains(",") || s.contains("\"")) "\"" + s.replace("\"", "\"\"") + "\"" else s

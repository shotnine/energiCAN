package io.github.shotnine.energican.model

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import io.github.shotnine.energican.ble.CanFrame
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

enum class SignalRole(val key: String, val label: String, val defaultUnit: String) {
    NONE("none", "Other", ""),
    SOC("soc", "State of charge", "%"),
    PACK_VOLTAGE("packVoltage", "Pack voltage", "V"),
    PACK_CURRENT("packCurrent", "Pack current", "A"),
    POWER("power", "Power", "kW"),
    CELL_MIN("cellMin", "Lowest cell voltage", "V"),
    CELL_MAX("cellMax", "Highest cell voltage", "V"),
    BATTERY_TEMP("batteryTemp", "Battery temperature", "°C"),
    MOTOR_TEMP("motorTemp", "Motor temperature", "°C"),
    SPEED("speed", "Speed", "km/h"),
    ODOMETER("odometer", "Odometer", "km"),
    CHARGE_POWER("chargePower", "Charge power", "kW"),
    BATTERY_TEMP_LOW("batteryTempLow", "Battery temperature (low)", "°C"),
    CELL_AVG("cellAvg", "Average cell voltage", "V"),
    CELL_MIN_INDEX("cellMinIndex", "Lowest cell number", ""),
    CELL_MAX_INDEX("cellMaxIndex", "Highest cell number", ""),
    RANGE("range", "Range", "km"),
    CONSUMPTION("consumption", "Consumption", "kWh/100km"),
    RESIDUAL_ENERGY("residualEnergy", "Remaining energy", "kWh"),
    MAINS_VOLTAGE("mainsVoltage", "Mains voltage", "V"),
    DASH_SPEED("dashSpeed", "Speed (dashboard)", "km/h");

    companion object {
        fun of(key: String?) = entries.firstOrNull { it.key == key } ?: NONE
    }
}

/** How to pull one value out of a CAN frame: value = raw × scale + offset. */
data class SignalDef(
    val id: String = UUID.randomUUID().toString().uppercase(),
    val name: String = "New signal",
    val canId: String = "000",
    val startByte: Int = 0,
    val length: Int = 1,
    val bigEndian: Boolean = true,
    val signed: Boolean = false,
    val scale: Double = 1.0,
    val offset: Double = 0.0,
    val unit: String = "",
    val decimals: Int = 1,
    val role: SignalRole = SignalRole.NONE,
    val verified: Boolean = false,
    val notes: String = "",
    val bitShift: Int = 0,
    val bitLength: Int = 0,
) {
    val numericId: Int? get() = canId.trim().toIntOrNull(16)

    fun decode(data: List<Int>): Double? {
        val len = length.coerceIn(1, 4)
        if (startByte < 0 || startByte + len > data.size) return null
        val bytes = data.subList(startByte, startByte + len).let { if (bigEndian) it else it.reversed() }
        var raw = 0L
        for (b in bytes) raw = (raw shl 8) or b.toLong()
        var width = len * 8
        if (bitShift in 1 until width) { raw = raw ushr bitShift; width -= bitShift }
        if (bitLength in 1 until width) { raw = raw and ((1L shl bitLength) - 1); width = bitLength }
        val v = if (signed) {
            val signBit = 1L shl (width - 1)
            if (raw and signBit != 0L) (raw - (1L shl width)).toDouble() else raw.toDouble()
        } else raw.toDouble()
        return v * scale + offset
    }

    fun format(v: Double): String = "%.${decimals.coerceIn(0, 4)}f".format(v)

    fun display(v: Double, fahrenheit: Boolean, miles: Boolean = false): Pair<String, String> = when {
        fahrenheit && unit == "°C" -> format(v * 9 / 5 + 32) to "°F"
        miles && unit == "km" -> format(v / 1.609344) to "mi"
        miles && unit == "km/h" -> format(v / 1.609344) to "mph"
        else -> format(v) to unit
    }

    val hasSwitchableUnit get() = unit in listOf("°C", "km", "km/h")
    val isTemperature get() = unit == "°C"

    fun displayString(v: Double, fahrenheit: Boolean, miles: Boolean = false): String {
        val (value, u) = display(v, fahrenheit, miles)
        return if (u.isEmpty()) value else "$value $u"
    }

    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id); put("name", name); put("canID", canId); put("startByte", startByte); put("length", length)
        put("bigEndian", bigEndian); put("signed", signed); put("scale", scale); put("offset", offset); put("unit", unit)
        put("decimals", decimals); put("role", role.key); put("verified", verified); put("notes", notes)
        put("bitShift", bitShift); put("bitLength", bitLength)
    }

    companion object {
        /** Tolerant: any missing field takes its default (canID is required). */
        fun fromJson(o: JSONObject): SignalDef {
            val d = SignalDef()
            return SignalDef(
                id = o.optString("id", d.id).ifEmpty { d.id },
                name = o.optString("name", d.name),
                canId = o.getString("canID"),
                startByte = o.optInt("startByte", d.startByte),
                length = o.optInt("length", d.length),
                bigEndian = o.optBoolean("bigEndian", d.bigEndian),
                signed = o.optBoolean("signed", d.signed),
                scale = o.optDouble("scale", d.scale),
                offset = o.optDouble("offset", d.offset),
                unit = o.optString("unit", d.unit),
                decimals = o.optInt("decimals", d.decimals),
                role = SignalRole.of(o.optString("role", "none")),
                verified = o.optBoolean("verified", false),
                notes = o.optString("notes", ""),
                bitShift = o.optInt("bitShift", 0),
                bitLength = o.optInt("bitLength", 0),
            )
        }

        fun parseMap(text: String): List<SignalDef> {
            val arr: JSONArray = JSONObject(text).getJSONArray("signals")
            return (0 until arr.length()).map { fromJson(arr.getJSONObject(it)) }
        }
    }
}

data class Reading(val value: Double, val time: Double)

/** Stores the signal map (files/signals.json) and the latest decoded values. */
class SignalStore(private val context: Context) {
    var signals by mutableStateOf<List<SignalDef>>(emptyList()); private set
    var readings by mutableStateOf<Map<String, Reading>>(emptyMap()); private set

    private val live = HashMap<String, Reading>()
    private var index: Map<Int, List<SignalDef>> = emptyMap()
    private val file get() = File(context.filesDir, "signals.json")

    init {
        load()
        if (signals.isNotEmpty()) runCatching { loadStarterMap(addMissing = false) }
        else runCatching { loadStarterMap() }
    }

    fun setAll(list: List<SignalDef>) {
        signals = list
        rebuildIndex()
        save()
    }

    fun ingest(f: CanFrame) {
        val defs = index[f.id] ?: return
        for (d in defs) d.decode(f.data)?.let { live[d.id] = Reading(it, f.time) }
    }

    fun publish() {
        if (live != readings) readings = HashMap(live)
    }

    /** The value for a role. State of charge has the "SOC offset" setting added, so the app can
     *  match the bike's dash; [rawValue] gives what the bike sent. */
    fun value(role: SignalRole): Double? {
        val v = rawValue(role) ?: return null
        return if (role == SignalRole.SOC) adjustedSoc(v) else v
    }

    /** The value only if it arrived within the last [maxAge] seconds. */
    fun freshValue(role: SignalRole, maxAge: Double): Double? {
        val def = signals.firstOrNull { it.role == role } ?: return null
        val r = readings[def.id] ?: return null
        if (io.github.shotnine.energican.ble.nowSec() - r.time > maxAge) return null
        return if (role == SignalRole.SOC) adjustedSoc(r.value) else r.value
    }

    fun rawValue(role: SignalRole): Double? {
        val def = signals.firstOrNull { it.role == role } ?: return null
        return readings[def.id]?.value
    }

    companion object {
        /** Settings → Battery %: added to the BMS state of charge (whole %, may be negative). */
        const val SOC_OFFSET_KEY = "soc.offset"
        val socOffset: Int get() = Prefs.int(SOC_OFFSET_KEY, 0).value
        /** Experimental: a bottom reserve (whole %, 0 = off) the dash seems to hide. The dash then reads
         *  (BMS − reserve) ÷ (100 − reserve) × 100. Applied before the fixed correction. */
        const val SOC_RESERVE_KEY = "soc.reserve"
        val socReserve: Int get() = Prefs.int(SOC_RESERVE_KEY, 0).value.coerceIn(0, 10)
        fun adjustedSoc(raw: Double): Double {
            val r = socReserve.toDouble()
            val scaled = if (r > 0) (raw - r) / (100 - r) * 100 else raw
            return (scaled + socOffset).coerceIn(0.0, 100.0)
        }
        /** Short text for the corrections in use. */
        val correctionLabel: String get() {
            val parts = listOfNotNull(socReserve.takeIf { it > 0 }?.let { "reserve $it %" },
                socOffset.takeIf { it != 0 }?.let { "%+d %%".format(it) })
            return if (parts.isEmpty()) "None" else parts.joinToString(", ")
        }
    }

    fun valueNamed(name: String): Double? {
        val def = signals.firstOrNull { it.name == name } ?: return null
        return readings[def.id]?.value
    }

    fun definition(role: SignalRole) = signals.firstOrNull { it.role == role }

    val mappedIds: List<Int> get() = signals.mapNotNull { it.numericId }.toSortedSet().toList()

    private fun load() {
        val text = runCatching { file.readText() }.getOrNull() ?: return
        runCatching { setAllNoSave(SignalDef.parseMap(text)) }
    }

    private fun setAllNoSave(list: List<SignalDef>) { signals = list; rebuildIndex() }

    fun save() {
        val arr = JSONArray()
        signals.forEach { arr.put(it.toJson()) }
        val o = JSONObject().put("version", 1).put("bus", "500k 11-bit").put("signals", arr)
        runCatching { file.writeText(o.toString(2)) }
    }

    fun exportText(): String {
        val arr = JSONArray(); signals.forEach { arr.put(it.toJson()) }
        return JSONObject().put("version", 1).put("bus", "500k 11-bit").put("signals", arr).toString(2)
    }

    fun importMap(text: String) = setAll(SignalDef.parseMap(text))

    /** Adds the bundled starter signals. Existing signals with the same name are left alone. */
    fun loadStarterMap(addMissing: Boolean = true) {
        val text = context.assets.open("energica-starter-signals.json").bufferedReader().use { it.readText() }
        val updated = signals.toMutableList()
        for (s in SignalDef.parseMap(text)) {
            val i = updated.indexOfFirst { it.name == s.name }
            if (i >= 0) {
                if (updated[i].role == SignalRole.NONE && s.role != SignalRole.NONE) updated[i] = updated[i].copy(role = s.role)
            } else if (addMissing) updated += s
        }
        setAll(updated)
    }

    fun upsert(def: SignalDef) {
        val list = signals.toMutableList()
        val i = list.indexOfFirst { it.id == def.id }
        if (i >= 0) list[i] = def else list += def
        setAll(list)
    }

    fun remove(def: SignalDef) = setAll(signals.filter { it.id != def.id })

    private fun rebuildIndex() {
        index = signals.filter { it.numericId != null }.groupBy { it.numericId!! }
        val ids = signals.map { it.id }.toSet()
        live.keys.retainAll(ids)
    }
}

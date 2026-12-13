package io.github.shotnine.energican.model

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID

/** One service or repair the rider recorded. [km] is the odometer at the service (null = not noted). */
data class ServiceEntry(
    val id: String = UUID.randomUUID().toString(), val date: Long = System.currentTimeMillis(), val km: Double? = null,
    val kind: String = ServiceLog.KINDS[0], val by: String = "", val notes: String = "",
)

/** Settings → Service history: kept in service-history.json, on this phone only. */
class ServiceLog(private val context: Context) {
    var entries by mutableStateOf<List<ServiceEntry>>(emptyList()); private set
    private val file get() = File(context.filesDir, "service-history.json")

    init {
        entries = runCatching {
            val a = JSONArray(file.readText())
            (0 until a.length()).map { i ->
                val o = a.getJSONObject(i)
                ServiceEntry(o.getString("id"), o.getLong("date"), if (o.has("km")) o.getDouble("km") else null,
                    o.optString("kind", KINDS[0]), o.optString("by"), o.optString("notes"))
            }.sortedByDescending { it.date }
        }.getOrDefault(emptyList())
    }

    fun save(e: ServiceEntry) {
        entries = (entries.filter { it.id != e.id } + e).sortedByDescending { it.date }
        write()
    }

    fun delete(id: String) { entries = entries.filter { it.id != id }; write() }

    private fun write() {
        val a = JSONArray()
        entries.forEach { e ->
            a.put(JSONObject().put("id", e.id).put("date", e.date).apply { e.km?.let { put("km", it) } }
                .put("kind", e.kind).put("by", e.by).put("notes", e.notes))
        }
        runCatching { file.writeText(a.toString()) }
    }

    data class Bike(val model: String = "", val year: Int = 0, val vin: String = "")

    companion object {
        val KINDS = listOf("Scheduled service", "Tyres", "Brake pads", "Brake fluid", "Coolant", "Chain or belt",
            "Software update", "Recall or warranty work", "Repair", "Other")

        fun day(t: Long): String = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date(t))
        fun distance(km: Double?, miles: Boolean) = km?.let { "%.0f %s".format(Locale.US, if (miles) it / 1.609344 else it, if (miles) "mi" else "km") } ?: ""

        /** A readable summary, newest first. */
        fun text(entries: List<ServiceEntry>, bike: Bike, miles: Boolean): String {
            val name = listOf(bike.model, if (bike.year > 0) "${bike.year}" else "").filter { it.isNotEmpty() }.joinToString(" ")
            val lines = mutableListOf("Service history" + if (name.isNotEmpty()) ": Energica $name" else "")
            if (bike.vin.isNotEmpty()) lines += "VIN ${bike.vin}"
            for (e in entries) {
                var l = "\n${day(e.date)} · ${e.kind}"
                if (e.km != null) l += " · ${distance(e.km, miles)}"
                if (e.by.isNotEmpty()) l += "\nBy: ${e.by}"
                if (e.notes.isNotEmpty()) l += "\n${e.notes}"
                lines += l
            }
            return lines.joinToString("\n")
        }

        /** A spreadsheet, newest first. */
        fun csv(entries: List<ServiceEntry>, miles: Boolean): String {
            fun cell(s: String) = if (s.any { it in ",\"\n\r" }) "\"" + s.replace("\"", "\"\"") + "\"" else s
            val rows = mutableListOf("Date,Service,Odometer (${if (miles) "mi" else "km"}),Done by,Notes")
            for (e in entries) {
                val odo = e.km?.let { "%.0f".format(Locale.US, if (miles) it / 1.609344 else it) } ?: ""
                rows += listOf(day(e.date), e.kind, odo, e.by, e.notes).joinToString(",") { cell(it) }
            }
            return rows.joinToString("\r\n") + "\r\n"
        }
    }
}
